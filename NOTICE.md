# 第三方组件与数据来源

CamImg 整体以 **GPL-3.0-or-later** 发布（见 `LICENSE`）。它包含下列第三方成果，
各自仍归其作者所有。

> **分发二进制包的前提**：GPL-3.0 §6 要求同时给出**完整对应源代码**。获取方式见
> `README.md` 的「获取源码」一节——没给出源码就分发 APK，是这个项目最容易踩的
> 违规，而且事后补不回来。

## 0. 来源链（先看这一段，下面都是它的展开）

```
CamImg（本项目）
  └── 引擎、着色器、profile、相纸数据 ← SpektraLab（Hanze Qiu），C++/Vulkan，
      引擎线 "vulkan-engine-1.3.4"（本地浅克隆 `360db89`，改动见 §1）
        └── 模型与测量数据 ← spektrafilm（Andrea Volpato），Python 参考实现
  安卓侧工程与构建方式参考 ← SpektraLab-Android（SAINTTaiYi，本地存档 `2ed4eb5`，
      早前引用的 `445e314` 是同一仓库的更早提交）
```

**可核验**：`refs/spektra/android-wrap/CMakeLists.txt` 里 `add_subdirectory(...)`
指向的是 `../main/engine`——编进 `libspektralab_engine.so` 的源码来自 SpektraLab
主线，不是安卓移植仓库。

## 1. 光谱显影引擎 — SpektraLab

- 来源：https://github.com/JamesQiu2005/SpektraLab （引擎目录 `engine/`）
- 作者：Hanze Qiu
- 许可证：**GPL-3.0-or-later**
- 用途：
  - `app/android/app/src/main/jniLibs/arm64-v8a/libspektralab_engine.so`
    —— 由 `refs/spektra/main/engine` 交叉编译（NDK 28.2，arm64-v8a，API 24）
  - `app/assets/spektra/vulkan/*.spv` —— 由引擎的 `src/shaders/vulkan/*.comp`
    编译出的计算着色器
  - `app/assets/spektra/{cam16,minilab,io}/`、`spektralab_constants.bin`、
    `print_luts.json` —— 引擎的烘焙资源
- **本项目的改动**（GPL-3.0 §5 要求注明）：
  - `refs/spektra/main/engine/src/gpu/vulkan_gpu.cpp` —— **改了 1 处引擎源码**：
    `check_math_mode()` 的数学探针原先只允许 CPU 设备在「`fma` 不融合」时通过，
    导致 Adreno 这类把 `precise` 的 `fma()` 收缩成 mul+add 的手机 GPU 直接
    `spk_engine_create` 失败；改为非 CPU 设备也走 Dekker 精确乘积那条路径
    （`math_mode` 仍如实报告「不融合」）。为什么改、像素有没有变、怎么验的，
    逐条写在 `docs/source-disclosure.md`。除这一处，引擎源码与上游逐字节一致。
  - `refs/spektra/android-wrap/` —— 一层 CMake 包装（上游 CMakeLists 缺
    `cmake_minimum_required`）＋ `spk_android_compat.hpp`（Android libc++ 在
    API<30 没有 `std::jthread`，用 `-include` 注入等价实现）。
  - `refs/spektra/tools/glslangValidator` —— 转发到 NDK 自带 `glslc` 的 shim
    （仅构建期使用，不随包分发）。
  - 引擎的行为改动一律记在 `docs/source-disclosure.md`。

## 2. 光谱模型与胶片/相纸 profile — spektrafilm

- 作者：Andrea Volpato
- 来源：https://github.com/andreavolpato/spektrafilm
- 许可证：**CC BY-SA 4.0**（全文见 `assets/legal/LICENSE-SPEKTRAFILM.txt`，
  与上游 `SPEKTRAFILM_LICENSE.txt` 逐字节一致，不许改动）
- 用途：`assets/spektra/profiles/` 里**最初那 28 个** profile
  （对应上游 `src/spektrafilm/data/profiles/`）。

