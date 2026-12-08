import 'dart:async';
import 'dart:ui' as ui;

import 'package:camimg/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../frame/brand_marks.dart';
import '../frame/builtin_templates.dart';
import '../frame/frame_codec.dart';
import '../frame/frame_renderer.dart';
import '../frame/frame_presets.dart';
import '../frame/frame_share_code.dart';
import '../frame/frame_store.dart';
import '../frame/frame_template.dart';
import '../frame/frame_undo.dart';
import '../frame/logo_store.dart';
import '../models/photo.dart';
import '../raw/exif_reader.dart';
import '../adjust/edit_renderer.dart';
import '../services/edit_store.dart';
import '../services/export_meta_store.dart';
import '../services/file_picker_service.dart';
import '../widgets/hint_line.dart';
import '../widgets/inline_toast.dart';
import '../widgets/pinch_tap_guard.dart';
import '../widgets/swipe_turn.dart';
import '../widgets/text_edit_sheet.dart';
import 'frame_gallery_page.dart';
import 'frame_preview_page.dart';
import 'frame_studio_page.dart';

/// 相框页的返回值。
///
/// [enabled] 单独拎出来，是因为「无相框」和「空模板 id」在导出侧含义不同：
/// 前者是用户明确不要框，后者只是还没选过、要走兜底。
class FrameSelection {
  final bool enabled;
  final String templateId;
  final FrameAdjust adjust;
  final String custom;

  /// 逐张指定的模板：`照片路径 → 模板 id`。只装「和整批不同的那几张」。
  final Map<String, String> overrides;

  const FrameSelection({
    this.enabled = true,
    required this.templateId,
    this.adjust = FrameAdjust.none,
    this.custom = '',
    this.overrides = const {},
  });
}

/// 水印相框页：全屏所见即所得。
///
/// 这一页取代了原来的「选择页 + 微调页」两段式：照片占满屏幕，底部一条
/// 横向模板条（缩略图是**当前照片套这套模板**真实渲染的），选中后下方
/// 只出现这套模板真正支持的东西——内容勾选、留白、字号、署名。
///
/// 渲染仍然全部走 [FrameCompositor]，与导出用的是同一条链路，所以「预览
/// 什么样，成片就什么样」不是靠对齐参数凑出来的。
class FramePage extends StatefulWidget {
  const FramePage({super.key, required this.photos});

  /// 首张用于预览；多张表示批量套用（按钮上会显示张数）。
  final List<Photo> photos;

  @override
  State<FramePage> createState() => _FramePageState();
}

class _FramePageState extends State<FramePage> {
  /// 模板条一行能放下的条目（含「无相框」「自动」）。
  List<_FrameEntry> _entries = const [];

  /// 「自动」那一格用的模板（按 EXIF 品牌挑出来的那套）。
  FrameTemplate? _autoTemplate;

  final Map<String, ui.Image> _thumbs = {};
  ui.Image? _preview;
  ui.Image? _source;

  /// 预览区的双指缩放。换模板 / 换照片时归位（见 [_resetZoom]）。
  ///
  /// 为什么不留在「放大 3 倍」的状态跨模板：换一套版式后画面完全变了，用户
  /// 看到的是新图的一小块，第一反应是「预览坏了」而不是「我还缩着」。
  final TransformationController _zoom = TransformationController();

  /// 捏合与单击的仲裁：捏合松手那一下不该被当成「点开全屏预览」。
  final PinchTapGuard _pinch = PinchTapGuard();

  /// 左右滑动换模板。缩放归 1 时才受理（放大后横拖是看图边角）。
  ///
  /// 为什么不用 `GestureDetector` 的 onHorizontalDragEnd：预览区里套着
  /// `InteractiveViewer`，它内部的 scale 识别器单指也能接受手势、会先赢下
  /// 竞技场，外层 drag 收不到。走 `Listener` 的原始指针事件不受仲裁影响。
  final SwipeTracker _swipe = SwipeTracker();

  /// 跟手位移（逻辑像素）。用 ValueNotifier 而不是 setState：拖动时每帧都
  /// 在变，走 setState 会把整页（含模板条、参数区）一起重建。
  final ValueNotifier<double> _swipeDx = ValueNotifier<double>(0);

  /// 拖动中要切到的那一套叫什么，显示在预览区上沿。
  final ValueNotifier<String?> _swipeLabel = ValueNotifier<String?>(null);

  FrameVars _baseVars = FrameVars.empty;
  FrameAdjust _adjust = FrameAdjust.none;
  String _custom = '';

  /// 整批用的模板。没单独设置过的照片都跟它走。
  String _globalId = kNoFrameId;

  /// 当前视图里模板条要高亮的那一格。
  ///
  /// 整批视图 = [_globalId]；单张视图 = 那张的单独设置（没设过就是
  /// [_globalId]）。单独拎出来是因为「条上选中谁」和「整批默认是谁」是两件
  /// 事——不分开的话，改一张就会把整批默认也改掉。
  String _selectedId = kNoFrameId;

  /// 逐张指定的模板：`照片路径 → 模板 id`。
  final Map<String, String> _overrides = {};

  /// 是否处在「整批」视图。false 时模板条只改当前这一张。
  bool _batchView = true;

  /// 当前预览的是第几张（整批视图固定看第一张）。
  int _photoIndex = 0;

  /// 照片行的缩略图，按需渲染（RAW 也走同一条渲染链，所以不能直接
  /// `Image.file`）。最多留 [_thumbCacheLimit] 张，超了按最早淘汰。
  final Map<int, ui.Image> _photoThumbs = {};
  final Set<int> _thumbBusy = {};
  static const int _thumbCacheLimit = 24;

  /// 换照片时要重建变量表，作者 / 版权得留着。
  String _author = '';
  String _copyright = '';

  /// 参数预设（模板 + 参数 + 署名）。进页面读一次，改动后就地更新。
  List<FramePreset> _presets = const [];

  bool _loading = true;
  String? _error;

  /// 变量表是否全空（截图、社交平台转存的图没有 EXIF）。
  bool _hasExif = true;

  /// 合成结果的竞态令牌：改一次参数、上一轮还没跑完就作废。
  int _token = 0;
  Timer? _debounce;

  /// 页内提示条（见 [InlineToastBar]）。不用 SnackBar：它的自动关闭计时
  /// 依赖 ScaffoldMessenger 的内部状态，实测有不走的情况，而提示条一旦
  /// 赖着不走，用户没法自救。自己拿 Timer 管，到点必走。
  String? _toastText;
  Timer? _toastTimer;
  int _toastSeq = 0;

  /// 「保存为预设」对话框的输入框。
  ///
  /// 生命周期必须跟着 State：曾经在 `showDialog` 返回后立刻 dispose，对话框
  /// 还在做退场动画、`EditableText` 还挂着监听，debug 包里直接抛断言红屏。
  late final TextEditingController _presetNameCtrl = TextEditingController();

  /// 模板条的滚动控制：进页面时把当前选中那格滚到可见处。
  final ScrollController _stripCtrl = ScrollController();

  /// 撤销栈：只存「模板 + adjust + 署名」三样，画布重算比存图便宜得多。
  final List<_FrameSnap> _history = [];

  /// 本批照片的标识（见 [frameBatchSignature]）。
  ///
  /// 撤销栈要落盘，落盘就得知道「这些步属于哪批照片」——否则今天这批的
  /// 撤销会退到上一批的版式，用户看到版式突然变了会以为程序错了。
  late final String _batchSig =
      frameBatchSignature([for (final p in widget.photos) p.path]);

  /// 落盘防抖。记一步就写整份文件太浪费——拖一次滑杆虽然 900ms 才记一步，
  /// 但中间「选模板 → 调留白 → 关变量」可能连着来。
  Timer? _undoSave;

  /// 上一次记栈的操作键与时间，用来把「拖一次滑杆的几十次回调」并成一步。
  String? _lastKey;
  DateTime _lastAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 预览用的是哪一张：整批视图固定看第一张，单张视图看选中的那张。
  int get _previewIndex => _batchView ? 0 : _photoIndex;

  Photo get _photo => widget.photos[_previewIndex];

