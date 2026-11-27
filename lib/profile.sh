#!/usr/bin/env bash
# =============================================================================
# 配置加载：cluster.env -> 用户配置 -> K8s 版本档 -> OS 版本档 -> 命令行覆盖
# 依赖 common.sh / detect_os.sh
# =============================================================================
[[ -n "${_K8S_LIB_PROFILE:-}" ]] && return 0
_K8S_LIB_PROFILE=1

# shellcheck disable=SC1090
source_env() {
    [[ -f "$1" ]] || die "配置文件不存在: $1"
    set -a
    . "$1"
    set +a
}

list_profiles() {
    local kind="$1" f
    for f in "$REPO_ROOT/config/$kind"/*.env; do
        [[ -e "$f" ]] && basename "$f" .env
    done
}

# load_profiles <os-profile|auto> <k8s-profile> <user-config-file> <offline-override>
load_profiles() {
    local os_arg="$1" k8s_arg="$2" user_cfg="${3:-}" offline_override="${4:-}"

    source_env "$REPO_ROOT/config/cluster.env"
    [[ -n "$user_cfg" ]] && source_env "$user_cfg"

    # 命令行指定的版本档优先于配置文件
    [[ -n "$os_arg" && "$os_arg" != "auto" ]] && OS_PROFILE="$os_arg"
    [[ -n "$k8s_arg" ]] && K8S_PROFILE="$k8s_arg"
    [[ -n "$offline_override" ]] && OFFLINE_MODE="$offline_override"

    local k8s_file="$REPO_ROOT/config/k8s/${K8S_PROFILE}.env"
    [[ -f "$k8s_file" ]] || die "未知 K8s 版本档 '$K8S_PROFILE'。可用：$(list_profiles k8s | tr '\n' ' ')"
    source_env "$k8s_file"

    if [[ "${OS_PROFILE}" == "auto" ]]; then
        detect_os
        OS_PROFILE="$(map_os_profile "$OS_ID" "$OS_VERSION_ID" "$OS_PRETTY_NAME")" || \
            die "未识别的发行版 ${OS_ID} ${OS_VERSION_ID}，请用 --os 指定。可用：$(list_profiles os | tr '\n' ' ')"
        log_info "自动识别系统 -> 版本档 ${OS_PROFILE}"
    else
        detect_os
    fi

    local os_file="$REPO_ROOT/config/os/${OS_PROFILE}.env"
    [[ -f "$os_file" ]] || die "未知 Linux 版本档 '$OS_PROFILE'。可用：$(list_profiles os | tr '\n' ' ')"
    source_env "$os_file"

    # ---- 派生默认值 ----
    [[ -n "${BUNDLE_DIR:-}" ]] || BUNDLE_DIR="$REPO_ROOT/bundle"
    [[ -n "${CONTROL_PLANE_ENDPOINT:-}" ]] || CONTROL_PLANE_ENDPOINT="${MASTER_IP}:6443"
    [[ -n "${CONTAINERD_VERSION:-}" ]] || CONTAINERD_VERSION="${CONTAINERD_VERSION_DEFAULT:-1.6.33}"
    [[ -n "${CALICO_YAML:-}" ]] || CALICO_YAML="calico.yaml"
    K8S_PKG_VERSION="${K8S_VERSION#v}"

    if [[ -z "${NODE_IP:-}" ]]; then
        NODE_IP="$(ip route get 1.1.1.1 2>/dev/null | awk '{for(i=1;i<=NF;i++) if($i=="src") print $(i+1); exit}' || true)"
    fi
    [[ -n "${NODE_IP:-}" ]] || NODE_IP="${MASTER_IP:-}"

    # ---- 离线/在线模式判定 ----
    local has_bundle=0
    [[ -d "$BUNDLE_DIR" ]] && \
        { [[ -d "$BUNDLE_DIR/images" || -d "$BUNDLE_DIR/deps" ]] && has_bundle=1; }
    if [[ "$OFFLINE_MODE" == "auto" ]]; then
        [[ "$has_bundle" == "1" ]] && OFFLINE_MODE="yes" || OFFLINE_MODE="no"
    fi
    [[ "$OFFLINE_MODE" == "yes" || "$OFFLINE_MODE" == "no" ]] || \
        die "OFFLINE_MODE 只能是 auto/yes/no，当前值: $OFFLINE_MODE"
    if [[ "$OFFLINE_MODE" == "yes" && "$has_bundle" == "0" ]]; then
        log_warn "离线物料目录 $BUNDLE_DIR 下未发现 images/ 或 deps/；脚本会继续尝试 /tmp（兼容参考脚本）"
    fi

    build_search_dirs
    apply_extra_env
    export OS_PROFILE K8S_PROFILE K8S_VERSION K8S_MINOR K8S_PKG_VERSION OFFLINE_MODE BUNDLE_DIR
}

# 物料搜索路径（越靠前优先级越高）；--bundle-dir 覆盖后需重新调用
build_search_dirs() {
    IMAGE_SEARCH_DIRS=(
        "$BUNDLE_DIR/images/$K8S_VERSION"
        "$BUNDLE_DIR/images/$K8S_MINOR"
        "$BUNDLE_DIR/images"
        "$BUNDLE_DIR"
    )
    DEPS_SEARCH_DIRS=(
        "$BUNDLE_DIR/deps/$OS_PROFILE/$OS_ARCH"
        "$BUNDLE_DIR/deps/$OS_PROFILE"
        "$BUNDLE_DIR/deps/$PKG_DIST_TAG"
        "$BUNDLE_DIR/deps"
        "$BUNDLE_DIR"
    )
    YAML_SEARCH_DIRS=("$BUNDLE_DIR/yaml" "$BUNDLE_DIR")
}

apply_extra_env() {
    local kv
    for kv in ${EXTRA_ENV:-}; do
        [[ "$kv" == *=* ]] || continue
        export "$kv"
    done
}

validate_matrix() {
    local fatal=0 minor a active=0
    if [[ "$KUBEADM_CONFIG_API" == "kubeadm.k8s.io/v1beta4" ]] && \
       ! version_ge "${K8S_VERSION#v}" "1.31.0"; then
        log_warn "v1beta4 仅适用于 K8s >= 1.31，当前为 ${K8S_VERSION}"
    fi
    # kubeadm 1.37 起彻底移除 v1beta3（1.31 起已弃用），旧档位不能装到 1.37+
    if [[ "$KUBEADM_CONFIG_API" == "kubeadm.k8s.io/v1beta3" ]] && \
       version_ge "${K8S_VERSION#v}" "1.37.0"; then
        log_error "K8s >= 1.37 已移除 kubeadm v1beta3，请把版本档的 KUBEADM_CONFIG_API 改为 v1beta4"; fatal=1
    fi
    if [[ "$OS_PROFILE" == "ubuntu-24.04" ]] && ! version_ge "${K8S_VERSION#v}" "1.28.0"; then
        log_error "Ubuntu 24.04 不支持 K8s ${K8S_VERSION}，请选择 >= 1.28 的版本档"; fatal=1
    fi
    if [[ "$CGROUP_VERSION" == "v2" ]] && ! version_ge "${K8S_VERSION#v}" "1.24.0"; then
        log_error "cgroup v2 主机要求 K8s >= 1.24"; fatal=1
    fi
    if [[ "$PKG_DIST_TAG" == "el7" ]] && version_ge "${K8S_VERSION#v}" "1.32.0"; then
        log_warn "el7 用户态 + K8s ${K8S_VERSION} 组合较新，建议先小范围验证"
    fi
    # 生命周期提醒：不在 K8S_ACTIVE_MINORS 中的档位只用于存量复现
    minor="${K8S_MINOR#v}"
    for a in ${K8S_ACTIVE_MINORS:-}; do
        [[ "$a" == "$minor" ]] && active=1
    done
    if (( active == 0 )); then
        log_warn "K8s ${K8S_VERSION} 已不在上游活跃维护分支（当前活跃: ${K8S_ACTIVE_MINORS:-未配置}），新建集群请改用活跃版本"
    fi
    [[ "$fatal" == "0" ]] || die "版本组合校验未通过，请调整 --os / --k8s"
    log_info "兼容性检查通过 | ${OS_LABEL} + K8s ${K8S_VERSION} | ${OFFLINE_MODE} 模式"
    if [[ -n "${COMPAT_NOTES:-}" ]]; then log_info "版本提示: ${COMPAT_NOTES}"; fi
    if [[ -n "${OS_NOTES:-}" ]]; then log_info "系统提示: ${OS_NOTES}"; fi
}

print_plan() {
    echo
    echo -e "${BLUE}---------------- 安装计划 ----------------${NC}"
    printf '  %-18s %s\n' "Linux 版本档" "$OS_PROFILE  ($OS_LABEL)"
    printf '  %-18s %s\n' "K8s 版本档"   "$K8S_PROFILE  ($K8S_VERSION)"
    printf '  %-18s %s\n' "包管理"       "$PKG_MANAGER / $OS_FAMILY / $PKG_DIST_TAG"
    printf '  %-18s %s\n' "安装模式"     "$OFFLINE_MODE (物料: $BUNDLE_DIR)"
    printf '  %-18s %s\n' "节点角色"     "${NODE_ROLE:-unknown}"
    printf '  %-18s %s\n' "主机名 / IP"  "${HOST_NAME:-<保持原值>} / ${NODE_IP:-<未设置>}"
    printf '  %-18s %s\n' "Master IP"    "${MASTER_IP:-<未设置>}"
    printf '  %-18s %s\n' "Pod / Svc 网段" "$POD_NETWORK_CIDR / $SERVICE_CIDR"
    printf '  %-18s %s\n' "镜像仓库"     "$IMAGE_REPO"
    printf '  %-18s %s\n' "containerd"   "$CONTAINERD_VERSION (root=$CONTAINERD_ROOT)"
    printf '  %-18s %s\n' "Calico"       "$CALICO_VERSION"
    echo -e "${BLUE}------------------------------------------${NC}"
}
