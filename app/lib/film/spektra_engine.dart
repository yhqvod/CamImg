import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:ffi/ffi.dart';
import 'package:flutter/services.dart';

import '../services/sftp_service.dart';
import 'spk_ffi.dart';

/// SpektraLab 光谱胶片引擎在 Flutter 侧的封装。
///
/// 生命周期：
/// 1. [instance] 首次调用时把 `assets/spektra/` 解到应用私有目录（约 24 MB，
///    只做一次），再 `spk_engine_create` 加载常量表与 SPIR-V；
/// 2. [open] 把一张图（float32 RGB）交给引擎，得到会话；
/// 3. [FilmSession.render] 按档位渲染，返回 `ui.Image`。
///
/// 所有 C 调用都是同步阻塞的，调用方应放到后台 isolate 或至少在等待期间
/// 显示进度——渲染一帧 1024px 预览约数十到数百毫秒。
class SpektraEngine {
  SpektraEngine._(this._bindings, this._engine, this.resourcesDir);

  final SpkBindings _bindings;
  Pointer<Void> _engine;
  final String resourcesDir;

  static SpektraEngine? _cached;
  static Future<SpektraEngine>? _opening;

  /// [resourcesDir] 由调用方给定时直接用它（worker isolate 里没有 asset
  /// bundle 通道，解包必须在主 isolate 做完再传路径进来）。
  static Future<SpektraEngine> instance({String? resourcesDir}) {
    if (resourcesDir != null) {
      final ready = _cached;
      if (ready != null && ready.resourcesDir == resourcesDir) {
        return Future.value(ready);
      }
      return _open(resourcesDir);
    }
    final ready = _cached;
    if (ready != null) return Future.value(ready);
    final pending = _opening;
    if (pending != null) return pending;
    final opening = _open();
    _opening = opening;
    // 失败不留缓存：否则之后再点「胶片显影」拿到的还是同一个失败的 Future，
    // 用户重试多少次都停在同一行报错上。
    unawaited(opening.then<void>((_) {}, onError: (Object error) {
      if (identical(_opening, opening)) _opening = null;
    }));
    return opening;
  }

  static Future<SpektraEngine> _open([String? prepared]) async {
    final bindings = SpkBindings.instance();
    final dir = prepared ?? await prepareResources();
    final path = dir.toNativeUtf8();
    final engine = bindings.engineCreate(path, nullptr);
    malloc.free(path);
    if (engine == nullptr) {
      // 创建失败时没有句柄，但 `spk_last_error` 忽略入参、直接读线程内的
      // 错误槽（`engine.cpp` 里 `g_error` 是 thread_local）。不把这句话带出来，
      // 用户和日志都只能看到「返回空指针」，分不清是缺资源、GPU 不支持还是
      // 着色器探针没过。
      final raw = bindings.lastError(nullptr);
      final detail = raw == nullptr ? '' : raw.toDartString();
      throw SpektraEngineException(
        'spk_engine_create 返回空指针（资源目录 $dir）'
        '${detail.isEmpty ? '' : '：$detail'}',
        resourcesDir: dir,
      );
    }
    return _cached = SpektraEngine._(bindings, engine, dir);
  }

  /// 引擎自带的参数 schema（JSON），UI 的可调项以它为准。
  String get paramsSchema => _bindings.paramsSchema(_engine).toDartString();

  String get capabilities => _bindings.capabilities(_engine).toDartString();

  String get lastError => _bindings.lastError(_engine).toDartString();

  /// 预付费时的固定开销（某支胶片 × 某种相纸的 setup 表）。
  String warmUp(String filmStock, String printStock) {
    final f = filmStock.toNativeUtf8();
    final p = printStock.toNativeUtf8();
    final out = calloc<Pointer<Utf8>>();
    try {
      final status = _bindings.warmUp(_engine, f, p, out);
      if (status != spkOk) {
        throw StateError('spk_warm_up 失败：$lastError');
      }
      final raw = out.value;
      if (raw == nullptr) return '{}';
      try {
        return raw.toDartString();
      } finally {
        _bindings.stringFree(raw);
      }
    } finally {
      malloc.free(f);
      malloc.free(p);
      calloc.free(out);
    }
  }

