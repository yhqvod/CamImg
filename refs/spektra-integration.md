# 胶片引擎移植（SpektraLab → CamImg）

> 从 `MEMORY.md` 迁出，原文保留；真机 GPU 的启动门限见 `lessons-device.md`
> 「光谱引擎（真机 GPU）」一节。

## 上游与许可
- 上游 `refs/spektra/main/`（**GPL-3.0-or-later**）；胶片/相纸 profile 28 个为
  **CC BY-SA 4.0**（spektrafilm / Andrea Volpato）。
- 用户已决定 **CamImg 跟着开源**，交付须带 LICENSE / NOTICE / 第三方许可页
  （我的 → 开源许可，`licenses_page.dart`）。

## 构建链
- **主项目自带跨平台 Vulkan 后端**，不需要 android 移植版的补丁。
- 构建走 `refs/spektra/android-wrap/`：上游 CMakeLists 缺
  `cmake_minimum_required`，用 `add_subdirectory` 把它包一层。
- 工具链：NDK 28.2.13676358（`~/Library/Android/sdk/ndk/...`），
  `ANDROID_ABI=arm64-v8a`、`ANDROID_PLATFORM=android-24`，构建目录
  `refs/spektra/build/android-engine`（已生成 CMakeCache，直接 `make -j8` 增量）。
- Android libc++ 在 API<30 没有 `std::jthread` → `spk_android_compat.hpp`
  用 `-include` 注入；**整体包在 `#ifdef __cplusplus`**（volk.c 是 C，不能吃 C++ 头）。
- `glslangValidator` 用 shim 转发到 NDK 的 `glslc`（brew/sandbox 都装不了 glslang）。
- 产物 `spektralab_engine.so`（aarch64，未 strip ~20MB、strip 后 3.1MB），只依赖
  libdl/libm/libc；strip 用 NDK 的 `llvm-strip --strip-unneeded`，然后拷进
  `app/android/app/src/main/jniLibs/arm64-v8a/`。**改引擎源码不重编 .so ＝ 没改**。

## 资源
- `app/assets/spektra/`（36MB / 215 个文件，含 `vulkan/*.spv` 与
  `spektralab_constants.bin`）。
- **Flutter assets 目录声明不递归**，必须逐个子目录列出（只写父目录 →
  只有 3 个文件进包）。
- 首次启动由 `prepareResources()` 解到 `<应用目录>/spectra`，用
  `.asset_version` 戳避免每次冷启动重写 36MB。

## C ABI
- 参数走 JSON，像素走缓冲区：`spk_open` / `spk_set_params` / `spk_render(session, tier, spk_result*)`，
  tier = `live`(1600 长边，可被 `io.preview_long_edge` 覆盖) / `preview`(3400) / `full`(0 = 帧自身分辨率)。
- Vulkan 路径的 `out->rgba16` 是 CPU 可读指针 → **Dart 直接 FFI 读，无需 JNI**。
- `spk_to_rgba16` 每像素 2 个 uint32（`R|G<<16`、`B|65535<<16`），所以在
  `uint16_t*` 视图里一像素是 `[R,G,B,65535]` 四个槽位；**`row_stride_px` 单位是像素**
  （`spk_engine.h` 原文「Row pitch of rgba16, in pixels」），当字节数会整幅斜切。
- `spk_last_error` 忽略入参、返回 thread-local 的 `g_error`：**创建失败（无句柄）
  时也能用 `lastError(nullptr)` 拿到原因**。
- 已知设备限制：`maxStorageBufferRange` 可能只有 128 MiB（lavapipe）→ 分带；
  单次 dispatch ≤ 65535 workgroup。

## 片边 / 日期后背（v1.3.57 起可用）
- **开片边前必须裁**：引擎核对「画面长宽比 ÷ 片门长宽比」是否在 ±5% 内，不符
  直接报 `a WxH frame is not the 135 gate's shape`，它**不替你裁** →
  `FilmDeveloper.cropToGate` 每次都从整幅重裁（不在旧裁切上继续收，来回切不会越切越小）。
- `kFormatGates` 存**长边/短边**（不是引擎的 across/along：120 片宽只 61mm，
  6×7 的长边 69.5 落在沿片方向）。16 项数值逐项与 `overscan.cpp` 的 `kFormats`
  对照，测试守（改错会红）。
