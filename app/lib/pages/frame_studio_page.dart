import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camimg/theme/app_theme.dart';
import 'package:flutter/material.dart';

import '../adjust/edit_renderer.dart';
import '../export/export_encoder.dart';
import '../frame/brand_marks.dart';
import '../frame/frame_export.dart';
import '../frame/frame_renderer.dart';
import '../frame/frame_results.dart';
import '../frame/frame_store.dart';
import '../frame/frame_template.dart';
import '../frame/logo_store.dart';
import '../models/export_options.dart';
import '../models/photo.dart';
import '../raw/exif_reader.dart';
import '../raw/exif_writer.dart';
import '../services/edit_store.dart';
import '../services/export_meta_store.dart';
import '../services/file_picker_service.dart';
import '../services/gallery_service.dart';
import '../services/media_bridge.dart';
import '../widgets/hint_line.dart';
import '../widgets/inline_toast.dart';
import '../widgets/lr_slider.dart';
import '../widgets/text_edit_sheet.dart';
import 'frame_results_page.dart';

/// 模板工作台：把「照片调整页」那套分段面板搬到相框模板上。
///
/// 三段职责刻意不重叠：
/// * **版式** —— 只改画布（留白四边、底色、圆角、投影），不碰任何图层；
/// * **图层** —— 图层的增删排序 + 选中那个图层的全部参数；
/// * **整体** —— 按倍率整体缩放留白与字号，以及一键统一换色。
///
/// 画布钉在顶部不参与滚动：图层可以拖动，如果它跟着列表一起滚，同一个方向
/// 的两个 drag 手势会进竞技场，结果全凭运气（旧版踩过）。
///
/// 内置模板进来先 `draftCopy` 换成新 id——否则保存时会用内置 id 写进用户
/// 模板列表，两套同 id 的模板在加载时互相顶掉。
class FrameStudioPage extends StatefulWidget {
  final FrameTemplate template;
  final Photo? photo;

  const FrameStudioPage({super.key, required this.template, this.photo});

  @override
  State<FrameStudioPage> createState() => _FrameStudioPageState();
}

/// 两个分段：**样式 / 内容**。
///
/// 曾经是「样式 / 文字 / 元素」三段，问题很实在：文字本来就是一个元素，
/// 分成两段之后「改这一行字」要先去「文字」找、找不到再去「元素」找。
/// 合并成「内容」段之后，全局的字号/字色/字体折成一张可展开的卡放在顶部，
/// 下面就是一张完整的元素清单——要改哪一个，点哪一个。
enum _Tab { style, content }

/// 一步操作。只存「操作之后的样子」，撤销就是往回退一格。
///
/// 连两个倍率一起存：撤销回到「刚打开」而滑杆还停在 1.8，下一次拖滑杆
/// 会按错误基准继续缩放，越撤越乱。
class _Step {
  final String label;
  final FrameTemplate template;
  final double matteK;
  final double sizeK;

  const _Step(this.label, this.template, this.matteK, this.sizeK);
}

class _FrameStudioPageState extends State<FrameStudioPage> {
  late FrameTemplate _t;

  /// 打开时的快照。整体倍率以它为基准，重置也回到这里。
  late FrameTemplate _opened;

  late final TextEditingController _nameCtrl;

  /// 改名对话框的输入框。
  ///
  /// 必须由 State 持有：`showDialog` 返回时对话框还在做退场动画，
  /// `EditableText` 仍挂着监听，这时候 `dispose` 控制器会直接抛断言
  /// （debug 包里是红屏）。相框页的「参数预设命名」踩过同一个坑。
  late final TextEditingController _renameCtrl = TextEditingController();

  ui.Image? _source;
  ui.Image? _preview;
  bool _busy = false;
  int _token = 0;

  /// 原图 EXIF。存到图库时整段带进成品，不能只用来拼预览文字。
  ExifData? _exif;

  _Tab _tab = _Tab.style;

  /// 选中的图层下标。
  int _selected = 0;

  int _dragLayer = -1;

  /// 「全部文字」那张卡是否展开。默认收起——首屏应该先看到元素清单，
  /// 而不是先面对三条滑杆（大多数时候用户只想改某一行字）。
  bool _typeOpen = false;

  /// 留白/字号倍率的上一次值：改倍率时按 `新/旧` 比例缩放，
  /// 这样「先手动调过单边留白、再拉倍率」不会把手调的部分冲掉。
  double _matteK = 1;
  double _sizeK = 1;

  Timer? _debounce;

  /// 页内提示条。**不用 `SnackBar`**，两个原因：
  ///
  /// 1. 实测这条删除提示在模拟器上挂了 20 秒也没走。`ScaffoldMessenger` 的
  ///    自动关闭计时是在它 `build` 里「动画已完成且当前没有计时器」才建的，
  ///    计时器一旦因为某种状态没被建起来（或残留了一个已 fire 的实例），
  ///    后面所有提示就再也不会自己关——而这是用户完全无法自救的状态
  ///    （唯一的出路是杀掉 App）。自己拿 `Timer` 管，到点必走。
  /// 2. `SnackBarBehavior.floating` 会压在参数面板最后一行上，而这一页
  ///    面板本来就要滚到底才能改「透明度」。
  ///
  /// 现在提示条浮在**预览图底边**：挡住的是"看"的部分而不是"操作"的部分，
  /// 两秒后自己消失。
  String? _toastText;
  VoidCallback? _toastAction;
  Timer? _toastTimer;

  /// 同一句话连弹两次时，`AnimatedSwitcher` 认 key 才知道这是新的一条。
  int _toastSeq = 0;

  /// 操作历史。`_steps[_cursor]` 就是当前状态；撤销 = 光标左移。
  ///
  /// 存整份模板快照而不是 diff：一套模板只有几十个字段，快照的代价可以
  /// 忽略，而 diff 的「撤销一次只回退一半」是最容易出的一类 bug。
  final List<_Step> _steps = [];
  int _cursor = 0;
  DateTime _lastCommitAt = DateTime.fromMillisecondsSinceEpoch(0);

  /// 上限。60 步足够回退到「刚打开」，再多只会占内存。
  static const int _maxSteps = 60;

  final Map<int, TextEditingController> _ctrls = {};

  static const double _snapThreshold = 0.018;

  /// 编辑器里的墨色色板：黑白灰 + 摄影常用的低饱和色。改字色/线条用。
  static const _palette = [
    '#111111',
    '#3A3A3A',
    '#666666',
    '#9A9A9A',
    '#D8D8D8',
    '#FFFFFF',
    '#E8C34A',
    '#D14B3E',
    '#2F6F8F',
    '#5B7F5B',
  ];

  /// 纸色色板：只用在「底色」。这七格正好覆盖内置模板用的几类纸
  /// （纯白 / 象牙 / 做旧米黄 / 两档牛皮 / 暖棕木框 / 深炭），
  /// 用户想「把票根换成一张更旧的纸」时不用去查色号。
  static const _paperTones = [
    '#FFFFFF',
    '#F7F3EA',
    '#EFE3C8',
    '#DED2BC',
    '#C9BAA1',
    '#4A3A2A',
    '#15120F',
  ];

  @override
  void initState() {
    super.initState();
    final src = widget.template;
    _opened = src;
    // 内置模板要另存副本，不能就地改。
    _t = src.builtIn ? FrameStore.instance.draftCopy(src) : src;
    _nameCtrl = TextEditingController(text: _t.name);
    _selected = _firstLayerIndex;
    _steps.add(_Step('打开模板', _t, _matteK, _sizeK));
    _loadSource();
  }

  /// 测试用：读当前编辑中（尚未保存）的模板。
  ///
  /// 滑杆和快选改的是内部状态而不是 widget 树，断言只能从这里取真值；
  /// 生产代码不要调用。
  FrameTemplate get debugTemplate => _t;

  /// 测试用：模拟「拖一次边距滑杆」（同一次手势里连续回调）。
  ///
  /// 用来验证步骤记录的合并逻辑——真实的滑杆回调在 widget 层，测试里
  /// 直接走同一个入口比拖动像素更稳。
  void debugApplyMatte(double k) => _applyMatteK(k);

