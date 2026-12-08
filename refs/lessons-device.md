# 设备 / 验收操作手册（从 MEMORY.md 迁出，原文保留）

## 环境
- Flutter `~/development/flutter/bin/flutter`。
- 测试：`env -u HTTP_PROXY -u HTTPS_PROXY -u http_proxy -u https_proxy flutter test`
- 构建再加 `-u NODE_OPTIONS`（绕删除配额）。
- 交付前 `dart analyze lib test` 零 error/warning + `flutter test` 全绿；APK mtime 须晚于 `lib/`、`shaders/`。
- 探针：`print('PROBE…')` + debug 包 + `adb logcat -s flutter`。

## 模拟器
- emulator-5554：1080×2400 / dpr 2.625（`Medium_Phone_API_37.0`，GPU `swiftshader_indirect`，Vulkan compute 1.3.0）。
- 启动用 `run_in_background=true`，再轮询 `sys.boot_completed=1`；启动后 adb 可能短暂掉线（`device not found`），轮询等回来即可。

## 真机
- 真机 1080×2354，**ColorOS（PLK110）不是 AOSP**。
- **多设备时所有 adb 命令必须带 `-s`**（否则报 "more than one device"）。
- 文件选择器包名 `com.coloros.filemanager`，走「搜索 → 勾复选框 → 已选择(N/100) → 添加」。
- `adb push` 的文件**不会被媒体索引收录**，搜索前必须发：
  `am broadcast -a android.intent.action.MEDIA_SCANNER_SCAN_FILE -d file:///sdcard/Download/xxx`
- 返回照片库常会落在多选模式，记得点「退出多选」。
- 同一功能在真机上 y 坐标比模拟器小几十像素，且切子项后滑杆轨道还会再跳 12px，一律重新 dump bounds。
- 装包后 dexopt 遮罩「正在更新…」挡 60~90 秒，**别按返回**。
- 构建失败时 `adb install` 仍打印 Success → 改 shader 后必 grep 日志 + `unzip -p apk …/adjust.frag | strings | grep <标识符>`。

## 坐标定位（最易翻车）
- **别靠「看图的感觉」估点击坐标**：截图在面板里显示的缩放比例不可靠，底栏那一行就被估到空白区点了三次。先 `PIL.crop` 裁原生分辨率那一块看清楚，或按比例算准（底栏图标在 y≈2180）。
- **面板里的胶囊/滑杆更要 dump bounds**：侧别胶囊 y 估成 1711 时正好落在 1627..1706 下边缘外，滑杆估成 1807 实际在 1711。
- **导航判据不能看「有没有『人像』二字」**（预览区挂着同名胶囊）→ 只认底栏 `y>0.85H` 的分类；胶囊无独立节点，按比例盲点。
- **人像底栏横滑的真实 y 是 ≈2240**（节点 bounds 2174~2313）。按截图比例估出来的 2360 落在底栏下方空白里，怎么滑都不动；swipe 终点也别贴左边缘（≤200 会触发系统返回，直接退出编辑页）。

## 滑杆操作
- **先读极性**：`min<0` 是双向杆、拇指在中间；从轨道最左端起手＝划空白。
- **点轨道设值比拖拇指稳**（Flutter Slider 点轨道即跳），但轨道左右内缩 10px，点 215 落空、262 才是 0。
- **`input swipe` 时长决定成败**：<500ms 常被判成轻扫，滑杆纹丝不动；800ms 才稳定算拖拽。判「功能没反应」前先确认滑杆值真的变了。
- **面板高度随子页/提示行行数变，滑杆行 y 会跳 50px 以上**（1700↔1745↔1655）；同一分类换子项后上一轮量的坐标即失效，每步要重新定位。「重置」自身的 y 也跟着变，且只清当前分类。
- **编辑状态会持久化**：重开同一张图上次的值还在 → 顺序必须是「切分类 → 面板头『重置』→ 读数值确认 0 → 拍基线」。重置只清当前分类；「重置」可点就说明文档里有改动。

