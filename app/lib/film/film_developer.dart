/// 显影页的大脑：参数改动 → 下发给 worker → 收像素 → 换成 `ui.Image`。
///
/// 三档渲染的节奏是这一层的核心：
/// * 手指在滑杆上动 → 立刻发 `live`（小图，几十毫秒），画面跟手；
/// * 停手 [previewDelay] → 发 `preview`（中等图），看清细节；
/// * 导出时才发 `full`（原始尺寸）。
///
/// 每一帧都带自增 `generation`：迟到的旧帧直接丢掉，不会把用户已经改过的
/// 画面又盖回去。
library;

import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'film_catalog.dart';
import 'film_params.dart';
import 'film_settings.dart';
import 'film_worker.dart';

class FilmDeveloper extends ChangeNotifier {
  FilmDeveloper({this.previewDelay = const Duration(milliseconds: 260)});

  final Duration previewDelay;

  FilmWorker? _worker;
  FilmEngineInfo? _info;
  FilmCatalog? _catalog;
  FilmSettings? _settings;

  ui.Image? _image;
  ui.Image? _source;

  bool _busy = false;
  bool _opened = false;
  String? _error;
  int _generation = 0;
  Timer? _previewTimer;
  int _lastMs = 0;
  String _lastTier = '';

  /// 当前显示的显影结果。调用方不要 dispose 它，本对象负责换与放。
  ui.Image? get image => _image;

  /// 原始照片（对照用）。
  ui.Image? get source => _source;

  List<FilmParamField> get schema => _info?.schema ?? const [];
  FilmCatalog? get catalog => _catalog;
  FilmSettings? get settings => _settings;
  bool get busy => _busy;
  bool get opened => _opened;
  String? get error => _error;
  int get lastRenderMs => _lastMs;
  String get lastTier => _lastTier;

  /// 引擎启动（含 worker spawn）。返回 schema 字段数，失败时抛异常。
  Future<int> start() async {
    if (_info != null) return _info!.schema.length;
    try {
      _worker = await FilmWorker.start();
      _info = await _worker!.init();
      _catalog = await FilmCatalog.load();
      var settings = FilmSettings.fromSchema(_info!.schema);
      // 引擎默认把 `live` 档画到 1600 长边（2.6 MP）。软件光栅化下那是两秒
      // 多一帧，滑杆直接拖不动；800 是引擎允许的下限，也是拖动能跟手的尺寸，
      // 停手后 `preview` 档再补细节。
      if (_info!.schema.any((f) => f.name == 'preview_long_edge')) {
        settings = settings.withValue('preview_long_edge', 800);
      }
      // 颗粒种子默认 0 = 每渲染一次抽一批新的。那样预览与导出会是两张不同的
      // 照片，滑杆一动颗粒也在跳。这里钉死一个种子：同一组参数永远同一张。
      // （用户想换一批，面板里的「颗粒种子」自己改。）
      if (_info!.schema.any((f) => f.name == 'grain_seed')) {
        settings = settings.withValue('grain_seed', 1);
      }
      _settings = settings;
      _notify();
      return _info!.schema.length;
    } catch (e) {
      _error = '$e';
      _notify();
      rethrow;
    }
  }

  /// 打开一张照片。会立刻渲染一帧 `live`，界面不用等。
  Future<void> open(ui.Image photo) async {
    final worker = _worker;
    final settings = _settings;
    final catalog = _catalog;
    if (worker == null || settings == null || catalog == null) {
      throw StateError('引擎还没启动');
    }
    _busy = true;
    _error = null;
    _notify();

    final data = await photo.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (data == null) throw StateError('取不到照片像素');
    final rgba = data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);