  /// 这张照片最终会用哪套模板（单独设置优先）。
  String _effectiveId(int index) {
    if (index < 0 || index >= widget.photos.length) return _globalId;
    final path = widget.photos[index].path;
    final override = _overrides[path];
    if (override == null || override.isEmpty) return _globalId;
    return override;
  }

  bool _hasOverride(int index) =>
      index >= 0 &&
      index < widget.photos.length &&
      (_overrides[widget.photos[index].path]?.isNotEmpty ?? false);

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _toastTimer?.cancel();
    _undoSave?.cancel();
    _token++;
    _stripCtrl.dispose();
    _presetNameCtrl.dispose();
    for (final img in _thumbs.values) {
      img.dispose();
    }
    _thumbs.clear();
    for (final img in _photoThumbs.values) {
      img.dispose();
    }
    _photoThumbs.clear();
    _preview?.dispose();
    _source?.dispose();
    _zoom.dispose();
    _swipeDx.dispose();
    _swipeLabel.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    try {
      final store = FrameStore.instance;
      final prefs = await store.load();
      final templates = await store.all();
      final exif = await ExifReader.read(_photo.path);
      final meta = await ExportMetaStore.instance.load();
      final record = await EditStore.instance.load(_photo.path);

      final vars = FrameVars.fromExif(
        exif,
        fileName: _photo.fileName,
        author: meta.author,
        copyright: meta.copyright,
        custom: prefs.custom,
      );
      final hasExif = _hasExifData(vars);

      final auto = await store.autoPick(exif);
      final presets = await FramePresetStore.instance.all();

      final source = await EditRenderer.render(
        photo: _photo,
        doc: record.doc,
        maxDim: 900,
        fullRawPreview: true,
      );

      if (!mounted) {
        source.dispose();
        return;
      }

      var selected = prefs.templateId.isEmpty
          ? (prefs.autoMatch ? kAutoFrameId : BuiltinFrames.fallbackId)
          : prefs.templateId;
      final ids = {for (final e in _buildEntries(templates)) e.id};
      if (!ids.contains(selected)) {
        selected = kNoFrameId;
      }
      // 逐张设置只捡本批里的照片：别批的路径留着没坏处，但在这页永远用不上，
      // 进来就清掉更省心。认不出的模板 id 也一并丢掉（模板可能已被删）。
      final mine = <String, String>{};
      for (final photo in widget.photos) {
        final v = prefs.overrides[photo.path];
        if (v == null || v.isEmpty) continue;
        if (v == kNoFrameId || ids.contains(v)) mine[photo.path] = v;
      }

      setState(() {
        _autoTemplate = auto;
        _entries = _buildEntries(templates);
        _source = source;
        _baseVars = vars;
        _hasExif = hasExif;
        _adjust = prefs.adjust;
        _custom = prefs.custom;
        _author = meta.author;
        _copyright = meta.copyright;
        _globalId = selected;
        _selectedId = selected;
        _presets = presets;
        _overrides
          ..clear()
          ..addAll(mine);
        _loading = false;
      });
      _scrollStripToSelected();
      await _restoreHistory(ids);
      await _composeAll();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '预览生成失败：$e';
        });
      }
    }
  }

  FrameVars get _vars => _baseVars.without(_adjust.hidden);

  /// 模板条 = 无相框 + 自动 + 全部模板（内置在前，我的在后）。
  /// 把选中那格滚进可视区（每格 60 宽 + 10 间距）。
  ///
  /// 用索引算偏移而不是 `Scrollable.ensureVisible`：横向 ListView 里排在
  /// 屏幕外的那格根本没构建，拿不到 context，等也等不来。
  void _scrollStripToSelected() {
    final index = _entries.indexWhere((e) => e.id == _selectedId);
    if (index < 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_stripCtrl.hasClients) return;
      final target =
          (index * 70.0 - 90).clamp(0.0, _stripCtrl.position.maxScrollExtent);
      _stripCtrl.animateTo(target,
          duration: const Duration(milliseconds: 240), curve: Curves.easeOut);
    });
  }

  List<_FrameEntry> _buildEntries(List<FrameTemplate> templates) => [
        const _FrameEntry(id: kNoFrameId, label: '无相框', template: null),
        _FrameEntry(
            id: kAutoFrameId, label: '自动', template: _autoTemplate),
        for (final t in templates)
          _FrameEntry(id: t.id, label: t.name, template: t),
      ];

  _FrameEntry? get _selected {
    for (final e in _entries) {
      if (e.id == _selectedId) return e;
    }
    return null;
  }

  FrameTemplate? get _selectedTemplate => _selected?.template;

  /// 缩略图 + 大图一起重算。只在进页面、换模板、松手后调用。
  Future<void> _composeAll() async {
    final source = _source;
    if (source == null) return;
    final token = ++_token;
    final vars = _vars;
    final adjust = _adjust;

    for (final entry in _entries) {
      final template = entry.template;
      if (!mounted || token != _token) return;
      if (template == null) continue;
      final img = await FrameCompositor.compose(
        photo: source,
        template: template,
        vars: vars,
        adjust: adjust,
      );
      if (!mounted || token != _token) {
        img.dispose();
        return;
      }
      final old = _thumbs[entry.id];
      setState(() => _thumbs[entry.id] = img);
      old?.dispose();
    }
    if (!mounted || token != _token) return;
    await _composePreview(token);
  }

  /// 只重大图。拖滑杆时走这条（缩略图等松手再补）。
  Future<void> _composePreview([int? parentToken]) async {
    final source = _source;
    final token = parentToken ?? ++_token;
    final template = _selectedTemplate;
    if (source == null) return;
    if (template == null) {
      if (!mounted || token != _token) return;
      final old = _preview;
      setState(() => _preview = null);
      WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
      return;
    }
    final img = await FrameCompositor.compose(
      photo: source,
      template: template,
      vars: _vars,
      adjust: _adjust,
    );
    if (!mounted || token != _token) {
      img.dispose();
      return;
    }
    final old = _preview;
    setState(() => _preview = img);
    WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
  }

  void _schedulePreview() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 90), _composePreview);
  }

  void _scheduleFull() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 320), _composeAll);
  }

  /// 改之前先留一份现场。
  ///
  /// `key` 用来合并：滑杆拖一秒会回调几十遍，每遍都记的话「撤销」按十次才
  /// 退回一格，用户会以为按钮坏了。同一个 key 在 [window] 内只记第一次。
  void _remember(String key, {Duration window = const Duration(milliseconds: 900)}) {
    final now = DateTime.now();
    final same = key == _lastKey && now.difference(_lastAt) < window;
    _lastKey = key;
    _lastAt = now;
    if (same) return;
    _history.add(_FrameSnap(
      globalId: _globalId,
      selectedId: _selectedId,
      adjust: _adjust,
      custom: _custom,
      overrides: Map.of(_overrides),
      batchView: _batchView,
      photoIndex: _photoIndex,
    ));
    if (_history.length > 30) _history.removeAt(0);
    _scheduleUndoSave();
  }

  /// 把内存栈写进 `files/frame_undo.json`（防抖 400ms）。
  ///
  /// 只写参数：一条几十到几百字节，一次二十张的批量也就几十 KB。写失败不
  /// 影响任何东西——本会话的撤销照样能用，只是退出后回到没有历史。
  void _scheduleUndoSave() {
    _undoSave?.cancel();
    _undoSave = Timer(const Duration(milliseconds: 400), () {
      FrameUndoStore.instance.save(_batchSig, [
        for (final s in _history)
          FrameUndoEntry(
            globalId: s.globalId,
            selectedId: s.selectedId,
            adjust: s.adjust,
            custom: s.custom,
            overrides: s.overrides,
            batchView: s.batchView,
            photoIndex: s.photoIndex,
          ),
      ]);
    });
  }

  /// 读回上一次会话的撤销栈。
  ///
  /// 三道过滤，少一道就会让「撤销」显得像在乱跳：
  /// ① 签名不同就不是同一批照片，直接不要（见 [_batchSig]）；
  /// ② 逐张设置里认不出的模板 id 丢掉——那套模板可能已经被删了；
  /// ③ 页码夹回合法区间，照片被删过时不会越界。
  Future<void> _restoreHistory(Set<String> ids) async {
    try {
      final saved = await FrameUndoStore.instance.load(_batchSig);
      if (saved.isEmpty || !mounted) return;
      final restored = <_FrameSnap>[];
      for (final e in saved) {
        final overrides = <String, String>{};
        e.overrides.forEach((path, id) {
          if (id == kNoFrameId || ids.contains(id)) overrides[path] = id;
        });
        restored.add(_FrameSnap(
          globalId: e.globalId,
          selectedId: e.selectedId,
          adjust: e.adjust,
          custom: e.custom,
          overrides: overrides,
          batchView: e.batchView,
          photoIndex: e.photoIndex.clamp(0, widget.photos.length - 1),
        ));
      }
      if (!mounted) return;
      setState(() {
        _history
          ..clear()
          ..addAll(restored);
      });
    } catch (e) {
      // 历史读不回来只是少了撤销，不该让整页报错。
      debugPrint('[undo] restore failed: $e');
    }
  }

  void _undo() {
    if (_history.isEmpty) return;
    final snap = _history.removeLast();
    final reload = snap.batchView ? _photoIndex != 0 : _photoIndex != snap.photoIndex;
    setState(() {
      _globalId = snap.globalId;
      _selectedId = snap.selectedId;
      _adjust = snap.adjust;
      _custom = snap.custom;
      _baseVars = FrameVars({..._baseVars.values, 'custom': snap.custom.trim()});
      _overrides
        ..clear()
        ..addAll(snap.overrides);
      _batchView = snap.batchView;
      _photoIndex = snap.photoIndex;
      _lastKey = null;
    });
    // 磁盘上那份也要跟着变短：否则退出再进来，撤销会退回到「已经撤销过的
    // 那一步」，等于这一步白按。
    _scheduleUndoSave();
    if (reload) {
      _loadPhoto(snap.photoIndex);
      return;
    }
    _scrollStripToSelected();
    _scheduleFull();
  }

  /// 把 [id] 用在当前视图上：整批视图改全局，单张视图只改这一张。
  ///
  /// 导入 / 编辑 / 删除模板之后也要走这里——否则「在单张视图里导入一套新模板」
  /// 会把整批默认偷偷换掉。
  void _applySelection(String id) {
    // 换了一套版式，画面整个变了：先把缩放归位，否则看到的是新图的一小块。
    _resetZoom();
    _selectedId = id;
    if (_batchView) {
      _globalId = id;
      return;
    }
    final path = _photo.path;
    if (id == _globalId) {
      // 选回和整批一样的，就没必要再单独记一条。
      _overrides.remove(path);
    } else {
      _overrides[path] = id;
    }
  }

  void _select(String id) {
    if (id == _selectedId) return;
    _remember('tpl');
    setState(() => _applySelection(id));
    _scheduleFull();
  }

  /// 预览区左右滑动：在模板条的顺序里走一格。
  ///
  /// 和点模板条走的是同一条 [_applySelection]，所以「滑到哪套就是实际用哪套」
  /// ——整批视图改整批默认，单张视图只改这一张，导出读的也是同一份设置。
  void _stepTemplate(SwipeTurn turn) {
    if (turn == SwipeTurn.none) return;
    final i = _entries.indexWhere((e) => e.id == _selectedId);
    if (i < 0) return;
    final target = i + (turn == SwipeTurn.next ? 1 : -1);
    if (target < 0 || target >= _entries.length) {
      // 到头了就明说。静默不动作会被当成「滑动没反应」，用户会一直拨。
      _toast(turn == SwipeTurn.next ? '已经是最后一套相框' : '已经是第一套相框');
      return;
    }
    final id = _entries[target].id;
    if (id == _selectedId) return;
    _applyIndex(target);
  }

  /// 把第 [index] 格真的用上。
  ///
  /// 预览区横滑、全屏页翻页都走这里——两边都是「滑到哪套就用哪套」，
  /// 只是手势位置不同。
  void _applyIndex(int index) {
    if (index < 0 || index >= _entries.length) return;
    final id = _entries[index].id;
    if (id == _selectedId) return;
    // 与点模板条同一个 key：连拨几套会并成一步撤销，撤销一次回到拨之前。
    _remember('tpl');
    setState(() => _applySelection(id));
    _scrollStripToSelected();
    // 只重算大图。模板条上的缩略图是「每套模板各自的样子」，与选中无关，
    // 走 [_scheduleFull] 会白算二十多张。
    _schedulePreview();
  }

  /// 拖动中要切到的那一套叫什么。到头也返回一句，别让手势看起来失效。
  String? _swipeTargetLabel(SwipeTurn turn) {
    if (turn == SwipeTurn.none) return null;
    final i = _entries.indexWhere((e) => e.id == _selectedId);
    if (i < 0) return null;
    final target = i + (turn == SwipeTurn.next ? 1 : -1);
    if (target < 0) return '已经是第一套';
    if (target >= _entries.length) return '已经是最后一套';
    return _entries[target].label;
  }

  /// 放大后横拖是看画面边角，不是换模板。
  bool get _zoomed => _zoom.value.getMaxScaleOnAxis() > 1.001;

  void _onStageDown(PointerDownEvent e) {
    _pinch.down(e);
    if (_pinch.pointers > 1) {
      // 第二根手指落下＝在捏合：横滑作废，画面立刻回位。
      _cancelSwipe();
      return;
    }
    if (_zoomed) return;
    _swipe.begin(e.pointer, e.position);
  }

  void _onStageMove(PointerMoveEvent e) {
    if (!_swipe.move(e.pointer, e.position, e.timeStamp)) return;
    // 跟手只走三成：整图跟着手指移动一整个位移，松手时的回弹幅度会有半个
    // 屏宽那么夸张；三成足够让「拨过去了」这个动作被看见，又不至于把画面
    // 甩出可视区。上限 64 是逻辑像素，与预览区宽度无关，窄屏也够用。
    _swipeDx.value = (_swipe.dx * 0.32).clamp(-64.0, 64.0);
    _swipeLabel.value =
        _swipeTargetLabel(_swipe.dx < 0 ? SwipeTurn.next : SwipeTurn.prev);
  }

  void _onStageUp(PointerUpEvent e) {
    _pinch.up(e);
    final turn = _swipe.end(e.timeStamp);
    _settleSwipe();
    _stepTemplate(turn);
  }

  void _onStageCancel(PointerCancelEvent e) {
    _pinch.cancel(e);
    _cancelSwipe();
  }

  void _cancelSwipe() {
    _swipe.cancel();
    _settleSwipe();
  }

  void _settleSwipe() {
    _swipeDx.value = 0;
    _swipeLabel.value = null;
  }

  /// 切到「整批」视图：模板条改的是整批默认值。
  Future<void> _selectBatch() async {
    if (_batchView) return;
    _remember('photo');
    final reload = _previewIndex != 0;
    setState(() {
      _batchView = true;
      _selectedId = _globalId;
    });
    _photoIndex = 0;
    if (reload) {
      await _loadPhoto(0);
    } else {
      _scrollStripToSelected();
      _scheduleFull();
    }
  }

  /// 切到某一张：模板条只改这一张。
  Future<void> _selectPhoto(int index) async {
    if (!_batchView && _photoIndex == index) return;
    _remember('photo');
    final reload = _previewIndex != index;
    setState(() {
      _batchView = false;
      _photoIndex = index;
      _selectedId = _effectiveId(index);
    });
    if (reload) {
      await _loadPhoto(index);
    } else {
      _scrollStripToSelected();
      _scheduleFull();
    }
  }

  /// 换预览的照片：EXIF、编辑记录、渲染后的底图都得跟着换。
  ///
  /// 不缓存渲染结果：900px 的底图一张几 MB，批量二十张全留着会顶到内存上限，
  /// 而重渲一次 JPEG 只要几十毫秒、RAW 也就一两百毫秒。
  Future<void> _loadPhoto(int index) async {
    if (index < 0 || index >= widget.photos.length) return;
    // 换了照片，缩放跟着归位（理由同 [_applySelection]）。
    _resetZoom();
    final token = ++_token;
    final photo = widget.photos[index];
    try {
      final exif = await ExifReader.read(photo.path);
      final record = await EditStore.instance.load(photo.path);
      final vars = FrameVars.fromExif(
        exif,
        fileName: photo.fileName,
        author: _author,
        copyright: _copyright,
        custom: _custom,
      );
      final src = await EditRenderer.render(
        photo: photo,
        doc: record.doc,
        maxDim: 900,
        fullRawPreview: true,
      );
      if (!mounted || token != _token) {
        src.dispose();
        return;
      }
      final old = _source;
      setState(() {
        _source = src;
        _photoIndex = index;
        _baseVars = vars;
        _hasExif = _hasExifData(vars);
      });
      WidgetsBinding.instance.addPostFrameCallback((_) => old?.dispose());
      _scrollStripToSelected();
      // 先出大图再补缩略图：换照片时那 19 张模板缩略图要重算一遍，
      // 等它们跑完才更新预览会让人觉得「点了没反应」。
      await _composePreview(token);
      await _composeAll();
    } catch (e) {
      if (mounted) _toast('这张预览不了：$e');
    }
  }

  static bool _hasExifData(FrameVars vars) =>
      vars['model'].isNotEmpty ||
      vars['lens'].isNotEmpty ||
      vars['aperture'].isNotEmpty ||
      vars['date'].isNotEmpty;

  void _setAdjust(FrameAdjust next, {bool heavy = false, String key = 'adjust'}) {
    _remember(key);
    setState(() => _adjust = next);
    heavy ? _scheduleFull() : _schedulePreview();
  }

  void _toggleGroup(String label, List<String> keys) {
    final hidden = [..._adjust.hidden];
    final allHidden = keys.every(hidden.contains);
    if (allHidden) {
      hidden.removeWhere(keys.contains);
    } else {
      for (final k in keys) {
        if (!hidden.contains(k)) hidden.add(k);
      }
    }
    _setAdjust(_adjust.copyWith(hidden: hidden), heavy: true, key: 'vars');
  }

  void _onCustomChanged(String value) {
    _remember('custom', window: const Duration(milliseconds: 1800));
    _custom = value;
    setState(() {
      _baseVars = FrameVars({..._baseVars.values, 'custom': value.trim()});
    });
    _schedulePreview();
  }

  FrameSelection get _selection {
    final on = _globalId != kNoFrameId || _overrides.isNotEmpty;
    final overrides = <String, String>{..._overrides};
    // 整批选了「无相框」但个别张要框：没单独设置的照片必须显式写成无框，
    // 否则空模板 id 会走「按品牌自动」，等于凭空冒出一个框。
    if (on && _globalId == kNoFrameId) {
      for (final p in widget.photos) {
        overrides.putIfAbsent(p.path, () => kNoFrameId);
      }
    }
    return FrameSelection(
      enabled: on,
      templateId: _globalId == kNoFrameId ? '' : _globalId,
      adjust: _adjust,
      custom: _custom,
      overrides: overrides,
    );
  }

  Future<void> _confirm() async {
    final store = FrameStore.instance;
    final prefs = await store.load();
    final sel = _selection;
    await store.save(prefs.copyWith(
      templateId: sel.enabled ? sel.templateId : '',
      adjust: _adjust,
      custom: _custom,
      enabled: sel.enabled,
      // 空串 = 显式取消这张的单独设置；本批没设置过的照片也会被清掉旧记录，
      // 这样「取消逐张」不会在下次导出时又冒出来。
      overrides: prefs.mergeOverrides({
        for (final p in widget.photos) p.path: _overrides[p.path] ?? '',
      }),
    ));
    if (!mounted) return;
    Navigator.pop(context, sel);
  }

  // ————————————————————— 参数预设 —————————————————————

  String _templateLabel(String id) {
    if (id.isEmpty || id == kNoFrameId) return '无相框';
    for (final e in _entries) {
      if (e.id == id) return e.label;
    }
    return '模板已删除';
  }

  /// 一行摘要：让用户动手指之前就知道这条预设里有什么。
  String _presetSummary(FramePreset p) {
    final parts = <String>[_templateLabel(p.templateId)];
    if ((p.adjust.matteScale - 1).abs() > 0.001) {
      parts.add('留白 ×${p.adjust.matteScale.toStringAsFixed(1)}');
    }
    if ((p.adjust.textScale - 1).abs() > 0.001) {
      parts.add('字号 ×${p.adjust.textScale.toStringAsFixed(1)}');
    }
    if (p.adjust.hasPads) parts.add('四边微调');
    if (p.adjust.hidden.isNotEmpty) {
      parts.add('关了 ${p.adjust.hidden.length} 类');
    }
    if (p.custom.isNotEmpty) parts.add('署名「${p.custom}」');
    return parts.join(' · ');
  }

  /// 预设面板：套用 / 删除 / 保存当前。
  ///
  /// 放底部面板而不是塞进参数区：参数区只剩 224 高，再加一行胶囊会把「署名」
  /// 挤出可视区，用户不会想到去滚动。面板里还能把每条预设的内容说清楚。
  Future<void> _openPresetSheet() async {
    final t = appTheme;
    final picked = await showModalBottomSheet<FramePreset>(
      context: context,
      backgroundColor: t.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(t.hardEdges ? 0 : 16),
        ),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final list = _presets;
          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text('参数预设',
                          style: TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                              color: t.text)),
                      const Spacer(),
                      TextButton(
                        onPressed: () async {
                          Navigator.pop(ctx);
                          await _savePreset();
                        },
                        child: const Text('保存当前参数',
                            style: TextStyle(fontSize: 12.5)),
                      ),
                    ],
                  ),
                  if (list.isEmpty)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(0, 8, 0, 18),
                      child: Text(
                        '还没有预设。调好留白 / 字号 / 署名后点右上角「保存当前参数」，'
                        '下次一键套用。',
                        style: TextStyle(
                            fontSize: 11.5, height: 1.45, color: t.subtext),
                      ),
                    )
                  else
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 320),
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: list.length,
                        separatorBuilder: (_, _) =>
                            Divider(height: 1, color: t.line),
                        itemBuilder: (_, i) {
                          final p = list[i];
                          return InkWell(
                            onTap: () => Navigator.pop(ctx, p),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 9),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(p.name,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                                fontSize: 13, color: t.text)),
                                        const SizedBox(height: 2),
                                        Text(
                                          _presetSummary(p),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                              fontSize: 10.5,
                                              color: t.subtext),
                                        ),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                    onPressed: () async {
                                      await FramePresetStore.instance
                                          .remove(p.id);
                                      final next = await FramePresetStore
                                          .instance
                                          .all();
                                      if (!mounted) return;
                                      setState(() => _presets = next);
                                      if (ctx.mounted) setSheet(() {});
                                    },
                                    icon: Icon(Icons.close,
                                        size: 16, color: t.faint),
                                    tooltip: '删除预设',
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (picked != null && mounted) await _applyPreset(picked);
  }

  Future<void> _applyPreset(FramePreset p) async {
    _remember('preset');
    // 模板可能已经被删：那就只套参数，别把选中项指到一个不存在的地方。
    final tplId = _entries.any((e) => e.id == p.templateId) ? p.templateId : null;
    setState(() {
      _adjust = p.adjust;
      _custom = p.custom;
      _baseVars = FrameVars({..._baseVars.values, 'custom': p.custom.trim()});
      if (tplId != null) _applySelection(tplId);
    });
    _scrollStripToSelected();
    await _composeAll();
    if (mounted) _toast('已套用「${p.name}」');
  }

  Future<void> _savePreset() async {
    final label = _templateLabel(_selectedId);
    final suggest =
        label == '无相框' || label == '模板已删除' ? '我的预设' : '$label 预设';
    final name = await _askPresetName(suggest);
    if (name == null || !mounted) return;
    final preset = await FramePresetStore.instance.create(
      name: name,
      // 单张视图下存的是这一张正在用的模板，套用时也套到当前这张上，
      // 不会因为「存了一下预设」把整批默认改掉。
      templateId: _selectedId,
      adjust: _adjust,
      custom: _custom,
    );
    final next = await FramePresetStore.instance.all();
    if (!mounted) return;
    setState(() => _presets = next);
    _toast('已保存「${preset.name}」');
  }

  Future<String?> _askPresetName(String initial) async {
    final t = appTheme;
    _presetNameCtrl.text = initial;
    _presetNameCtrl.selection = TextSelection(
      baseOffset: 0,
      extentOffset: initial.length,
    );
    return showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: t.surface,
        title: Text('保存为预设',
            style: TextStyle(fontSize: 14.5, color: t.text)),
        content: TextField(
          controller: _presetNameCtrl,
          autofocus: true,
          style: TextStyle(fontSize: 13, color: t.text),
          decoration: const InputDecoration(hintText: '预设名称'),
          onSubmitted: (v) => Navigator.pop(ctx, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消',
                style: TextStyle(fontSize: 12.5, color: t.subtext)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, _presetNameCtrl.text),
            child: const Text('保存', style: TextStyle(fontSize: 12.5)),
          ),
        ],
      ),
    );
  }

  void _toast(String text) {
    if (!mounted) return;
    _toastTimer?.cancel();
    setState(() {
      _toastSeq++;
      _toastText = text;
    });
    _toastTimer = Timer(const Duration(seconds: 2), () {
      if (!mounted) return;
      setState(() => _toastText = null);
    });
  }

  Future<void> _importTemplate() async {
    try {
      final picked = await FilesService.instance.pick();
      if (picked == null) return;
      final template = await FrameStore.instance.importTemplate(picked.bytes);
      if (!mounted) return;
      final list = await FrameStore.instance.all();
      if (!mounted) return;
      setState(() {
        _entries = _buildEntries(list);
        _applySelection(template.id);
      });
      _toast('已导入「${template.name}」');
      _scrollStripToSelected();
      await _composeAll();
    } on FormatException catch (e) {
      _toast('导入失败：${e.message}');
    } catch (e) {
      _toast('导入失败：$e');
    }
  }

  Future<void> _exportTemplate() async {
    final template = _selectedTemplate;
    if (template == null) {
      _toast('先选一套模板再导出');
      return;
    }
    try {
      final meta = await ExportMetaStore.instance.load();
      final bytes = FrameStore.instance.exportBytes(template,
          author: meta.author);
      final name = FrameCodec.fileNameFor(template.name);
      final ok = await FilesService.instance.save(name, bytes);
      _toast(ok ? '已导出 $name' : '已取消导出');
    } on FormatException catch (e) {
      _toast('导出失败：${e.message}');
    } catch (e) {
      _toast('导出失败：$e');
    }
  }

  /// 把当前模板压成一段分享码放进剪贴板。
  ///
  /// 比导出 `.camframe` 少一步文件往来：微信里直接发一段文本，对方粘进去
  /// 就有——不用先存到「下载」目录、再让对方去找文件。模板 JSON 重复度
  /// 很高，压完通常只剩三四成，一段码一两千字符，长按复制一次就能发。
  Future<void> _copyShareCode() async {
    final template = _selectedTemplate;
    if (template == null) {
      _toast('先选一套模板再分享');
      return;
    }
    try {
      final meta = await ExportMetaStore.instance.load();
      final code = FrameShareCode.encode(template, author: meta.author);
      await Clipboard.setData(ClipboardData(text: code));
      _toast('分享码已复制（${code.length} 个字符）');
    } on FormatException catch (e) {
      _toast('生成分享码失败：${e.message}');
    } catch (e) {
      _toast('生成分享码失败：$e');
    }
  }

  /// 粘贴分享码导入。
  ///
  /// 预读剪贴板：如果里面已经是分享码，就替用户填好，省一次长按粘贴——
  /// 从微信复制完直接进 app 时这一步几乎是必然的。
  Future<void> _importShareCode() async {
    var initial = '';
    try {
      // 一定要给超时。平台通道的 Future 有拿不到回应的可能（Android 12+
      // 对读剪贴板有限制，个别 ROM 干脆不回），而这里只是「锦上添花」的
      // 预填——它一旦挂住，后面的弹层永远不会出现，用户看到的是「点了没
      // 反应」。宁可 0.4 秒后放弃预填，也不能挡住主流程。
      final data = await Clipboard.getData(Clipboard.kTextPlain)
          .timeout(const Duration(milliseconds: 400));
      final text = data?.text ?? '';
      if (FrameShareCode.looksLikeCode(text)) initial = text.trim();
    } catch (_) {
      // 读不到就让用户自己粘。
    }
    if (!mounted) return;
    final code = await showTextEditSheet(
      context,
      title: '粘贴分享码',
      initial: initial,
      hint: '把对方发来的分享码粘到这里',
      maxLines: 2,
    );
    if (code == null || code.trim().isEmpty) return;
    try {
      // 解出来还是转成 `.camframe` 的字节再走 importTemplate：重名加序号、
      // 换新 id、补 builtIn=false 这一套规则只该有一份。
      final template = FrameShareCode.decode(code);
      final imported =
          await FrameStore.instance.importTemplate(FrameCodec.encodeBytes(template));
      if (!mounted) return;
      final list = await FrameStore.instance.all();
      if (!mounted) return;
      setState(() {
        _entries = _buildEntries(list);
        _applySelection(imported.id);
      });
      _toast('已导入「${imported.name}」');
      _scrollStripToSelected();
      await _composeAll();
    } on FormatException catch (e) {
      _toast('导入失败：${e.message}');
    } catch (e) {
      _toast('导入失败：$e');
    }
  }

  /// 长按自建模板：编辑 / 删除。内置模板不给这两项。
  Future<void> _templateMenu(_FrameEntry entry) async {
    final template = entry.template;
    if (template == null || template.builtIn) return;
    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: appTheme.surface,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 14, 18, 6),
              child: Align(
                alignment: Alignment.centerLeft,
                child: Text(template.name,
                    style: TextStyle(fontSize: 14, color: appTheme.text)),
              ),
            ),
            ListTile(
              leading: Icon(Icons.tune, size: 20, color: appTheme.accent),
              title: Text('编辑这套模板',
                  style: TextStyle(fontSize: 13.5, color: appTheme.text)),
              onTap: () => Navigator.pop(ctx, 'edit'),
            ),
            ListTile(
              leading: Icon(Icons.delete_outline,
                  size: 20, color: appTheme.danger),
              title: Text('删除',
                  style: TextStyle(fontSize: 13.5, color: appTheme.danger)),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
            const SizedBox(height: 6),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'delete') {
      await _deleteTemplate(template);
    } else {
      await _editTemplate(template);
    }
  }

  Future<void> _deleteTemplate(FrameTemplate template) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: appTheme.surface,
        title: Text('删除模板？',
            style: TextStyle(fontSize: 15, color: appTheme.text)),
        content: Text('「${template.name}」会从我的模板里移除，照片不受影响。',
            style: TextStyle(fontSize: 12.5, color: appTheme.subtext)),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: Text('取消', style: TextStyle(color: appTheme.subtext))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: Text('删除', style: TextStyle(color: appTheme.danger))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await FrameStore.instance.deleteUserTemplate(template.id);
    final list = await FrameStore.instance.all();
    // 这套模板独占的 logo 图跟着走，不留孤儿文件。
    await FrameLogoStore.instance.prune(keep: FrameLogoStore.pathsIn(list));
    if (!mounted) return;
    final gone = _thumbs.remove(template.id);
    setState(() {
      _entries = _buildEntries(list);
      // 删掉的可能正是某几张单独选的那套：一起清，别让它们指着一个
      // 已经不存在的模板 id（导出时会静默回落成兜底模板）。
      _overrides.removeWhere((_, id) => id == template.id);
      if (_globalId == template.id) _globalId = kNoFrameId;
      if (_selectedId == template.id) {
        _selectedId = _batchView ? _globalId : _effectiveId(_photoIndex);
      }
    });
    if (gone != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => gone.dispose());
    }
    _toast('已删除「${template.name}」');
    await _composePreview();
  }

  Future<void> _editTemplate(FrameTemplate source) async {
    final store = FrameStore.instance;
    final saved = await Navigator.push<FrameTemplate>(
      context,
      MaterialPageRoute(
        builder: (_) => FrameStudioPage(template: source, photo: _photo),
      ),
    );
    if (saved == null || !mounted) return;
    final list = await store.all();
    if (!mounted) return;
    setState(() {
      _entries = _buildEntries(list);
      _applySelection(saved.id);
    });
    _scrollStripToSelected();
    await _composeAll();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: appTheme.bg,
      body: SafeArea(
        child: Column(
          children: [
            _topBar(),
            Expanded(child: _stage()),
            if (!_loading && _error == null) ...[
              _photoRow(),
              _hintLine(),
              _strip(),
              _params(),
              _footer(),
            ],
          ],
        ),
      ),
    );
  }

  Widget _topBar() {
    return SizedBox(
      height: 52,
      child: Row(
        children: [
          IconButton(
            onPressed: () => Navigator.pop(context),
            icon: Icon(Icons.close, size: 20, color: appTheme.text),
            tooltip: '关闭',
          ),
          // 撤销跟「关闭」同侧：都是往后退，放右边会和「编辑模板」抢位置。
          IconButton(
            onPressed: _history.isEmpty ? null : _undo,
            icon: Icon(
              Icons.undo,
              size: 19,
              color: _history.isEmpty ? appTheme.faint : appTheme.text,
            ),
            tooltip: '撤销上一步',
          ),
          Expanded(
            child: Text(
              '水印相框',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14.5,
                fontWeight: FontWeight.w600,
                color: appTheme.text,
              ),
            ),
          ),
          // 编辑入口放在顶栏：之前只在「长按模板胶囊」里，等于藏起来了。
          IconButton(
            onPressed: _selectedTemplate == null
                ? null
                : () => _editTemplate(_selectedTemplate!),
            icon: Icon(Icons.tune,
                size: 19,
                color: _selectedTemplate == null
                    ? appTheme.faint
                    : appTheme.accent),
            tooltip: '编辑这套模板',
          ),
          IconButton(
            onPressed: _openPresetSheet,
            icon: Icon(Icons.bookmark_border, size: 19, color: appTheme.text),
            tooltip: '参数预设',
          ),
          PopupMenuButton<String>(
            tooltip: '模板管理',
            icon: Icon(Icons.more_vert, size: 20, color: appTheme.text),
            color: appTheme.surface,
            onSelected: (v) {
              if (v == 'import') _importTemplate();
              if (v == 'export') _exportTemplate();
              if (v == 'shareCode') _copyShareCode();
              if (v == 'codeImport') _importShareCode();
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'import',
                child: Text('导入模板（.camframe）',
                    style: TextStyle(fontSize: 13, color: appTheme.text)),
              ),
              PopupMenuItem(
                value: 'export',
                child: Text('导出当前模板',
                    style: TextStyle(fontSize: 13, color: appTheme.text)),
              ),
              PopupMenuItem(
                value: 'shareCode',
                child: Text('复制分享码（发微信）',
                    style: TextStyle(fontSize: 13, color: appTheme.text)),
              ),
              PopupMenuItem(
                value: 'codeImport',
                child: Text('粘贴分享码导入',
                    style: TextStyle(fontSize: 13, color: appTheme.text)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 舞台：照片按真实比例铺在中间，上下留一点呼吸。
  Widget _stage() {
    if (_loading) {
      return Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2, color: appTheme.accent),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(_error!,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: appTheme.subtext)),
        ),
      );
    }
    final img = _preview ?? _source;
    if (img == null) return const SizedBox.shrink();
    return Stack(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          // Listener 包在外、InteractiveViewer 在内：手指数必须在这一帧的
          // 手势裁决之前就数到，否则「捏合先抬起一根手指」的那一次会在 IV
          // 还没赢的时候被当成单击。横滑也走这里——见 [_onStageMove]。
          child: Listener(
            onPointerDown: _onStageDown,
            onPointerMove: _onStageMove,
            onPointerUp: _onStageUp,
            onPointerCancel: _onStageCancel,
            child: GestureDetector(
              // opaque：图像外面的留白也算「点到了图」，否则单击只在画面本体上
              // 生效，横图上下那两条空白点了没反应。
              behavior: HitTestBehavior.opaque,
              onTap: _openFullPreview,
              child: ValueListenableBuilder<double>(
                valueListenable: _swipeDx,
                // 跟手位移只挪图像本体，不挪外面那圈留白：留白跟着动会让人
                // 以为整个预览区在滑，而下一套相框并不在左右两边摆着。
                builder: (context, dx, child) => Transform.translate(
                  offset: Offset(dx, 0),
                  child: child!,
                ),
                child: AnimatedBuilder(
                  animation: _zoom,
                  // 缩放为 1 时关掉 IV 自己的平移：这时横拖要交给换模板，
                  // 不让两套手势在同一帧里各挪一点。
                  builder: (context, child) => InteractiveViewer(
                    transformationController: _zoom,
                    panEnabled: _zoomed,
                    minScale: 1,
                    maxScale: 4,
                    child: child!,
                  ),
                  child: Center(
                    child: RawImage(image: img, fit: BoxFit.contain),
                  ),
                ),
              ),
            ),
          ),
        ),
        // 拖动中显示「松手会切到哪套」。IgnorePointer 必须有，否则这层
        // 胶囊会把手指落下那一帧的事件截走。
        Positioned(
          left: 0,
          right: 0,
          top: 6,
          child: IgnorePointer(child: Center(child: _swipeBadge())),
        ),
        // 提示条压在预览区下沿：挡的是「看」的地方，不挡下面的滑杆。
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          child: InlineToastBar(text: _toastText, seq: _toastSeq),
        ),
      ],
    );
  }

  /// 拖动中的目标提示：一枚半透明胶囊，出现在预览区上沿。
  Widget _swipeBadge() {
    return ValueListenableBuilder<String?>(
      valueListenable: _swipeLabel,
      builder: (context, label, _) {
        if (label == null) return const SizedBox.shrink();
        return Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: const BoxDecoration(
            color: Color(0x99000000),
            borderRadius: BorderRadius.all(Radius.circular(99)),
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
              fontSize: 11,
              color: Colors.white,
              decoration: TextDecoration.none,
              fontWeight: FontWeight.w500,
            ),
          ),
        );
      },
    );
  }

  /// 单击预览区：进全屏看这张合成图。
  ///
  /// 传 `clone()` 而不是原图：本页被这条路由压住之后仍在跑防抖合成，
  /// 一合成就会把旧的 `_preview` dispose 掉，全屏页会黑屏。clone 共用纹理、
  /// 各自计引用，释放权交给 [FramePreviewPage]。
  void _openFullPreview() {
    if (!_pinch.tapAllowed()) return;
    final source = _source;
    if (source == null) return;
    final index = _entries.indexWhere((e) => e.id == _selectedId);
    if (index < 0) return;
    // 当前套的成品直接带过去，全屏页一进来就有图；邻居由它在首帧后自己合成。
    // 两张都传 clone：本页在这条路由下面仍会跑防抖合成，一合成就把原图
    // dispose 掉，全屏页会黑屏。
    final current = _preview?.clone();
    Navigator.push(
      context,
      PageRouteBuilder<void>(
        opaque: true,
        transitionDuration: const Duration(milliseconds: 160),
        reverseTransitionDuration: const Duration(milliseconds: 140),
        pageBuilder: (_, _, _) => FramePreviewPage(
          items: [
            for (final e in _entries)
              FramePreviewItem(id: e.id, label: e.label, template: e.template),
          ],
          initialIndex: index,
          source: source.clone(),
          vars: _vars,
          adjust: _adjust,
          initialImage: current,
          onSettle: _applyIndex,
        ),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  /// 缩回归位。换模板、换照片时调，拖滑杆时**不**调（正对着边缘看留白，
  /// 拖一根留白滑杆就跳回 1 倍会让人没法比）。
  void _resetZoom() {
    if (_zoom.value.getMaxScaleOnAxis() != 1.0) {
      _zoom.value = Matrix4.identity();
    }
  }

  /// 照片行：第一个是「整批」，后面一张一格。只有多张时才出现。
  ///
  /// 为什么要有这一行：批量里「大部分用票根、其中两张用宝丽来」是常态。没有
  /// 它的话，模板条只能整批一起改，用户要么全改要么分开导两次。
  Widget _photoRow() {
    if (widget.photos.length < 2) return const SizedBox.shrink();
    return SizedBox(
      height: 62,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(16, 2, 16, 4),
        itemCount: widget.photos.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 8),
        itemBuilder: (context, i) => i == 0 ? _batchChip() : _photoChip(i - 1),
      ),
    );
  }

  Widget _batchChip() {
    final t = appTheme;
    return _thumbChip(
      selected: _batchView,
      label: '整批',
      onTap: _selectBatch,
      child: Center(
        child: Icon(
          Icons.layers_outlined,
          size: 17,
          color: _batchView ? t.accent : t.subtext,
        ),
      ),
    );
  }

  Widget _photoChip(int index) {
    final t = appTheme;
    final thumb = _photoThumbs[index];
    if (thumb == null) _ensureThumb(index);
    return _thumbChip(
      selected: !_batchView && _photoIndex == index,
      label: '${index + 1}',
      overridden: _hasOverride(index),
      onTap: () => _selectPhoto(index),
      child: thumb == null
          ? Center(
              child: Icon(Icons.image_outlined, size: 14, color: t.faint),
            )
          : RawImage(image: thumb, fit: BoxFit.cover),
    );
  }

  Widget _thumbChip({
    required bool selected,
    required String label,
    required Widget child,
    required VoidCallback onTap,
    bool overridden = false,
  }) {
    final t = appTheme;
    final ink = t.selectedInk;
    return GestureDetector(
      onTap: onTap,
      child: SizedBox(
        width: 44,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 38,
              height: 38,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: Container(
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: t.chip,
                        borderRadius:
                            BorderRadius.circular(t.hardEdges ? 2 : 8),
                        border: Border.all(
                          color: selected ? t.selectedFill : t.border,
                          width: selected ? 2 : 0.8,
                        ),
                      ),
                      child: child,
                    ),
                  ),
                  // 小圆点 = 「这张单独用了别的模板」。数字本身看不出来，
                  // 而用户最需要知道的正是「哪几张和整批不一样」。
                  if (overridden)
                    Positioned(
                      right: -1,
                      top: -1,
                      child: Container(
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: t.accent,
                          shape: BoxShape.circle,
                          border: Border.all(color: t.bg, width: 1.5),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 9.5,
                color: selected
                    ? (t.accentAsText ? t.accent : ink.text)
                    : t.subtext,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 照片行缩略图按需渲染。
  ///
  /// 不用 `Image.file`：RAW 根本解不了，而且批量里那些图本来就要经过
  /// [EditRenderer]——直接拿原图会让「调过色的照片」行的缩略图和预览不一致。
  void _ensureThumb(int index) {
    if (_photoThumbs.containsKey(index)) return;
    if (!_thumbBusy.add(index)) return;
    () async {
      ui.Image? img;
      try {
        final photo = widget.photos[index];
        final record = await EditStore.instance.load(photo.path);
        img = await EditRenderer.render(
          photo: photo,
          doc: record.doc,
          maxDim: 140,
          fullRawPreview: true,
        );
        if (!mounted) {
          img.dispose();
          return;
        }
        ui.Image? evicted;
        setState(() {
          if (_photoThumbs.length >= _thumbCacheLimit) {
            final first = _photoThumbs.keys.first;
            evicted = _photoThumbs.remove(first);
          }
          _photoThumbs[index] = img!;
        });
        evicted?.dispose();
      } catch (_) {
        // 单张读不出来就留占位图标，别打断整页。
      } finally {
        _thumbBusy.remove(index);
      }
    }();
  }

  /// 没 EXIF 时说清楚，别让用户以为是坏了。
  Widget _hintLine() {
    if (_hasExif) return const SizedBox(height: 4);
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 2, 18, 6),
      child: Text(
        '这张没有拍摄参数，参数类模板只会显示你写的字',
        style: TextStyle(fontSize: 10.5, color: appTheme.subtext),
      ),
    );
  }

  Widget _strip() {
    return SizedBox(
      height: 92,
      child: ListView.separated(
        controller: _stripCtrl,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(14, 4, 14, 6),
        // 末尾多一格「全部」：14 套已经划不到底，得给一个明确出口。
        itemCount: _entries.length + 1,
        separatorBuilder: (_, _) => const SizedBox(width: 10),
        itemBuilder: (context, i) =>
            i == _entries.length ? _moreTile() : _stripItem(_entries[i]),
      ),
    );
  }

  /// 模板条末尾的「全部」：进分组大图页，比在 56px 缩略图里盲划靠谱。
  Widget _moreTile() {
    final t = appTheme;
    final count = _entries.where((e) => e.template != null).length;
    return GestureDetector(
      onTap: _openGallery,
      child: SizedBox(
        width: 60,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: t.chip,
                borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 10),
                border: Border.all(color: t.border, width: 0.8),
              ),
              child: Icon(Icons.grid_view_rounded,
                  size: 20, color: t.subtext),
            ),
            const SizedBox(height: 4),
            Text(
              '全部 $count',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 10.5, color: t.subtext),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openGallery() async {
    final picked = await Navigator.push<String>(
      context,
      MaterialPageRoute(
        builder: (_) => FrameGalleryPage(
          photos: widget.photos,
          selectedId: _selectedId,
        ),
      ),
    );
    if (!mounted || picked == null) return;
    if (picked != _selectedId) _select(picked);
    _scrollStripToSelected();
  }

  Widget _stripItem(_FrameEntry entry) {
    final selected = entry.id == _selectedId;
    final t = appTheme;
    final thumb = _thumbs[entry.id];
    final ink = t.selectedInk;
    return GestureDetector(
      onTap: () => _select(entry.id),
      onLongPress: () => _templateMenu(entry),
      child: SizedBox(
        width: 60,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 56,
              height: 56,
              decoration: BoxDecoration(
                color: t.chip,
                borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 10),
                border: Border.all(
                  color: selected ? t.selectedFill : t.border,
                  width: selected ? 2 : 0.8,
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: entry.template == null
                  ? Center(
                      child: Icon(
                        Icons.block,
                        size: 20,
                        color: selected ? t.accent : t.faint,
                      ),
                    )
                  : (thumb == null
                      ? const SizedBox.shrink()
                      : RawImage(image: thumb, fit: BoxFit.cover)),
            ),
            const SizedBox(height: 4),
            Text(
              entry.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                color: selected ? (t.accentAsText ? t.accent : ink.text) : t.subtext,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 参数区只放这套模板真正用得上的：内容开关 / 留白 / 字号 / 署名。
  Widget _params() {
    final t = appTheme;
    final hasTemplate = _selectedTemplate != null;
    return ConstrainedBox(
      constraints: const BoxConstraints(maxHeight: 224),
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 4),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final g in _varGroups)
                  _groupChip(g.label, g.keys, enabled: hasTemplate),
              ],
            ),
            const SizedBox(height: 10),
            _sliderRow(
              '留白',
              value: _adjust.matteScale,
              min: 0.4,
              max: 2.2,
              display: '×${_adjust.matteScale.toStringAsFixed(1)}',
              enabled: hasTemplate,
              onChanged: (v) =>
                  _setAdjust(_adjust.copyWith(matteScale: v), key: 'matte'),
              onDone: _scheduleFull,
            ),
            _sliderRow(
              '字号',
              value: _adjust.textScale,
              min: 0.6,
              max: 2.0,
              display: '×${_adjust.textScale.toStringAsFixed(1)}',
              enabled: hasTemplate,
              onChanged: (v) =>
                  _setAdjust(_adjust.copyWith(textScale: v), key: 'text'),
              onDone: _scheduleFull,
            ),
            _padEntry(enabled: hasTemplate),
            const SizedBox(height: 6),
            Row(
              children: [
                SizedBox(
                  width: 42,
                  child: Text('署名',
                      style: TextStyle(fontSize: 11.5, color: t.subtext)),
                ),
                // 不用常驻 TextField：这个参数区是滚动区，键盘一顶、面板
                // 一滚，输入框的选择手柄会留在原处，飘到上面的预览图上
                // （用户报的「光标穿透」）。改成点一行开弹层。
                Expanded(
                  child: Opacity(
                    opacity: hasTemplate ? 1 : 0.45,
                    child: IgnorePointer(
                      ignoring: !hasTemplate,
                      child: EditTextRow(
                        value: _custom,
                        placeholder: '地点 / 作品名',
                        onTap: () async {
                          final next = await showTextEditSheet(
                            context,
                            title: '署名',
                            initial: _custom,
                            hint: '地点 / 作品名',
                            maxLines: 1,
                          );
                          if (next == null || !mounted) return;
                          _onCustomChanged(next);
                        },
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _groupChip(String label, List<String> keys, {required bool enabled}) {
    final t = appTheme;
    final on = !keys.every(_adjust.hidden.contains);
    final ink = t.selectedInk;
    return GestureDetector(
      onTap: enabled ? () => _toggleGroup(label, keys) : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
        decoration: BoxDecoration(
          color: on && enabled ? t.selectedFill : t.chip,
          borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 14),
          border: Border.all(
            color: on && enabled ? t.selectedFill : t.border,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: !enabled ? t.faint : (on ? ink.text : t.subtext),
          ),
        ),
      ),
    );
  }

  Widget _sliderRow(
    String label, {
    required double value,
    required double min,
    required double max,
    required String display,
    required bool enabled,
    required ValueChanged<double> onChanged,
    required VoidCallback onDone,
  }) {
    final t = appTheme;
    return Row(
      children: [
        SizedBox(
          width: 42,
          child: Text(label,
              style: TextStyle(fontSize: 11.5, color: t.subtext)),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              activeTrackColor: enabled ? t.accent : t.line,
              inactiveTrackColor: t.line,
              thumbColor: enabled ? t.accent : t.faint,
              overlayColor: t.accent.withValues(alpha: 0.12),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              trackShape: const RoundedRectSliderTrackShape(),
            ),
            child: Slider(
              value: value.clamp(min, max),
              min: min,
              max: max,
              onChanged: enabled ? onChanged : null,
              onChangeEnd: enabled ? (_) => onDone() : null,
            ),
          ),
        ),
        SizedBox(
          width: 38,
          child: Text(
            display,
            textAlign: TextAlign.right,
            style: TextStyle(fontSize: 11.5, color: t.accent),
          ),
        ),
      ],
    );
  }

  /// 「四边留白」入口：一行摘要 + 打开面板。
  ///
  /// 四个滑杆塞进 188 高的参数区会把变量胶囊顶出去，所以单独一层。摘要留在
  /// 外面，是因为「这条边我改过」必须一眼看见，否则用户会以为没生效。
  Widget _padEntry({required bool enabled}) {
    final t = appTheme;
    final a = _adjust;
    String pct(double v) {
      final n = (v * 100).round();
      return n == 0 ? '0' : (n > 0 ? '+$n' : '$n');
    }

    final summary = a.hasPads
        ? '上${pct(a.padTop)} 右${pct(a.padRight)} 下${pct(a.padBottom)} 左${pct(a.padLeft)}'
        : '四边一起调，也可以只动一边';
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: enabled ? _openPadSheet : null,
      child: SizedBox(
        height: 34,
        child: Row(
          children: [
            Icon(Icons.crop_free,
                size: 15, color: enabled ? t.subtext : t.faint),
            const SizedBox(width: 6),
            Text('四边留白',
                style: TextStyle(
                    fontSize: 11.5,
                    color: enabled ? t.text : t.faint)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                summary,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  color: a.hasPads && enabled ? t.accent : t.faint,
                ),
              ),
            ),
            Icon(Icons.chevron_right,
                size: 16, color: enabled ? t.subtext : t.faint),
          ],
        ),
      ),
    );
  }

  Future<void> _openPadSheet() async {
    final t = appTheme;
    var linked = true;
    await showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: t.surface,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          void bump(String key, double delta) {
            setSheet(() {});
            _setAdjust(
              key == 'all'
                  ? _adjust.addPad(delta)
                  : _adjust.copyWith(
                      padTop: key == 'top' ? _adjust.padTop + delta : null,
                      padRight: key == 'right' ? _adjust.padRight + delta : null,
                      padBottom:
                          key == 'bottom' ? _adjust.padBottom + delta : null,
                      padLeft: key == 'left' ? _adjust.padLeft + delta : null,
                    ),
              key: 'pad',
            );
          }

          final sides = <(String, String, double)>[
            ('top', '上', _adjust.padTop),
            ('right', '右', _adjust.padRight),
            ('bottom', '下', _adjust.padBottom),
            ('left', '左', _adjust.padLeft),
          ];

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom,
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 14, 10, 0),
                    child: Row(
                      children: [
                        Text('四边留白',
                            style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: t.text)),
                        const Spacer(),
                        TextButton(
                          onPressed: _adjust.hasPads
                              ? () {
                                  setSheet(() {});
                                  _setAdjust(
                                    _adjust.copyWith(
                                      padTop: 0,
                                      padRight: 0,
                                      padBottom: 0,
                                      padLeft: 0,
                                    ),
                                    heavy: true,
                                    key: 'pad-reset',
                                  );
                                }
                              : null,
                          child: Text('重置',
                              style: TextStyle(fontSize: 12.5, color: t.accent)),
                        ),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 0, 18, 6),
                    child: HintLine(
                      icon: Icons.info_outline,
                      color: t.subtext,
                      text: '单位是照片短边的百分比。模板本身没有留白时，先把上面「留白」拉到 1.0 以上才有边可调。',
                    ),
                  ),
                  SwitchListTile(
                    dense: true,
                    value: linked,
                    onChanged: (v) => setSheet(() => linked = v),
                    activeThumbColor: t.accent,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18),
                    title: Text('四边联动',
                        style: TextStyle(fontSize: 12.5, color: t.text)),
                    subtitle: Text('拖动任一边，四边加上同样的量',
                        style: TextStyle(fontSize: 10.5, color: t.subtext)),
                  ),
                  for (final (key, label, current) in sides)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      child: _sliderRow(
                        label,
                        value: current,
                        min: -0.10,
                        max: 0.25,
                        display: () {
                          final n = (current * 100).round();
                          return n == 0 ? '0' : (n > 0 ? '+$n' : '$n');
                        }(),
                        enabled: true,
                        onChanged: (v) => bump(linked ? 'all' : key, v - current),
                        onDone: _scheduleFull,
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 8, 18, 12),
                    child: SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        style: FilledButton.styleFrom(
                          minimumSize: Size.fromHeight(44),
                          backgroundColor: t.accent,
                          foregroundColor: t.onAccent,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(
                                t.hardEdges ? 2 : 10),
                          ),
                        ),
                        onPressed: () => Navigator.pop(ctx),
                        child: const Text('完成',
                            style: TextStyle(
                                fontSize: 14, fontWeight: FontWeight.w600)),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _footer() {
    final t = appTheme;
    final n = widget.photos.length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: SizedBox(
        width: double.infinity,
        child: FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: Size.fromHeight(46),
            backgroundColor: t.accent,
            foregroundColor: t.onAccent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 10),
            ),
          ),
          onPressed: _confirm,
          child: Text(
            n > 1 ? '应用到 $n 张' : '完成',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}