  /// 打开一帧。`rgba` 是 8 位 sRGB RGBA（未预乘），[width]/[height] 是它的
  /// 尺寸；引擎拿到的是 float32 RGB（0..1，仍是 sRGB 编码，CCTF 由参数
  /// `input_cctf_decoding` 决定）。
  FilmSession open(
    Uint8List rgba,
    int width,
    int height, {
    Map<String, Object?>? params,
    String filmStock = 'kodak_portra_400',
    String printStock = 'kodak_portra_endura',
    double exposureEv = 0,
    bool autoExposure = true,
    bool grain = true,
    bool halation = true,
  }) {
    final rgb = _rgba8ToFloatRgb(rgba, width, height);
    final pixels = calloc<Float>(rgb.length);
    pixels.asTypedList(rgb.length).setAll(0, rgb);
    final image = calloc<SpkImage>();
    image.ref
      ..data = pixels
      ..width = width
      ..height = height
      ..channels = 3;

    final wire = jsonEncode(
      params ?? {
        'film_stock': filmStock,
        'print_stock': printStock,
        'input_color_space': 'sRGB',
        'input_cctf_decoding': true,
        'output_color_space': 'sRGB',
        'output_cctf_encoding': true,
        'exposure_compensation_ev': exposureEv,
        'auto_exposure': autoExposure,
        'grain_active': grain,
        'halation_active': halation,
      },
    );
    final jsonPtr = wire.toNativeUtf8();
    final out = calloc<Pointer<Utf8>>();
    try {
      final session = _bindings.open(_engine, image, jsonPtr, out);
      _checkOut(out, session != nullptr, 'spk_open');
      if (session == nullptr) {
        throw StateError('spk_open 返回空会话：$lastError');
      }
      return FilmSession._(this, session, width, height);
    } finally {
      malloc.free(jsonPtr);
      malloc.free(pixels);
      calloc.free(image);
      calloc.free(out);
    }
  }

  void dispose() {
    if (_engine == nullptr) return;
    _bindings.engineDestroy(_engine);
    _engine = nullptr;
    _cached = null;
  }

  void _checkOut(Pointer<Pointer<Utf8>> out, bool ok, String what) {
    if (ok) {
      // 释放引擎给出的回执 JSON。
      final raw = out.value;
      if (raw != nullptr) _bindings.stringFree(raw);
      return;
    }
    final raw = out.value;
    final message = raw == nullptr ? lastError : raw.toDartString();
    if (raw != nullptr) _bindings.stringFree(raw);
    throw StateError('$what 失败：$message');
  }

  /// RGBA8（sRGB）→ float32 RGB。JPEG/PNG 解码出来就是这个顺序；
  /// alpha 不参与胶片模型（画面在暗房里是不透明负片）。
  static Float32List _rgba8ToFloatRgb(Uint8List rgba, int width, int height) {
    final n = width * height;
    final out = Float32List(n * 3);
    const inv = 1.0 / 255.0;
    for (var i = 0; i < n; i++) {
      final s = i * 4;
      final d = i * 3;
      out[d] = rgba[s] * inv;
      out[d + 1] = rgba[s + 1] * inv;
      out[d + 2] = rgba[s + 2] * inv;
    }
    return out;
  }
}

/// 一帧显影出来的 8 位 sRGB RGBA 像素（未预乘）。
///
/// 引擎原生给的是 16 位、带行对齐的缓冲；这里在 worker 里就压到 8 位并去
/// 掉行间距，主 isolate 只负责把它变成 `ui.Image`。
class RenderedPixels {
  RenderedPixels(this.pixels, this.width, this.height, this.elapsedMs);

  final Uint8List pixels;
  final int width;
  final int height;
  final int elapsedMs;
}

/// 一个已打开的显影会话。参数改动通过 [setParams] 增量下发。
class FilmSession {
  FilmSession._(this._engine, this._session, this.width, this.height);

  final SpektraEngine _engine;
  Pointer<Void> _session;
  final int width;
  final int height;

  bool get isOpen => _session != nullptr;

