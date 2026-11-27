#!/usr/bin/env bash
# =============================================================================
# 公共函数库：日志、前置检查、文件/下载/备份工具
# 所有入口脚本先 source 本文件；重复 source 安全
# =============================================================================
[[ -n "${_K8S_LIB_COMMON:-}" ]] && return 0
_K8S_LIB_COMMON=1

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export REPO_ROOT
declare -gA _K8S_BACKED_UP=()

RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

log_info()  { echo -e "${GREEN}[INFO]${NC}  $*"; }
log_warn()  { echo -e "${YELLOW}[WARN]${NC}  $*" >&2; }
log_error() { echo -e "${RED}[ERROR]${NC} $*" >&2; }
log_step()  { echo -e "${BLUE}[STEP]${NC}  $*"; }
die()       { log_error "$*"; exit 1; }

have_cmd()      { command -v "$1" >/dev/null 2>&1; }
require_root()  { [[ "$(id -u)" -eq 0 ]] || die "请使用 root 用户执行（sudo -E 或 su - root）"; }
ensure_dir()    { [[ -d "$1" ]] || mkdir -p "$1"; }

# 版本号比较：version_ge 1.7.27 1.6.0 -> true
version_ge() {
    [[ "$1" == "$2" ]] && return 0
    [[ "$(printf '%s\n' "$1" "$2" | sort -V | head -n 1)" == "$2" ]]
}

# 备份将被覆盖的配置文件；同一次运行内同一文件只备份一次
backup_file() {
    local f="$1"
    [[ -f "$f" ]] || return 0
    [[ -n "${_K8S_BACKED_UP[$f]:-}" ]] && return 0
    _K8S_BACKED_UP["$f"]=1
    local bak="${f}.bak.$(date +%Y%m%d%H%M%S)"
    cp -p "$f" "$bak" && log_info "已备份 $f -> $bak"
}

# 幂等追加一行到文件（避免参考脚本中反复 >> /etc/hosts / /etc/profile 的问题）
append_once() {
    local line="$1" file="$2"
    ensure_dir "$(dirname "$file")"
    touch "$file"
    grep -Fqx -- "$line" "$file" && return 0
    echo "$line" >> "$file"
}

# 下载文件：优先 curl，其次 wget；本地路径或 file:// 直接复制
download() {
    local url="$1" dest="$2"
    ensure_dir "$(dirname "$dest")"
    if [[ "$url" == file://* ]]; then
        cp -f "${url#file://}" "$dest"
    elif [[ "$url" == /* && -f "$url" ]]; then
        cp -f "$url" "$dest"
    elif have_cmd curl; then
        curl -fSL --retry 2 -o "$dest" "$url"
    elif have_cmd wget; then
        wget -q -O "$dest" "$url"
    else
        die "缺少 curl / wget，无法下载 $url"
    fi
    [[ -s "$dest" ]] || die "下载失败或文件为空: $url"
}

# 在多个物料目录中查找文件；最后兼容参考脚本把物料放在 /tmp 的做法
# 用法: resolve_file <文件名> <目录1> [目录2...]
resolve_file() {
    local name="$1"; shift
    local d
    if [[ "$name" == /* ]]; then
        [[ -f "$name" ]] && { echo "$name"; return 0; }
        return 1
    fi
    for d in "$@"; do
        [[ -n "$d" && -f "$d/$name" ]] && { echo "$d/$name"; return 0; }
    done
    [[ -f "/tmp/$name" ]] && { echo "/tmp/$name"; return 0; }
    return 1
}

# 打印阶段标题
stage() { echo; echo -e "${BLUE}========== [$1/$2] $3 ==========${NC}"; }

# 危险操作确认；ASSUME_YES=1 或 --yes 时跳过
confirm_action() {
    [[ "${ASSUME_YES:-0}" == "1" ]] && return 0
    [[ -t 0 ]] || die "非交互环境请显式加 --yes 确认"
    read -r -p "$1 [y/N] " ans
    [[ "$ans" == "y" || "$ans" == "Y" ]]
}

# 执行命令并打印，便于排障
run_cmd() {
    log_info "+ $*"
    "$@"
}