class _FrameEntry {
  final String id;
  final String label;
  final FrameTemplate? template;
  const _FrameEntry({required this.id, required this.label, this.template});
}

/// 撤销栈的一格：只记这几样，重算画布比存一张预览图便宜得多。
///
/// 逐张设置（[_FrameSnap.overrides]）必须一起进栈：否则「撤销」只退模板，
/// 刚给三张单独挑的模板还留着，看起来像没退干净。
class _FrameSnap {
  final String globalId;
  final String selectedId;
  final FrameAdjust adjust;
  final String custom;
  final Map<String, String> overrides;
  final bool batchView;
  final int photoIndex;
  const _FrameSnap({
    required this.globalId,
    required this.selectedId,
    required this.adjust,
    required this.custom,
    required this.overrides,
    required this.batchView,
    required this.photoIndex,
  });
}

class _VarGroup {
  final String label;
  final List<String> keys;
  const _VarGroup(this.label, this.keys);
}

/// 「内容」勾选的分类。关掉一类就把这些键清空——排版层会把多余的
/// 分隔符一起吃掉，画面上是干净地少一段。
const List<_VarGroup> _varGroups = [
  _VarGroup('机身', ['make', 'model', 'brandMark']),
  _VarGroup('镜头', ['lens', 'focal']),
  _VarGroup('参数', ['aperture', 'shutter', 'iso']),
  _VarGroup('日期', ['date', 'time']),
  _VarGroup('署名', ['custom']),
];
