import 'dart:ffi';
import 'dart:io' show File, Platform;

import 'package:ffi/ffi.dart';

/// SpektraLab 引擎的 C ABI 绑定（`spk_engine.h`）。
///
/// 引擎是 C++/Vulkan 实现，C ABI 只跨指针与 JSON：参数是 JSON，像素是
/// float32/RGBA16 缓冲区。Android 上没有 Metal，`spk_render` 返回的
/// `rgba16` 指向引擎自己内存里的 CPU 拷贝，所以这里不需要 JNI——Dart 的
/// FFI 直接读那块内存。
///
/// **不要在不持有 `SpkResult` 的生命周期外读 `rgba16`**：`spk_result_free`
/// 之后它立刻失效。

/// `spk_image`：调用方拥有的 float32 紧密排列图像。
final class SpkImage extends Struct {
  external Pointer<Float> data;
  @Uint32()
  external int width;
  @Uint32()
  external int height;

  /// 3 = RGB（第 4 通道会在入口被丢弃）。
  @Uint32()
  external int channels;
}

/// `spk_result`：一次渲染的产物。
///
/// 字段顺序与 `spk_engine.h` 逐字对应；`elapsed_ms` 是 double，前面的
/// uint32 之后有 4 字节对齐空洞，Dart 按目标 ABI 自动补。
final class SpkResult extends Struct {
  external Pointer<Uint16> rgba16;
  external Pointer<Void> texture;

  @Uint32()
  external int width;

  @Uint32()
  external int height;

  /// `rgba16` 的真实行跨距（像素），引擎按设备线性纹理对齐向上取整，
  /// 不能假设等于 width。
  @Uint32()
  external int rowStridePx;

  @Double()
  external double elapsedMs;

  @Int32()
  external int reprint;

  @Int32()
  external int negativeWasCached;

  @Array(40)
  external Array<Uint8> progressId;
}

// 每个入口都要两个 typedef：`lookupFunction` 的第一个是 C 侧签名、第二个
// 是 Dart 侧签名。即使两者逐字相同，Dart 也要求它们是两个独立的类型。
typedef SpkEngineCreateNative = Pointer<Void> Function(
    Pointer<Utf8>, Pointer<Void>);
typedef SpkEngineCreateDart = Pointer<Void> Function(
    Pointer<Utf8>, Pointer<Void>);

typedef SpkEngineDestroyNative = Void Function(Pointer<Void>);
typedef SpkEngineDestroyDart = void Function(Pointer<Void>);

typedef SpkStringQueryNative = Pointer<Utf8> Function(Pointer<Void>);
typedef SpkStringQueryDart = Pointer<Utf8> Function(Pointer<Void>);

typedef SpkWarmUpNative = Int32 Function(
    Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Pointer<Utf8>>);
typedef SpkWarmUpDart = int Function(
    Pointer<Void>, Pointer<Utf8>, Pointer<Utf8>, Pointer<Pointer<Utf8>>);

typedef SpkOpenNative = Pointer<Void> Function(
    Pointer<Void>, Pointer<SpkImage>, Pointer<Utf8>, Pointer<Pointer<Utf8>>);
typedef SpkOpenDart = Pointer<Void> Function(
    Pointer<Void>, Pointer<SpkImage>, Pointer<Utf8>, Pointer<Pointer<Utf8>>);

typedef SpkSetParamsNative = Int32 Function(
    Pointer<Void>, Pointer<Utf8>, Pointer<Pointer<Utf8>>);
typedef SpkSetParamsDart = int Function(
    Pointer<Void>, Pointer<Utf8>, Pointer<Pointer<Utf8>>);

typedef SpkGetParamsNative = Int32 Function(
    Pointer<Void>, Pointer<Pointer<Utf8>>);
typedef SpkGetParamsDart = int Function(
    Pointer<Void>, Pointer<Pointer<Utf8>>);

/// 片门在画布上的位置（归一化 0..1，按片子的方向给出四个角）。
/// 判「日期烧印落在画面里还是落到了片边上」只能靠它——按比例猜画面边界
/// 会把 120 的左右片边当成画面（120 的片边在左右，135 的在上下）。
typedef SpkOverscanGeometryNative = Int32 Function(
    Pointer<Void>, Pointer<Pointer<Utf8>>);
typedef SpkOverscanGeometryDart = int Function(
    Pointer<Void>, Pointer<Pointer<Utf8>>);

typedef SpkRenderNative = Int32 Function(
    Pointer<Void>, Pointer<Utf8>, Pointer<SpkResult>);
typedef SpkRenderDart = int Function(
    Pointer<Void>, Pointer<Utf8>, Pointer<SpkResult>);

typedef SpkResultFreeNative = Void Function(Pointer<SpkResult>);
typedef SpkResultFreeDart = void Function(Pointer<SpkResult>);

