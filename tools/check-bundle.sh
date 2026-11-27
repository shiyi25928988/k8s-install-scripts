#!/usr/bin/env bash
# =============================================================================
# 离线物料自检（只读）：校验 deps / images / yaml 是否齐全
# 用法: ./tools/check-bundle.sh [--os kylin-v10] [--k8s v1.28.5] [--bundle-dir DIR]
# =============================================================================
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO_ROOT/lib/common.sh"
for _l in detect_os profile cli images; do . "$REPO_ROOT/lib/${_l}.sh"; done

NODE_ROLE="precheck"
parse_common_args "$@"
load_profiles "$OPT_OS" "$OPT_K8S" "$OPT_CONFIG" "$OPT_OFFLINE"
apply_cli_overrides
print_plan

missing=0
echo
echo -e "${BLUE}---------------- 离线物料检查 ----------------${NC}"

# 1. 安装包
pkg_ext="rpm"
if [[ "$OS_FAMILY" == "deb" ]]; then pkg_ext="deb"; fi
pkg_list=()
for d in "${DEPS_SEARCH_DIRS[@]}"; do
    while IFS= read -r f; do pkg_list+=("$f"); done \
        < <(find "$d" -maxdepth 1 -type f -name "*.${pkg_ext}" 2>/dev/null | sort)
done
printf '  %-24s %s (%s)\n' "安装包 (*.${pkg_ext})" "${#pkg_list[@]} 个" "$PKG_DIST_TAG"
[[ ${#pkg_list[@]} -gt 0 ]] || { log_warn "缺少离线安装包"; missing=$((missing+1)); }

# 2. crictl
crictl_name="crictl-${CRICTL_VERSION}-linux-${OS_ARCH}.tar.gz"
if resolve_file "$crictl_name" "${DEPS_SEARCH_DIRS[@]}" >/dev/null 2>&1; then
    printf '  %-24s %s\n' "crictl" "OK ($crictl_name)"
else
    found="$(find "$BUNDLE_DIR/deps" -maxdepth 3 -name "crictl-*-linux-${OS_ARCH}.tar.gz" -print -quit 2>/dev/null || true)"
    if [[ -n "$found" ]]; then
        printf '  %-24s %s\n' "crictl" "OK ($(basename "$found"))，版本与版本档不同"
    else
        log_warn "缺少 crictl 离线包（${crictl_name}）"; missing=$((missing+1))
    fi
fi

# 3. 镜像：优先按 MANIFEST 逐项核对
manifest="$(find_manifest || true)"
if [[ -n "$manifest" ]]; then
    printf '  %-24s %s\n' "镜像清单" "$manifest"
    while read -r f primary extra; do
        [[ -z "${f:-}" || "$f" == \#* ]] && continue
        if ! resolve_file "$f" "$(dirname "$manifest")" "${IMAGE_SEARCH_DIRS[@]}" >/dev/null 2>&1; then
            log_warn "清单中的镜像包缺失: $f"; missing=$((missing+1))
        fi
    done < "$manifest"
else
    log_warn "缺少 MANIFEST，改用版本档兜底标签核对核心镜像"
    for pair in \
        "kube-apiserver:${K8S_VERSION}" \
        "kube-controller-manager:${K8S_VERSION}" \
        "kube-scheduler:${K8S_VERSION}" \
        "kube-proxy:${K8S_VERSION}" \
        "etcd:${ETCD_TAG_FALLBACK}" \
        "coredns:${COREDNS_TAG_FALLBACK}" \
        "pause:${PAUSE_IMAGE_FALLBACK##*:}"; do
        name="${pair%%:*}" tag="${pair#*:}" u=""
        u="${tag//./_}"; u="${u//-/_}"
        if ! resolve_file "${name}_${u}.tar.gz" "${IMAGE_SEARCH_DIRS[@]}" >/dev/null 2>&1; then
            log_warn "核心镜像包缺失或命名不符: ${name}_${u}.tar.gz"; missing=$((missing+1))
        fi
    done
fi

# 4. YAML 清单
calico="$(resolve_file "$CALICO_YAML" "${YAML_SEARCH_DIRS[@]}" || true)"
if [[ -n "$calico" ]]; then
    printf '  %-24s %s\n' "Calico YAML" "OK ($calico)"
else
    log_warn "缺少 ${CALICO_YAML}，集群网络插件将无法部署"; missing=$((missing+1))
fi

echo -e "${BLUE}----------------------------------------------${NC}"
if (( missing > 0 )); then
    log_warn "共 ${missing} 项缺失或不符合预期，请补齐后再安装"
    exit 2
fi
log_info "离线物料检查通过"