    _source?.dispose();
    // 传进来的图由调用方持有（页面可能还要用），这里拿一份 clone 自己管：
    // 共享纹理、各自计数，谁先走都不会把对方的画面抽掉。
    _source = photo.clone();
    await worker.open(
      rgba: rgba,
      width: photo.width,
      height: photo.height,
      params: settings.wire(catalog),
    );
    _opened = true;
    _busy = false;
    _notify();
    await _render('live');
  }

  /// 改一个参数。`live` 字段立刻重画，其余等停手后一次算清。
  void set(String name, Object? value) {
    final settings = _settings;
    if (settings == null) return;
    final next = settings.withValue(name, value);
    _settings = next;
    _pushAndRender();
  }

  /// 换胶片（相纸自动跟到能印它的那一种）。
  void setFilm(String filmId) {
    final settings = _settings;
    final catalog = _catalog;
    if (settings == null || catalog == null) return;
    _settings = settings.withFilm(filmId, catalog).withValue('film_stock', filmId);
    _pushAndRender(forcePreview: true);
  }

  void setPrint(String printId) {
    final settings = _settings;
    final catalog = _catalog;
    if (settings == null || catalog == null) return;
    _settings = settings.withPrint(printId, catalog);
    _pushAndRender(forcePreview: true);
  }

  /// 一次改多个值（切预设、重置某栏、日期后背一键填今天）。
  void patch(Map<String, Object?> delta) {
    final settings = _settings;
    if (settings == null) return;
    _settings = settings.withValues(delta);
    _pushAndRender(forcePreview: true);
  }

  /// 某一栏的字段。
  List<FilmParamField> fieldsOf(FilmPanel panel) => [
    for (final f in schema)
      if (f.panel == panel) f,
  ];

  /// 把画面居中裁到画幅的片门比例。
  ///
  /// 引擎不替你裁：`spk_render` 会核对「画面长边÷短边」与「片门长边÷短边」
  /// 是否在 ±5% 内，不符就直接报错。所以选画幅、以及打开片边的瞬间都必须
  /// 先把这一步做掉，否则用户看到的是"开了片边就报错"。
  ///
  /// 每次都从整幅重新裁（而不是在已有裁切上继续收），这样 135 → 6×6 → 135
  /// 来回切不会越切越小。
  void cropToGate(String format, {required int width, required int height}) {
    if (width <= 0 || height <= 0) return;
    final target = gateAspect(format);
    if (target == null) return;
    final crop = cropToAspect(width / height, target);
    patch({
      'geometry_crop_x': crop.x,
      'geometry_crop_y': crop.y,
      'geometry_crop_w': crop.w,
      'geometry_crop_h': crop.h,
    });
  }

  /// 只对 135 有效的日期摆放参数。
  ///
  /// 引擎把 120 的日期一律印在画面旁的片边上（`overscan.cpp` 原话："in the
  /// film margin beside the frame on 120 (645 to 6x9), where a medium format
  /// back printed it"），这条路径上 `placement` / `corner` / `inset_x` /
  /// `inset_y` 一个都不读。所以要按画幅把它们置灰，否则用户会以为开关坏了。
  static const _date135Only = {
    'date_imprint_placement',
    'date_imprint_corner',
    'date_imprint_inset_x',
    'date_imprint_inset_y',
  };

  /// 当前画幅的日期后背能干什么（片边关着时日期走"画面里"那条路）。
  DateImprintSupport get dateSupport {
    final s = _settings;
    if (s == null || !s.flag('overscan_active')) {
      return DateImprintSupport.placement;
    }
    return dateImprintSupport(s.text('overscan_format'));
  }

  bool _dateIsMarginOnly(String name) =>
      _date135Only.contains(name) && dateSupport == DateImprintSupport.marginOnly;

  /// 父参数当前是否等于"关"（布尔关、或文本枚举还空着）。
  bool _parentOff(String parent) {
    final settings = _settings;
    if (settings == null) return false;
    final field = schema.firstWhere(
      (f) => f.name == parent,
      orElse: () => FilmParamField(
        name: parent,
        path: parent,
        type: FilmFieldType.boolean,
        layer: 'shoot',
        live: false,
      ),
    );
    if (field.type == FilmFieldType.boolean) return !settings.flag(parent);
    // 文本枚举：空串表示"不指定"。
    return settings.text(parent).isEmpty;
  }

  /// 子参数是否失效（界面要置灰并说明原因）。
  ///
  /// 顺序是"先说没打开，再说画幅不支持"：日期后背都没开时说"120 只印帧旁"
  /// 会让人以为已经有什么被限制了。
  bool isInactive(String name) {
    // 全景画幅根本没有日期后背：开关本身就该灰，免得用户拖了半天没反应。
    if (name == 'date_imprint_active' &&
        dateSupport == DateImprintSupport.none) {
      return true;
    }
    final parent = dependsOf(name);
    if (parent != null && _parentOff(parent)) return true;
    return _dateIsMarginOnly(name);
  }

  /// 置灰时给的理由（拿父参数的当前中文名说话）。
  String? inactiveReason(String name) {
    if (name == 'date_imprint_active' &&
        dateSupport == DateImprintSupport.none) {
      return '这个画幅没有日期后背';
    }
    final parent = dependsOf(name);
    if (parent != null && _parentOff(parent)) {
      return '需要先打开「${labelOf(parent)}」';
    }
    if (_dateIsMarginOnly(name)) {
      return '120 画幅的日期只印在画面旁（中画幅后背就是这样）';
    }
    return null;
  }

  void _pushAndRender({bool forcePreview = false}) {
    final worker = _worker;
    final settings = _settings;
    final catalog = _catalog;
    if (worker == null || settings == null || catalog == null || !_opened) {
      _notify();
      return;
    }
    _generation++;
    final gen = _generation;
    unawaited(worker.setParams(settings.wire(catalog)));
    unawaited(_render('live', gen: gen));

    _previewTimer?.cancel();
    if (forcePreview) {
      unawaited(_render('preview', gen: gen));
      return;
    }
    _previewTimer = Timer(previewDelay, () {
      if (gen == _generation) unawaited(_render('preview', gen: gen));
    });
  }

  Future<void> _render(String tier, {int? gen}) async {
    final worker = _worker;
    if (worker == null) return;
    final myGen = gen ?? ++_generation;
    _busy = true;
    _notify();
    try {
      final frame = await worker.render(tier, myGen);
      if (frame == null || myGen < _generation) return;
      final image = await _decode(frame.pixels, frame.width, frame.height);
      _image?.dispose();
      _image = image;
      _lastMs = frame.elapsedMs;
      _lastTier = tier;
      _error = null;
    } catch (e) {
      _error = '$e';
    } finally {
      if (myGen >= _generation) _busy = false;
      _notify();
    }
  }

  /// 导出用：拿一帧原始尺寸的像素。调用前先把参数推给引擎（调用方已经
  /// 通过 [set] 推过，这里只负责渲染）。返回的 `ui.Image` 由调用方释放。
  Future<ui.Image> renderFull() async {
    final worker = _worker;
    if (worker == null) throw StateError('引擎还没启动');
    final gen = ++_generation;
    final frame = await worker.render('full', gen);
    if (frame == null) throw StateError('导出渲染被更新的请求顶掉了');
    return _decode(frame.pixels, frame.width, frame.height);
  }

  // ---------------------------------------------------------------------------
  // 胶片小样
  // ---------------------------------------------------------------------------

  bool _thumbReady = false;

  /// 缩略图源交给 worker 了没有；没交之前卡片只能显示色块。
  bool get thumbReady => _thumbReady;

  /// 把源图缩到 [edge] 长边交给 worker 缓存，供 [renderStockThumb] 反复使用。
  ///
  /// 缩到 384 而不是直接喂原图：卡片 104dp，3 倍密度要 312px，384 还有余量；
  /// 用 24 MP 的原图会让每支胶片都从千万像素降采样一次，白等几百毫秒乘二十几。
  /// 再往上加没有意义——一张小样的像素数直接等于它占 worker 的时间。
  Future<void> prepareThumbSource(ui.Image photo, {int edge = 384}) async {
    final worker = _worker;
    if (worker == null) return;
    final longEdge = math.max(photo.width, photo.height);
    final scale = longEdge > edge ? edge / longEdge : 1.0;
    final w = math.max(1, (photo.width * scale).round());
    final h = math.max(1, (photo.height * scale).round());

    ui.Image small = photo;
    var owns = false;
    if (scale < 1.0) {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawImageRect(
        photo,
        ui.Rect.fromLTWH(0, 0, photo.width.toDouble(), photo.height.toDouble()),
        ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        ui.Paint()..filterQuality = ui.FilterQuality.medium,
      );
      final picture = recorder.endRecording();
      try {
        small = await picture.toImage(w, h);
      } finally {
        picture.dispose();
      }
      owns = true;
    }
    try {
      final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return;
      // `TransferableTypedData.fromList` 可能把这块内存带走，而这块来自
      // `ByteData` 的 buffer（还带着 offset），复制一份最稳。
      final rgba = Uint8List.fromList(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
      );
      await worker.prepareThumbSource(rgba: rgba, width: w, height: h);
      _thumbReady = true;
    } finally {
      if (owns) small.dispose();
    }
  }

  /// 渲一支胶片的中性小样。返回的 `ui.Image` 由调用方释放。
  ///
  /// **不碰主会话**：worker 每次开一个临时显影会话（见 [FilmWorker.thumb]），
  /// 所以用户正在调的那支胶片、他那套参数、主预览那一帧都不受影响。
  ///
  /// 参数是**中性配方**——引擎 schema 的默认值 + 目标胶片（相纸跟着它走），
  /// 用户的曝光、曲线、HSL、颗粒强度、片边、日期一概不带。卡片要回答的是
  /// 「这支胶片是什么样」，所以换个滑杆这二十几张都不用重算。
  Future<ui.Image?> renderStockThumb(String stock) async {
    final worker = _worker;
    final catalog = _catalog;
    final info = _info;
    if (worker == null || catalog == null || info == null || !_thumbReady) {
      return null;
    }
    var neutral = FilmSettings.fromSchema(info.schema);
    if (info.schema.any((f) => f.name == 'preview_long_edge')) {
      neutral = neutral.withValue('preview_long_edge', 800);
    }
    if (info.schema.any((f) => f.name == 'grain_seed')) {
      neutral = neutral.withValue('grain_seed', 1);
    }
    neutral = neutral.withFilm(stock, catalog);
    final frame = await worker.thumb(neutral.wire(catalog));
    if (frame == null) return null;
    return _decode(frame.pixels, frame.width, frame.height);
  }

  static Future<ui.Image> _decode(Uint8List pixels, int w, int h) {    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      w,
      h,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  void _notify() {
    if (!hasListeners) return;
    notifyListeners();
  }

  @override
  void dispose() {
    _previewTimer?.cancel();
    _image?.dispose();
    _image = null;
    _source?.dispose();
    _source = null;
    final worker = _worker;
    _worker = null;
    if (worker != null) unawaited(worker.dispose());
    super.dispose();
  }
}