typedef SpkSessionReleaseNative = Void Function(Pointer<Void>);
typedef SpkSessionReleaseDart = void Function(Pointer<Void>);

typedef SpkStringFreeNative = Void Function(Pointer<Utf8>);
typedef SpkStringFreeDart = void Function(Pointer<Utf8>);

/// 引擎句柄：只负责加载动态库并暴露类型化的符号。
class SpkBindings {
  SpkBindings._(DynamicLibrary lib)
      : engineCreate =
            lib.lookupFunction<SpkEngineCreateNative, SpkEngineCreateDart>(
                'spk_engine_create'),
        engineDestroy =
            lib.lookupFunction<SpkEngineDestroyNative, SpkEngineDestroyDart>(
                'spk_engine_destroy'),
        capabilities =
            lib.lookupFunction<SpkStringQueryNative, SpkStringQueryDart>(
                'spk_capabilities'),
        paramsSchema =
            lib.lookupFunction<SpkStringQueryNative, SpkStringQueryDart>(
                'spk_params_schema'),
        warmUp = lib.lookupFunction<SpkWarmUpNative, SpkWarmUpDart>(
            'spk_warm_up'),
        open = lib.lookupFunction<SpkOpenNative, SpkOpenDart>('spk_open'),
        setParams = lib.lookupFunction<SpkSetParamsNative, SpkSetParamsDart>(
            'spk_set_params'),
        getParams = lib.lookupFunction<SpkGetParamsNative, SpkGetParamsDart>(
            'spk_get_params'),
        overscanGeometry =
            lib.lookupFunction<SpkOverscanGeometryNative,
                SpkOverscanGeometryDart>('spk_overscan_geometry'),
        render =
            lib.lookupFunction<SpkRenderNative, SpkRenderDart>('spk_render'),
        reprint =
            lib.lookupFunction<SpkRenderNative, SpkRenderDart>('spk_reprint'),
        resultFree =
            lib.lookupFunction<SpkResultFreeNative, SpkResultFreeDart>(
                'spk_result_free'),
        sessionRelease =
            lib.lookupFunction<SpkSessionReleaseNative, SpkSessionReleaseDart>(
                'spk_session_release'),
        stringFree =
            lib.lookupFunction<SpkStringFreeNative, SpkStringFreeDart>(
                'spk_string_free'),
        lastError =
            lib.lookupFunction<SpkStringQueryNative, SpkStringQueryDart>(
                'spk_last_error');

  static SpkBindings? _instance;

  /// 安卓加载 `libspektralab_engine.so`（aarch64，打包在 jniLibs）；
  /// macOS 加载同一份 C ABI 的 Metal 版 dylib（打进 app bundle 的 Resources）。
  /// 两边头文件相同，符号与结构体布局一致，只有动态库文件名不同。
  static SpkBindings instance() => _instance ??= SpkBindings._(_load());

  static DynamicLibrary _load() {
    if (!Platform.isMacOS) {
      return DynamicLibrary.open('libspektralab_engine.so');
    }
    // Flutter macOS 的可执行文件在 <App>.app/Contents/MacOS/camimg，
    // dylib 落在同级的 Resources 里。用绝对路径，避免依赖进程工作目录。
    final contents = File(Platform.resolvedExecutable).parent.parent.path;
    return DynamicLibrary.open(
      '$contents/Resources/libspektralab_engine.dylib',
    );
  }

  final SpkEngineCreateDart engineCreate;
  final SpkEngineDestroyDart engineDestroy;
  final SpkStringQueryDart capabilities;
  final SpkStringQueryDart paramsSchema;
  final SpkWarmUpDart warmUp;
  final SpkOpenDart open;
  final SpkSetParamsDart setParams;
  final SpkGetParamsDart getParams;
  final SpkOverscanGeometryDart overscanGeometry;
  final SpkRenderDart render;
  final SpkRenderDart reprint;
  final SpkResultFreeDart resultFree;
  final SpkSessionReleaseDart sessionRelease;
  final SpkStringFreeDart stringFree;
  final SpkStringQueryDart lastError;
}

/// `spk_status`：0 是成功，负数分类（`SPK_ERR_*`）。
const int spkOk = 0;

String spkStatusName(int code) {
  switch (code) {
    case 0:
      return 'OK';
    case -1:
      return 'INVALID_ARG';
    case -2:
      return 'USER';
    case -3:
      return 'RESOURCE';
    case -4:
      return 'UNSUPPORTED';
    case -5:
      return 'GPU';
    case -6:
      return 'IO';
    case -7:
      return 'CANCELLED';
    case -8:
      return 'INTERNAL';
  }
  return 'UNKNOWN($code)';
}
