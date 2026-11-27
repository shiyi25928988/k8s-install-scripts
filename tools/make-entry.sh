#!/usr/bin/env bash
# =============================================================================
# 生成「Linux 版本 × K8s 版本」组合入口脚本（matrix/ 下的薄封装）
# 用法: ./tools/make-entry.sh <os-profile> <k8s-profile> [master|worker|both]
# =============================================================================
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
. "$REPO_ROOT/lib/common.sh"

if (( $# < 2 )); then
    echo "用法: $0 <os-profile> <k8s-profile> [master|worker|both]"
    echo "可用 OS 档:"; ls -1 "$REPO_ROOT/config/os" | sed 's/\.env$/  /' | tr '\n' ' '; echo
    echo "可用 K8s 档:"; ls -1 "$REPO_ROOT/config/k8s" | sed 's/\.env$/  /' | tr '\n' ' '; echo
    exit 1
fi

os="$1" k8s="$2" role="${3:-both}"
[[ -f "$REPO_ROOT/config/os/${os}.env" ]] || die "不存在的 OS 版本档: $os"
[[ -f "$REPO_ROOT/config/k8s/${k8s}.env" ]] || die "不存在的 K8s 版本档: $k8s"
[[ "$role" == "master" || "$role" == "worker" || "$role" == "both" ]] || die "role 只能是 master/worker/both"

outdir="$REPO_ROOT/matrix/${os}/k8s-${k8s}"
ensure_dir "$outdir"

case "$role" in
    master) roles=(master) ;;
    worker) roles=(worker) ;;
    both)   roles=(master worker) ;;
esac

for r in "${roles[@]}"; do
    target="$outdir/install-${r}.sh"
    cat > "$target" <<'EOF'
#!/usr/bin/env bash
# 由 tools/make-entry.sh 生成：固定 Linux 版本档 + K8s 版本档的组合入口
# 可追加任意 install-master.sh / install-worker.sh 支持的参数
set -euo pipefail
_here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
_root="$_here"
while [[ "$_root" != "/" && ! -f "$_root/lib/common.sh" ]]; do
    _root="$(dirname "$_root")"
done
[[ -f "$_root/lib/common.sh" ]] || { echo "[ERROR] 找不到仓库根目录（lib/common.sh）"; exit 1; }
exec "$_root/scripts/install-__ROLE__.sh" --os "__OS__" --k8s "__K8S__" "$@"
EOF
    sed -i "s/__ROLE__/${r}/g; s/__OS__/${os}/g; s/__K8S__/${k8s}/g" "$target"
    chmod +x "$target"
    log_info "已生成 ${target#$REPO_ROOT/}"
done
log_info "预览示例: sudo matrix/${os}/k8s-${k8s}/install-master.sh --check"
