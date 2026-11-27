#!/usr/bin/env bash
# =============================================================================
# 依据目标 K8s 版本生成离线镜像 MANIFEST
# 用法: ./tools/gen-image-manifest.sh [--k8s v1.28.5] [--image-repo REPO] [--output FILE]
# 生成结果放到 bundle/images/<K8S_VERSION>/MANIFEST
# =============================================================================
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO_ROOT/lib/common.sh"

k8s_profile="v1.28.5"
image_repo="registry.aliyuncs.com/google_containers"
output=""
while (( $# > 0 )); do
    case "$1" in
        --k8s) k8s_profile="$2"; shift 2 ;;
        --image-repo) image_repo="$2"; shift 2 ;;
        --output) output="$2"; shift 2 ;;
        -h|--help) echo "用法: $0 [--k8s v1.28.5] [--image-repo REPO] [--output FILE]"; exit 0 ;;
        *) die "未知参数: $1" ;;
    esac
done

prof="$REPO_ROOT/config/k8s/${k8s_profile}.env"
[[ -f "$prof" ]] || die "K8s 版本档不存在: $prof"
# shellcheck disable=SC1090
. "$prof"

refs=""
if have_cmd kubeadm; then
    refs="$(kubeadm config images list --kubernetes-version="${K8S_VERSION}" \
            --image-repository="${image_repo}" 2>/dev/null || true)"
fi
if [[ -z "$refs" ]]; then
    log_warn "本机没有 kubeadm，使用版本档兜底镜像标签生成（上线前请用 kubeadm config images list 复核）"
    refs="$(printf '%s\n' \
        "${image_repo}/kube-apiserver:${K8S_VERSION}" \
        "${image_repo}/kube-controller-manager:${K8S_VERSION}" \
        "${image_repo}/kube-scheduler:${K8S_VERSION}" \
        "${image_repo}/kube-proxy:${K8S_VERSION}" \
        "${image_repo}/etcd:${ETCD_TAG_FALLBACK}" \
        "${image_repo}/coredns/coredns:${COREDNS_TAG_FALLBACK}" \
        "${image_repo}/pause:${PAUSE_IMAGE_FALLBACK##*:}")"
fi

calico_tag="${CALICO_VERSION}"
calico_u="${calico_tag//./_}"; calico_u="${calico_u//-/_}"

generate() {
    echo "# MANIFEST for K8s ${K8S_VERSION} / ${image_repo}"
    echo "# 格式: <离线 tar 包文件名>  <主镜像名>  [额外标签...]"
    echo "# 由 tools/gen-image-manifest.sh 生成；文件名需与实际离线包一致"
    echo
    echo "# ---- K8s 核心镜像（kubeadm init/join 必需）----"
    local ref name tag u alias suffix
    while IFS= read -r ref; do
        [[ -n "$ref" ]] || continue
        name="${ref##*/}"; name="${name%%:*}"
        tag="${ref##*:}"
        u="${tag//./_}"; u="${u//-/_}"
        suffix="${ref#${image_repo}/}"
        alias="registry.k8s.io/${suffix}"
        echo "${name}_${u}.tar.gz  ${ref}  ${alias}"
    done <<< "$refs"
    echo
    echo "# ---- Calico ${calico_tag}（Master 与 Worker 均需要 cni / node）----"
    echo "cni_${calico_u}.tar.gz              quay.io/calico/cni:${calico_tag}              docker.io/calico/cni:${calico_tag}"
    echo "node_${calico_u}.tar.gz             quay.io/calico/node:${calico_tag}             docker.io/calico/node:${calico_tag}"
    echo "kube-controllers_${calico_u}.tar.gz quay.io/calico/kube-controllers:${calico_tag} docker.io/calico/kube-controllers:${calico_tag}"
    echo
    echo "# ---- 可选组件（按需取消注释，文件名与参考脚本保持一致）----"
    echo "# metrics-server_v0_5_0.tar.gz        registry.k8s.io/metrics-server/metrics-server:v0.5.0"
    echo "# kube-webhook-certgen_v1_1_1.tar.gz  docker.io/jettech/kube-webhook-certgen:v1.1.1"
    echo "# nginx-ingress-controller_v1_1_0.tar.gz  docker.io/bitnami/nginx-ingress-controller:1.1.0"
    echo "# dashboard_v2_7_0.tar.gz            docker.io/kubernetesui/dashboard:v2.7.0"
    echo "# metrics-scraper_v1_0_8.tar.gz      docker.io/kubernetesui/metrics-scraper:v1.0.8"
    echo "# controller_v0_12_1.tar.gz          quay.io/metallb/controller:v0.12.1"
    echo "# speaker_v0_12_1.tar.gz             quay.io/metallb/speaker:v0.12.1"
}

if [[ -n "$output" ]]; then
    ensure_dir "$(dirname "$output")"
    generate > "$output"
    log_info "已生成 $output"
else
    generate
fi
