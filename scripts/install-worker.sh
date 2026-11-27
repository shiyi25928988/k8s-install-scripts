#!/usr/bin/env bash
# =============================================================================
# K8s Worker 节点安装入口（通用，Linux 版本与 K8s 版本由版本档决定）
# 用法: sudo ./scripts/install-worker.sh --help
# =============================================================================
set -euo pipefail

_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib"
. "$_LIB_DIR/common.sh"
for _l in detect_os profile cli system packages runtime images kubeadm; do
    . "$_LIB_DIR/${_l}.sh"
done

NODE_ROLE="worker"
export NODE_ROLE

parse_common_args "$@"
load_profiles "$OPT_OS" "$OPT_K8S" "$OPT_CONFIG" "$OPT_OFFLINE"
apply_cli_overrides
validate_matrix
print_os_info
print_plan

if [[ "$OPT_CHECK" == "1" ]]; then
    log_info "检查模式：未对系统做任何变更"
    exit 0
fi
if [[ "$OPT_ONLY_ADDONS" == "1" ]]; then
    die "--only-addons 仅用于 Master 节点"
fi

confirm_action "确认开始安装 Worker 节点（${OS_PROFILE} / ${K8S_VERSION}）？" || die "已取消"

stage 1 6 "系统初始化（主机名 / 防火墙 / SELinux / Swap / 内核参数）"
system_prepare

stage 2 6 "安装 kubelet / kubeadm / containerd"
install_packages

stage 3 6 "配置 containerd、crictl、kubelet 参数"
configure_runtime

stage 4 6 "导入 / 准备离线镜像"
load_images

stage 5 6 "加入集群"
kubeadm_join

stage 6 6 "安装结果校验"
post_check

log_info "Worker 安装完成，请在 Master 上执行 kubectl get nodes 确认 Ready"