**署名（每一份拷贝都要带）**：

- 20 个未改动：
  `spektrafilm by Andrea Volpato / https://github.com/andreavolpato/spektrafilm / Licensed CC BY-SA 4.0`
- 8 个相纸 profile 多了一个 `data.edr_tone_map` 键（SpektraLab 加的，原有数值未动）：
  `Derived from spektrafilm by Andrea Volpato / (同一 URL) / Licensed CC BY-SA 4.0 / Modified by SpektraLab (edr_tone_map added).`
  逐项清单见 `assets/legal/CHANGELOG.txt`。

不使用 "spektrafilm" 或其作者姓名作为产品名或品牌——许可只覆盖文件，不覆盖名字。

## 3. SpektraLab 自有 profile 与产品数据

- 来源：同上 SpektraLab 仓库的 `engine/resources_product/`（该目录自带 `NOTICE.md`，
  明确声明「这些是 SpektraLab 的，不是 spektrafilm 的」，与上游 28 个分开存放）
- 许可证：**GPL-3.0-or-later**
- 用途：`assets/spektra/profiles/` 中其余 **102 个** profile（黑白、反转片、
  电影负片、Fujifilm 系列等）、`paper_grades.json`、
  `neutral_print_filters_colour.json`；以及 `main/app/SpektraLab/Resources/`
  里的 `StockCatalog.json`（胶片目录：短名、ISO、代表色、颗粒系数）。

## 4. 安卓移植（仅参考，未编译其代码）

- https://github.com/SAINTTaiYi/SpektraLab-Android （本地存档 `2ed4eb5`；
  早前引用的 `445e314` 是同一仓库的更早提交，
  它自己的上游即 SpektraLab 的 `assist/vulkan-engine-1.3.4`）
- 许可证：**GPL-3.0-or-later**；其 `AI-NOTICE.md` 与 `LICENSE-SPEKTRAFILM.txt`
  随 `refs/spektra/android/` 原样保留。
- 本项目参考了它的构建方式、资源分层与界面交互；**编进包里的引擎源码来自
  SpektraLab 主线**（见第 0 节的可核验路径）。它另有第二引擎（Fotufilm，
  Apache-2.0）与 47 支 Fotufilm profile（CC BY-SA 4.0），**本项目没有使用、
  也没有分发**。

## 5. Vulkan-Headers

- https://github.com/KhronosGroup/Vulkan-Headers ，**Apache-2.0 或 MIT**
- 仅编译期头文件；volk 运行时 `dlopen("libvulkan.so.1")` 加载 loader，不静态链接。

## 6. glslang

- https://github.com/KhronosGroup/glslang ，Apache-2.0 / BSD 类
- 仅构建期。Android 构建实际调用 NDK 自带的 `glslc`，不随包分发。

## 7. 字体

- IBM Plex Mono — SIL Open Font License 1.1，见 `assets/fonts/OFL-IBMPlexMono.txt`
- Noto Serif — SIL Open Font License 1.1，见 `assets/fonts/OFL-NotoSerif.txt`

## 再分发清单

外发任何 APK / AAB / 网盘 / 群文件之前，逐条打勾：

1. [ ] 附上 `LICENSE`、`NOTICE.md`、`assets/legal/LICENSE-SPEKTRAFILM.txt`、
       `assets/legal/CHANGELOG.txt`（应用内「我的 → 开源许可」也有同一份）
2. [ ] 给出完整对应源代码的获取方式（仓库地址或随包源码），且**能真的拉到**、
       且**对方真能访问**——私有/未公开的仓库不算
3. [ ] 不改包内 `NOTICE.md` 与那 28 个 profile 的署名；改了数据就更新
       `assets/legal/CHANGELOG.txt`
4. [ ] 改了引擎（换 `.so`、改着色器、改包装头）就在 `docs/source-disclosure.md`
       记一笔，并把改后的源码一起发布
5. [ ] 不加"禁止商用 / 禁止再分发"这类与 GPL 不兼容的附加条款