- **120 的日期只印在画面旁的片边上**（中画幅后背 GA645 / Contax 645 / Rollei 6008
  就是这么印的），这条路径不读 `placement`/`corner`/`inset`；**全景 6x12、6x17
  以及齿孔/超8/超16/35mm/65mm 片型压根没有日期后背**（引擎 `is120` 不含它们，
  直接 `return`）。规则收在 `dateImprintSupport()` 三态，界面按它置灰。
- **判「落在画面里还是片边」只能问 `spk_overscan_geometry`**（已绑定：worker 的
  `geometry` 命令）。猜比例必错：135 的片边在**上下**（齿孔），120 的在**左右**。
- 置灰必须带理由，出口在 `_row()`（开关/滑杆/胶囊/文字四类共用）；`_toggleRow`
  要 `Opacity` + `onTap: null` + `onChanged: null`。理由顺序：先说「需要先打开
  父开关」，再说画幅限制。
- 打开片边/日期时有两个副作用必须做：`overscan_active` 打开先 `cropToGate`；
  `date_imprint_active` 打开若文字为空就填今天（老写法 `'26 11 23`），否则开关
  打开而画面什么都没印。

## 胶片小样（v1.3.60，参考 SpektraLens 的「格子里是这张照片的实际显影」）
- **引擎支持多会话**：`spk_engine` 里是 `std::vector<spk_session*>`，capabilities 明写
  `concurrent: true`（不同 tier 各自持锁）。所以「缩略图另开一个会话」是设计内的用法，
  不需要第二个引擎实例（第二份资源 + 第二个 Vulkan device 才是真正的风险）。
- **每支胶片开一个临时会话、渲完立刻 `dispose()`**：`film_worker.dart` 的 `thumb` 分支。
  不共用主会话的理由不是隔离洁癖——共用就得每张渲完把用户参数写回去再重渲一遍主预览，
  等于每张烧两次主渲染；不释放则 121 支就是 121 个会话常驻。
- **参数必须是中性配方**：`FilmSettings.fromSchema(schema 默认值)` + `withFilm(stock)`。
  带 `_settings` 会让 25 张跟着每个滑杆重算；而且卡片要回答的是「这支胶片是什么样」，
  不是「我现在的参数套这支胶片是什么样」。
- **缩略源 384 长边、缓存在 worker**：`thumb_source` 传一次，之后只传参数。
  `TransferableTypedData.fromList` 会把 buffer 带走，同一份 `Uint8List` 不能连发两次。
- **一次只渲一张 + 主链路让路**（`ThumbQueue.isBusy`）：worker 是串行的，主预览与
  小样抢同一个队列，抢到的代价是用户拖滑杆时多等一张（实测 198–466 ms）。
  导出前必须 `pause()`：全尺寸那帧既不想被插队，也不想被临时会话的 `trim_pool` 清掉池子。
- **窗口化 + LRU**：目录里 121 支，全量渲是十几秒、47 MB。顺序表只放「选中 + 可见窗口
  ±2 张」，滚动时重算（`ScrollController` + 固定步长 102 换算索引）；内存留 48 张
  （约 19 MB），淘汰时要 `forget(stock)`，否则滑回来永远是色卡。
- **卡片与预览的色调必须对得上**：真机 800T 实测 预览 R−B 23.3 / 卡片 22.3（差 4%），
  R/B 1.288 vs 1.273。数值一致说明卡片走的确实是同一条显影链，不是"调了个滤镜"。
- **布局照 SpektraLens（v1.3.61）**：121 支排成一条横滑长龙没人找得到东西。改成
  「分类文字行（全部 / 彩色负片 / 电影胶片 / 反转片 / 黑白）→ 92×84 小样 + 左下名称」，
  选中靠 2 px 强调色描边 + 名称变色；相纸搬到「打印」栏（胶片栏只留一卷一卷的样片）。
  分类归属是 `FilmStock.collectionZh`（先判黑白，再判 `type == positive`，再判电影）。
- **跳转定位别手算**：列表用 `itemExtent: 102`，第 i 张的左边就是 `i × 102`；
  刚切分类时 `maxScrollExtent` 可能还是上一份列表的，目标没落到位就在下一帧重试一次。
  手写「索引 × 步长 − 视口/2」而不固定 itemExtent 时实测差了四张卡。
- 卡片上的 ISO 大字只在小样没渲好时出现（当占位色卡用）；有了画面就不再叠黑底小牌，
  少一层遮挡，名称也不用挤在色条里。

