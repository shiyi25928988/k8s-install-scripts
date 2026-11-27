#!/usr/bin/env bash
# =============================================================================
# 节点重置：清理 kubeadm 状态，便于重新安装（危险操作，默认需交互确认）
# =============================================================================
set -euo pipefail

_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib"
. "$_LIB_DIR/common.sh"
. "$_LIB_DIR/detect_os.sh"
. "$_LIB_DIR/profile.sh"

OPT_OS=""; OPT_K8S=""; OPT_CONFIG=""; OPT_YES=0
OPT_REMOVE_PKGS=0; OPT_PURGE_DATA=0
while (( $# > 0 )); do
    case "$1" in
        --os) OPT_OS="$2"; shift 2 ;;
        --k8s) OPT_K8S="$2"; shift 2 ;;
        --config) OPT_CONFIG="$2"; shift 2 ;;
        --remove-packages) OPT_REMOVE_PKGS=1; shift ;;
        --purge-data) OPT_PURGE_DATA=1; shift ;;
        --yes|-y) OPT_YES=1; shift ;;
        -h|--help)
            echo "用法: $0 [--os PROFILE] [--k8s PROFILE] [--config FILE] [--remove-packages] [--purge-data] --yes"
            exit 0 ;;
        *) die "未知参数: $1" ;;
    esac
done
ASSUME_YES="$OPT_YES"

load_profiles "$OPT_OS" "$OPT_K8S" "$OPT_CONFIG" ""
print_os_info

echo
echo -e "${RED}⚠️ 此操作非常危险，可能导致不可逆的数据丢失！${NC}"
echo "将在本机执行:"
echo "  1. kubeadm reset -f            移除本节点上的集群配置与静态 Pod"
echo "  2. 删除 /etc/cni/net.d、cni0 / flannel.1 等残留网络接口"
if [[ "$OPT_PURGE_DATA" == "1" ]]; then
    echo "  3. --purge-data: 删除 /var/lib/etcd、/var/lib/kubelet（本节点数据不可恢复）"
fi
if [[ "$OPT_REMOVE_PKGS" == "1" ]]; then
    echo "  4. --remove-packages: 卸载 kubelet/kubeadm/kubectl"
fi
echo

confirm_action "确认重置本机 K8s 节点？" || die "已取消"
require_root

if have_cmd kubeadm; then
    kubeadm reset -f || log_warn "kubeadm reset 有告警，继续清理"
else
    log_warn "未安装 kubeadm，跳过 reset"
fi
systemctl stop kubelet >/dev/null 2>&1 || true
rm -rf /etc/cni/net.d
ip link delete cni0 >/dev/null 2>&1 || true
ip link delete flannel.1 >/dev/null 2>&1 || true
ip link delete cali0 >/dev/null 2>&1 || true

if [[ "$OPT_PURGE_DATA" == "1" ]]; then
    rm -rf /var/lib/etcd /var/lib/kubelet /etc/kubernetes
    log_info "已清理本地集群数据目录"
fi
if [[ "$OPT_REMOVE_PKGS" == "1" ]]; then
    if [[ "$OS_FAMILY" == "rpm" ]]; then
        "$PKG_MANAGER" remove -y kubelet kubeadm kubectl cri-tools kubernetes-cni >/dev/null 2>&1 || true
    else
        apt-get remove -y --allow-change-held-packages kubelet kubeadm kubectl >/dev/null 2>&1 || true
        apt-mark unhold kubelet kubeadm kubectl >/dev/null 2>&1 || true
    fi
    log_info "已卸载 K8s 组件包"
fi
log_info "节点重置完成，可重新执行 install-master.sh / install-worker.sh"
