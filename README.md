# CamImg

索尼相机（A7M5）外拍时的**手机端快速出片**工具：相机通过 SFTP 把 RAW/JPEG 推到手机，
在手机上做 Lightroom 级别的非破坏性调整，外加一套**光谱胶片显影**——不是套 LUT，而是
按 380–780 nm / 5 nm / 81 个波段穿过胶片与相纸的染料层，把物理过程算出来。

- 平台：Android 先行（Flutter）
- 当前版本：`1.3.76`（唯一来源 `app/lib/app_version.dart`）
- 需求与逐轮改动：`docs/requirements.md`

## 功能

| 域 | 内容 |
|---|---|
| 相机链路 | SFTP 推送（无线主路径）、USB PTP 兜底、按相机自动建工程 |
| 调色 | 51 参数单 pass GPU 管线 + 曲线 LUT + 裁剪几何、XMP 全量映射、LUT（.cube / XMP / Look） |
| 蒙版 | 径向 / 线性 / 颜色范围，组内并集·相减·相交 |
| 胶片 | 光谱显影引擎（130 支胶片 / 23 种相纸）、片边与日期后背、Ultra HDR |
| 界面 | 8 套主题 × 深浅 = 16 组手调色板 |

## 目录

```
app/                Flutter 应用
  lib/              Dart 源码（pages / widgets / services / render）
  assets/spektra/   引擎资源：profile、相纸、烘焙常量、SPIR-V 着色器
  assets/legal/     合规文件：NOTICE、GPL-3.0 全文、spektrafilm 许可与改动记录
  android/.../jniLibs/arm64-v8a/libspektralab_engine.so   光谱引擎（预编译）
refs/
  spektra/          上游 SpektraLab 引擎树（引擎源码随仓库提交，数据文件不重复存）
  spektrafilm-snapshot/  上游 spektrafilm 的 28 个 profile + 许可原文（随仓库提交）
  spektrafilm-upstream/  上游完整克隆，88 MB，不进 git，用 scripts/fetch_upstream.sh 拉
  .upstream-git/    两个上游克隆的 .git（本机才有，不进 git）
scripts/            对账与巡检脚本
docs/               需求逐轮记录、源码披露
CHANGELOG.md        版本改动记录（每个版本一行，细节见 docs/requirements.md）
dist/               发布产物（不进 git，走 Releases）
```

## 构建

只改 Dart / 资源：

```bash
cd app
flutter pub get
flutter build apk --release          # 产物在 app/build/app/outputs/flutter-apk/
```

改引擎（C++ / 着色器）必须重编 `.so`——**改源码不重编等于没改**：

```bash
NDK=~/Library/Android/sdk/ndk/28.2.13676358
cd refs/spektra
cmake -S android-wrap -B build/android-engine \
  -DCMAKE_TOOLCHAIN_FILE=$NDK/build/cmake/android.toolchain.cmake \
  -DANDROID_ABI=arm64-v8a -DANDROID_PLATFORM=android-24
make -C build/android-engine -j8
$NDK/toolchains/llvm/prebuilt/darwin-x86_64/bin/llvm-strip --strip-unneeded \
  build/android-engine/engine/libspektralab_engine.so
cp build/android-engine/engine/libspektralab_engine.so \
  ../app/android/app/src/main/jniLibs/arm64-v8a/
```

细节（为什么要 android-wrap、着色器怎么编、真机 GPU 的坑）见
`refs/spektra-integration.md` 与 `refs/lessons-device.md`。

### 构建环境已知问题：JDK 信任库

Gradle 报 `PKIX path building failed ... unable to find valid certification path`
不是网络断了，是 JDK 的根证书不全：Android Studio 自带的 JDK 25 里，
`repo.maven.apache.org` 用的 Let's Encrypt 新根 `ISRG Root YE` 没进 `cacerts`；
换成 `-Djavax.net.ssl.trustStoreType=KeychainStore` 又会在 Google 的重定向那一段失败。
两头都不认，就自己合一份：