## 素材与判据
- **导入白名单历史上只收 JPG**（v1.3.47 上确认）：同一张图存 PNG，走完文件选择器什么都不发生、也没有提示。**已修**——现在两侧都收 `jpg/jpeg/png` + 8 种 RAW，`import_formats_test` 直接读 Kotlin 源码比对两个集合。**HEIC/HEIF 从 v1.3.58 起支持，但走的是转码**（见下条）；WebP/GIF/BMP/TIFF/AVIF 仍被跳掉（选择器是 `image/*`，能看到但会被跳过并提示「跳过 N 个」）。
- **Flutter 解码器不认 HEIF**：`.heic` 一旦进了扫描白名单，结果是「扫得到、解不开」——网格一排空白，比直接拒绝更糟。正确做法是**导入时用系统 `ImageDecoder` 转成 JPEG 落盘**（产物改名 `.jpg`），下游零改动。实测 12MP 转码 880–981 ms（emulator），与源图逐像素平均差 1.51/255。
- **HEIF 的方向只认容器属性**：`irot`/`imir` 由 `ImageDecoder` 应用，**EXIF `Orientation` 它完全忽略**。判定方法是造一张两者矛盾的图（`irot=1` 90° 逆时针 vs `Orientation=6` 90° 顺时针）再比像素：与 irot 语义差 1.7、与 EXIF 差 63.0。所以「有 irot/imir 就别再按 EXIF 转」，否则转两次等于没转，**而且日志上一切正常**（尺寸正好等于存储尺寸）。另两个坑：`iprp` 在 ISO 23008-12 里是**普通 Box**（只有 `meta` 是 FullBox，子节点才 +12），写错整棵 `ipco` 子树错位、`irot` 永远找不到；`irot=0` 是「没转」，不能当成已处理。
- **hardware bitmap 不能 `compress()`**：`ImageDecoder` 在 API 28+ 可能返回硬件位图，压缩时抛 `IllegalArgumentException`，症状是「所有 HEIC 导入失败」且无其他线索。必须 `decoder.allocator = ALLOCATOR_SOFTWARE`。
- **导出一致性要单独验**：预览区对不代表导出对。做法＝同一张图在参数 0 与 100 各导出一张，拉回本地逐像素比对分区均值与「背景必须 0.00」；比目视可靠，也能一次抓住漏传锚点/漏挂 shader。
- **测试判据 = 摘掉修复必须变红**：单测与实现共用同一错误约定时「一起绿」，绿只证明实现没变。

## 光谱引擎（真机 GPU）
- **Adreno 上 `precise` 的 `fma()` 会被收成 mul+add**：引擎启动时的数学探针（`spk_math_probe`）残差全是 0，而原来的判据只允许 **CPU 设备**走「不融合 + Dekker 乘积」这条路 → `spk_engine_create` 直接返回空指针，胶片显影一进就红字报错。PLK110 / Adreno 840 / Vulkan 1.4（驱动 0842.53，2026-08）实测如此；模拟器（lavapipe）本来就走 CPU 分支，所以**模拟器永远发现不了这个坑**。
- 修正点在 `refs/spektra/main/engine/src/gpu/vulkan_gpu.cpp` 的 `check_math_mode`：`if (zero && !exact)` 去掉 CPU 限定，`fused_fma_ = 0` 让 double-float 内核走精确 Dekker 乘积（specialization constant 0），`math_mode` 仍如实写成 unfused；**部分 lane 融合（zero 与 exact 都有）继续拒绝**——那说明驱动行为不确定。改完必须重编 .so（`refs/spektra/build/android-engine` → `make -j8` → `llvm-strip --strip-unneeded` → 拷进 `app/android/app/src/main/jniLibs/arm64-v8a/libspektralab_engine.so`），只改源码不重编等于没改。
- **创建失败时也能拿到真实原因**：`spk_last_error` 忽略入参，直接返回 thread-local 的 `g_error`，所以 `bindings.lastError(nullptr)` 在 `engine == nullptr` 时照样有效。不读它，用户和日志都只剩「返回空指针」，分不清是缺资源、GPU 不支持还是探针没过。
- **失败的 Future 不能缓存**：`_opening ??= _open()` 把失败的 Future 留在静态字段里，之后再点「胶片显影」拿到的还是同一个错误，重试多少次都一样。`_open` 失败后要清掉。
- `film_engine_gate_test.dart` 直接读引擎与 Dart 源码守这三件事（GPU 放行 / 保留混融拒绝 / 带出 lastError），把 CPU 限定加回去会立刻变红。
- 真机性能（PLK110，诊断页 512×512 测试卡）：引擎创建 42 ms、`spk_open` 首帧 299 ms、live 254 ms、preview 72 ms；胶片页 live 档（800 长边）约 550 ms、preview 约 230 ms、16 种片边画幅 143–450 ms。Dekker 路径比融合理想情况慢，但整链路可用。

## 版本号
- `1.3.NN`：末段恒两位、每轮 +1、不进位；versionCode 每包 +1。
- 唯一来源 `app/lib/app_version.dart`（`kAppVersion` + `kAppBuild`），测试比对 `pubspec.yaml`。
- APK 名 `CamImg-v1.3.NN-release.apk`，拷贝进 `dist/`。
