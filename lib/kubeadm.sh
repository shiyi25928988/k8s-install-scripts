#!/usr/bin/env bash
# =============================================================================
# kubeadm 初始化 / 加入集群
#   - 生成 kubeadm 配置文件，apiVersion 由 K8s 版本档决定（1.31+ 为 v1beta4）
#   - 默认不覆盖已有集群，需显式 FORCE_RESET=1 才会 kubeadm reset
# =============================================================================
[[ -n "${_K8S_LIB_KUBEADM:-}" ]] && return 0
_K8S_LIB_KUBEADM=1

check_existing_cluster() {
    if [[ -f /etc/kubernetes/kubelet.conf || -f /etc/kubernetes/admin.conf ]]; then
        if [[ "${FORCE_RESET:-0}" == "1" ]]; then
            confirm_action "检测到已有 kubeadm 配置，将执行 kubeadm reset -f，确认？" || die "已取消"
            kubeadm reset -f >/dev/null 2>&1 || true
            rm -rf /etc/cni/net.d
            log_info "已清理旧的 kubeadm 配置"
        else
            die "本机已存在 /etc/kubernetes/*.conf；如需重装请先运行 scripts/reset-node.sh 或设置 FORCE_RESET=1"
        fi
    fi
}

validate_node_info() {
    require_root
    if [[ -z "${MASTER_IP:-}" && "${JOIN_CMD:-}" == *"join "* ]]; then
        MASTER_IP="$(echo "$JOIN_CMD" | sed -n 's/.*join \([^ :]*\).*/\1/p')"
    fi
    if [[ "${NODE_ROLE}" == "master" ]]; then
        [[ -n "${MASTER_IP:-}" ]] || die "Master 必须配置 MASTER_IP（config/cluster.env 或 --master-ip）"
        [[ -n "${NODE_IP:-}" ]] || die "无法探测本机 IP，请配置 NODE_IP 或 --node-ip"
        [[ -n "${CONTROL_PLANE_ENDPOINT:-}" && "$CONTROL_PLANE_ENDPOINT" != ":6443" ]] || \
            die "控制面地址无效: ${CONTROL_PLANE_ENDPOINT}"
    else
        [[ -n "${MASTER_IP:-}" ]] || log_warn "未配置 MASTER_IP，/etc/hosts 将不会写入 master 解析"
    fi
}

generate_kubeadm_config() {
    local cfg="/etc/kubernetes/kubeadm-init.yaml"
    ensure_dir /etc/kubernetes
    local node_name="${HOST_NAME:-$(hostname)}"
    cat > "$cfg" <<EOF
# 由 install-master.sh 生成，K8s ${K8S_VERSION} / ${KUBEADM_CONFIG_API}
apiVersion: ${KUBEADM_CONFIG_API}
kind: InitConfiguration
nodeRegistration:
  name: ${node_name}
  criSocket: unix:///run/containerd/containerd.sock
localAPIEndpoint:
  advertiseAddress: ${NODE_IP}
  bindPort: 6443
---
apiVersion: ${KUBEADM_CONFIG_API}
kind: ClusterConfiguration
kubernetesVersion: ${K8S_VERSION}
imageRepository: ${IMAGE_REPO}
controlPlaneEndpoint: ${CONTROL_PLANE_ENDPOINT}
certificatesDir: /etc/kubernetes/pki
networking:
  podSubnet: ${POD_NETWORK_CIDR}
  serviceSubnet: ${SERVICE_CIDR}
  dnsDomain: ${DNS_DOMAIN}
apiServer:
  certSANs:
  - ${MASTER_IP}
  - ${NODE_IP}
  - 127.0.0.1
---
apiVersion: kubelet.config.k8s.io/v1beta1
kind: KubeletConfiguration
cgroupDriver: ${CGROUP_DRIVER}
EOF
    log_info "已生成 kubeadm 配置: $cfg (${KUBEADM_CONFIG_API})"
    KUBEADM_CONFIG_FILE="$cfg"
}