  @override
  void dispose() {
    _debounce?.cancel();
    _toastTimer?.cancel();
    _token++;
    _preview?.dispose();
    _source?.dispose();
    _nameCtrl.dispose();
    _renameCtrl.dispose();
    for (final c in _ctrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  // ————————————————————————— 预览 —————————————————————————

  Future<void> _loadSource() async {
    final photo = widget.photo;
    if (photo == null) return;
    try {
      // 真实 EXIF 先于渲染：预览里的日期/参数要跟成品一致。
      // 署名与版权存在偏好文件里，读失败就留空，不影响预览。
      await _loadVars(photo);
      final record = await EditStore.instance.load(photo.path);
      final img = await EditRenderer.render(
        photo: photo,
        doc: record.doc,
        maxDim: 820,
        fullRawPreview: true,
      );
      if (!mounted) {
        img.dispose();
        return;
      }
      _source = img;
      _refreshPreview();
    } catch (_) {
      // 预览失败不影响保存：参数照样能改，只是看不到实时效果。
    }
  }

  Future<void> _loadVars(Photo photo) async {
    try {
      final exif = await ExifReader.read(photo.path);
      _exif = exif;
      var author = '';
      var copyright = '';
      var custom = '';
      try {
        final meta = await ExportMetaStore.instance.load();
        author = meta.author;
        copyright = meta.copyright;
      } catch (_) {}
      try {
        custom = (await FrameStore.instance.load()).custom;
      } catch (_) {}
      _vars = FrameVars.fromExif(
        exif,
        fileName: photo.fileName,
        author: author,
        copyright: copyright,
        custom: custom,
      );
    } catch (_) {
      // 读不到就继续用演示值：参数照样能调，只是文字是示意。
    }
  }

  Future<void> _refreshPreview() async {
    final source = _source;
    if (source == null) return;
    final token = ++_token;
    setState(() => _busy = true);
    try {
      final img = await FrameCompositor.compose(
        photo: source,
        template: _t,
        vars: _previewVars,
      );
      if (!mounted || token != _token) {
        img.dispose();
        return;
      }
      final old = _preview;
      setState(() {
        _preview = img;
        _busy = false;
      });
      old?.dispose();
    } catch (_) {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 用一份样例变量，让用户马上看到「有内容的文字长什么样」。
  /// 预览用的变量表。有照片时换成真实 EXIF，没照片（或读不到）时用演示值。
  ///
  /// 以前这里写死一份假数据，用户在编辑器里看到「Evan Yang / 深圳 · 大鹏」，
  /// 导出却变成自己的署名——所见即所得从第一步就断了。
  FrameVars _vars = _demoVars;

  FrameVars get _previewVars => _vars;

  static const _demoVars = FrameVars({
        'make': 'SONY',
        'model': 'ILCE-7M4',
        'brandMark': 'SONY',
        'lens': 'FE 24-70mm F2.8 GM II',
        'focal': '35mm',
        'aperture': 'f/2.8',
        'shutter': '1/250s',
        'iso': 'ISO 400',
        'date': '2026.11.14',
        'time': '14:20',
        'filename': 'DSC05442',
        'author': 'Evan Yang',
        'copyright': '© 2026 Evan Yang',
        'custom': '深圳 · 大鹏',
      });

  void _schedule([Duration delay = const Duration(milliseconds: 200)]) {
    _debounce?.cancel();
    _debounce = Timer(delay, _refreshPreview);
    setState(() {});
  }

  /// 改模板的唯一入口。[label] 是写进步骤记录的那句话，传 null 表示
  /// 「这次改动不进历史」（预览刷新之类的内部调用）。
  void _update(
    FrameTemplate next, {
    Duration delay = const Duration(milliseconds: 200),
    String? label,
  }) {
    _t = next;
    if (label != null) _commit(label);
    _schedule(delay);
  }

  void _replaceLayer(int index, FrameLayer layer,
      {Duration? delay, String? label}) {
    if (index < 0 || index >= _t.layers.length) return;
    final next = [..._t.layers];
    next[index] = layer;
    _update(
      _t.copyWith(layers: next),
      delay: delay ?? const Duration(milliseconds: 200),
      label: label,
    );
  }

  void _place(
    int index, {
    FrameAnchor? anchor,
    double? dx,
    double? dy,
    Duration delay = const Duration(milliseconds: 200),
  }) {
    if (index < 0 || index >= _t.layers.length) return;
    _replaceLayer(
      index,
      placedLayer(_t.layers[index], anchor: anchor, dx: dx, dy: dy),
      delay: delay,
      label: '挪位置',
    );
  }

  void _updateText(int index, FrameTextLayer Function(FrameTextLayer) f) {
    final layer = index >= 0 && index < _t.layers.length ? _t.layers[index] : null;
    if (layer is! FrameTextLayer) return;
    _replaceLayer(index, f(layer), label: '改文字');
  }

  int get _firstLayerIndex {
    for (var i = 0; i < _t.layers.length; i++) {
      if (_t.layers[i] is FrameTextLayer) return i;
    }
    return _t.layers.isEmpty ? -1 : 0;
  }

  // ————————————————————————— 图层增删 —————————————————————————

  FrameLayer _newLayer(FrameLayer seed) {
    // 新图层沿用现有图层的主色，黑底模板里新建的就不至于白字看不见。
    final ink = _inkOf();
    return switch (seed) {
      FrameTextLayer() => FrameTextLayer(
          content: '{model}',
          anchor: FrameAnchor.bottomRight,
          dx: 0.05,
          dy: 0.03,
          // 新建文字默认要给「一眼看得见」的大小。0.014 在 1080 宽的照片上
          // 只有 15px，用户加完第一反应是「我加的字呢」。
          sizeRatio: 0.018,
          color: ink,
        ),
      FrameRectLayer() => FrameRectLayer(
          width: 0.3,
          height: 0.09,
          radius: 0.004,
          color: ink,
          anchor: FrameAnchor.bottomRight,
          dx: 0.04,
          dy: 0.04,
        ),
      FrameLineLayer() => FrameLineLayer(
          fromX: 0.08,
          fromY: 0.5,
          toX: 0.92,
          toY: 0.5,
          lineWidth: 0.0012,
          color: ink,
        ),
      FrameLogoLayer() => FrameLogoLayer(
          heightRatio: 0.03,
          color: ink,
          anchor: FrameAnchor.topRight,
          dx: 0.04,
          dy: 0.04,
        ),
    };
  }

  /// 模板里第一个文字/线条的颜色，作为新图层的默认墨色。
  String _inkOf() {
    for (final l in _t.layers) {
      if (l is FrameTextLayer) return l.color;
      if (l is FrameLineLayer) return l.color;
      if (l is FrameLogoLayer) return l.color;
    }
    return '#111111';
  }

  void _addLayer(FrameLayer seed) {
    var layer = _newLayer(seed);
    // 新图层贴着同锚点已有图层往上排一行，否则默认位置会正好叠在
    // 已有文字上，用户以为「点了没反应」。
    if (layer is FrameTextLayer || layer is FrameRectLayer || layer is FrameLogoLayer) {
      final dy = _freeDy(layer.anchor);
      layer = placedLayer(layer, dy: dy);
    }
    final next = [..._t.layers, layer];
    _t = _t.copyWith(layers: next);
    setState(() {
      _selected = next.length - 1;
      _tab = _Tab.content;
    });
    _commit('加${_layerLabel(layer)}');
    _schedule();
  }

  /// 同锚点图层里最靠内的那个再往里让一格。
  double _freeDy(FrameAnchor anchor) {
    var maxDy = -1.0;
    for (final l in _t.layers) {
      if (l is FrameLineLayer) continue;
      if (l.anchor == anchor && l.dy > maxDy) maxDy = l.dy;
    }
    if (maxDy < 0) return 0.035;
    return (maxDy + 0.055).clamp(0.0, 0.35);
  }

  FrameLayer _cloneLayer(FrameLayer l) => switch (l) {
        FrameTextLayer x => x.copyWith(),
        FrameRectLayer x => x.copyWith(),
        FrameLineLayer x => x.copyWith(),
        FrameLogoLayer x => x.copyWith(),
      };

  void _duplicateLayer(int index) {
    if (index < 0 || index >= _t.layers.length) return;
    final copy = _cloneLayer(_t.layers[index]);
    final next = [..._t.layers];
    // 副本往内挪一点，不然完全盖住原件、看着像没反应。
    next.insert(index + 1, placedLayer(copy, dx: copy.dx + 0.02, dy: copy.dy + 0.02));
    _t = _t.copyWith(layers: next);
    setState(() => _selected = index + 1);
    _commit('复制元素');
    _schedule();
  }

  void _removeLayer(int index) {
    if (index < 0 || index >= _t.layers.length) return;
    final removed = _t.layers[index];
    final next = [..._t.layers]..removeAt(index);
    _t = _t.copyWith(layers: next);
    setState(() {
      _selected = next.isEmpty ? -1 : math.min(index, next.length - 1);
    });
    _commit('删除${_layerLabel(removed)}');
    _schedule();
    // 这里的「撤销」直接走历史栈，不再自己拼回一份 layers——
    // 两条撤销路径各修各的，早晚会出现「条子说撤销了、历史里还留着」。
    _toast('已删除${_layerLabel(removed)}', onUndo: _undo, seconds: 4);
  }

  void _moveLayer(int index, int delta) {
    final to = index + delta;
    if (index < 0 || index >= _t.layers.length || to < 0 || to >= _t.layers.length) {
      return;
    }
    final next = [..._t.layers];
    final layer = next.removeAt(index);
    next.insert(to, layer);
    _t = _t.copyWith(layers: next);
    setState(() => _selected = to);
    _commit('调整顺序');
    _schedule();
  }

  // ————————————————————————— 整体缩放 —————————————————————————

  void _applyMatteK(double k) {
    if (k <= 0 || _matteK <= 0) return;
    final r = k / _matteK;
    final c = _t.canvas;
    _matteK = k;
    _t = _t.copyWith(
      canvas: c.copyWith(
        top: (c.top * r).clamp(0.0, 0.20),
        right: (c.right * r).clamp(0.0, 0.20),
        bottom: (c.bottom * r).clamp(0.0, 0.20),
        left: (c.left * r).clamp(0.0, 0.20),
      ),
    );
    _commit('边距');
    _schedule();
  }

  void _applySizeK(double k) {
    if (k <= 0 || _sizeK <= 0) return;
    final r = k / _sizeK;
    _sizeK = k;
    _t = _t.copyWith(
      layers: [
        for (final l in _t.layers)
          if (l is FrameTextLayer)
            l.copyWith(sizeRatio: (l.sizeRatio * r).clamp(0.004, 0.08))
          else if (l is FrameLogoLayer)
            l.copyWith(heightRatio: (l.heightRatio * r).clamp(0.01, 0.12))
          else
            l,
      ],
    );
    _commit('字号');
    _schedule();
  }

  /// 把所有文字/线条/品牌标换成同一个墨色。色块不动——色块是底不是字。
  void _unifyInk(String hex) {
    _t = _t.copyWith(
      layers: [
        for (final l in _t.layers)
          switch (l) {
            FrameTextLayer x => x.copyWith(color: hex),
            FrameLineLayer x => x.copyWith(color: hex),
            FrameLogoLayer x => x.copyWith(color: hex),
            FrameRectLayer x => x,
          }
      ],
    );
    _commit('统一字色');
    _schedule();
  }

  void _resetAll() {
    setState(() {
      _t = _opened.copyWith(name: _t.name);
      _matteK = 1;
      _sizeK = 1;
      _selected = _firstLayerIndex;
    });
    _commit('还原');
    _schedule(const Duration(milliseconds: 60));
  }

  /// 一键移除边框效果：留白清零、元素全清，回到满幅原图。
  ///
  /// 刻意不留任何文字——「移除边框」的意思就是「我不要这张纸了」。
  /// 误点了也不慌：这一步照样进历史，顶栏的撤销能退回去。
  void _removeFrame() {
    setState(() {
      _t = _t.copyWith(
        canvas: const FrameCanvas(
          top: 0,
          right: 0,
          bottom: 0,
          left: 0,
          color: '#FFFFFF',
        ),
        layers: const [],
      );
      _matteK = 1;
      _sizeK = 1;
      _selected = -1;
    });
    _commit('移除边框');
    _schedule(const Duration(milliseconds: 60));
    _toast('已移除边框，可撤销');
  }

  /// 把当前效果导出到系统相册，等于「先看一眼真成品」。
  ///
  /// 走完整导出链路而不是把预览图存下来：预览是缩放过的，存进相册会糊，
  /// 而且没有 EXIF——用户拿它发给别人，别人看不到拍摄信息。
  /// 选一张本地图片当 logo。
  ///
  /// 复制进应用私有目录再引用：系统选择器给的授权重启就失效，模板里存
  /// `content://` 等于存了个死链。
  Future<void> _pickLogoImage(int index, FrameLogoLayer layer) async {
    try {
      final picked = await FilesService.instance.pick();
      if (picked == null || !mounted) return;
      final path = await FrameLogoStore.instance
          .addFromBytes(picked.bytes, name: picked.name);
      if (!mounted) return;
      // await 期间图层列表可能被改过（删了别的图层），按实例重新定位。
      final at = _t.layers.indexOf(layer);
      // 首次换图顺手把高度从 3% 抬到 5%：3% 对字标合适，对方形/圆形图章
      // 只有二十几像素，用户会以为「选了没生效」。
      final bump = !layer.hasImage && layer.heightRatio <= 0.031;
      _replaceLayer(
        at >= 0 ? at : index,
        layer.copyWith(
          imagePath: path,
          heightRatio: bump ? 0.05 : null,
        ),
        label: '换成图片 logo',
      );
      _toast('已换成图片 logo');
    } catch (e) {
      if (mounted) _toast('这张图片读不了：$e');
    }
  }

  Future<void> _saveToGallery() async {
    final photo = widget.photo;
    if (photo == null) {
      _toast('没有照片，存不了');
      return;
    }
    setState(() => _busy = true);
    // 全尺寸出片要十几秒（32MP 实测 20 秒上下），右上角那个 13px 转圈太轻，
    // 不说一句用户会以为按钮没反应。写清「在做什么」比写「请稍候」有用。
    _toast('正在按原图尺寸渲染，稍等十几秒', seconds: 20);
    ui.Image? base;
    ui.Image? rendered;
    try {
      // 底图必须重新按全尺寸渲染，**不能**复用 `_source`。
      //
      // `_source` 是 820px 的预览图：为了拖滑杆时实时重合成才压这么小，
      // 直接拿它加留白存进相册，成品短边只剩 800 上下——手机上看着就是糊的，
      // 而预览（屏幕里那 46% 高度的小画面）完全看不出问题。这是「预览挺清楚、
      // 存下来却糊」的真正来源。
      final record = await EditStore.instance.load(photo.path);
      base = await EditRenderer.render(
        photo: photo,
        doc: record.doc,
        maxDim: FrameExport.exportSourceMaxDim,
        fullRawPreview: true,
      );
      rendered = await FrameCompositor.compose(
        photo: base,
        template: _t,
        vars: _previewVars,
      );
      // 合成完立刻放掉底图：全尺寸下两张同时驻留要多占几百 MB。
      base.dispose();
      base = null;
      const options =
          ExportOptions(format: 'jpeg', quality: 100, suffix: '_frame');
      final author = _vars['author'];
      final copyright = _vars['copyright'];
      final meta = _exif == null
          ? null
          : ExifMeta.fromExif(
              _exif!,
              width: rendered.width,
              height: rendered.height,
              artist: author.isEmpty ? null : author,
              copyright: copyright.isEmpty ? null : copyright,
            );
      final encoded = await ExportEncoder.encode(rendered, options, meta: meta);
      Uint8List? app1;
      if (meta != null) app1 = ExifWriter.buildApp1(meta);
      final raw = widget.photo?.fileName ?? 'frame';
      final dot = raw.lastIndexOf('.');
      final stem = dot > 0 ? raw.substring(0, dot) : raw;
      final fileName = '$stem${options.suffix}.${options.extension}';
      await GalleryService().saveToGallery(
        encoded.bytes,
        fileName,
        format: options.format,
        quality: options.quality,
        exif: app1,
        icc: encoded.icc,
      );
      // 顺手记一条成品：预览图在应用私有目录，删记录不会动系统相册。
      // 记录失败不影响「已存到相册」这个主结果，所以单独 try。
      try {
        final preview = await _previewPng(rendered, maxEdge: 640);
        if (preview != null) {
          await FrameResultStore.instance.add(
            previewPng: preview,
            sourceName: stem,
            templateName: _t.name,
            galleryName: fileName,
            width: rendered.width,
            height: rendered.height,
            bytes: encoded.bytes.length,
          );
        }
      } catch (_) {
        // 记录失败就算了，相册里的文件已经在。
      }
      _toast('已存到相册 · 成品集里也能看到');
    } catch (e) {
      _toast('保存失败：$e');
    } finally {
      base?.dispose();
      rendered?.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 分享成品：2048 长边的 JPEG 写进缓存目录，直接调系统分享面板。
  ///
  /// 不走相册——想发朋友圈的人不需要相册里多一张 17MB 的原图。
  /// 也不写成品集记录：那里是「存到相册」的账本，分享不算存过。
  Future<void> _shareFinal() async {
    final photo = widget.photo;
    if (photo == null) {
      _toast('没有照片，分享不了');
      return;
    }
    setState(() => _busy = true);
    _toast('正在生成分享图…', seconds: 20);
    ui.Image? base;
    ui.Image? rendered;
    try {
      final record = await EditStore.instance.load(photo.path);
      base = await EditRenderer.render(
        photo: photo,
        doc: record.doc,
        // 2048 长边：发微信、发朋友圈都会被二次压缩，再大只是更慢。
        maxDim: 2048,
        fullRawPreview: true,
      );
      rendered = await FrameCompositor.compose(
        photo: base,
        template: _t,
        vars: _previewVars,
      );
      base.dispose();
      base = null;
      const options =
          ExportOptions(format: 'jpeg', quality: 100, suffix: '_frame');
      final encoded = await ExportEncoder.encode(rendered, options);
      final raw = photo.fileName;
      final dot = raw.lastIndexOf('.');
      final stem = dot > 0 ? raw.substring(0, dot) : raw;
      final path = await GalleryService().saveToCache(
        encoded.bytes,
        '$stem${options.suffix}.${options.extension}',
        format: options.format,
        quality: options.quality,
        icc: encoded.icc,
      );
      final ok = await MediaBridge.shareFile(path, mime: 'image/jpeg');
      if (ok) {
        _toast('已打开分享');
      } else if (mounted) {
        _toast('没有可以接收分享的应用');
      }
    } catch (e) {
      _toast('分享失败：$e');
    } finally {
      base?.dispose();
      rendered?.dispose();
      if (mounted) setState(() => _busy = false);
    }
  }

  void _openResults() {
    Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const FrameResultsPage()),
    );
  }

  /// 缩小并按 PNG 编码，给成品集当预览图。
  ///
  /// 不直接存成片字节：成片可能是 3MB 的 JPEG 中间体，存 100 条就是几百 MB，
  /// 而预览只需要 640 长边 —— 在手机屏上看已经够清楚。
  static Future<Uint8List?> _previewPng(ui.Image src,
      {int maxEdge = 640}) async {
    final scale = maxEdge / math.max(src.width, src.height);
    final w = math.max(1, (src.width * scale).round());
    final h = math.max(1, (src.height * scale).round());
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      src,
      ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final picture = recorder.endRecording();
    final thumb = await picture.toImage(w, h);
    picture.dispose();
    try {
      final data = await thumb.toByteData(format: ui.ImageByteFormat.png);
      return data?.buffer.asUint8List();
    } finally {
      thumb.dispose();
    }
  }

  /// 页内提示。[onUndo] 给了就在右侧挂「撤销」（删除元素时用）。
  ///
  /// 自带计时器，到点必走；新提示直接顶掉旧的，不排队——排队会让用户
  /// 连点几下之后盯着一条已经过期的提示等好几秒。
  void _toast(String text, {VoidCallback? onUndo, int seconds = 2}) {
    if (!mounted) return;
    _toastTimer?.cancel();
    setState(() {
      _toastSeq++;
      _toastText = text;
      _toastAction = onUndo;
    });
    _toastTimer = Timer(Duration(seconds: seconds), () {
      if (!mounted) return;
      setState(() {
        _toastText = null;
        _toastAction = null;
      });
    });
  }

  void _dismissToast() {
    _toastTimer?.cancel();
    if (_toastText == null) return;
    setState(() {
      _toastText = null;
      _toastAction = null;
    });
  }

  // ————————————————————————— 历史 —————————————————————————

  bool get _canUndo => _cursor > 0;

  bool get _canRedo => _cursor < _steps.length - 1;

  /// 记录一步。同名操作在 900ms 内连续触发时**合并**成一步——拖一次滑杆
  /// 会回调几十遍，不合并的话「撤销」要点几十下才退得回去。
  void _commit(String label) {
    final now = DateTime.now();
    // 撤销之后再做新操作，原来那条「未来」就作废了（与所有编辑器一致）。
    if (_cursor < _steps.length - 1) {
      _steps.removeRange(_cursor + 1, _steps.length);
    }
    final merge = _steps.isNotEmpty &&
        _cursor == _steps.length - 1 &&
        _steps[_cursor].label == label &&
        now.difference(_lastCommitAt) < const Duration(milliseconds: 900);
    if (merge) {
      _steps[_cursor] = _Step(label, _t, _matteK, _sizeK);
    } else {
      _steps.add(_Step(label, _t, _matteK, _sizeK));
      if (_steps.length > _maxSteps) _steps.removeAt(0);
      _cursor = _steps.length - 1;
    }
    _lastCommitAt = now;
    setState(() {});
  }

  void _undo() {
    if (!_canUndo) return;
    _jumpTo(_cursor - 1);
  }

  void _redo() {
    if (!_canRedo) return;
    _jumpTo(_cursor + 1);
  }

  void _jumpTo(int index) {
    if (index < 0 || index >= _steps.length) return;
    final step = _steps[index];
    setState(() {
      _cursor = index;
      _t = step.template;
      _matteK = step.matteK;
      _sizeK = step.sizeK;
      _selected = _selected.clamp(-1, _t.layers.length - 1);
    });
    _schedule(const Duration(milliseconds: 60));
  }

  /// 步骤清单。点任意一步直接跳过去——比连点撤销快，也能看清自己做过什么。
  Future<void> _openHistory() async {
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: appTheme.surface,
      isScrollControlled: true,
      builder: (ctx) {
        final t = appTheme;
        return ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.of(ctx).size.height * 0.6,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                child: Row(
                  children: [
                    Expanded(
                      child: Text('步骤记录',
                          style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: t.text)),
                    ),
                    Text('共 ${_steps.length} 步',
                        style: TextStyle(fontSize: 11, color: t.faint)),
                  ],
                ),
              ),
              Flexible(
                child: ListView.builder(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(10, 0, 10, 16),
                  itemCount: _steps.length,
                  itemBuilder: (_, i) {
                    // 倒序：最新的在最上面，符合「最近做过什么」的直觉。
                    final index = _steps.length - 1 - i;
                    final step = _steps[index];
                    final active = index == _cursor;
                    final future = index > _cursor;
                    return GestureDetector(
                      onTap: () => Navigator.pop(ctx, index),
                      behavior: HitTestBehavior.opaque,
                      child: Container(
                        constraints: const BoxConstraints(minHeight: 40),
                        margin: const EdgeInsets.only(bottom: 4),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: active ? t.selectedFill : Colors.transparent,
                          borderRadius:
                              BorderRadius.circular(t.hardEdges ? 2 : 8),
                        ),
                        child: Row(
                          children: [
                            SizedBox(
                              width: 30,
                              // 从 1 开始数：清单里写「0 打开模板」配上顶栏
                              // 的「步骤 1」，用户会以为少了一步。
                              child: Text('${index + 1}',
                                  style: TextStyle(
                                      fontSize: 10.5,
                                      color: active
                                          ? t.selectedInk.text
                                          : t.faint)),
                            ),
                            Expanded(
                              child: Text(
                                step.label,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: active
                                      ? t.selectedInk.text
                                      : (future ? t.faint : t.text),
                                  fontWeight:
                                      active ? FontWeight.w600 : FontWeight.w400,
                                ),
                              ),
                            ),
                            if (active)
                              Text('当前',
                                  style: TextStyle(
                                      fontSize: 10.5, color: t.selectedInk.text)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        );
      },
    );
    if (picked != null && mounted) _jumpTo(picked);
  }

  Future<void> _save() async {
    final name = _nameCtrl.text.trim();
    final template = _t.copyWith(
      name: name.isEmpty ? '未命名模板' : name,
      builtIn: false,
    );
    await FrameStore.instance.saveUserTemplate(template);
    // 存完顺手清掉换图留下的旧文件：此刻「谁还在引用」是确定的，早点清
    // 才能不攒垃圾（草稿里的路径也算进来，见 pathsIn）。
    await FrameLogoStore.instance.prune(
      keep: {
        ...FrameLogoStore.pathsIn(await FrameStore.instance.all()),
        ...FrameLogoStore.pathsIn([template]),
      },
    );
    if (mounted) Navigator.pop(context, template);
  }

  // ————————————————————————— 拖拽 —————————————————————————

  List<ui.Rect?> _boxes() {
    final source = _source;
    if (source == null) return const [];
    return FrameCompositor.layerBounds(
      photoSize: ui.Size(source.width.toDouble(), source.height.toDouble()),
      template: _t,
      vars: _previewVars,
    );
  }

  void _dragStart(ui.Offset local, double scale) {
    final p = local / scale;
    final boxes = _boxes();
    final pad = 10 / scale;
    var hit = -1;
    for (var i = boxes.length - 1; i >= 0; i--) {
      final b = boxes[i];
      if (b == null) continue;
      if (b.inflate(pad).contains(p)) {
        hit = i;
        break;
      }
    }
    setState(() {
      _dragLayer = hit;
      if (hit >= 0) _selected = hit;
    });
  }

  void _dragBy(ui.Offset delta, FrameLayout layout, double scale) {
    final i = _dragLayer;
    if (i < 0 || i >= _t.layers.length) return;
    final layer = _t.layers[i];
    final s = layout.shortSide;
    if (s <= 0 || scale <= 0) return;
    // 位置 = 锚点 + 朝内 × 偏移 × 短边，屏幕位移要按向内方向折算。
    final k = 1 / (scale * s);
    _place(
      i,
      dx: layer.dx + delta.dx * layer.anchor.inwardX * k,
      dy: layer.dy + delta.dy * layer.anchor.inwardY * k,
      delay: const Duration(milliseconds: 110),
    );
  }

  void _dragEnd(FrameLayout layout) {
    final i = _dragLayer;
    if (i >= 0) {
      final boxes = _boxes();
      final box = i < boxes.length ? boxes[i] : null;
      if (box != null) {
        final p = FrameCompositor.snapPlacement(
          canvasRect: layout.canvasRect,
          box: box,
          shortSide: layout.shortSide,
          threshold: _snapThreshold,
        );
        _place(i, anchor: p.anchor, dx: p.dx, dy: p.dy);
      }
    }
    setState(() => _dragLayer = -1);
  }

  // ————————————————————————— 界面 —————————————————————————

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    return Scaffold(
      backgroundColor: t.bg,
      body: SafeArea(
        child: Column(
          children: [
            _topBar(t),
            Expanded(
              child: LayoutBuilder(builder: (context, box) {
                // 预览占 46%。编辑模板时「看」永远比「调」重要，
                // 之前 42% 加一条底部保存按钮，画面被压得太小。
                final stageH = math.max(160.0, box.maxHeight * 0.46);
                return Column(
                  children: [
                    SizedBox(height: stageH, child: _stage(t)),
                    _hintLine(t),
                    _segBar(t),
                    Expanded(child: _panel(t)),
                  ],
                );
              }),
            ),
          ],
        ),
      ),
    );
  }

  Widget _topBar(AppTheme t) {
    // 只用下限不用固定高度：2 倍字号标题两行会超过 54，写死就是溢出。
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 54),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(4, 2, 8, 2),
        child: Row(
          children: [
            IconButton(
              onPressed: () => Navigator.pop(context),
              icon: Icon(Icons.close, size: 20, color: t.text),
              tooltip: '关闭',
            ),
            Expanded(
              child: GestureDetector(
                onTap: _rename,
                behavior: HitTestBehavior.opaque,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _t.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 15,
                            color: t.text,
                            fontWeight: FontWeight.w600),
                      ),
                      Text(
                        '点名字可改名 · 预览里的文字直接拖',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 10, color: t.faint),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            PopupMenuButton<String>(
              icon: Icon(Icons.more_vert, size: 20, color: t.subtext),
              padding: EdgeInsets.zero,
              tooltip: '更多',
              color: t.surface,
              onSelected: (v) {
                switch (v) {
                  case 'gallery':
                    _saveToGallery();
                  case 'share':
                    _shareFinal();
                  case 'results':
                    _openResults();
                  case 'remove':
                    _removeFrame();
                  case 'reset':
                    _resetAll();
                }
              },
              itemBuilder: (_) => [
                _menuItem('gallery', '存到图库', '把当前效果导进相册'),
                _menuItem('share', '分享到微信 / 朋友圈', '2048 长边，不占相册'),
                _menuItem('results', '相框成品', '看看历次存到相册的成片'),
                _menuItem('remove', '移除边框', '回到满幅原图，可撤销'),
                _menuItem('reset', '还原到刚打开时', '撤销全部改动'),
              ],
            ),
            TextButton(
              onPressed: _save,
              child: Text('完成',
                  style: TextStyle(
                      color: t.accent,
                      fontSize: 15,
                      fontWeight: FontWeight.w700)),
            ),
          ],
        ),
      ),
    );
  }

  PopupMenuItem<String> _menuItem(String value, String title, String hint) {
    final t = appTheme;
    return PopupMenuItem<String>(
      value: value,
      height: 48,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(fontSize: 13, color: t.text)),
          Text(hint, style: TextStyle(fontSize: 10, color: t.faint)),
        ],
      ),
    );
  }

  Future<void> _rename() async {
    _renameCtrl.text = _t.name;
    _renameCtrl.selection = TextSelection(
      baseOffset: 0,
      extentOffset: _t.name.length,
    );
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: appTheme.surface,
        title: Text('模板名称', style: TextStyle(fontSize: 15, color: appTheme.text)),
        content: TextField(
          controller: _renameCtrl,
          autofocus: true,
          style: TextStyle(fontSize: 13.5, color: appTheme.text),
          decoration: InputDecoration(
            isDense: true,
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 8),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('取消', style: TextStyle(color: appTheme.subtext))),
          TextButton(
              onPressed: () => Navigator.pop(ctx, _renameCtrl.text.trim()),
              child: Text('确定', style: TextStyle(color: appTheme.accent))),
        ],
      ),
    );
    if (name == null || name.isEmpty || !mounted) return;
    setState(() {
      _t = _t.copyWith(name: name);
      _nameCtrl.text = name;
    });
    _commit('改名');
  }

  Widget _stage(AppTheme t) {
    final source = _source;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      child: LayoutBuilder(builder: (context, c) {
        final layout = source == null
            ? null
            : FrameCompositor.layoutForSize(
                source.width.toDouble(), source.height.toDouble(), _t);
        final aspect =
            layout == null ? 1.5 : (layout.width / math.max(1, layout.height));
        final h = (c.maxWidth / aspect).clamp(90.0, c.maxHeight);
        final w = h * aspect;
        return Stack(
          children: [
            Center(
              child: SizedBox(
                height: h,
                width: math.min(w, c.maxWidth),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: t.photoBg,
                    borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 10),
                  ),
                  child: layout == null || source == null
                      ? Center(
                          child: Text(
                            widget.photo == null
                                ? '没有照片，参数照样能改'
                                : '正在生成预览…',
                            style: TextStyle(color: t.faint, fontSize: 11.5),
                          ),
                        )
                      : _canvas(t, layout, math.min(w, c.maxWidth), h),
                ),
              ),
            ),
            // 提示条压在预览区的下沿：挡住的是「看」的那块，不挡下面的滑杆。
            // 之前用 floating SnackBar 会盖住面板最后一行，而且不一定自己走。
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: InlineToastBar(
                text: _toastText,
                seq: _toastSeq,
                onAction: _toastAction == null
                    ? null
                    : () {
                        // 先关条子再回退：不关的话，撤销完还挂着一条
                        // 「已删除」，看着像没撤成功。
                        final act = _toastAction;
                        _dismissToast();
                        act?.call();
                      },
              ),
            ),
          ],
        );
      }),
    );
  }

  Widget _canvas(AppTheme t, FrameLayout layout, double boxW, double boxH) {
    final scale = math.min(boxW / layout.width, boxH / layout.height);
    final imageRect = ui.Rect.fromLTWH(
      (boxW - layout.width * scale) / 2,
      (boxH - layout.height * scale) / 2,
      layout.width * scale,
      layout.height * scale,
    );
    return Stack(children: [
      Positioned.fill(
        child: _preview == null
            ? Center(
                child: SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 1.4, color: t.accent),
                ),
              )
            : RawImage(
                image: _preview,
                fit: BoxFit.contain,
                filterQuality: FilterQuality.medium,
              ),
      ),
      Positioned.fromRect(
        rect: imageRect,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (e) => _dragStart(e.localPosition, scale),
          onPanUpdate: (e) => _dragBy(e.delta, layout, scale),
          onPanEnd: (_) => _dragEnd(layout),
          onTapUp: (e) {
            final p = e.localPosition / scale;
            final boxes = _boxes();
            final pad = 10 / scale;
            for (var i = boxes.length - 1; i >= 0; i--) {
              final b = boxes[i];
              if (b != null && b.inflate(pad).contains(p)) {
                setState(() => _selected = i);
                return;
              }
            }
          },
          child: CustomPaint(
            painter: _LayerOverlayPainter(
              boxes: _boxes(),
              selected: _selected,
              // 拖拽时才画九宫格参考线，平时藏起来不干扰看效果。
              dragging: _dragLayer >= 0,
              scale: scale,
              accent: t.highlight,
              grid: t.faint,
            ),
            child: const SizedBox.expand(),
          ),
        ),
      ),
      if (_busy)
        Positioned(
          right: 8,
          top: 8,
          child: SizedBox(
            width: 13,
            height: 13,
            child: CircularProgressIndicator(strokeWidth: 1.3, color: t.accent),
          ),
        ),
    ]);
  }

  Widget _hintLine(AppTheme t) {
    final layer = _dragLayer >= 0 && _dragLayer < _t.layers.length
        ? _t.layers[_dragLayer]
        : null;
    final text = layer == null
        ? '拖动预览里的文字即可挪位置，松手自动对齐'
        : '${_layerLabel(layer)} · 松手吸附到最近的角';
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              _source == null ? '没有照片时也能调参数，只是看不到效果' : text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.faint, fontSize: 10.5),
            ),
          ),
          // 撤销/重做放在预览正下方而不是顶栏：顶栏已经有标题、更多、完成，
          // 再塞两个图标会把模板名压到只剩十几个字。这里本来就空着。
          _histButton(t, Icons.undo, _canUndo ? _undo : null, '撤销'),
          _histButton(t, Icons.redo, _canRedo ? _redo : null, '重做'),
          _stepChip(t),
        ],
      ),
    );
  }

  Widget _histButton(
      AppTheme t, IconData icon, VoidCallback? onTap, String tip) {
    final on = onTap != null;
    return Tooltip(
      message: tip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 8),
        child: SizedBox(
          width: 36,
          height: 34,
          child: Icon(
            icon,
            size: 16,
            // 禁用态不能只靠颜色变淡：深色主题下 t.faint 本来就很淡，
            // 再乘 0.35 几乎看不见，用户会以为按钮没了。
            color: on ? t.subtext : t.faint,
          ),
        ),
      ),
    );
  }

  Widget _stepChip(AppTheme t) {
    return GestureDetector(
      onTap: _openHistory,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 30),
        padding: const EdgeInsets.symmetric(horizontal: 9),
        decoration: BoxDecoration(
          color: t.chip,
          borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 8),
          border: Border.all(color: t.border),
        ),
        child: Center(
          child: Text(
            '步骤 ${_cursor + 1}',
            style: TextStyle(fontSize: 10.5, color: t.subtext),
          ),
        ),
      ),
    );
  }

  /// 分段条。做成胶囊而不是下划线，是因为下划线 tab 在深色主题下太像
  /// 「一排链接」，用户不知道该点哪个；胶囊的选中态有一整块底色，一眼就懂。
  Widget _segBar(AppTheme t) {
    const labels = ['样式', '内容'];
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: t.chip,
          borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 12),
          border: Border.all(color: t.border),
        ),
        child: Row(
          children: [
            for (var i = 0; i < labels.length; i++)
              Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => _tab = _Tab.values[i]),
                  behavior: HitTestBehavior.opaque,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 34),
                    decoration: BoxDecoration(
                      color: _tab == _Tab.values[i]
                          ? t.selectedFill
                          : Colors.transparent,
                      borderRadius:
                          BorderRadius.circular(t.hardEdges ? 1 : 9),
                    ),
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            vertical: 6, horizontal: 4),
                        child: Text(
                          labels[i],
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: _tab == _Tab.values[i]
                                ? FontWeight.w600
                                : FontWeight.w400,
                            color: _tab == _Tab.values[i]
                                ? t.selectedInk.text
                                : t.subtext,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ————————————————————————— 面板 —————————————————————————

  Widget _panel(AppTheme t) {
    return SingleChildScrollView(
      key: ValueKey(_tab),
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 24),
      child: switch (_tab) {
        _Tab.style => _stylePanel(t),
        _Tab.content => _contentPanel(t),
      },
    );
  }

  // ---------------------------- 样式 ----------------------------

  /// 样式：边距 + 底色 + 照片边框。
  ///
  /// 边距只给「整体」一条滑杆加四档快选。四边独立是给设计师的，普通用户
  /// 想的是「白边多一点 / 少一点」；真要精确到某一边，用相框页的留白滑杆。
  Widget _stylePanel(AppTheme t) {
    final c = _t.canvas;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 四档快选放前面、滑杆放后面：先给「一眼能选」的，再给「想微调」的。
        // 反过来的话，标题「边距」紧跟一条 label 是「四边」的滑杆，两个词同义，
        // 看着像两个设置项却只有一个控件。
        _secTitle(t, '边距'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            _miniChip(t, '无边', _matteK < 0.12, () => _applyMatteK(0.06)),
            _miniChip(t, '稍窄', (_matteK - 0.55).abs() < 0.14,
                () => _applyMatteK(0.55)),
            _miniChip(t, '标准', (_matteK - 1).abs() < 0.14,
                () => _applyMatteK(1)),
            _miniChip(t, '宽', (_matteK - 1.8).abs() < 0.3,
                () => _applyMatteK(1.8)),
          ],
        ),
        const SizedBox(height: 8),
        _plainSlider(t, '微调', _matteK, 0.05, 2.4, 2, _applyMatteK),
        const SizedBox(height: 16),
        // 颜色值和标题同行：hex 是精确改色的入口，不该占掉一整行的高度。
        // 标题不能用 _secTitle——它自带 6dp 下边距（给「标题在内容上方的常规
        // 排布」留呼吸），放进 Row 被垂直居中后会整体顶高半截。
        Row(
          children: [
            Expanded(
              child: Text('底色',
                  style: TextStyle(
                      color: t.text,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600)),
            ),
            SizedBox(
              width: 118,
              child: _hexField(
                  t,
                  c.color,
                  (hex) => _update(
                      _t.copyWith(
                          canvas:
                              c.copyWith(color: hex, colorFromPhoto: false)),
                      label: '底色')),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _swatches(t, c.colorFromPhoto ? '' : c.color, (hex) {
          _update(
              _t.copyWith(
                  canvas: c.copyWith(color: hex, colorFromPhoto: false)),
              label: '底色');
        }, palette: _paperTones),
        const SizedBox(height: 4),
        _switchRow(
            t,
            '底色跟着照片走',
            c.colorFromPhoto,
            (v) => _update(_t.copyWith(canvas: c.copyWith(colorFromPhoto: v)),
                label: '底色跟照片')),
        const SizedBox(height: 12),
        // 「照片」讲不通——下面两件是圆角和投影，属于「这块纸长什么样」。
        _secTitle(t, '形状'),
        _ratioSlider(t, '圆角', c.radius, 0, 0.05,
            (v) => _update(_t.copyWith(canvas: c.copyWith(radius: v)),
                label: '圆角')),
        _switchRow(
            t,
            '投影',
            c.shadow,
            (v) => _update(_t.copyWith(canvas: c.copyWith(shadow: v)),
                label: '投影')),
        const SizedBox(height: 18),
        // 「还原」不留在面板底部：它是低频且把一切推倒的动作，和「移除边框」
        // 一起收进右上角的更多菜单，面板只留给会反复调的项。
        HintLine(
          icon: Icons.info_outline,
          text: '改内置模板会自动存成副本，原模板不受影响',
          color: t.faint,
        ),
      ],
    );
  }

  // ---------------------------- 全部文字 ----------------------------

  /// 「全部文字」：字号、字色、字体三项一次改所有文字的开关。
  ///
  /// 做成折叠卡而不是常驻面板：这三项是**批量操作**，用得比「改某一行」
  /// 少得多。收起时只留一行摘要（字号 108% · 宋体），展开才给控件——
  /// 首屏的空间应该留给元素清单。
  Widget _typeCard(AppTheme t) {
    final open = _typeOpen;
    final summary = '字号 ${(_sizeK * 100).round()}% · ${_fontLabel(_dominantFont())}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GestureDetector(
          onTap: () => setState(() => _typeOpen = !open),
          behavior: HitTestBehavior.opaque,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            decoration: BoxDecoration(
              color: t.surface,
              borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 10),
              border: Border.all(color: t.line),
            ),
            child: Row(
              children: [
                Icon(Icons.text_fields, size: 15, color: t.subtext),
                const SizedBox(width: 9),
                Text('全部文字',
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: t.text)),
                const SizedBox(width: 9),
                Expanded(
                  child: Text(
                    summary,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 10.5, color: t.faint),
                  ),
                ),
                Icon(open ? Icons.expand_less : Icons.expand_more,
                    size: 17, color: t.faint),
              ],
            ),
          ),
        ),
        if (open) ...[
          const SizedBox(height: 10),
          // 滑杆叫「全部字号」而不是「字号」：元素属性里也有一个「字号」，
          // 两个同名滑杆同屏出现，用户根本无法判断自己在改谁。
          _plainSlider(t, '全部字号', _sizeK, 0.4, 2.4, 2, _applySizeK),
          const SizedBox(height: 10),
          _swatches(t, '', _unifyInk),
          const SizedBox(height: 4),
          HintLine(
            icon: Icons.format_color_text,
            text: '点色块会把所有文字、线条、品牌标换成同一个颜色',
            color: t.faint,
          ),
          const SizedBox(height: 10),
          Text('全部字体',
              style: TextStyle(color: t.subtext, fontSize: 11)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final f in _fontOrder)
                _miniChip(t, _fontLabel(f), _dominantFont() == f,
                    () => _unifyFont(f)),
            ],
          ),
        ],
      ],
    );
  }

  FrameFont _dominantFont() {
    final count = <FrameFont, int>{};
    for (final l in _t.layers) {
      if (l is FrameTextLayer) count[l.font] = (count[l.font] ?? 0) + 1;
    }
    if (count.isEmpty) return FrameFont.sans;
    return count.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  /// 字体在界面上的排列顺序。枚举本身按「系统默认在前」排，直接照搬会让
  /// 四档读成「黑体 / 等宽 / 宋体 / 粗标」——宋体夹在等宽后面像随机排列。
  static const _fontOrder = [
    FrameFont.sans,
    FrameFont.serif,
    FrameFont.mono,
    FrameFont.brand,
  ];

  String _fontLabel(FrameFont f) => switch (f) {
        FrameFont.sans => '黑体',
        FrameFont.serif => '宋体',
        FrameFont.mono => '等宽',
        FrameFont.brand => '粗标',
      };

  void _unifyFont(FrameFont f) {
    _update(_t.copyWith(layers: [
      for (final l in _t.layers)
        if (l is FrameTextLayer) l.copyWith(font: f) else l,
    ]), label: '统一字体');
  }

  // ---------------------------- 内容 ----------------------------

  /// 内容：一张图上所有的「东西」都在这——文字、色块、线条、品牌标。
  ///
  /// 文字不再单开一段。它本来就是一个元素，单开一段的结果是「想改某行字」
  /// 时先去「文字」找、找不到再去「元素」找，两次都白找。
  Widget _contentPanel(AppTheme t) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _typeCard(t),
        const SizedBox(height: 14),
        _secTitle(t, '加东西'),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _addButton(t, Icons.title, '加文字', FrameTextLayer(content: '')),
            _addButton(t, Icons.square_outlined, '加色块', FrameRectLayer()),
            _addButton(t, Icons.horizontal_rule, '加线条', FrameLineLayer()),
            _addButton(
                t, Icons.branding_watermark_outlined, '加品牌标', FrameLogoLayer()),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Expanded(
              child: Text('图上的元素',
                  style: TextStyle(
                      color: t.text,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600)),
            ),
            Text('${_t.layers.length} 个 · 点一行改它',
                style: TextStyle(fontSize: 10, color: t.faint)),
          ],
        ),
        const SizedBox(height: 8),
        if (_t.layers.isEmpty)
          HintLine(
            icon: Icons.layers_clear_outlined,
            text: '这套模板没有元素了。加一个文字，或者换一套模板。',
            color: t.faint,
          )
        else
          // 倒序：最后画的在最上层，列表也把上层放前面。
          for (var i = _t.layers.length - 1; i >= 0; i--)
            _layerRow(t, i, i == _selected),
        if (_selected >= 0 && _selected < _t.layers.length) ...[
          const SizedBox(height: 10),
          _layerActions(t),
          const SizedBox(height: 6),
          _layerProps(t, _selected),
        ],
      ],
    );
  }

  /// 一行一个元素：左边图标，中间是它在画面上的样子（文字直接显示内容），
  /// 右边是选中后的操作。比一排小胶囊好认——胶囊只写「文字 2」，看不出是哪行。
  Widget _layerRow(AppTheme t, int index, bool selected) {
    final layer = _t.layers[index];
    final ink = selected ? t.selectedInk.text : t.text;
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: GestureDetector(
        onTap: () => setState(() => _selected = index),
        behavior: HitTestBehavior.opaque,
        child: Container(
          constraints: const BoxConstraints(minHeight: 42),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: selected ? t.selectedFill : t.surface,
            borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 10),
            border:
                Border.all(color: selected ? t.selectedColors.border : t.line),
          ),
          child: Row(
            children: [
              Icon(_layerIcon(layer),
                  size: 14, color: selected ? t.selectedInk.text : t.faint),
              const SizedBox(width: 9),
              Expanded(
                child: Text(
                  _layerSummary(layer),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 12, color: ink),
                ),
              ),
              // 模板里写了日期、这张照片却没有 EXIF——不标出来，用户会以为
              // 模板坏了（列表里有、画面上没有）。
              if (_layerBlankOnPhoto(layer))
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text('这张没有',
                      style: TextStyle(fontSize: 10, color: t.faint)),
                ),
              if (selected)
                GestureDetector(
                  onTap: () => _removeLayer(index),
                  behavior: HitTestBehavior.opaque,
                  child: Padding(
                    padding: const EdgeInsets.only(left: 8),
                    child: Icon(Icons.close, size: 15, color: t.danger),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  /// 变量名 → 列表里显示的中文。照片没有 EXIF 时用这些字顶上。
  static const _varLabels = {
    'make': '机身',
    'model': '型号',
    'brandMark': '品牌标',
    'lens': '镜头',
    'focal': '焦距',
    'aperture': '光圈',
    'shutter': '快门',
    'iso': '感光度',
    'date': '日期',
    'time': '时间',
    'filename': '文件名',
    'author': '署名',
    'copyright': '版权',
    'custom': '文字',
  };

  /// 把 `{date} · {time}` 变成「日期 · 时间」。只用于列表展示：原样打印
  /// 花括号，用户会以为是模板出错了。
  String _labelVars(String raw) => raw.replaceAllMapped(
        RegExp(r'\{(\w+)\}'),
        (m) => _varLabels[m.group(1)] ?? m.group(0)!,
      );

  /// 模板里有这一行，但这张照片解析不出内容（典型是没有 EXIF）。
  bool _layerBlankOnPhoto(FrameLayer layer) =>
      layer is FrameTextLayer &&
      layer.content.trim().isNotEmpty &&
      _previewVars.resolve(layer.content).trim().isEmpty;

  /// 列表里那一行写什么：文字层直接显示它此刻的内容（含变量原文），
  /// 空文字给个占位，免得出现一行空白让人以为坏了。
  String _layerSummary(FrameLayer layer) {
    switch (layer) {
      case FrameTextLayer l:
        final raw = l.content.trim();
        if (raw.isEmpty) return '空着（点开填内容）';
        // 能解析就显示解析后的样子（用户认字不认变量名）；解析不出内容时
        // 退回变量名的中文——不能让用户对着一串花括号猜。
        final resolved = _previewVars.resolve(raw).trim();
        final one =
            (resolved.isEmpty ? _labelVars(raw) : resolved).replaceAll('\n', ' ');
        return one.length > 26 ? '${one.substring(0, 26)}…' : one;
      case FrameRectLayer l:
        return l.stroke > 0 ? '描边框' : '色块';
      case FrameLineLayer l:
        if (!l.isDashed) return '线条';
        // 齿孔与条码同样是虚线，靠粗细区分，免得列表里两行都叫「虚线」。
        return l.lineWidth >= 0.012 ? '粗虚线（条码）' : '细虚线（齿孔）';
      case FrameLogoLayer l:
        if (l.hasImage) {
          return '图片 logo · ${l.imagePath!.split('/').last}';
        }
        return l.brand ? '品牌标（自动识别机型）' : '品牌标';
    }
  }

  Widget _addButton(AppTheme t, IconData icon, String label, FrameLayer seed) {
    return Padding(
      padding: const EdgeInsets.only(left: 4),
      child: GestureDetector(
        onTap: () => _addLayer(seed),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 5),
          decoration: BoxDecoration(
            color: t.chip,
            borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 8),
            border: Border.all(color: t.border),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 13, color: t.accent),
              const SizedBox(width: 3),
              Text(label, style: TextStyle(fontSize: 10.5, color: t.subtext)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _layerActions(AppTheme t) {
    final i = _selected;
    return Wrap(
      spacing: 14,
      runSpacing: 8,
      children: [
        _miniAction(t, Icons.arrow_upward, '上移',
            i < _t.layers.length - 1 ? () => _moveLayer(i, 1) : null),
        _miniAction(t, Icons.arrow_downward, '下移', i > 0 ? () => _moveLayer(i, -1) : null),
        _miniAction(t, Icons.copy_all_outlined, '复制', () => _duplicateLayer(i)),
        _miniAction(t, Icons.delete_outline, '删除', () => _removeLayer(i), danger: true),
      ],
    );
  }

  Widget _miniAction(AppTheme t, IconData icon, String label, VoidCallback? onTap,
      {bool danger = false}) {
    final color = onTap == null
        ? t.faint
        : (danger ? t.danger : t.subtext);
    return GestureDetector(
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: color),
          const SizedBox(width: 3),
          Text(label, style: TextStyle(fontSize: 11, color: color)),
        ],
      ),
    );
  }

  Widget _layerProps(AppTheme t, int index) {
    final layer = _t.layers[index];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 属性区属于「选中的那一个」，上面的全局卡属于「全部文字」。
        // 两边都有字号和字体，没有这条标题就分不清在改谁。
        Row(
          children: [
            Icon(Icons.tune, size: 13, color: t.faint),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                '正在改：${_layerSummary(layer)}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 10.5, color: t.faint),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ...switch (layer) {
          FrameTextLayer l => _textProps(t, index, l),
          FrameRectLayer l => _rectProps(t, index, l),
          FrameLineLayer l => _lineProps(t, index, l),
          FrameLogoLayer l => _logoProps(t, index, l),
        },
        const SizedBox(height: 12),
        _secTitle(t, '位置'),
        // 线条用归一化端点定位，锚点对它没有意义。
        if (layer is! FrameLineLayer) ...[
          Text('锚点', style: TextStyle(color: t.subtext, fontSize: 11)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              for (final a in FrameAnchor.values)
                _miniChip(t, _anchorLabel(a), layer.anchor == a,
                    () => _place(index, anchor: a)),
            ],
          ),
          const SizedBox(height: 6),
          _ratioSlider(t, '横向', layer.dx, 0, 0.35, (v) => _place(index, dx: v)),
          _ratioSlider(t, '纵向', layer.dy, 0, 0.35, (v) => _place(index, dy: v)),
        ],
        _ratioSlider(t, '不透明度', layer.opacity, 0.05, 1, (v) {
          final next = _withOpacity(layer, v);
          _replaceLayer(index, next);
        }),
      ],
    );
  }

  FrameLayer _withOpacity(FrameLayer l, double v) => switch (l) {
        FrameTextLayer x => x.copyWith(opacity: v),
        FrameRectLayer x => x.copyWith(opacity: v),
        FrameLineLayer x => x.copyWith(opacity: v),
        FrameLogoLayer x => x.copyWith(opacity: v),
      };

  List<Widget> _textProps(AppTheme t, int index, FrameTextLayer l) {
    return [
      _secTitle(t, '内容'),
      EditTextRow(
        value: l.content,
        placeholder: '点一下写文字，可用 {变量}',
        onTap: () async {
          final next = await showTextEditSheet(
            context,
            title: '文字内容',
            initial: l.content,
            hint: '文字，可用 {变量}',
            chips: FrameVars.keys.toList(),
          );
          if (next == null || !mounted) return;
          _ctrlFor(index, next).text = next;
          _updateText(index, (x) => x.copyWith(content: next));
        },
      ),
      const SizedBox(height: 12),
      _secTitle(t, '文字'),
      _chipRow<FrameFont>(
        t,
        '字体',
        _fontOrder,
        // 名字必须和「文字」段里的一致：同一套字体在全局叫「黑体」、
        // 到这里叫「无衬线」，用户会以为是两种东西。
        _fontLabel,
        l.font,
        (f) => _updateText(index, (x) => x.copyWith(font: f)),
      ),
      _chipRow<FrameTextAlign>(
        t,
        '对齐',
        FrameTextAlign.values,
        (a) => switch (a) {
          FrameTextAlign.left => '左',
          FrameTextAlign.center => '中',
          FrameTextAlign.right => '右',
        },
        l.align,
        (a) => _updateText(index, (x) => x.copyWith(align: a)),
      ),
      _ratioSlider(t, '字号', l.sizeRatio, 0.005, 0.06,
          (v) => _updateText(index, (x) => x.copyWith(sizeRatio: v))),
      _ratioSlider(t, '字距', l.letterSpacingRatio, 0, 0.4,
          (v) => _updateText(index, (x) => x.copyWith(letterSpacingRatio: v))),
      _plainSlider(t, '行高', l.lineHeight, 0.8, 2.4, 2,
          (v) => _updateText(index, (x) => x.copyWith(lineHeight: v))),
      _ratioSlider(t, '最大宽度', l.maxWidthRatio, 0, 1,
          (v) => _updateText(index, (x) => x.copyWith(maxWidthRatio: v))),
      const SizedBox(height: 4),
      _switchRow(t, '竖排', l.vertical,
          (v) => _updateText(index, (x) => x.copyWith(vertical: v))),
      const SizedBox(height: 4),
      Text('颜色', style: TextStyle(color: t.subtext, fontSize: 11)),
      const SizedBox(height: 6),
      _swatches(t, l.color, (hex) => _updateText(index, (x) => x.copyWith(color: hex))),
      const SizedBox(height: 6),
      _hexField(t, l.color, (hex) => _updateText(index, (x) => x.copyWith(color: hex))),
    ];
  }

  List<Widget> _rectProps(AppTheme t, int index, FrameRectLayer l) {
    return [
      _secTitle(t, '色块'),
      _switchRow(t, '铺满画布（内缩）', l.fullBleed,
          (v) => _replaceLayer(index, l.copyWith(fullBleed: v))),
      if (l.fullBleed)
        _ratioSlider(t, '内缩', l.inset, 0, 0.1,
            (v) => _replaceLayer(index, l.copyWith(inset: v)))
      else ...[
        _plainSlider(t, '宽', l.width, 0.02, 1.2, 2,
            (v) => _replaceLayer(index, l.copyWith(width: v))),
        _plainSlider(t, '高', l.height, 0.02, 1.2, 2,
            (v) => _replaceLayer(index, l.copyWith(height: v))),
      ],
      _ratioSlider(t, '圆角', l.radius, 0, 0.06,
          (v) => _replaceLayer(index, l.copyWith(radius: v))),
      _ratioSlider(t, '描边', l.stroke, 0, 0.01,
          (v) => _replaceLayer(index, l.copyWith(stroke: v))),
      Text(l.stroke > 0 ? '描边颜色' : '填充颜色',
          style: TextStyle(color: t.subtext, fontSize: 11)),
      const SizedBox(height: 6),
      _swatches(t, l.color, (hex) => _replaceLayer(index, l.copyWith(color: hex))),
      const SizedBox(height: 6),
      _hexField(t, l.color, (hex) => _replaceLayer(index, l.copyWith(color: hex))),
    ];
  }

  List<Widget> _lineProps(AppTheme t, int index, FrameLineLayer l) {
    return [
      _secTitle(t, '线条'),
      HintLine(
        icon: Icons.info_outline,
        text: '端点是画布归一化坐标：0 = 最左/最上，1 = 最右/最下',
        color: t.faint,
      ),
      const SizedBox(height: 6),
      _plainSlider(t, '起点 X', l.fromX, 0, 1, 2,
          (v) => _replaceLayer(index, l.copyWith(fromX: v))),
      _plainSlider(t, '起点 Y', l.fromY, 0, 1, 2,
          (v) => _replaceLayer(index, l.copyWith(fromY: v))),
      _plainSlider(t, '终点 X', l.toX, 0, 1, 2,
          (v) => _replaceLayer(index, l.copyWith(toX: v))),
      _plainSlider(t, '终点 Y', l.toY, 0, 1, 2,
          (v) => _replaceLayer(index, l.copyWith(toY: v))),
      _ratioSlider(t, '粗细', l.lineWidth, 0.0001, 0.008,
          (v) => _replaceLayer(index, l.copyWith(lineWidth: v))),
      Text('颜色', style: TextStyle(color: t.subtext, fontSize: 11)),
      const SizedBox(height: 6),
      _swatches(t, l.color, (hex) => _replaceLayer(index, l.copyWith(color: hex))),
      const SizedBox(height: 6),
      _hexField(t, l.color, (hex) => _replaceLayer(index, l.copyWith(color: hex))),
    ];
  }

  List<Widget> _logoProps(AppTheme t, int index, FrameLogoLayer l) {
    return [
      _secTitle(t, '品牌标'),
      // 图片档优先：自己的 PNG 比字标更有识别度，也不涉及商标分发。
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: () => _pickLogoImage(index, l),
              icon: const Icon(Icons.image_outlined, size: 16),
              label: Text(l.hasImage ? '换一张图片' : '选一张图片（PNG）',
                  style: const TextStyle(fontSize: 12.5)),
              style: OutlinedButton.styleFrom(
                foregroundColor: t.text,
                side: BorderSide(color: t.border),
                minimumSize: const Size.fromHeight(40),
              ),
            ),
          ),
          if (l.hasImage) ...[
            const SizedBox(width: 8),
            TextButton(
              onPressed: () => _replaceLayer(
                  index, l.copyWith(clearImage: true),
                  label: '清除 logo 图片'),
              style: TextButton.styleFrom(foregroundColor: t.subtext),
              child: const Text('清除', style: TextStyle(fontSize: 12.5)),
            ),
          ],
        ],
      ),
      if (l.hasImage) ...[
        const SizedBox(height: 4),
        HintLine(
          icon: Icons.image_outlined,
          text: '用的是图片 · 读不到时回退到下面的文字',
          color: t.faint,
        ),
      ],
      const SizedBox(height: 6),
      _switchRow(t, '按机型自动映射品牌', l.brand,
          (v) => _replaceLayer(index, l.copyWith(brand: v))),
      if (!l.brand) ...[
        const SizedBox(height: 4),
        EditTextRow(
          value: l.text,
          placeholder: '固定文字（如 LEICA）',
          onTap: () async {
            final next = await showTextEditSheet(
              context,
              title: '品牌标文字',
              initial: l.text,
              hint: '固定文字（如 LEICA）',
              maxLines: 1,
            );
            if (next == null || !mounted) return;
            _ctrlFor(-index - 1, next).text = next;
            _replaceLayer(index, l.copyWith(text: next));
          },
        ),
      ],
      _ratioSlider(t, '大小', l.heightRatio, 0.01, 0.12,
          (v) => _replaceLayer(index, l.copyWith(heightRatio: v))),
      _switchRow(t, '加外框', l.framed,
          (v) => _replaceLayer(index, l.copyWith(framed: v))),
      Text('颜色', style: TextStyle(color: t.subtext, fontSize: 11)),
      const SizedBox(height: 6),
      _swatches(t, l.color, (hex) => _replaceLayer(index, l.copyWith(color: hex))),
    ];
  }

  // ---------------------------- 整体 ----------------------------

  // ————————————————————————— 通用控件 —————————————————————————

  Widget _secTitle(AppTheme t, String title) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(title,
            style: TextStyle(
                color: t.text, fontSize: 12.5, fontWeight: FontWeight.w600)),
      );

  /// 比例滑杆：内部按百分比显示（0.055 → 5.5）。
  Widget _ratioSlider(
    AppTheme t,
    String label,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged,
  ) {
    return _plainSlider(
      t,
      label,
      value * 100,
      min * 100,
      max * 100,
      1,
      (v) => onChanged(v / 100),
    );
  }

  Widget _plainSlider(
    AppTheme t,
    String label,
    double value,
    double min,
    double max,
    int decimals,
    ValueChanged<double> onChanged,
  ) {
    final v = value.clamp(min, max);
    return LrSlider(
      label: label,
      value: v,
      min: min,
      max: max,
      decimals: decimals,
      resetValue: v,
      labelWidth: 62,
      valueWidth: 40,
      onChanged: onChanged,
      onFeedback: (_) {},
    );
  }

  Widget _chipRow<T>(
    AppTheme t,
    String title,
    List<T> items,
    String Function(T) label,
    T selected,
    ValueChanged<T> onPick,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: TextStyle(color: t.subtext, fontSize: 11)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 5,
            runSpacing: 5,
            children: [
              for (final item in items)
                _miniChip(t, label(item), item == selected, () => onPick(item)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniChip(AppTheme t, String label, bool selected, VoidCallback onTap) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? t.selectedFill : t.chip,
          borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 9),
          border: Border.all(color: selected ? t.selectedColors.border : t.border),
        ),
        child: Text(label,
            style: TextStyle(
              color: selected ? t.selectedInk.text : t.subtext,
              fontSize: 11,
            )),
      ),
    );
  }

  Widget _switchRow(
      AppTheme t, String label, bool value, ValueChanged<bool> onChanged) {
    return Row(
      children: [
        Expanded(child: Text(label, style: TextStyle(color: t.subtext, fontSize: 12))),
        Switch(value: value, activeThumbColor: t.accent, onChanged: onChanged),
      ],
    );
  }

  /// 色板。当前色不在色板里时额外补一格，不然「自定义颜色」看着像没选中。
  /// 色板。[palette] 决定这一行给哪些颜色——底色给纸色，文字给墨色。
  ///
  /// 墨色和纸色分成两套是刻意的：改字色时看见一排米白、牛皮色没有意义，
  /// 改底色时看见一排深灰也没有意义。选错色板比没有色板更让人犹豫。
  Widget _swatches(
    AppTheme t,
    String current,
    ValueChanged<String> onPick, {
    List<String> palette = _palette,
  }) {
    final has = palette.any((h) => h.toUpperCase() == current.toUpperCase());
    final extra = current.isNotEmpty && !has ? current : null;
    final all = <String>[?extra, ...palette];
    // 圆点直径按可用宽度均分，保证**永远一行**。写死 28 时，多出「当前色」
    // 那一格会让总宽正好超 22px，第二行只落一个圆点，看着像布局坏了。
    return LayoutBuilder(
      builder: (context, box) {
        const gap = 8.0;
        final raw = (box.maxWidth - gap * (all.length - 1)) / all.length;
        final d = raw.clamp(20.0, 28.0);
        return Wrap(
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final hex in all) _swatchDot(t, hex, current, onPick, d),
          ],
        );
      },
    );
  }

  Widget _swatchDot(AppTheme t, String hex, String current,
      ValueChanged<String> onPick, double size) {
    final selected = current.toUpperCase() == hex.toUpperCase();
    return GestureDetector(
      // 测试用：色板必须永远排成一行，靠 key 取各格位置来钉住这个约束。
      key: ValueKey('swatch-$hex'),
      onTap: () => onPick(hex),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: parseFrameColor(hex),
          shape: BoxShape.circle,
          border: Border.all(
            color: selected ? t.highlight : t.border,
            width: selected ? 2.5 : 1,
          ),
        ),
      ),
    );
  }

  /// 色号输入。同样是「行 + 弹层」，理由见 [_editRow]。
  ///
  /// 顺手修掉一个隐患：老实现每次 build 都 `TextEditingController(text: value)`
  /// 新建一个控制器且从不释放，改几次底色就漏几个——`TextField` 的控制器
  /// 生命周期必须有人管。
  Widget _hexField(AppTheme t, String value, ValueChanged<String> onPick) {
    return EditTextRow(
      value: value,
      placeholder: '#RRGGBB',
      onTap: () async {
        final raw = await showTextEditSheet(
          context,
          title: '色号',
          initial: value,
          hint: '#RRGGBB',
          maxLines: 1,
        );
        if (raw == null || !mounted) return;
        final hex = _normalizeHex(raw);
        if (hex == null) {
          _toast('色号要写成 #RRGGBB');
          return;
        }
        onPick(hex);
      },
    );
  }

  static String? _normalizeHex(String raw) {
    var s = raw.trim().replaceAll('#', '').toUpperCase();
    if (s.length == 3) {
      s = s.split('').map((c) => '$c$c').join();
    }
    if (s.length != 6) return null;
    for (final c in s.codeUnits) {
      final ok = (c >= 48 && c <= 57) || (c >= 65 && c <= 70);
      if (!ok) return null;
    }
    return '#$s';
  }

  TextEditingController _ctrlFor(int index, String content) {
    final c = _ctrls.putIfAbsent(index, () => TextEditingController(text: content));
    if (c.text != content) {
      c.value = TextEditingValue(
        text: content,
        selection: TextSelection.collapsed(offset: content.length),
      );
    }
    return c;
  }

  String _layerLabel(FrameLayer layer) => switch (layer) {
        FrameTextLayer l =>
          l.content.isEmpty ? '空文字' : _short(l.content.replaceAll('{', '').replaceAll('}', '')),
        FrameRectLayer() => '色块',
        FrameLineLayer() => '线条',
        FrameLogoLayer l => l.hasImage
            ? '图片 logo'
            : (l.brand ? '品牌标' : (l.text.isEmpty ? '文字标' : _short(l.text))),
      };

  static String _short(String s) => s.length <= 8 ? s : '${s.substring(0, 8)}…';

  IconData _layerIcon(FrameLayer l) => switch (l) {
        FrameTextLayer() => Icons.title,
        FrameRectLayer() => Icons.square_outlined,
        FrameLineLayer() => Icons.horizontal_rule,
        FrameLogoLayer l => l.hasImage
            ? Icons.image_outlined
            : Icons.branding_watermark_outlined,
      };

  String _anchorLabel(FrameAnchor a) => switch (a) {
        FrameAnchor.topLeft => '左上',
        FrameAnchor.topCenter => '上中',
        FrameAnchor.topRight => '右上',
        FrameAnchor.centerLeft => '左中',
        FrameAnchor.center => '正中',
        FrameAnchor.centerRight => '右中',
        FrameAnchor.bottomLeft => '左下',
        FrameAnchor.bottomCenter => '下中',
        FrameAnchor.bottomRight => '右下',
      };
}

