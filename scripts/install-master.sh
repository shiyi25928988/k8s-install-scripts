#!/usr/bin/env bash
# =============================================================================
# K8s Master 节点安装入口（通用，Linux 版本与 K8s 版本由版本档决定）
# 用法: sudo ./scripts/install-master.sh --help
# =============================================================================
set -euo pipefail

_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib"
. "$_LIB_DIR/common.sh"
for _l in detect_os profile cli system packages runtime images kubeadm addons; do
    . "$_LIB_DIR/${_l}.sh"
done

NODE_ROLE="master"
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

confirm_action "确认开始安装 Master 节点（${OS_PROFILE} / ${K8S_VERSION}）？" || die "已取消"

if [[ "$OPT_ONLY_ADDONS" == "1" ]]; then
    stage 1 1 "仅重新部署集群组件"
    deploy_addons
    exit 0
fi

stage 1 7 "系统初始化（主机名 / 防火墙 / SELinux / Swap / 内核参数）"
system_prepare

stage 2 7 "安装 kubelet / kubeadm / kubectl / containerd"
install_packages

stage 3 7 "配置 containerd、crictl、kubelet 参数"
configure_runtime

stage 4 7 "导入 / 准备离线镜像"
load_images

stage 5 7 "生成 kubeadm 配置并初始化控制面"
kubeadm_init

stage 6 7 "部署 Calico 及其他组件"
deploy_addons

stage 7 7 "集群校验与 Worker 加入命令"
post_check
print_join_command

log_info "Master 安装完成。若 Pod 未就绪，请检查: kubectl get pods -A"