  /// 增量参数（JSON），返回引擎的 `{"invalidated": ..., "params": {...}}`。
  String setParams(Map<String, Object?> delta) {
    final json = jsonEncode(delta).toNativeUtf8();
    final out = calloc<Pointer<Utf8>>();
    try {
      final status = _engine._bindings.setParams(_session, json, out);
      if (status != spkOk) {
        throw StateError('spk_set_params 失败：${_engine.lastError}');
      }
      final raw = out.value;
      if (raw == nullptr) return '{}';
      try {
        return raw.toDartString();
      } finally {
        _engine._bindings.stringFree(raw);
      }
    } finally {
      malloc.free(json);
      calloc.free(out);
    }
  }

  /// 片门在画布上的位置，归一化 0..1，顺序是片子看到的四角
  /// `(s0,t0) (s1,t0) (s1,t1) (s0,t1)`；片边关着时返回 `{"valid":false}`。
  ///
  /// 有了它才能判断"某个印痕落在画面里还是落到了片边"：135 的片边在上下
  /// （齿孔），120 的在左右（片宽只有 61 mm、画面就要 56 mm），按画面比例
  /// 猜边界必然在其中一种画幅上判错。
  String overscanGeometryJson() {
    final out = calloc<Pointer<Utf8>>();
    try {
      final status = _engine._bindings.overscanGeometry(_session, out);
      if (status != spkOk) {
        throw StateError('spk_overscan_geometry 失败：${_engine.lastError}');
      }
      final raw = out.value;
      if (raw == nullptr) return '{"valid":false}';
      try {
        return raw.toDartString();
      } finally {
        _engine._bindings.stringFree(raw);
      }
    } finally {
      calloc.free(out);
    }
  }

  /// 按档位渲染：`live` 是拖动时的画布尺寸，`preview` 是停手后的中等尺寸，
  /// `full` 是这一帧的原始尺寸。返回的 `ui.Image` 由调用方释放。
  Future<ui.Image> render(String tier) async {
    final out = calloc<SpkResult>();
    final tierPtr = tier.toNativeUtf8();
    try {
      final status = _engine._bindings.render(_session, tierPtr, out);
      if (status != spkOk) {
        throw StateError('spk_render($tier) 失败：${_engine.lastError}');
      }
      return await _toImage(out.ref);
    } finally {
      _engine._bindings.resultFree(out);
      calloc.free(out);
      malloc.free(tierPtr);
    }
  }

  /// 与 [render] 同一条路径，但只回像素、不碰 `ui.Image`——worker isolate
  /// 里没有 UI 线程，解码图片必须回到主 isolate 做。
  Future<RenderedPixels> renderPixels(String tier) async {
    final out = calloc<SpkResult>();
    final tierPtr = tier.toNativeUtf8();
    final watch = Stopwatch()..start();
    try {
      final status = _engine._bindings.render(_session, tierPtr, out);
      if (status != spkOk) {
        throw StateError('spk_render($tier) 失败：${_engine.lastError}');
      }
      final result = out.ref;
      final w = result.width;
      final h = result.height;
      final stride = result.rowStridePx;
      if (result.rgba16 == nullptr || w == 0 || h == 0) {
        throw StateError('spk_render 返回空像素');
      }
      final out8 = _rgba16ToRgba8(result.rgba16, stride, w, h);
      return RenderedPixels(out8, w, h, watch.elapsedMilliseconds);
    } finally {
      _engine._bindings.resultFree(out);
      calloc.free(out);
      malloc.free(tierPtr);
    }
  }

