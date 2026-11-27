#!/usr/bin/env bash
# =============================================================================
# 只读预检：确认 Linux/K8s 版本档识别、兼容性、离线物料与主机条件
# 不做任何系统变更，可在正式安装前批量分发到各节点执行
# =============================================================================
set -euo pipefail

_LIB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)/lib"
. "$_LIB_DIR/common.sh"
for _l in detect_os profile cli images; do . "$_LIB_DIR/${_l}.sh"; done

NODE_ROLE="${NODE_ROLE:-unknown}"
parse_common_args "$@"
load_profiles "$OPT_OS" "$OPT_K8S" "$OPT_CONFIG" "$OPT_OFFLINE"
apply_cli_overrides
validate_matrix
print_os_info
print_plan

echo
echo -e "${BLUE}---------------- 主机预检 ----------------${NC}"
printf '  %-22s %s\n' "运行用户" "$(id -un) (uid=$(id -u))"
if [[ "$(id -u)" -ne 0 ]]; then log_warn "非 root 用户；正式安装需要 root"; fi
printf '  %-22s %s\n' "内存" "$(free -h 2>/dev/null | awk '/^Mem:/ {print $2" total / "$7" available"}')"
printf '  %-22s %s\n' "/var 可用空间" "$(df -h /var 2>/dev/null | awk 'NR==2 {print $4}')"
printf '  %-22s %s\n' "Swap" "$(swapon --show=NAME,SIZE --noheadings 2>/dev/null || echo '未启用')"
printf '  %-22s %s\n' "SELinux" "$(getenforce 2>/dev/null || echo '不适用')"
printf '  %-22s %s\n' "包管理器" "$(command -v "$PKG_MANAGER" || echo '未找到!')"
printf '  %-22s %s\n' "CPU 核数" "$(nproc 2>/dev/null)"
if [[ -f /etc/kubernetes/admin.conf || -f /etc/kubernetes/kubelet.conf ]]; then
    log_warn "检测到已有 kubeadm 配置；重装前请执行 scripts/reset-node.sh"
fi
if have_cmd kubeadm; then
    printf '  %-22s %s\n' "已装 kubeadm" "$(kubeadm version -o short 2>/dev/null)"
fi
if [[ "$OFFLINE_MODE" == "yes" ]]; then
    local_count=0
    for d in "${DEPS_SEARCH_DIRS[@]}"; do
        [[ -d "$d" ]] && local_count=$(( local_count + $(find "$d" -maxdepth 1 -type f \( -name '*.rpm' -o -name '*.deb' \) 2>/dev/null | wc -l) ))
    done
    img_count=0
    for d in "${IMAGE_SEARCH_DIRS[@]}"; do
        [[ -d "$d" ]] && img_count=$(( img_count + $(find "$d" -maxdepth 2 -type f \( -name '*.tar.gz' -o -name '*.tar' \) 2>/dev/null | wc -l) ))
    done
    printf '  %-22s %s\n' "离线安装包 / 镜像包" "${local_count} / ${img_count}"
    [[ "$local_count" -gt 0 ]] || log_warn "未发现离线安装包（*.rpm / *.deb）"
    [[ "$img_count" -gt 0 ]] || log_warn "未发现离线镜像包（*.tar.gz）"
    if ! find_manifest >/dev/null 2>&1; then
        log_warn "未找到镜像 MANIFEST；将按目录扫描方式导入，建议用 tools/gen-image-manifest.sh 生成"
    fi
else
    log_info "在线模式：需能访问 ${K8S_REPO_MIRROR:-aliyun} 的 K8s ${K8S_MINOR} 软件源"
fi
echo -e "${BLUE}------------------------------------------${NC}"
log_info "预检完成（只读，未修改系统）"