## 诊断入口
- 我的 → 「胶片显影（光谱引擎）」（`film_lab_page.dart`）：色卡输入/显影结果对照
  + 耗时（引擎创建、`spk_open`、live、preview）。真机排障先看这一页。

## 上游对账：andreavolpato/spektrafilm vs CamImg（2026-12-08）

用户给了上游仓库地址并问「把胶片功能接进来」。核查结论：**已经接进来了，来源就是它**，
只是中间隔了一层移植——上游是 Python 参考实现，CamImg 用的是它的 C++/Vulkan 移植。

### 两条来源链（可复验）

1. `refs/spektra/android/README.md` 第 9–10 行：第一引擎来自 SpektraLab 的
   `assist/vulkan-engine-1.3.4`（commit `445e314`），"而它是
   [spektrafilm](https://github.com/andreavolpato/spektrafilm) 那个引擎的 C++/Metal 原生移植"。
2. `refs/spektra/android/AI-NOTICE.md` 的 `third_party` 第一条：`spektrafilm`，
   作者 Andrea Volpato，CC-BY-SA-4.0，scope = 胶片过程模型、彩色 profile、放大 LUT。

### 数据对账（逐字段）

- 上游 `src/spektrafilm/data/profiles`：**28 个 profile**；
  CamImg `app/assets/spektra/profiles`：**130 个**；28 个全部存在（无缺失）。
- 逐字段比对：**20 个完全相同**，8 个只多一个键 `edr_tone_map`（Ultra HDR 用，SpektraLab 侧加的），
  其余所有数值一致 → 无陈旧、无改写。
- `StockCatalog.json` 130 支（101 负片 + 29 正片）＝ 130 个 profile 一一对应。

### 参数面

- 引擎 `spk_params_schema` 共 **139 项**（夹具 `app/test/fixtures/spk_params_schema.json`），
  `film_params.dart` 按 schema 自动生成六栏表单 → 引擎支持的参数界面上都有，
  含 `enlarger.preflash_exposure`、`io.scan_film`、`io.digital_intermediate`、
  `camera.diffusion_filter`、`io.input_gamut_compress` 这些上游选项。
- 引擎还比上游多两样：`digital_intermediate` 与 profile 里的 `edr_tone_map`。

### 上游独有的、CamImg 没有的（三条，都要另开工）

1. **算法追新**：上游最新提交 `3bb2c2d`（2026-06-07）。我们这条链锁在 SpektraLab 1.3.4；
   要吃得进上游之后的模型改动，得读 Python 差异、改 C++、重编 `.so`（不是拷文件能解决的）。
2. **LUT 烘焙**：`src/spektrafilm_lut_creator` 能烤 3D LUT + OCIO 配置。可用于低端机秒出小样，
   代价是把光谱模型降级成 LUT 近似。
3. **Python GUI 的交互研究**：`src/spektrafilm_gui`（Qt + napari）里的参数联动，属于资料不属功能。

上游仓库已浅克隆存档到 `refs/spektrafilm-upstream`（60 MB，带 `.git`，可 `git fetch` 更新，
再按上面的脚本重跑对账）。

## A 路线：上游追新（2026-12-08 收尾）

### 结论

**引擎模型层已经在上游 2026-05-31 那一版（`6ec371b`）上，之后没有一个提交改像素。**

从基线往 HEAD（`3bb2c2d`，2026-06-07）数，一共 7 个新提交，逐条看下来：

| 提交 | 日期 | 内容 | 动像素？ |
|---|---|---|---|
| `3bb2c2d` | 06-07 | `fix: vlog midgray exposure` —— 改的是 LUT 烘焙器的 `lut_mode` 参数摘要（bake 时把 auto_exposure / 高光提升这些"整幅相关"的项归零）＋ V-Log 在 LUT 里的中灰 | 否（只影响烤出来的 LUT） |
| `6deeec3` | 05-31 | `feat: gui refactor with param manifest` —— grain 字段 `agx_*` → `particle_*` 改名、输出色域压缩默认算法改 `cam16ucs`、加 `clone_runtime_params` | 否（改名 + 默认值；引擎侧早就是 cam16ucs） |
| `906351e` | 06-01 | 合并 gui-refactor 分支 | 否 |
| `83278a5` / `27bd085` / `894a801` / `500bc42` | 05-31~06-06 | README 赞助链接、subreddit、去掉 GUI 的 preview 分辨率上限、一个文档 PR | 否 |

所以「追新」真正缺的不是算法，而是**巡检**：上游再往前走一步时，没人会去做
「读 Python 差异 → 改 C++ → 重编 `.so` → 真机验」这四步。这一轮补的就是它。

### 为什么基线钉在 5-31（四条可复验的证据）

1. **黑位锚定**：`6ec371b` 把输出色域压缩的亮度压缩从「两侧 Reinhard」改成「单侧、锚在黑位」。
   `shaders/vulkan/spk_cam16ucs_compress.comp` 里只有 `if (Ln > lc_threshold)` 一支，
   低于阈值的值直接放行——这正是改后的写法。
2. **CAT16**：`eac6b85` 让光谱上采样改用 CAT16；`core/hanatos.cpp:209`
   `matrix_RGB_to_XYZ(..., "CAT16", ...)`。
3. **印刷曲线 morph + 显影疲劳**：`a7f0f9a`/`8a6d8dd`；`core/curves.cpp:187-223`
   有 `morph.developer_exhaustion`，且带「共同水平位移、不动中灰」那段。
4. **默认算法 cam16ucs**：上游是 `6deeec3` 才把默认从 `oklch` 改过来的，
   而 `core/params.hpp` 的 `output_default()` 早就是 `cam16ucs` —— 说明引擎比 5-31 还晚一点，
   但再往后就没有像素改动了。

### 巡检机制

```bash
python3 scripts/spektrafilm_audit.py            # 有未落地就退出码 1
python3 scripts/spektrafilm_audit.py --json     # 给 CI / 脚本用
python3 scripts/spektrafilm_audit.py --self-test # 判据自测
python3 scripts/spektrafilm_audit.py --diff-file x.diff   # 拿一份 diff 单独审
python3 scripts/spektrafilm_audit.py --update-baseline    # 认下当前 HEAD
```

三份文件：`refs/spektrafilm-baseline.json`（基线 commit + 证据）、
`refs/spektrafilm-audit-allow.json`（审查放行表，每条要写理由）、
`scripts/spektrafilm_audit.py`。

**它怎么判**：上游一个提交里只要有 `src/spektrafilm/{model,runtime/stages,utils}/` 的文件，
就当「模型类」；从 diff 的新增行里只抓三样——带类型注解的字段（参数面）、大写模块常量、
函数/类名——外加带两位以上小数的常量；然后逐条到 `refs/spektra/main/engine/src` 里找。
找得到＝这条改动引擎里已经有了；找不到＝上游又走了一步。

**它不判什么（边界）**：局部变量改名不算（`n_particles_per_pixel` 这种改了不动任何像素，
算进去只会让绊线永远红）；同一个公式两边写法不同、算出来差一点点，它也看不出来——
后者靠真机 A/B 与 `scripts/verify_spektrafilm.py` 的逐字段对账。

**验证过它会红**：`--diff-file` 喂一份「假设上游给 gamut 加了个 plateau 常量」的 diff
→ 三个标记全部报未落地、退出码 1；把放行表摘掉 → `clone_runtime_params` 立刻变红。

### 上游有、我们没接（下一轮候选，不是"算法落后"）

引擎里这些**已经实现了**，只是 `spk_params_schema` 没暴露，所以界面上点不到：

| 参数 | 位置 | 作用 |
|---|---|---|
| `io.input_gamut_compress` / `output_gamut_compress` | `core/params.hpp` GamutCompressSpec | 输入软色域压缩（落在 tc_lut 烘焙里）、输出色域压缩的开关与 knee |
| `print_render.density_curves_morph.*` | `core/curves.cpp` | 7 个控件：全局/快层/慢层 gamma、RGB 三通道 gamma、显影疲劳 |
| `enlarger.diffusion_filter.*` | `core/params.hpp` | 放大机侧的柔光镜（现在只接了相机侧 `camera.diffusion_filter`） |
| `scanner.white_level` / `black_level` / `unsharp_mask` | `core/params.hpp` | 扫描档位与锐化 |
| `io.crop*` / `debug.*` | `core/params.hpp` | 调试与烘焙用，产品界面不该给 |

接这些是**追加 schema 字段**（参数走 JSON，不是 uniform 槽位），但每加一项都要跑
`shader_slots_test` + `xmp_full_import_test` + `beauty_face_test`，且 `film_params.dart`
是按 schema 自动出表单，加完要看一眼界面有没有被撑坏。
