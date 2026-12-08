# 源码披露：相对上游改了什么

GPL-3.0 §5 要求分发修改版时注明改动。这份文件就是那份说明，按时间倒序，
**每动一次引擎（含着色器、包装头、`.so`）就在这里加一行**。

对象有两个上游：

| 上游 | 用到什么 | 我们改过没有 |
|---|---|---|
| SpektraLab（Hanze Qiu，GPL-3.0-or-later，引擎线 `vulkan-engine-1.3.4`，本地浅克隆 `refs/spektra/main` @ `360db89`） | `refs/spektra/main/engine` 源码、`resources/`、`resources_product/` | **改了 1 个文件**：`engine/src/gpu/vulkan_gpu.cpp` 的数学探针放行条件（见下表第一行，2026-11-23） |
| spektrafilm（Andrea Volpato，CC BY-SA 4.0） | 28 个 profile | 8 个相纸被 SpektraLab 加了 `edr_tone_map` 键（不是本项目改的），清单在 `app/assets/legal/CHANGELOG.txt` |
| SpektraLab-Android（SAINTTaiYi，GPL-3.0-or-later，本地存档 `2ed4eb5`；早前引用的 `445e314` 是同一仓库的更早提交） | 无（仅参考构建方式与交互） | 未编译其代码 |

## 本项目的增补（都在上游源码之外）

| 日期 | 文件 | 内容 | 是否改变像素 |
|---|---|---|---|
| 2026-11-23 | `refs/spektra/main/engine/src/gpu/vulkan_gpu.cpp` | **引擎行为改动**：`check_math_mode()` 里「数学探针全零 → 只有 CPU 设备放行」的那道门去掉 CPU 限制，允许把 `precise` 的 `fma()` 收缩成 mul+add 的移动 GPU（PLK110 / Adreno 840）走与 lavapipe 同一条 Dekker 精确乘积路径 | 否（见下"引擎行为改动"一节的判定与实测） |
| 2026-11-23 | `refs/spektra/android-wrap/CMakeLists.txt` | CMake 包装：上游 `CMakeLists.txt` 缺 `cmake_minimum_required`，用 `add_subdirectory(../main/engine)` 包一层 | 否 |
| 2026-11-23 | `refs/spektra/android-wrap/spk_android_compat.hpp` | Android libc++ 在 API<30 没有 `std::jthread`；用 `-include` 注入等价实现，避免改上游源码 | 否 |
| 2026-11-23 | `refs/spektra/tools/glslangValidator` | 转发到 NDK 自带 `glslc` 的 shim（仅构建期） | 否 |
| 2026-11-23 | `app/assets/spektra/vulkan/*.spv` | 由引擎 `src/shaders/vulkan/*.comp` 编译；着色器源码未改 | 否 |
| 2026-12-08 | `scripts/spektrafilm_audit.py` | 上游追新巡检（工具，不随包分发） | 否 |
| 2026-12-08 | `app/macos/Runner/Resources/libspektralab_engine.dylib`、`app/assets/spektra/spektralab.metallib`、`spektralab.metalar` | 用 `engine/build.sh dylib` 从仓库内当前引擎源码编译的 macOS Metal 构建；源码未改，内核沿用上游的 safe-math 编译参数 | 否（编译产物，与安卓 Vulkan 构建同源） |
| 2026-12-08 | `tools/camimg-sftp/`（Go 源码 + 构建脚本）、`app/macos/Runner/Resources/camimg-sftp`（二进制） | 本项目原创的 macOS SFTP 接收服务，把安卓端的相机 WiFi 传图能力搬到桌面；依赖 `golang.org/x/crypto/ssh`（BSD-3-Clause）与 `github.com/pkg/sftp`（BSD-2-Clause），梆定版本见 `go.sum` | 否（只负责把相机推来的文件落盘，不改像素） |

## 引擎行为改动

只有一处，`engine/src/gpu/vulkan_gpu.cpp` 的 `check_math_mode()`：

- **为什么**：引擎启动时跑一个数学探针，要求 `fma()` 真的融合（残差必须逐位等于「精确乘积 −
  融合乘积」）。Adreno 把 `precise` 的 `fma()` 收缩成 mul+add，残差全为 0，于是落到最后一条
  分支——**而那条分支原本只允许 `VK_PHYSICAL_DEVICE_TYPE_CPU` 通过**，结果真机上
  `spk_engine_create` 直接返回空指针，整个胶片功能起不来
  （模拟器是 swiftshader，属 CPU 设备，永远走放行分支，测不出这个坑）。
- **改成什么**：非 CPU 设备也走同一分支——`fused_fma_ = 0`，双精度-双字（double-float）核
  改用精确的 Dekker 乘积而不是 `fma`，并把设备名写进 `detail`；`math_mode` 仍如实报告
  「不融合」，不假装是融合的。
- **像素有没有变**：**判定为没有可测的变化，但没有做严格 A/B**。依据是这条路径 lavapipe
  （CPU 设备）一直在走，同一个 Dekker 精确乘积换掉一个 `fma`，误差按分拆上限约 3e-5，
  低于 1 LSB。真机验收（PLK110 / ColorOS / Adreno 840）覆盖了出图、16 种片边画幅逐一切换、
  导出与预览逐处对齐（`docs/requirements.md` v1.3.59）。**没做过**的事也写在里面：
  同一张照片「融合 / 非融合」两版逐字节比对。哪天要收紧，就从这里开始。
- **怎么验的**：`flutter test` 里的 `film_engine_gate_test` 直接盯着这个分支——
  把 `VK_PHYSICAL_DEVICE_TYPE_CPU` 加回去，它立刻红（已验）。

上游 `main/engine` 里除了这一个文件，其余与克隆的 `360db89` 逐字节一致。
这条不是"改不动就绕过去"：所有 Android 侧适配仍放在 `android-wrap/`，引擎里
只动这一处，因为探针是引擎启动的硬门槛，包装层无法越过。

## 与应用层的关系

`app/` 下的 Dart、Kotlin、`assets/` 里与引擎无关的资源（主题、字体、图标）都是
本项目原创，同样以 GPL-3.0-or-later 发布。
