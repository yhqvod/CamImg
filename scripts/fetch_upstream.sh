#!/usr/bin/env bash
# 拉上游 spektrafilm 到 refs/spektrafilm-upstream（只有「巡检」需要它）。
#
#   ./scripts/fetch_upstream.sh            # 克隆/更新完整历史，然后跑一次巡检
#   ./scripts/fetch_upstream.sh --quiet    # 只同步，不跑巡检
#
# 为什么单独一个脚本：完整上游仓库 88 MB（含 331 个提交的历史与 GUI 截图），
# 不进本仓库的 git；而对账要用的 28 个 profile 与许可原文已经以 5.6 MB 的快照
# 形式提交在 refs/spektrafilm-snapshot/ 里（见那里的 README）。
set -euo pipefail

cd "$(dirname "$0")/.."

URL="https://github.com/andreavolpato/spektrafilm"
DEST="refs/spektrafilm-upstream"

# 本机（以及某些 CI）会设 HTTP(S)_PROXY 给网页用，但 git 走代理会 502；
# 这里只在「显式配置过」的情况下保留代理，其余一律直连。
if [ -d "$DEST/.git" ]; then
  echo "更新 $DEST"
  env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy -u ALL_PROXY -u all_proxy \
    git -C "$DEST" fetch --all --tags --prune
else
  echo "克隆 $URL → $DEST"
  env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy -u ALL_PROXY -u all_proxy \
    git clone "$URL" "$DEST"
fi

echo "上游 HEAD：$(git -C "$DEST" log --oneline -1)"
echo "提交数：$(git -C "$DEST" rev-list --count HEAD)"
echo
echo "对账要用的快照在 refs/spektrafilm-snapshot/。上游往前走了之后，"
echo "先跑 scripts/verify_spektrafilm.py 看数值，再决定要不要重新拷快照。"

if [ "${1:-}" != "--quiet" ]; then
  echo
  python3 scripts/spektrafilm_audit.py
fi
