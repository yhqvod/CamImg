# P0 技术验证方案（Android 先行 · JPEG 先行 + RAW PoC）

> ✅ **验证已完成（2026-11-11）**：核心链路「相机 WiFi → SFTP → 手机」实测通过。
> 结论：A7M5 已移除老 Camera Remote API（8080），遥控/传图走 PTP 3.0；**FTP/SFTP 推送是可行主路径**——相机连 WiFi → 选片选格式 → SFTP 推 RAW（实测收到 46MB ARW + 28MB JPG）。路线定稿见 `requirements.md` 模块 A。

> 目标：在写正式 App 之前，用最小成本验证「相机 WiFi → 手机 → 文件」这条最关键链路，回答 4 个问题。

## 要回答的 4 个问题

| # | 问题 | 决定什么 |
|---|---|---|
| Q1 | 手机/电脑能连上 A7M5 的 WiFi 热点吗？ | 无线连接可行性 |
| Q2 | Sony Camera Remote API 能列出照片列表吗？ | 能否"选片" |
| Q3 | 能下载 JPEG 吗？ | MVP（JPEG 先行）能否成立 |
| Q4 | 能下载 RAW(ARW) 吗？速度如何？ | RAW 路径怎么走 |

## 结论先行（已核实的背景）

- Sony Camera Remote API 是相机内置的 HTTP/JSON 服务，**理论上支持列出照片 + 下载原始文件（含 RAW）**。
- 关键流程：`startRecMode` → `setCameraFunction("Contents Transfer")` → `getContentList`（列出）→ 下载 `original.url`。
- `getContentList` 返回里，`content.original[0].fileName` 会带出 `.ARW` 或 `.JPG`，`stillObject` 标注 jpeg/raw。
- **但 A7M5 是 2025 新机型，API 行为（端点、session 机制、RAW 下载）必须以实测为准。**

## 阶段 0：准备

### 相机侧
1. 开机，插入存有照片的 SD 卡（最好既有 RAW 又有 JPEG）。
2. 打开「遥控拍摄」功能（参考路径，以相机屏幕为准）：
   - 菜单 MENU → 网络(Network) → 连接/电脑遥控(Cnct./PC Remote) → 遥控拍摄功能(Remote Shoot Func.) → 遥控拍摄(Remote Shooting) → 开
   - 连接方式选「Wi-Fi 接入点(Wi-Fi Access Point)」
3. 相机屏幕会显示 **SSID 和密码**，记下来。

### 电脑侧（Mac）
- 用 Mac 先测协议最快（不用写任何代码），确认后再上 Android。

## 阶段 1：电脑 curl 验证协议（最快，0 代码）

1. Mac 连接相机热点（输入相机屏幕上的 SSID + 密码）。
2. 相机 IP 一般是默认网关 `192.168.122.1`。
3. 跑仓库内探测脚本：

```bash
bash scripts/probe_camera.sh 192.168.122.1
```

脚本依次做：服务发现 → getAvailableApiList → startRecMode → setCameraFunction → getContentList。

### 手动关键命令（脚本失败时对照排查）

```bash
# 1. 服务发现（看有哪些 service 和它们的 URL）
curl -s http://192.168.122.1:61000/scalarwebapi_dd.xml

# 2. 支持的 API 列表
curl -s -d '{"method":"getAvailableApiList","params":[],"id":1,"version":"1.0"}' \
  http://192.168.122.1:8080/sony/camera

# 3. 进入拍摄模式
curl -s -d '{"method":"startRecMode","params":[],"id":1,"version":"1.0"}' \
  http://192.168.122.1:8080/sony/camera

# 4. 切到内容传输模式
curl -s -d '{"method":"setCameraFunction","params":["Contents Transfer"],"id":1,"version":"1.0"}' \
  http://192.168.122.1:8080/sony/camera

# 5. 列出照片（avContent 端点以「服务发现」XML 为准，老机型是 /sony/avContent）
curl -s -d '{"method":"getContentList","params":[{"uri":"storage:memoryCard1","stIdx":0,"cnt":50,"view":"flat","sort":"descending","type":["still"]}],"id":1,"version":"1.3"}' \
  http://192.168.122.1:8080/sony/avContent
```

### 关键观察点

1. getContentList 返回 JSON 里，找某张照片的 `content.original`，看：
   - `fileName` 是 `.JPG` 还是 `.ARW`？
   - `stillObject` 是 `jpeg` 还是 `raw`？
2. 复制 `original[0].url`，用浏览器/curl 直接 GET，确认能下载。
3. **如果 fileName 出现 .ARW 且能下载 → RAW 无线传输可行，记下单张耗时。**

## 阶段 2：Android 集成验证（Flutter）

阶段 1 通过后再写最小 Demo，验证「Android 手机内」完整链路：

1. 程序化连接相机热点（Android 9+ 用 `WifiNetworkSpecifier` / `NetworkRequest`）。
2. 调 Camera Remote API 拉列表、下载一张 JPEG + 一张 RAW。
3. 验证点：
   - 明文 HTTP：Android 9+ 默认禁明文，需 `network_security_config.xml` 允许对相机网段明文访问。
   - 网络/WiFi 权限声明。
   - 下载性能（单张 ARW 耗时、内存峰值）。

> 这一步依赖阶段 1 结论，先不展开细节，避免协议没通就写代码。

## 阶段 3：USB 兜底（后置，可选）

- Android USB Host + 读存储卡（MTP/PTP），作为无线不通时的兜底。
- 阶段 1/2 无线若跑通，此项延后。

## 判定标准

| 结果 | 结论 | 下一步 |
|---|---|---|
| Q1-Q3 全通，Q4 也能下 RAW | 全链路可行 | 直接进 MVP（JPEG 先行 + RAW 解码 PoC） |
| Q1-Q3 通，Q4 只能下 JPEG | 无线传 RAW 受限 | RAW 改走 USB 兜底或评估 FTP；MVP 仍 JPEG 先行 |
| Q1 都连不上 | 新机型 API 变了 | 转 Sony Camera Remote SDK（需申请）或 Creators' App 流程 |
