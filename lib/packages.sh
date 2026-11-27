#!/usr/bin/env bash
# =============================================================================
# 软件包安装：kubelet / kubeadm / kubectl / containerd / cri-tools
#   - rpm 系（yum / dnf）与 deb 系（apt）分流
#   - 在线：pkgs.k8s.io 或阿里云镜像源 + Docker CE 源
#   - 离线：bundle/deps/<OS档>/*.rpm 或 *.deb，并兼容参考脚本把物料放 /tmp
# =============================================================================
[[ -n "${_K8S_LIB_PACKAGES:-}" ]] && return 0
_K8S_LIB_PACKAGES=1

# 兼容参考脚本：从 HTTP 拉取 zip 依赖包并摊平到离线目录
fetch_dependency_zip() {
    [[ -n "${DEPENDENCY_ZIP_URL:-}" ]] || return 0
    local dest="$BUNDLE_DIR/deps/$OS_PROFILE"
    ensure_dir "$dest"
    local zipname="${DEPENDENCY_ZIP_URL%%\?*}"
    zipname="$(basename "$zipname")"
    log_info "下载依赖压缩包 $zipname ..."
    download "$DEPENDENCY_ZIP_URL" "$dest/$zipname"
    have_cmd unzip || die "缺少 unzip，无法解压依赖包"
    unzip -o -q "$dest/$zipname" -d "$dest" || die "解压失败: $dest/$zipname"
    # zip 里若带一层目录（参考脚本的 k8s_install_dependency_package/），摊平到 dest
    find "$dest" -mindepth 2 -type f -exec cp -n {} "$dest/" \; 2>/dev/null || true
    log_info "依赖包已展开到 $dest"
}

# 清理 el7 兼容系统上与 containerd/kubelet 冲突的历史 RPM
purge_conflicts() {
    [[ "${LEGACY_DEPS:-0}" == "1" && -n "${CONFLICT_PKGS:-}" ]] || return 0
    log_info "清理冲突包（$PKG_DIST_TAG 兼容档）..."
    # shellcheck disable=SC2086
    "$PKG_MANAGER" erase -y $CONFLICT_PKGS >/dev/null 2>&1 || true
}

# 收集离线安装包，过滤错误架构与 src 包
collect_offline_pkgs() {
    local ext="$1"; shift
    local d f
    OFFLINE_PKGS=()
    for d in "$@"; do
        [[ -d "$d" ]] || continue
        while IFS= read -r f; do
            [[ -n "$f" ]] || continue
            [[ "$f" == *src.rpm ]] && continue
            [[ "$OS_ARCH" == "amd64" && "$f" == *aarch64* ]] && continue
            [[ "$OS_ARCH" == "arm64" && "$f" == *x86_64* ]] && continue
            OFFLINE_PKGS+=("$f")
        done < <(find "$d" -maxdepth 1 -type f -name "*.${ext}" 2>/dev/null | sort)
    done
}

