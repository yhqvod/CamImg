#!/bin/bash
# Sony Camera Remote API 探测脚本
# 用法: bash scripts/probe_camera.sh [相机IP，默认192.168.122.1]
set -u

HOST="${1:-192.168.122.1}"
BASE="http://${HOST}:8080/sony"

echo "=============================================="
echo " Sony Camera Remote API 探测  (${HOST})"
echo "=============================================="

echo ""
echo "== 1. 服务发现 (scalarwebapi_dd.xml) =="
curl -s --max-time 5 "http://${HOST}:61000/scalarwebapi_dd.xml"
echo ""

echo ""
echo "== 2. getAvailableApiList =="
curl -s --max-time 5 -d '{"method":"getAvailableApiList","params":[],"id":1,"version":"1.0"}' "${BASE}/camera"
echo ""

echo ""
echo "== 3. getApplicationInfo =="
curl -s --max-time 5 -d '{"method":"getApplicationInfo","params":[],"id":1,"version":"1.0"}' "${BASE}/camera"
echo ""

echo ""
echo "== 4. startRecMode =="
curl -s --max-time 5 -d '{"method":"startRecMode","params":[],"id":1,"version":"1.0"}' "${BASE}/camera"
echo ""

echo ""
echo "== 5. setCameraFunction Contents Transfer =="
curl -s --max-time 5 -d '{"method":"setCameraFunction","params":["Contents Transfer"],"id":1,"version":"1.0"}' "${BASE}/camera"
echo ""

echo ""
echo "== 6. getContentList (memoryCard1, 前50张) =="
curl -s --max-time 10 -d '{"method":"getContentList","params":[{"uri":"storage:memoryCard1","stIdx":0,"cnt":50,"view":"flat","sort":"descending","type":["still"]}],"id":1,"version":"1.3"}' "${BASE}/avContent"
echo ""

echo ""
echo "=============================================="
echo " 提示："
echo " - 若第2步返回空/报错：相机未进入「遥控拍摄」模式，或IP不对。"
echo " - 若第6步 404：avContent 端点请以第1步 XML 里的 URL 为准。"
echo " - 重点看第6步 JSON 里的 content.original[0].fileName 是否出现 .ARW。"
echo "=============================================="