kubeadm_init() {
    validate_node_info
    check_existing_cluster
    generate_kubeadm_config

    local -a extra=()
    read -r -a extra <<< "${KUBEADM_INIT_EXTRA_ARGS:-}"
    local -a cmd=(kubeadm init --config "$KUBEADM_CONFIG_FILE" --upload-certs)
    if [[ -n "${PREFLIGHT_IGNORE:-}" ]]; then cmd+=("--ignore-preflight-errors=${PREFLIGHT_IGNORE}"); fi
    if (( ${#extra[@]} > 0 )); then cmd+=("${extra[@]}"); fi
    log_info "执行: ${cmd[*]}"
    "${cmd[@]}" || die "kubeadm init 失败，请查看上方错误或 journalctl -u kubelet"

    append_once 'export KUBECONFIG=/etc/kubernetes/admin.conf' /etc/profile
    export KUBECONFIG=/etc/kubernetes/admin.conf
    ensure_dir "$HOME/.kube"
    cp -f /etc/kubernetes/admin.conf "$HOME/.kube/config"
    chown "$(id -u):$(id -g)" "$HOME/.kube/config"
    log_info "kubectl 已配置 (/root/.kube/config, /etc/profile)"
}

print_join_command() {
    local join
    join="$(kubeadm token create --print-join-command --ttl 0 2>/dev/null || true)"
    if [[ -n "$join" ]]; then
        local f="/etc/kubernetes/join-command.txt"
        echo "$join" > "$f"
        chmod 600 "$f"
        echo
        log_info "Worker 加入命令（已保存到 $f，权限 600）:"
        echo -e "  ${GREEN}${join}${NC}"
        echo
    else
        log_warn "生成 join 命令失败，可在 Master 上手工执行: kubeadm token create --print-join-command --ttl 0"
    fi
}

kubeadm_join() {
    validate_node_info
    check_existing_cluster
    if [[ -z "${JOIN_CMD:-}" ]]; then
        log_warn "未配置 JOIN_CMD，基础环境已就绪但未加入集群。"
        log_info "在 Master 上执行: kubeadm token create --print-join-command --ttl 0"
        log_info "然后在本节点执行该命令，或用 --join-cmd '<命令>' 重跑本脚本。"
        return 0
    fi
    local -a parts=() extra=()
    read -r -a parts <<< "$JOIN_CMD"
    if [[ "${parts[0]:-}" == "kubeadm" ]]; then parts=("${parts[@]:1}"); fi
    [[ "${parts[0]:-}" == "join" ]] || die "JOIN_CMD 格式错误，应为 kubeadm join ..."
    read -r -a extra <<< "${KUBEADM_JOIN_EXTRA_ARGS:-}"
    local -a cmd=(kubeadm "${parts[@]}")
    if (( ${#extra[@]} > 0 )); then cmd+=("${extra[@]}"); fi
    log_info "执行: ${cmd[*]}"
    "${cmd[@]}" || die "kubeadm join 失败，请检查 token 是否过期、6443 端口是否可达"
    log_info "节点已加入集群，请在 Master 上执行 kubectl get nodes 确认状态"
}

post_check() {
    if [[ "$NODE_ROLE" == "master" ]]; then
        local secs="${WAIT_READY_SECONDS:-0}"
        if [[ "$secs" -gt 0 ]]; then
            log_info "等待节点 Ready（最多 ${secs}s）..."
            kubectl wait --for=condition=Ready nodes --all --timeout="${secs}s" >/dev/null 2>&1 || \
                log_warn "等待超时，请手工检查 kubectl get pods -A"
        fi
        kubectl get nodes -o wide 2>/dev/null || true
    else
        log_info "Worker 不输出集群视图；请在 Master 执行 kubectl get nodes 确认本节点 Ready"
    fi
}
