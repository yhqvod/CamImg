# 代码审查报告（2026-12-11，v1.3.73）

## 范围与方法

7 个独立审查代理并行、只读审查全仓 148 个 Dart 文件（约 6 万行）、106 个测试文件、
macOS 原生 Swift、Go SFTP 服务、Python 合规脚本。按 13 条「一票否决」铁律过滤。
代理结论逐条人工复核，**误报不采纳**。

## 一、本轮已修（15 个文件）

### 铁律类（P0）

| # | 文件:行 | 问题 | 修复 |
|---|---|---|---|
| 1 | `lib/pages/viewer_page.dart:333` | `ui.Image` 传给 FilmPage 未 clone，与 finally 里的 dispose 构成悬垂 | 传 `source!.clone()` |
| 2 | `lib/pages/preset_library_page.dart:268` | 删除提示用 SnackBar（违反「删除类用 InlineToastBar」） | 改 InlineToastBar + Stack/Positioned + Timer |
| 3 | `lib/widgets/export_form.dart:268-269` | Column 条件插删 jpeg/tiff 两分支无区分 key | 两侧加 `KeyedSubtree` + 不同 ValueKey |
| 4 | `app/macos/Runner/Release.entitlements:9` | Release 缺 `network.server`，SFTP 监听在签名版被沙箱拒 | 补该 entitlement（与 Debug 对齐） |
| 5 | `app/macos/Runner/DesktopChannels.swift:291` | NSSavePanel URL 未取安全作用域，写文件 permission denied | begin 回调内 start/stop scope |

### 一致性类

| # | 文件:行 | 问题 | 修复 |
|---|---|---|---|
| 6 | `lib/desktop/desktop_shell.dart:78` | 桌面扫描白名单含 heic/tif、缺 cr3/orf，与手机端漂移 | 与 `LibraryService.commonExts` + `RawPreview.extensions` 逐项对齐 |
| 7 | `lib/theme/app_theme.dart:884,900` | 蓝图深色 danger 为 `#FF8A4C`，两份 token 均为 `#FF9A6C` | 同步为 `#FF9A6C` |
| 8 | `README.md:8` | 标注版本停在 1.3.65，代码已 1.3.72 | 改 1.3.73；新增 `version_test` 判据守住 |
| 9 | `lib/services/batch_export_service.dart:311` | suffix 自由输入直拼文件名传原生，可含路径分隔符逃出 cache/share | 白名单清洗（字母数字下划线连字符中文） |

### 资源/并发类

| # | 文件:行 | 问题 | 修复 |
|---|---|---|---|
| 10 | `lib/adjust/adjust_painter.dart:161` | `shouldRepaint` 漏比 `features`（shader 用了却不判） | 补 `old.features != features` |
| 11 | `lib/film/film_developer.dart:349` | `endRecording()` 的 Picture 未 dispose | try/finally 释放 |
| 12 | `lib/film/film_worker.dart:197` | dispose 时 `_pending` 里的 Completer 永不完成，并发调用方悬挂 | 显式 completeError 后清空 |
| 13 | `lib/raw/raw_preview_cache.dart:78` | `clear()` 后在途 read 仍回写缓存 | 加 generation 校验 |
| 14 | `lib/services/lut_store.dart:96` | `remove()` 后在途 decode 把已删纹理塞回 `_images` | 按 id 代次校验，作废即 dispose |

## 二、代理误报（已核实，未采纳）

| 发现 | 核实结论 |
|---|---|
| XMP 3D LUT 绿蓝轴互换（`xmp_look.dart:197`） | **误报**。`cube_lut.dart:104` 的纹理布局同样是 `g·size² + b·size + r`，两端一致。源遍历顺序与纹理布局是两回事。 |
| Wrap 子项缺 `Center(widthFactor:1)`（`crop_controls.dart`、`text_edit_sheet.dart`） | **误报**。铁律针对的是塞进 Wrap 的 Expanded/Flexible；这两处是有固有宽度的按钮和 chip，加 Center 反而会拉伸。 |
| 桌面直方图污染预览（`edit_page.dart:921`） | **需实测**。lightroom 模式已有独立分支，静态代码看不出叠浮层；无截图证据，不改。 |
| 槽位测试读注释是 P0（`beauty_face_test.dart:238`） | **降级 P2**。`shader_slots_test.dart` 的 `_parseUniformSlots` 已按声明顺序全量解析并覆盖人脸锚点，重排会被全局测试抓到；读注释的用例是冗余非缺口。 |

## 三、未修（需单独决策，本轮不动）

| 项 | 严重度 | 不修原因 |
|---|---|---|
| SFTP `safePath()` 是死代码；绝对路径不走 workDir（`main.go:46,77`） | P1 安全 | 服务仅相机 WiFi 局域网用、带密码；彻底修要替换 sftp 请求处理器，回归风险高于收益。已记录待专项处理。 |
| `AppDelegate` 退出未 `stopSftp()`（`:4-7`） | P1 | 进程退出时子进程一般随之回收；需实测是否留僵尸再定。 |
| sftp 启动失败返回 `["error":...]` 被 Dart 当成功（`sftp_service.dart:13`） | P1 | 涉及 Swift/Dart/页面三处协议变更，需配套测试，超出本轮范围。 |
| 密码明文持久化（`sftp_credentials.dart:23`） | P2 | 需引入系统安全存储，属功能变更。 |
| 相册/预设 store「先改缓存后写盘」 | P2 | 需备份损坏文件策略，单独一轮。 |
| 测试自证判据（RAW 白名单从 extensions 生成期望） | P2 | 已有原生/Dart 逐项比对测试兜底，非唯一判据。 |
| 直方图每图重建 256+4097 查表（`color_space.dart:244`） | P3 性能 | 需真机 profiler 确认是热点再优化。 |

## 四、验收

- `flutter analyze --no-pub`：0 error / 0 warning
- `flutter test`：1314 全绿（+新增 README 版本判据 = 1315）
- `python3 scripts/license_check.py`：通过
- `flutter build macos --debug -t lib/main_macos.dart`：成功
- APK 构建：受 Gradle PKIX 证书问题阻断（`dl.google.com` SSL handshake），属已知环境问题，与本次改动无关；Dart 层已由 analyze 和 macOS 构建证实可编译。
