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
exec "$_root/scripts/install-worker.sh" --os "openeuler-22.03" --k8s "v1.28.5" "$@"