/// 画在照片上的图层选框与九宫格。
///
/// 坐标全是模板的设计空间，画之前整体 scale——这样选框与文字用的是同一套
/// 数字，不会因为取整而偏半像素。
class _LayerOverlayPainter extends CustomPainter {
  final List<ui.Rect?> boxes;
  final int selected;
  final bool dragging;
  final double scale;
  final Color accent;
  final Color grid;

  _LayerOverlayPainter({
    required this.boxes,
    required this.selected,
    required this.dragging,
    required this.scale,
    required this.accent,
    required this.grid,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (dragging) {
      final g = Paint()
        ..color = grid.withValues(alpha: 0.35)
        ..strokeWidth = 0.6;
      for (var i = 1; i < 3; i++) {
        final x = size.width * i / 3;
        final y = size.height * i / 3;
        _dashed(canvas, Offset(x, 0), Offset(x, size.height), g);
        _dashed(canvas, Offset(0, y), Offset(size.width, y), g);
      }
    }
    if (selected < 0 || selected >= boxes.length) return;
    final box = boxes[selected];
    if (box == null) return;
    final r = ui.Rect.fromLTWH(
      box.left * scale,
      box.top * scale,
      box.width * scale,
      box.height * scale,
    ).inflate(2);
    final p = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    canvas.drawRect(r, p);
    // 四角短标记：比整圈描边更像设计软件的选择框。
    final k = math.min(6.0, r.width / 3);
    final q = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    final corners = <Offset>[r.topLeft, r.topRight, r.bottomLeft, r.bottomRight];
    final arms = <List<Offset>>[
      [const Offset(1, 0), const Offset(0, 1)],
      [const Offset(-1, 0), const Offset(0, 1)],
      [const Offset(1, 0), const Offset(0, -1)],
      [const Offset(-1, 0), const Offset(0, -1)],
    ];
    for (var i = 0; i < corners.length; i++) {
      final o = corners[i];
      canvas.drawLine(o, o + arms[i][0] * k, q);
      canvas.drawLine(o, o + arms[i][1] * k, q);
    }
  }

  void _dashed(Canvas canvas, Offset a, Offset b, Paint p) {
    const dash = 4.0;
    const gap = 4.0;
    final total = (b - a).distance;
    if (total <= 0) return;
    final dir = (b - a) / total;
    var t = 0.0;
    while (t < total) {
      final end = math.min(t + dash, total);
      canvas.drawLine(a + dir * t, a + dir * end, p);
      t = end + gap;
    }
  }

  @override
  bool shouldRepaint(_LayerOverlayPainter old) =>
      old.selected != selected ||
      old.dragging != dragging ||
      old.scale != scale ||
      old.boxes.length != boxes.length ||
      old.accent != accent;
}
