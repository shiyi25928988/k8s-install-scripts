#!/usr/bin/env bash
# =============================================================================
# Linux 发行版 / 版本自动识别
# 输出：OS_ID OS_VERSION_ID OS_PRETTY_NAME OS_ARCH OS_KERNEL CGROUP_VERSION
#       map_os_profile <id> <version> <pretty> -> 打印 config/os/ 下的档位名
# =============================================================================
[[ -n "${_K8S_LIB_DETECT_OS:-}" ]] && return 0
_K8S_LIB_DETECT_OS=1

map_os_profile() {
    local id="${1,,}" ver="${2,,}" pretty="${3:-}"
    local major="${ver%%.*}"

    case "$id" in
        kylin|kylinos|kylinsec)
            if [[ "$pretty $ver" == *"SP3"* || "$pretty $ver" == *"sp3"* ]] \
               || { [[ -f /etc/kylin-release ]] && grep -qi 'sp3' /etc/kylin-release; }; then
                echo "kylin-v10-sp3"
            else
                echo "kylin-v10"
            fi
            ;;
        uos|uniontech|deepin|tongxin) echo "uos-20" ;;
        openeuler|euleros)            echo "openeuler-22.03" ;;
        centos)
            case "$major" in
                7) echo "centos-7" ;;
                8) echo "rocky-8" ;;
                9) echo "rocky-9" ;;
                *) return 1 ;;
            esac
            ;;
        rocky|almalinux|rhel|ol|anolis|alinux|tencentos)
            case "$major" in
                8) echo "rocky-8" ;;
                9) echo "rocky-9" ;;
                7) echo "centos-7" ;;
                *) return 1 ;;
            esac
            ;;
        ubuntu)
            case "$ver" in
                20.04*) echo "ubuntu-20.04" ;;
                22.04*) echo "ubuntu-22.04" ;;
                24.04*) echo "ubuntu-24.04" ;;
                *) return 1 ;;
            esac
            ;;
        debian|ubuntu-debian)
            case "$major" in
                11|12) echo "debian-12" ;;
                *) return 1 ;;
            esac
            ;;
        *) return 1 ;;
    esac
}

detect_os() {
    if [[ -r /etc/os-release ]]; then
        # shellcheck disable=SC1091
        . /etc/os-release
        OS_ID="${ID:-unknown}"
        OS_VERSION_ID="${VERSION_ID:-}"
        OS_PRETTY_NAME="${PRETTY_NAME:-${OS_ID} ${OS_VERSION_ID}}"
        OS_ID_LIKE="${ID_LIKE:-}"
        OS_CODENAME="${UBUNTU_CODENAME:-${VERSION_CODENAME:-}}"
    else
        log_warn "找不到 /etc/os-release，使用 uname 兜底（请显式指定 --os）"
        OS_ID="unknown"
        OS_VERSION_ID=""
        OS_PRETTY_NAME="$(uname -s) $(uname -r)"
        OS_ID_LIKE=""
        OS_CODENAME=""
    fi
    OS_KERNEL="$(uname -r)"
    case "$(uname -m)" in
        x86_64|amd64) OS_ARCH="amd64" ;;
        aarch64|arm64) OS_ARCH="arm64" ;;
        *) OS_ARCH="$(uname -m)" ;;
    esac
    if [[ "$(stat -fc %T /sys/fs/cgroup 2>/dev/null)" == "cgroup2fs" ]]; then
        CGROUP_VERSION="v2"
    else
        CGROUP_VERSION="v1"
    fi
    export OS_ID OS_VERSION_ID OS_PRETTY_NAME OS_KERNEL OS_ARCH CGROUP_VERSION OS_CODENAME
}

print_os_info() {
    log_info "发行版      : ${OS_PRETTY_NAME} (ID=${OS_ID}, VERSION_ID=${OS_VERSION_ID})"
    log_info "内核 / 架构  : ${OS_KERNEL} / ${OS_ARCH}"
    log_info "cgroup      : ${CGROUP_VERSION}"
    log_info "版本档      : OS=${OS_PROFILE}  K8s=${K8S_PROFILE}"
}
