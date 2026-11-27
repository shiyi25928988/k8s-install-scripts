#!/usr/bin/env bash
# =============================================================================
# 离线镜像导入（版本无关）
#   1. 扫描离线目录里的 *.tar.gz / *.tar，全部导入 k8s.io 命名空间
#   2. 若存在 MANIFEST，按清单给导入后的镜像补打标签
#   3. 依据 kubeadm config images list 的结果，自动把镜像仓库前缀补成 registry.k8s.io
# 因此不同 K8s 版本只需替换离线镜像包，无需改脚本
# =============================================================================
[[ -n "${_K8S_LIB_IMAGES:-}" ]] && return 0
_K8S_LIB_IMAGES=1
declare -gA _K8S_IMPORTED_FILES=()

# 导入单个镜像包；可附带若干需要补打的标签
import_tarball() {
    local file="$1"; shift
    local -a tags=("$@")
    local before after new src t
    _K8S_IMPORTED_FILES["$(basename "$file")"]=1

    before="$(ctr -n k8s.io images ls -q 2>/dev/null | sort || true)"
    if ! ctr -n k8s.io images import "$file" >/dev/null 2>&1; then
        log_warn "镜像导入失败: $file"
        return 1
    fi
    after="$(ctr -n k8s.io images ls -q 2>/dev/null | sort || true)"
    new="$(comm -13 <(echo "$before") <(echo "$after") | grep -v '^$' || true)"
    [[ -n "$new" ]] || return 0       # 镜像已存在，无需重复打标签
    src="$(echo "$new" | head -n 1)"
    if (( ${#tags[@]} > 0 )); then
        for t in "${tags[@]}"; do
            [[ "$t" == "$src" ]] && continue
            ctr -n k8s.io images tag --force "$src" "$t" >/dev/null 2>&1 || \
                log_warn "打标签失败: $src -> $t"
        done
    fi
}

find_manifest() {
    local d
    for d in "${IMAGE_SEARCH_DIRS[@]}"; do
        [[ -f "$d/MANIFEST" ]] && { echo "$d/MANIFEST"; return 0; }
        [[ -f "$d/images.list" ]] && { echo "$d/images.list"; return 0; }
    done
    return 1
}

# 清单格式：<tar包文件名> <主镜像名> [额外标签...]，# 开头为注释
apply_manifest_tags() {
    local manifest="$1" dir
    dir="$(dirname "$manifest")"
    local f primary extra file tag
    local -a tags
    while read -r f primary extra; do
        [[ -z "${f:-}" || "$f" == \#* ]] && continue
        file="$(resolve_file "$f" "$dir" "${IMAGE_SEARCH_DIRS[@]}" || true)"
        if [[ -z "$file" ]]; then
            log_warn "MANIFEST 中的镜像包未找到: $f"
            continue
        fi
        tags=("$primary")
        # shellcheck disable=SC2086
        for tag in ${extra:-}; do tags+=("$tag"); done
        import_tarball "$file" "${tags[@]}" || true
    done < "$manifest"
    log_info "已按 MANIFEST 处理镜像: $manifest"
}

# 导入目录内其余镜像包（Calico / metrics-server / ingress / dashboard / MetalLB ...）
import_rest_tarballs() {
    local d f key
    declare -A seen=()
    for d in "${IMAGE_SEARCH_DIRS[@]}"; do
        [[ -d "$d" ]] || continue
        while IFS= read -r f; do
            [[ -n "$f" ]] || continue
            key="$(basename "$f")"
            [[ -n "${seen[$key]:-}" ]] && continue
            seen["$key"]=1
            # 清单里已处理过的包不重复导入
            [[ -n "${_K8S_IMPORTED_FILES[$key]:-}" ]] && continue
            import_tarball "$f" || true
        done < <(find "$d" -maxdepth 2 -type f \( -name '*.tar.gz' -o -name '*.tar' \) 2>/dev/null | sort)
    done
}

# 依据 kubeadm 实际需要的镜像，补齐 registry.k8s.io 前缀别名
tag_registry_aliases() {
    local refs ref suffix target
    refs="$(kubeadm config images list --kubernetes-version="${K8S_VERSION}" \
            --image-repository="${IMAGE_REPO}" 2>/dev/null || true)"
    [[ -n "$refs" ]] || { log_warn "无法获取 kubeadm 镜像清单，跳过自动别名"; return 0; }
    while IFS= read -r ref; do
        [[ -n "$ref" ]] || continue
        suffix="${ref#${IMAGE_REPO}/}"
        target="registry.k8s.io/${suffix}"
        if ctr -n k8s.io images ls -q 2>/dev/null | grep -Fxq "$ref"; then
            ctr -n k8s.io images tag --force "$ref" "$target" >/dev/null 2>&1 || true
        fi
    done <<< "$refs"
    log_info "已补齐 registry.k8s.io 镜像别名（pause=${PAUSE_IMAGE:-自动}）"
}

load_images() {
    [[ "${SKIP_IMAGES:-0}" == "1" ]] && { log_warn "按参数要求跳过镜像处理"; return 0; }

    if [[ "$OFFLINE_MODE" == "no" ]]; then
        if [[ "${PULL_IMAGES_ONLINE:-0}" == "1" ]]; then
            log_info "在线预拉取 K8s ${K8S_VERSION} 镜像 ..."
            kubeadm config images pull --kubernetes-version="$K8S_VERSION" \
                --image-repository="$IMAGE_REPO" || die "镜像预拉取失败"
        else
            log_info "在线模式：kubeadm init 时自动拉取镜像（如需预拉取，设置 PULL_IMAGES_ONLINE=1）"
        fi
        return 0
    fi

    have_cmd ctr || die "未找到 ctr（containerd 客户端），无法导入离线镜像"
    if [[ "${PURGE_IMAGES:-0}" == "1" ]]; then
        confirm_action "即将清空本机所有容器镜像，确认？" || die "已取消"
        crictl rmi $(crictl images -q 2>/dev/null) >/dev/null 2>&1 || true
        log_info "已清空旧镜像"
    fi

    local manifest
    manifest="$(find_manifest || true)"
    if [[ -n "$manifest" ]]; then
        apply_manifest_tags "$manifest"
    else
        log_warn "未找到 MANIFEST，按目录扫描方式导入（建议用 tools/gen-image-manifest.sh 生成清单）"
    fi
    import_rest_tarballs
    tag_registry_aliases
    log_info "离线镜像导入完成：$(ctr -n k8s.io images ls -q 2>/dev/null | wc -l) 个镜像引用"
}
