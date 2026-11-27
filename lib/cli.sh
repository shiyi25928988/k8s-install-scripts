#!/usr/bin/env bash
# =============================================================================
# 统一命令行参数解析（master / worker / precheck 共用）
# =============================================================================
[[ -n "${_K8S_LIB_CLI:-}" ]] && return 0
_K8S_LIB_CLI=1

usage() {
    cat <<EOF
用法: $(basename "$0") [选项]

版本选择（对应 config/os/*.env 与 config/k8s/*.env）
  --os PROFILE           Linux 版本档，默认 auto（自动识别 /etc/os-release）
  --k8s PROFILE           K8s 版本档，例如 v1.28.5、v1.31.6
  --config FILE          节点配置文件，默认 config/cluster.env
  --offline | --online    强制离线 / 在线安装
  --bundle-dir DIR        离线物料目录

节点信息
  --host NAME            主机名
  --node-ip IP           本节点 IP
  --master-ip IP         Master IP
  --pod-cidr CIDR        Pod 网段
  --image-repo REPO      镜像仓库前缀
  --join-cmd "CMD"       kubeadm join 命令（Worker）

流程控制
  --check                只输出识别结果和安装计划，不做任何变更
  --only-addons          仅重新部署组件（Master）
  --skip-system          跳过系统初始化
  --skip-images          跳过镜像导入/预拉取
  --skip-addons          跳过组件部署
  --force-reset          允许覆盖已有 kubeadm 配置（危险）
  --yes / -y             非交互确认
  -h, --help             显示帮助

示例:
  sudo ./scripts/install-master.sh --os kylin-v10 --k8s v1.28.5 --offline --yes
  sudo ./matrix/kylin-v10/k8s-v1.28.5/install-worker.sh --master-ip 10.113.16.243 \\
       --join-cmd "kubeadm join 10.113.16.243:6443 --token xxx --discovery-token-ca-cert-hash sha256:yyy"
EOF
}

init_cli_opts() {
    OPT_OS=""; OPT_K8S=""; OPT_CONFIG=""; OPT_OFFLINE=""
    OPT_BUNDLE_DIR=""; OPT_HOST=""; OPT_NODE_IP=""; OPT_MASTER_IP=""
    OPT_POD_CIDR=""; OPT_IMAGE_REPO=""; OPT_JOIN_CMD=""
    OPT_CHECK=0; OPT_ONLY_ADDONS=0; OPT_YES=0
    OPT_SKIP_IMAGES=0; OPT_SKIP_ADDONS=0; OPT_SKIP_SYSTEM=0; OPT_FORCE_RESET=0
}

parse_common_args() {
    init_cli_opts
    while (( $# > 0 )); do
        case "$1" in
            --os)            OPT_OS="$2"; shift 2 ;;
            --k8s|--k8s-version) OPT_K8S="$2"; shift 2 ;;
            --config)        OPT_CONFIG="$2"; shift 2 ;;
            --offline)       OPT_OFFLINE="yes"; shift ;;
            --online)        OPT_OFFLINE="no"; shift ;;
            --bundle-dir)    OPT_BUNDLE_DIR="$2"; shift 2 ;;
            --host)          OPT_HOST="$2"; shift 2 ;;
            --node-ip)       OPT_NODE_IP="$2"; shift 2 ;;
            --master-ip)    OPT_MASTER_IP="$2"; shift 2 ;;
            --pod-cidr)     OPT_POD_CIDR="$2"; shift 2 ;;
            --image-repo)   OPT_IMAGE_REPO="$2"; shift 2 ;;
            --join-cmd)     OPT_JOIN_CMD="$2"; shift 2 ;;
            --check)        OPT_CHECK=1; shift ;;
            --only-addons)  OPT_ONLY_ADDONS=1; shift ;;
            --skip-system)  OPT_SKIP_SYSTEM=1; shift ;;
            --skip-images)  OPT_SKIP_IMAGES=1; shift ;;
            --skip-addons)  OPT_SKIP_ADDONS=1; shift ;;
            --force-reset)  OPT_FORCE_RESET=1; shift ;;
            --yes|-y)       OPT_YES=1; shift ;;
            -h|--help)      usage; exit 0 ;;
            *) die "未知参数: $1（用 --help 查看用法）" ;;
        esac
    done
}

# 在 load_profiles 之后调用，命令行优先级最高
apply_cli_overrides() {
    local old_master="${MASTER_IP:-}" old_endpoint="${CONTROL_PLANE_ENDPOINT:-}"
    if [[ -n "$OPT_HOST" ]]; then HOST_NAME="$OPT_HOST"; fi
    if [[ -n "$OPT_NODE_IP" ]]; then NODE_IP="$OPT_NODE_IP"; fi
    if [[ -n "$OPT_POD_CIDR" ]]; then POD_NETWORK_CIDR="$OPT_POD_CIDR"; fi
    if [[ -n "$OPT_IMAGE_REPO" ]]; then IMAGE_REPO="$OPT_IMAGE_REPO"; fi
    if [[ -n "$OPT_JOIN_CMD" ]]; then JOIN_CMD="$OPT_JOIN_CMD"; fi
    if [[ -n "$OPT_MASTER_IP" ]]; then
        MASTER_IP="$OPT_MASTER_IP"
        # 仅在控制面地址是默认值时跟随 master-ip 变化，保留用户显式配置的 LB 地址
        if [[ -z "$old_endpoint" || "$old_endpoint" == "${old_master}:6443" || "$old_endpoint" == ":6443" ]]; then
            CONTROL_PLANE_ENDPOINT="${MASTER_IP}:6443"
        fi
    fi
    if [[ -n "$OPT_BUNDLE_DIR" ]]; then
        BUNDLE_DIR="$OPT_BUNDLE_DIR"
        build_search_dirs
    fi
    [[ "$OPT_YES" == 1 ]]           && ASSUME_YES=1
    [[ "$OPT_SKIP_IMAGES" == 1 ]]   && SKIP_IMAGES=1
    [[ "$OPT_SKIP_ADDONS" == 1 ]]  && SKIP_ADDONS=1
    [[ "$OPT_SKIP_SYSTEM" == 1 ]]  && SKIP_SYSTEM=1
    [[ "$OPT_FORCE_RESET" == 1 ]]  && FORCE_RESET=1
    export HOST_NAME NODE_IP MASTER_IP CONTROL_PLANE_ENDPOINT POD_NETWORK_CIDR IMAGE_REPO JOIN_CMD BUNDLE_DIR
}
