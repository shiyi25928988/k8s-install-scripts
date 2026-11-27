#!/usr/bin/env bash
# =============================================================================
# 系统初始化：主机名 / hosts / 防火墙 / SELinux / Swap / 内核模块 / sysctl
# 全部幂等，可重复执行；参考脚本中无条件 >> /etc/hosts 的问题已修正
# =============================================================================
[[ -n "${_K8S_LIB_SYSTEM:-}" ]] && return 0
_K8S_LIB_SYSTEM=1

ensure_hosts_entry() {
    local ip="$1" name="$2"
    [[ -n "$ip" && -n "$name" ]] || return 0
    local ip_re="${ip//./\\.}" name_re="${name//./\\.}"
    backup_file /etc/hosts
    sed -i -E "/^[[:space:]]*${ip_re}[[:space:]]/d; /[[:space:]]${name_re}([[:space:]]|$)/d" /etc/hosts
    echo "${ip} ${name}" >> /etc/hosts
    log_info "/etc/hosts: ${ip} ${name}"
}

prepare_firewall() {
    [[ "${DISABLE_FIREWALL:-1}" == "1" ]] || { log_info "跳过防火墙设置"; return 0; }
    if [[ "$OS_FAMILY" == "rpm" ]]; then
        systemctl stop firewalld.service >/dev/null 2>&1 || true
        systemctl disable firewalld.service >/dev/null 2>&1 || true
        systemctl stop nftables.service >/dev/null 2>&1 || true
    else
        have_cmd ufw && ufw disable >/dev/null 2>&1 || true
    fi
    log_info "防火墙已停用（生产环境请改用白名单而非直接关闭）"
}

prepare_selinux() {
    [[ "${DISABLE_SELINUX:-1}" == "1" ]] || { log_info "跳过 SELinux 设置"; return 0; }
    [[ -n "${SELINUX_CONFIG:-}" && -f "$SELINUX_CONFIG" ]] || { log_info "本系统无 SELinux 配置，跳过"; return 0; }
    setenforce 0 >/dev/null 2>&1 || true
    backup_file "$SELINUX_CONFIG"
    sed -i -E 's/^[[:space:]]*SELINUX=(enforcing|permissive)/SELINUX=disabled/' "$SELINUX_CONFIG"
    grep -qi '^SELINUX=disabled' "$SELINUX_CONFIG" || echo 'SELINUX=disabled' >> "$SELINUX_CONFIG"
    log_info "SELinux 已设为 disabled（重启后生效）"
}

prepare_swap() {
    [[ "${DISABLE_SWAP:-1}" == "1" ]] || { log_info "跳过 Swap 设置"; return 0; }
    swapoff -a || true
    backup_file /etc/fstab
    # 只注释尚未注释的 swap 行，避免重复执行产生多个 #
    sed -ri 's/^([^#][^ ]*[[:space:]]+[^ ]*[[:space:]]+swap[[:space:]])/#\1/' /etc/fstab
    local unit
    for unit in $(systemctl list-units --type=swap --no-legend --plain 2>/dev/null | awk '{print $1}'); do
        systemctl mask "$unit" >/dev/null 2>&1 || true
    done
    log_info "Swap 已关闭并持久化"
}

prepare_modules() {
    [[ "${LOAD_KERNEL_MODULES:-1}" == "1" ]] || return 0
    local m
    : > /etc/modules-load.d/k8s.conf
    for m in ${KERNEL_MODULES}; do
        echo "$m" >> /etc/modules-load.d/k8s.conf
        modprobe "$m" >/dev/null 2>&1 || log_warn "内核模块加载失败（可稍后确认）: $m"
    done
    log_info "内核模块配置: ${KERNEL_MODULES}"
}

prepare_sysctl() {
    [[ "${CONFIG_SYSCTL:-1}" == "1" ]] || { log_info "跳过内核参数设置"; return 0; }
    cat > /etc/sysctl.d/k8s.conf <<'EOF'
net.bridge.bridge-nf-call-ip6tables = 1
net.bridge.bridge-nf-call-iptables  = 1
net.ipv4.ip_forward                 = 1
net.ipv4.conf.all.rp_filter         = 0
vm.swappiness                       = 0
fs.inotify.max_user_instances       = 8192
fs.inotify.max_user_watches         = 524288
EOF
    sysctl --system >/dev/null 2>&1 || sysctl -p /etc/sysctl.d/k8s.conf >/dev/null 2>&1 || \
        log_warn "sysctl 应用有告警，请检查 /etc/sysctl.d/k8s.conf"
    log_info "内核参数已写入 /etc/sysctl.d/k8s.conf 并生效"
}

system_prepare() {
    [[ "${SKIP_SYSTEM:-0}" == "1" ]] && { log_warn "按参数要求跳过系统初始化"; return 0; }

    local effective_host="${HOST_NAME:-$(hostname)}"
    if [[ "${SET_HOSTNAME:-1}" == "1" && -n "${HOST_NAME:-}" ]]; then
        hostnamectl set-hostname "$HOST_NAME" || log_warn "主机名设置失败（容器/精简系统可能不支持）"
        log_info "主机名设置为 ${HOST_NAME}"
    fi

    if [[ "${SET_HOSTS:-1}" == "1" ]]; then
        [[ -n "${NODE_IP:-}" ]] && ensure_hosts_entry "$NODE_IP" "$effective_host"
        [[ -n "${MASTER_IP:-}" ]] && ensure_hosts_entry "$MASTER_IP" "master"
    fi

    prepare_firewall
    prepare_selinux
    prepare_swap
    prepare_modules
    prepare_sysctl
}
