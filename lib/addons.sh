#!/usr/bin/env bash
# =============================================================================
# 集群组件部署：Calico（自动校正 Pod 网段）、附加组件 YAML、Helm
# 仅在 Master 节点执行
# =============================================================================
[[ -n "${_K8S_LIB_ADDONS:-}" ]] && return 0
_K8S_LIB_ADDONS=1

# 生成一份修正过网段的 calico.yaml 工作副本，不改动离线物料原件
prepare_calico_yaml() {
    local src="$1" dst="/tmp/k8s-calico-${K8S_VERSION}.yaml"
    awk -v cidr="${POD_NETWORK_CIDR}" '
        /^[[:space:]]*#[[:space:]]*- name: CALICO_IPV4POOL_CIDR/ {
            match($0, /^[[:space:]]*/); ind = substr($0, 1, RLENGTH)
            print ind "- name: CALICO_IPV4POOL_CIDR"
            if ((getline nxt) > 0) {
                match(nxt, /^[[:space:]]*/); ind2 = substr(nxt, 1, RLENGTH)
                sub(/^[[:space:]]*#[[:space:]]*/, "", nxt)
                gsub(/192\.168\.0\.0\/16/, cidr, nxt)
                # value 行需比 "- name" 行多缩进 2 格，保证 YAML 合法
                print ind2 "  " nxt
            }
            next
        }
        { gsub(/192\.168\.0\.0\/16/, cidr); print }
    ' "$src" > "$dst"
    if grep -qF "$POD_NETWORK_CIDR" "$dst"; then
        log_info "Calico Pod 网段已校准为 ${POD_NETWORK_CIDR}（工作副本: $dst）"
    else
        log_warn "Calico YAML 中未找到默认网段，请手工确认 CALICO_IPV4POOL_CIDR"
    fi
    CALICO_WORK_YAML="$dst"
}

deploy_calico() {
    local src
    src="$(resolve_file "$CALICO_YAML" "${YAML_SEARCH_DIRS[@]}" || true)"
    if [[ -z "$src" && "$OFFLINE_MODE" == "no" && -n "${CALICO_YAML_URL:-}" ]]; then
        log_info "在线下载 Calico 清单 ..."
        download "$CALICO_YAML_URL" "/tmp/${CALICO_YAML}" || die "Calico 清单下载失败"
        src="/tmp/${CALICO_YAML}"
    fi
    if [[ -z "$src" ]]; then
        log_warn "未找到 ${CALICO_YAML}，跳过网络插件部署；集群 Pod 网络将不可用！"
        log_info "请把 calico.yaml 放入 $BUNDLE_DIR/yaml/ 或 /tmp 后重新执行 --only-addons"
        return 0
    fi
    prepare_calico_yaml "$src"
    kubectl apply -f "$CALICO_WORK_YAML" || die "Calico 部署失败"
    log_info "Calico ${CALICO_VERSION} 已提交"
}

deploy_extra_addons() {
    local name f
    for name in ${ADDON_YAMLS:-}; do
        # 这两个项目已停止维护，默认清单里已移除；存量集群若仍要部署则给出明确告警
        case "$name" in
            deploy.yaml)
                log_warn "deploy.yaml 通常对应 Ingress NGINX（2026-03 已退役、无安全补丁），建议改用 Gateway API 实现，详见 docs/compatibility-matrix.md" ;;
            recommended.yaml|dashboard-user.yaml)
                log_warn "$name 通常对应 Kubernetes Dashboard（2026-01 已归档），官方推荐 Headlamp，详见 docs/compatibility-matrix.md" ;;
        esac
        f="$(resolve_file "$name" "${YAML_SEARCH_DIRS[@]}" || true)"
        if [[ -n "$f" ]]; then
            kubectl apply -f "$f" && log_info "已部署 $name" || log_warn "$name 部署失败"
        fi
    done
}

install_helm() {
    # Helm 4.x（当前 4.3.x）离线包仍是 helm-v<版本>-linux-<架构>.tar.gz，
    # 解压后 linux-<架构>/helm 结构不变，与 Helm 3 共用同一套查找/安装逻辑。
    if have_cmd helm; then
        log_info "Helm 已安装: $(helm version --short 2>/dev/null || echo '?')"
        return 0
    fi
    local f="" d
    if [[ -n "${HELM_TARBALL:-}" ]]; then
        f="$(resolve_file "$HELM_TARBALL" "${DEPS_SEARCH_DIRS[@]}" || true)"
    else
        for d in "${DEPS_SEARCH_DIRS[@]}" /tmp; do
            [[ -d "$d" ]] || continue
            f="$(find "$d" -maxdepth 1 -type f -name "helm-*-linux-${OS_ARCH}.tar.gz" -print -quit 2>/dev/null || true)"
            [[ -n "$f" ]] && break
        done
    fi
    [[ -n "$f" && -f "$f" ]] || { log_info "未发现 Helm 离线包，跳过"; return 0; }
    local tmp
    tmp="$(mktemp -d)"
    tar -zxf "$f" -C "$tmp" || { log_warn "Helm 包解压失败"; rm -rf "$tmp"; return 0; }
    if [[ -f "$tmp/linux-${OS_ARCH}/helm" ]]; then
        install -m 0755 "$tmp/linux-${OS_ARCH}/helm" /usr/local/bin/helm
        log_info "Helm 安装完成: $(helm version --short 2>/dev/null || echo ok)"
    else
        log_warn "Helm 包结构异常，跳过"
    fi
    rm -rf "$tmp"
}

deploy_addons() {
    [[ "${SKIP_ADDONS:-0}" == "1" ]] && { log_warn "按参数要求跳过组件部署"; return 0; }
    require_root
    export KUBECONFIG="${KUBECONFIG:-/etc/kubernetes/admin.conf}"
    have_cmd kubectl || die "kubectl 不可用"
    kubectl get nodes >/dev/null 2>&1 || die "kubectl 无法访问集群，请确认 /etc/kubernetes/admin.conf"
    deploy_calico
    deploy_extra_addons
    install_helm
}