  /// 16 位 RGBA（带行对齐 padding）→ 8 位紧排 RGBA。
  ///
  /// 两个容易踩的点：
  /// * `row_stride_px` 的单位是**像素**（`spk_engine.h` 原文 "Row pitch of
  ///   `rgba16`, in pixels"），按设备线性纹理对齐向上取整，不等于 width；
  /// * 指针是 `uint16_t*`，而着色器每像素写的是 **2 个 uint32**
  ///   （`R|G<<16` 与 `B|65535<<16`），所以在 uint16 视图里一像素正好是
  ///   `[R, G, B, 65535]` 四个槽位。按 `width*3` 或 `width*4` 硬算行首都会
  ///   让整幅图斜切。
  static Uint8List _rgba16ToRgba8(
    Pointer<Uint16> src,
    int stride,
    int w,
    int h,
  ) {
    final raw = src.asTypedList(stride * h * 4);
    final out = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      final rowStart = y * stride * 4;
      final dstStart = y * w * 4;
      for (var x = 0; x < w; x++) {
        final s = rowStart + x * 4;
        final d = dstStart + x * 4;
        // 右移 8 位：16 位 65535 → 255，正好是满量程。
        out[d] = raw[s] >> 8;
        out[d + 1] = raw[s + 1] >> 8;
        out[d + 2] = raw[s + 2] >> 8;
        out[d + 3] = 255;
      }
    }
    return out;
  }

  Future<ui.Image> _toImage(SpkResult result) {
    final w = result.width;
    final h = result.height;
    final stride = result.rowStridePx;
    if (result.rgba16 == nullptr || w == 0 || h == 0) {
      throw StateError('spk_render 返回空像素');
    }
    final src = result.rgba16.asTypedList(stride * h * 4);
    final out = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      final rowStart = y * stride * 4;
      final dstStart = y * w * 4;
      for (var x = 0; x < w; x++) {
        final s = rowStart + x * 4;
        final d = dstStart + x * 4;
        // 16 位归一化 → 8 位：右移 8 位等价于除以 257 取整，
        // 对 65535 正好回到 255。
        out[d] = src[s] >> 8;
        out[d + 1] = src[s + 1] >> 8;
        out[d + 2] = src[s + 2] >> 8;
        out[d + 3] = 255;
      }
    }
    return _decode(out, w, h);
  }

  static Future<ui.Image> _decode(Uint8List pixels, int w, int h) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      w,
      h,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  void dispose() {
    final s = _session;
    if (s == nullptr) return;
    _engine._bindings.sessionRelease(s);
    _session = nullptr;
  }
}

/// 引擎起不来时抛出的错误。
///
/// 页面直接显示 [message]：不带 Dart 的 `Bad state:` 前缀，也不带堆栈。
/// [resourcesDir] 留在对象上，写日志或做「复制诊断信息」时用。
class SpektraEngineException implements Exception {
  SpektraEngineException(this.message, {this.resourcesDir});

  final String message;
  final String? resourcesDir;

  @override
  String toString() => message;
}

/// 把 `assets/spektra/` 解到应用私有目录，返回引擎要的 `resources_dir`。
///
/// 引擎按文件名读常量表、profile 与 SPIR-V，不能从 APK 的 asset 流里读，
/// 所以首次启动要落盘。用版本戳避免每次冷启动都重写 24 MB。
Future<String> prepareResources() async {
  late final Directory root;
  late final String version;
  if (Platform.isMacOS) {
    // macOS 没有安卓的 SFTP 接收目录 MethodChannel。桌面版用用户目录下的
    // 应用缓存；Metal 引擎按文件名读资源，目录位置本身不影响像素结果。
    final home = Platform.environment['HOME'];
    if (home == null) throw StateError('无法获取用户目录');
    root = Directory('$home/.camimg/spektra');
    version = 'spk-2.4.2-macos-1';
  } else {
    final incoming = await SftpService().getIncomingDir();
    if (incoming == null) throw StateError('无法获取应用目录');
    root = Directory('${Directory(incoming).parent.path}/spektra');
    version = 'spk-2.4.2-android-1';
  }
  final stamp = File('${root.path}/.asset_version');
  if (await stamp.exists() && await stamp.readAsString() == version) {
    return root.path;
  }
  await root.create(recursive: true);

  final manifest = await AssetManifest.loadFromAssetBundle(rootBundle);
  final keys = manifest
      .listAssets()
      .where((k) => k.startsWith('assets/spektra/'))
      .toList();
  const prefix = 'assets/spektra/';
  for (final key in keys) {
    final rel = key.substring(prefix.length);
    final target = File('${root.path}/$rel');
    await target.parent.create(recursive: true);
    final data = await rootBundle.load(key);
    await target.writeAsBytes(
      data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      flush: false,
    );
  }
  await stamp.writeAsString(version);
  return root.path;
}
