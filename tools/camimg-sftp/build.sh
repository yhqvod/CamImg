#!/usr/bin/env bash
# 构建 macOS 相机接收用的 SFTP 服务端。
# Go 模块走 goproxy.cn（本机走 Google 代理会 502/超时）。
set -euo pipefail
cd "$(dirname "$0")"
GOPROXY="${GOPROXY:-https://goproxy.cn,direct}" go build -o \
  ../../app/macos/Runner/Resources/camimg-sftp .
echo "built app/macos/Runner/Resources/camimg-sftp"
