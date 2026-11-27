#!/usr/bin/env bash
# =============================================================================
# 运行时配置：containerd（SystemdCgroup / sandbox_image / 数据目录）、crictl
# sandbox_image 由 kubeadm 按 K8s 版本动态解析，不再把 pause:3.9 写死
# =============================================================================
[[ -n "${_K8S_LIB_RUNTIME:-}" ]] && return 0
_K8S_LIB_RUNTIME=1

# 取 kubeadm 为该版本实际使用的 pause 镜像；离线环境取不到时用版本档兜底
detect_pause_image() {
    local img=""
    if have_cmd kubeadm; then
        img="$(kubeadm config images list --kubernetes-version="${K8S_VERSION}" 2>/dev/null \
              | grep -m1 '/pause:' || true)"
    fi
    if [[ -z "$img" ]]; then
        img="${PAUSE_IMAGE_FALLBACK:-registry.k8s.io/pause:3.9}"
        log_warn "未从 kubeadm 解析 pause 镜像，使用版本档兜底值: $img"
    fi
    PAUSE_IMAGE="$img"
    export PAUSE_IMAGE
}

configure_containerd() {
    require_root
    have_cmd containerd || die "containerd 未安装"
    ensure_dir /etc/containerd
    backup_file /etc/containerd/config.toml
    # config default 会按实际安装的 containerd 版本输出对应格式：
    # 1.x -> version = 2 / plugins."io.containerd.grpc.v1.cri"
    # 2.x -> version = 3 / plugins.'io.containerd.cri.v1.runtime'
    # 因此下面对 SystemdCgroup / sandbox_image 的替换对 1.x 与 2.x 都适用
    containerd config default > /etc/containerd/config.toml || die "生成 containerd 默认配置失败"

    local ctd_ver
    # 不同发行包的 --version 输出不同（containerd.io 1.6.33 / containerd github.com/... v2.3.2），
    # 统一用正则提取版本号，避免把仓库 URL 当成版本
    ctd_ver="$(containerd --version 2>/dev/null | grep -oE 'v?[0-9]+\.[0-9]+\.[0-9]+' | head -n1 || true)"
    ctd_ver="${ctd_ver#v}"
    if [[ "${ctd_ver%%.*}" == "2" ]]; then
        log_info "检测到 containerd 2.x (${ctd_ver})：使用 version = 3 配置；CRI v1alpha2 已移除、Docker Schema 1 镜像将被拒绝"
    fi

    # systemd cgroup（1.24+ 在使用 systemd 的主机上必须用 systemd driver）
    sed -i 's/SystemdCgroup = false/SystemdCgroup = true/g' /etc/containerd/config.toml

    if [[ -n "${CONTAINERD_ROOT:-}" && "$CONTAINERD_ROOT" != "/var/lib/containerd" ]]; then
        ensure_dir "$CONTAINERD_ROOT"
        if grep -q '^root = ' /etc/containerd/config.toml; then
            sed -i "s#^root = .*#root = \"${CONTAINERD_ROOT}\"#" /etc/containerd/config.toml
            log_info "containerd 数据目录设置为 ${CONTAINERD_ROOT}"
        else
            log_warn "containerd 默认配置里没有 root 字段，未改写数据目录；请手工在 config.toml 中设置"
        fi
    fi

    detect_pause_image
    sed -i -E "s#^([[:space:]]*sandbox_image[[:space:]]*=[[:space:]]*).*#\1\"${PAUSE_IMAGE}\"#" \
        /etc/containerd/config.toml
    if ! grep -q 'sandbox_image' /etc/containerd/config.toml; then
        log_warn "containerd 配置中未找到 sandbox_image，请确认容器运行时版本（containerd 2.x 字段路径可能变化）"
    fi
    log_info "containerd: SystemdCgroup=true, sandbox_image=${PAUSE_IMAGE}"

    systemctl daemon-reload
    systemctl enable containerd >/dev/null 2>&1 || true
    systemctl restart containerd || die "containerd 启动失败，请执行 journalctl -u containerd -n 100 排查"
}

install_crictl() {
    require_root
    local tar_name="crictl-${CRICTL_VERSION}-linux-${OS_ARCH}.tar.gz"
    local tar_path="" d f
    tar_path="$(resolve_file "$tar_name" "${DEPS_SEARCH_DIRS[@]}" || true)"

    if [[ -z "$tar_path" ]]; then
        for d in "${DEPS_SEARCH_DIRS[@]}"; do
            [[ -d "$d" ]] || continue
            f="$(find "$d" -maxdepth 1 -type f -name "crictl-*-linux-${OS_ARCH}.tar.gz" -print -quit 2>/dev/null || true)"
            [[ -n "$f" ]] && { tar_path="$f"; break; }
        done
    fi
    if [[ -z "$tar_path" && "$OFFLINE_MODE" == "no" ]]; then
        local url="https://github.com/kubernetes-sigs/cri-tools/releases/download/${CRICTL_VERSION}/${tar_name}"
        log_info "在线下载 crictl ${CRICTL_VERSION} ..."
        download "$url" "/tmp/${tar_name}" || die "crictl 下载失败: $url"
        tar_path="/tmp/${tar_name}"
    fi
    if [[ -z "$tar_path" ]]; then
        die "未找到 crictl 离线包 ${tar_name}，请放入 ${DEPS_SEARCH_DIRS[*]} 或 /tmp"
    fi
    log_info "安装 crictl: $tar_path"
    tar -zxf "$tar_path" -C /usr/local/bin
    chmod +x /usr/local/bin/crictl
    have_cmd crictl || die "crictl 安装后仍不可用"
}

write_crictl_config() {
    cat > /etc/crictl.yaml <<'EOF'
runtime-endpoint: unix:///run/containerd/containerd.sock
image-endpoint: unix:///run/containerd/containerd.sock
timeout: 10
debug: false
EOF
    log_info "已写入 /etc/crictl.yaml"
}

write_kubelet_extra_args() {
    local args="${KUBELET_EXTRA_ARGS:-}"
    if [[ "${KUBELET_NODE_IP:-0}" == "1" && -n "${NODE_IP:-}" ]]; then
        args="${args} --node-ip=${NODE_IP}"
    fi
    local f="/etc/default/kubelet"
    [[ "$OS_FAMILY" == "rpm" ]] && f="/etc/sysconfig/kubelet"
    ensure_dir "$(dirname "$f")"
    backup_file "$f"
    echo "KUBELET_EXTRA_ARGS=\"${args}\"" > "$f"
    log_info "已写入 $f : ${args:-<空>}"
}

configure_runtime() {
    configure_containerd
    install_crictl
    write_crictl_config
    write_kubelet_extra_args
    # kubelet 由 kubeadm init/join 拉起，此处只做 enable，避免未初始化时反复重启
    systemctl enable kubelet >/dev/null 2>&1 || true
    log_info "kubelet 已设置开机自启（由 kubeadm 初始化时启动）"
}