install_rpm_offline() {
    collect_offline_pkgs rpm "${DEPS_SEARCH_DIRS[@]}"
    [[ ${#OFFLINE_PKGS[@]} -gt 0 ]] || \
        die "离线目录未找到 *.rpm。请把 ${OS_PROFILE} 对应的 el 包放到: ${DEPS_SEARCH_DIRS[*]}"
    log_info "离线安装 ${#OFFLINE_PKGS[@]} 个 RPM ..."
    if [[ "${LEGACY_DEPS:-0}" == "1" || "$PKG_MANAGER" == "yum" ]]; then
        # 与参考脚本一致：内网无 yum 源时用 rpm --force --nodeps
        rpm -Uvh --force --nodeps "${OFFLINE_PKGS[@]}" || die "RPM 安装失败"
    else
        "$PKG_MANAGER" localinstall -y --allowerasing "${OFFLINE_PKGS[@]}" >/dev/null || {
            log_warn "$PKG_MANAGER localinstall 失败，回退到 rpm --force --nodeps"
            rpm -Uvh --force --nodeps "${OFFLINE_PKGS[@]}" || die "RPM 安装失败"
        }
    fi
}

install_deb_offline() {
    collect_offline_pkgs deb "${DEPS_SEARCH_DIRS[@]}"
    [[ ${#OFFLINE_PKGS[@]} -gt 0 ]] || \
        die "离线目录未找到 *.deb。请把 ${OS_PROFILE} 对应的包放到: ${DEPS_SEARCH_DIRS[*]}"
    log_info "离线安装 ${#OFFLINE_PKGS[@]} 个 DEB ..."
    dpkg -i "${OFFLINE_PKGS[@]}" >/dev/null || apt-get -f install -y >/dev/null || \
        log_warn "部分 deb 依赖未满足，请手工检查 dpkg -l"
    apt-mark hold kubelet kubeadm kubectl >/dev/null 2>&1 || true
}

# 阿里云镜像: .../v1.28/rpm/ 或 .../v1.28/deb/；官方: pkgs.k8s.io/core:/stable:/v1.28/
k8s_repo_urls() {
    local suffix="rpm"
    [[ "$OS_FAMILY" == "deb" ]] && suffix="deb"
    if [[ "${K8S_REPO_MIRROR:-aliyun}" == "aliyun" ]]; then
        K8S_REPO_BASE="https://mirrors.aliyun.com/kubernetes-new/core/stable/${K8S_MINOR}/${suffix}/"
    elif [[ "$suffix" == "rpm" ]]; then
        K8S_REPO_BASE="https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/rpm/"
    else
        K8S_REPO_BASE="https://pkgs.k8s.io/core:/stable:/${K8S_MINOR}/deb/"
    fi
    if [[ "$suffix" == "rpm" ]]; then
        K8S_REPO_KEY="${K8S_REPO_BASE}repodata/repomd.xml.key"
    else
        K8S_REPO_KEY="${K8S_REPO_BASE}Release.key"
    fi
}

setup_k8s_repo() {
    k8s_repo_urls
    if [[ "$OS_FAMILY" == "rpm" ]]; then
        ensure_dir /etc/pki/rpm-gpg
        download "$K8S_REPO_KEY" "/etc/pki/rpm-gpg/kubernetes-${K8S_MINOR}.key" || true
        cat > /etc/yum.repos.d/kubernetes.repo <<EOF
[kubernetes]
name=Kubernetes ${K8S_MINOR}
baseurl=${K8S_REPO_BASE}
enabled=1
gpgcheck=0
repo_gpgcheck=0
exclude=kubelet kubeadm kubectl cri-tools kubernetes-cni
EOF
        "$PKG_MANAGER" makecache >/dev/null 2>&1 || "$PKG_MANAGER" clean all >/dev/null 2>&1 || true
        log_info "K8s yum/dnf 源: ${K8S_REPO_BASE}"
    else
        ensure_dir /etc/apt/keyrings
        download "$K8S_REPO_KEY" /etc/apt/keyrings/kubernetes-apt-keyring.asc
        have_cmd gpg || die "缺少 gnupg，无法导入 Kubernetes apt key"
        if ! gpg --batch --yes --dearmor -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg \
            /etc/apt/keyrings/kubernetes-apt-keyring.asc 2>/dev/null; then
            # 个别镜像直接返回二进制 key
            cp -f /etc/apt/keyrings/kubernetes-apt-keyring.asc /etc/apt/keyrings/kubernetes-apt-keyring.gpg
        fi
        echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] ${K8S_REPO_BASE} /" \
            > /etc/apt/sources.list.d/kubernetes.list
        apt-get update -qq
        log_info "K8s apt 源: ${K8S_REPO_BASE}"
    fi
}

setup_containerd_repo() {
    if [[ "$OS_FAMILY" == "rpm" ]]; then
        local url="https://mirrors.aliyun.com/docker-ce/linux/centos/docker-ce.repo"
        [[ "${K8S_REPO_MIRROR:-aliyun}" == "official" ]] && \
            url="https://download.docker.com/linux/centos/docker-ce.repo"
        download "$url" /etc/yum.repos.d/docker-ce.repo || die "Docker CE 源下载失败"
        "$PKG_MANAGER" makecache >/dev/null 2>&1 || true
    else
        local distro="$OS_ID" codename="$OS_CODENAME"
        [[ -n "$codename" ]] || die "无法确定发行版代号，请设置 --os 或在 /etc/os-release 中提供 VERSION_CODENAME"
        [[ "$distro" == "ubuntu" || "$distro" == "debian" ]] || distro="ubuntu"
        ensure_dir /etc/apt/keyrings
        download "https://download.docker.com/linux/${distro}/gpg" /etc/apt/keyrings/docker.asc
        if ! gpg --batch --yes --dearmor -o /etc/apt/keyrings/docker.gpg /etc/apt/keyrings/docker.asc 2>/dev/null; then
            cp -f /etc/apt/keyrings/docker.asc /etc/apt/keyrings/docker.gpg
        fi
        echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/${distro} ${codename} stable" \
            > /etc/apt/sources.list.d/docker.list
        apt-get update -qq
    fi
}

install_online_rpm() {
    setup_k8s_repo
    setup_containerd_repo
    local -a pkgs=(
        "kubelet-${K8S_PKG_VERSION}" "kubeadm-${K8S_PKG_VERSION}" "kubectl-${K8S_PKG_VERSION}"
        kubernetes-cni cri-tools socat conntrack-tools ebtables ethtool ipvsadm
    )
    log_info "在线安装 K8s ${K8S_PKG_VERSION} 组件 ..."
    if ! "$PKG_MANAGER" install -y --disableexcludes=kubernetes "${pkgs[@]}"; then
        log_warn "--disableexcludes 安装失败，尝试普通安装"
        "$PKG_MANAGER" install -y "${pkgs[@]}" || die "K8s 组件安装失败，请检查 ${K8S_MINOR} 软件源是否存在该补丁版本"
    fi
    "$PKG_MANAGER" install -y containerd.io || die "containerd.io 安装失败"
}

install_online_deb() {
    setup_k8s_repo
    setup_containerd_repo
    local ver
    ver="$(apt-cache madison kubeadm | awk -v v="${K8S_PKG_VERSION}" '$3 ~ "^"v"-" {print $3; exit}')"
    [[ -n "$ver" ]] || die "软件源中找不到 kubeadm ${K8S_PKG_VERSION}，请确认 ${K8S_MINOR} 源配置"
    log_info "在线安装 K8s 组件（包版本 ${ver}）..."
    apt-get install -y --allow-change-held-packages \
        "kubelet=${ver}" "kubeadm=${ver}" "kubectl=${ver}" \
        containerd.io socat conntrack ebtables ethtool ipvsadm || die "K8s 组件安装失败"
    apt-mark hold kubelet kubeadm kubectl
}

verify_components() {
    local c
    for c in kubeadm kubelet kubectl containerd; do
        have_cmd "$c" || die "安装后仍未找到命令: $c"
    done
    local kadv cv
    kadv="$(kubeadm version -o short 2>/dev/null || echo unknown)"
    # containerd.io 包输出「containerd containerd.io 1.6.33 ...」，官方二进制输出
    # 「containerd github.com/... v2.3.2 ...」，统一用正则提版本号再比较
    cv="$(containerd --version 2>/dev/null | grep -oE 'v?[0-9]+\.[0-9]+\.[0-9]+' | head -n1 || true)"
    cv="${cv#v}"
    log_info "已安装: kubeadm=${kadv} containerd=${cv:-unknown}"
    if [[ -n "${cv:-}" ]] && ! version_ge "$cv" "${CONTAINERD_MIN_VERSION:-1.6.0}"; then
        die "containerd ${cv} 低于 ${K8S_VERSION} 要求的最低版本 ${CONTAINERD_MIN_VERSION}"
    fi
}

install_packages() {
    require_root
    fetch_dependency_zip
    purge_conflicts
    if [[ "$OFFLINE_MODE" == "yes" ]]; then
        log_info "离线模式：从 $BUNDLE_DIR 安装"
        if [[ "$OS_FAMILY" == "rpm" ]]; then install_rpm_offline; else install_deb_offline; fi
    else
        log_info "在线模式：使用 ${K8S_REPO_MIRROR:-aliyun} 软件源"
        if [[ "$OS_FAMILY" == "rpm" ]]; then install_online_rpm; else install_online_deb; fi
    fi
    verify_components
}