```bash
JH="/Applications/Android Studio.app/Contents/jbr/Contents/Home"
cp "$JH/lib/security/cacerts" /tmp/trust.jks
security find-certificate -a -p /System/Library/Keychains/SystemRootCertificates.keychain \
  | awk 'BEGIN{n=0} /BEGIN CERT/{n++} {print > ("/tmp/sysroot" n ".pem")}'
for f in /tmp/sysroot*.pem; do
  "$JH/bin/keytool" -importcert -noprompt -storepass changeit -keystore /tmp/trust.jks \
    -alias "x_$(basename "$f" .pem)" -file "$f" >/dev/null 2>&1
done
pkill -f GradleDaemon
env -u HTTP_PROXY -u HTTPS_PROXY \
  JAVA_TOOL_OPTIONS="-Djavax.net.ssl.trustStore=/tmp/trust.jks -Djavax.net.ssl.trustStorePassword=changeit" \
  flutter build apk --release
```

（只影响本机构建，不进包。）

## 测试

```bash
cd app
flutter test                       # 单元/布局测试
flutter analyze                    # 0 error 0 warning 才算过
```

引擎是 aarch64 的 `.so`，桌面机加载不了——**真渲染回归只能在设备上跑**
（`integration_test/film_render_test.dart`）。

## 上游对账与巡检

```bash
python3 scripts/verify_spektrafilm.py     # profile 与参数是否与上游一致（数据对账）
python3 scripts/spektrafilm_audit.py      # 上游模型层有没有跑到引擎前面（算法巡检）
python3 scripts/license_check.py          # 合规体检：署名、许可文件、改动记录、引擎漂移
```

三个脚本都以退出码表达结论：`0` 通过，`1` 有差异并逐条打印。

干净克隆直接能跑前两个里的「对账」——用的是随仓库提交的
`refs/spektrafilm-snapshot/`。**只有巡检需要完整上游历史**（它要读提交），先拉一次：

```bash
./scripts/fetch_upstream.sh          # 克隆/更新 refs/spektrafilm-upstream，然后跑巡检
```

## 许可与获取源码

CamImg 以 **GPL-3.0-or-later** 发布（`LICENSE`）。它链接的光谱引擎来自
**SpektraLab**（Hanze Qiu，GPL-3.0-or-later），数据来自 **spektrafilm**
（Andrea Volpato，CC BY-SA 4.0）。完整来源链、我们改了什么、以及再分发清单见
**`NOTICE.md`**；引擎改动的逐条说明见 `docs/source-disclosure.md`；
版本改动见 `CHANGELOG.md`。

**获取源码**（GPL-3.0 §6）：本仓库即完整对应源代码——应用（`app/`）、
引擎源码与着色器（`refs/spektra/main/engine/src`、`third_party`、`CMakeLists.txt`）、
Android 适配层（`refs/spektra/android-wrap/`）、构建与校验脚本（`scripts/`）、
以及随包分发的全部资源。

两处**不重复提交**的东西，都能完整重建：

| 东西 | 为什么不进仓库 | 怎么拿 |
|---|---|---|
| 引擎的 `resources/`、`resources_product/`（34 MB 数据） | 同一批字节已经以 `app/assets/spektra/` 进包 | 上游 SpektraLab 仓库，路径相同 |
| `refs/spektrafilm-upstream/`（88 MB 完整克隆） | 只有巡检要读它的提交历史 | `./scripts/fetch_upstream.sh` |

- 仓库地址：https://github.com/yhqvod/CamImg
  （改地址时许可页 `kSourceCodeUrl` 与这里**两处一起改**，`scripts/license_check.py` 会核对一致）
- 若通过网盘/群文件分发 APK：把本仓库同一 commit 的归档（`git archive` 或
  "Download ZIP"）与该 APK 放在一起，并在说明里写明地址。

> 换上游或改引擎之前，先读 `refs/spektra/android/AI-NOTICE.md` 的六条：
> 删署名、闭源改名再发、只发二进制，都不是技术问题，是许可问题。

### 关于 `refs/.upstream-git/`

两个上游克隆自带的 `.git` 不放在原树里，因为 git 不允许把「含 `.git` 的目录」
当普通文件提交，而引擎源码必须能在仓库里逐字节取到。想比对改动时：

```bash
git --git-dir=refs/.upstream-git/spektra-main.git \
    --work-tree=refs/spektra/main status
```

（这条也是 `scripts/license_check.py` 第 8 项「引擎漂移」用的钩子。）

## 致谢

- Andrea Volpato — spektrafilm，光谱模型与实测 profile
- Hanze Qiu — SpektraLab，C++/Metal 引擎与 macOS 应用
- SAINTTaiYi — SpektraLab-Android，安卓侧工程与交互参考
