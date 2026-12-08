import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../film/film_catalog.dart';
import '../film/film_developer.dart';
import '../film/film_params.dart';
import '../film/film_thumbs.dart';
import '../services/gallery_service.dart';
import '../theme/app_theme.dart';
import '../widgets/lr_slider.dart';

/// 胶片显影页：一张图进暗房，冲洗、印相、裁片边、出片。
///
/// 六个栏目照上游暗房的工序排：胶片 → 画幅 → 打印 → 场景 → 效果 → 图像。
/// 参数本身是**引擎 schema 驱动**的，所以上游以后加参数，这一页不会漏项。
class FilmPage extends StatefulWidget {
  const FilmPage({
    super.key,
    required this.source,
    this.title = '胶片显影',
    this.fileBase = 'camimg',
  });

  /// 已经解码好的源图（调用方持有，本页不释放）。
  final ui.Image source;

  final String title;

  /// 导出文件名前缀。
  final String fileBase;

  @override
  State<FilmPage> createState() => _FilmPageState();
}

class _FilmPageState extends State<FilmPage> {
  final FilmDeveloper _dev = FilmDeveloper();
  FilmPanel _panel = FilmPanel.film;

  /// 面板是否展开。**再点一次当前页签就收起**，照片拿走整块空间。
  ///
  /// 看片时需要的是面积：检查暗部层次、边缘有没有偏色、颗粒对不对，都要
  /// 大图。而调参时又必须看见面板，所以面板和页签分开——页签永远留在最底，
  /// 收起状态下点任意一栏立刻展开。
  bool _panelOpen = true;

  bool _compare = false;
  bool _exporting = false;
  String? _toast;
  Timer? _toastTimer;

  /// 每支胶片的小样（这张照片 + 这支胶片）。
  final Map<String, ui.Image> _thumbs = {};
  ThumbQueue? _thumbQueue;

  /// 小样的 LRU 顺序（最早渲出来的排最前）。
  final List<String> _thumbAge = [];

  /// 胶片卡片的横向滚动：可见窗口决定要渲哪几张。
  final ScrollController _stockScroll = ScrollController();

  /// 当前分类。121 支胶片排成一条横向长龙是没法用的：找不到、也滑不到头，
  /// 所以照参考应用的做法先分类，再在类内横向翻。
  String _filmCategory = '全部';

  /// 分类顺序与参考应用一致；`全部` 放最前，是唯一能一次看到跨类对比的入口。
  static const List<String> _filmCategories = [
    '全部',
    '彩色负片',
    '电影胶片',
    '反转片',
    '黑白',
  ];

  /// 卡片尺寸按真机上的 SpektraLens 量出来的：**100 × 100 的圆角方块**
  /// （圆角 14 dp）、间距 12、名称挂在卡片**下方外面**并居中。
  ///
  /// 这台机器 1080×2354 / dpr 2.625，截图上卡片 260 px 宽、35 px 间距、
  /// 圆角 36 px —— 换算成 dp 就是 99 / 13 / 14。
  static const double _filmCardWidth = 100;
  static const double _filmCardImageHeight = 100;
  static const double _filmCardNameHeight = 18;
  static const double _filmCardGap = 12;
  static const double _filmCardRadius = 14;

  /// 列表项的固定步长（卡片 + 间距）。写死成 `itemExtent` 之后，
  /// 「第 i 张在哪」就是一个乘法，不用量内边距和取整误差。
  static const double _filmCardStride = _filmCardWidth + _filmCardGap;

  /// 架子的总高：上留白 8 + 图 100 + 间距 6 + 名称 18 + 下留白 8。
  static const double _filmRowHeight = 140;

  /// 相纸卡片：同宽，图矮一些（相纸名比胶片名长，名称给两行）。
  static const double _paperCardImageHeight = 72;
  static const double _paperCardNameHeight = 30;
  static const double _paperRowHeight = 120;

  /// 内存里最多留多少张小样。384 长边约 390 kB 一张，48 张约 19 MB；
  /// 目录里有 121 支胶片，全留着是 47 MB，而且用户大概率一辈子不看后一半。
  static const int _thumbCacheLimit = 48;

  @override
  void initState() {
    super.initState();
    _dev.addListener(_onChanged);
    _stockScroll.addListener(_onStockScroll);
    unawaited(_bootstrap());
  }

  Future<void> _bootstrap() async {
    try {
      await _dev.start();
      if (!mounted) return;
      await _dev.open(widget.source);
      if (!mounted) return;
      // 打开时先落在当前这支胶片所属的分类上：用户点进「胶片」通常是想在
      // 同类里换一支，而不是从 121 支的第一支开始滑。
      final current = _dev.catalog?.stock(_dev.settings?.filmStock ?? '');
      if (current != null) {
        setState(() => _filmCategory = current.collectionZh);
        WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToSelected());
      }
      await _startThumbs();
    } catch (e) {
      if (mounted) _showToast('引擎启动失败：$e');
    }
  }

  /// 本分类下要画的胶片。
  List<FilmStock> get _films {
    final catalog = _dev.catalog;
    if (catalog == null) return const [];
    if (_filmCategory == '全部') return catalog.films;
    return [
      for (final f in catalog.films)
        if (f.collectionZh == _filmCategory) f,
    ];
  }

  void _setCategory(String category) {
    if (category == _filmCategory) return;
    setState(() => _filmCategory = category);
    // 换了分类就是换了一张列表：滚动位置必须重算，否则停在上一类的像素
    // 偏移上，会落在新列表的中段甚至超界。等这一帧布局完再动。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollToSelected(reset: true);
      _thumbQueue?.setOrder(_windowOrder());
    });
  }

  /// 把当前选中的那张带到视口中间。分类切换后重新定位也走这里。
  ///
  /// 用固定步长算偏移：列表项宽度写死成 [itemExtent]，第 i 张的左边就在
  /// `i × 步长` 上，不用去猜内边距与小数宽度。刚切完分类时列表的
  /// `maxScrollExtent` 可能还是上一份列表的（跳过去会被夹住），所以目标
  /// 没落到位就下一帧再来一次，最多三次。
  void _scrollToSelected({bool reset = false, int attempt = 0}) {
    if (!_stockScroll.hasClients) {
      if (attempt < 5) {
        WidgetsBinding.instance.addPostFrameCallback(
          (_) => _scrollToSelected(reset: reset, attempt: attempt + 1),
        );
      }
      return;
    }
    if (reset) _stockScroll.jumpTo(0);
    final index = _films.indexWhere(
      (f) => f.id == _dev.settings?.filmStock,
    );
    if (index < 0) return;
    final pos = _stockScroll.position;
    final target = index * _filmCardStride -
        (pos.viewportDimension - _filmCardWidth) / 2;
    _stockScroll.jumpTo(target < 0 ? 0 : target);
    if ((pos.pixels - target).abs() > 1 && attempt < 3) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => _scrollToSelected(attempt: attempt + 1),
      );
    }
  }

  /// 主预览出第一帧之后再起小样队列。
  ///
  /// 顺序不能反：缩略图与主预览共用同一个 worker，先起小样就会让用户盯着
  /// 「正在冲洗第一帧…」多等几秒。所以宁可让卡片先显示色块。
  Future<void> _startThumbs() async {
    await _dev.prepareThumbSource(widget.source);
    if (!mounted || !_dev.thumbReady) return;
    final catalog = _dev.catalog;
    if (catalog == null) return;
    final queue = ThumbQueue(
      render: _renderThumb,
      // 主链路在渲的时候不发请求：让出一帧的时间，主预览才不会一顿一顿。
      isBusy: () => _dev.busy,
    );
    _thumbQueue = queue;
    queue.setOrder(_windowOrder());
    queue.start();
  }

  /// 要渲哪几张：当前选中的排最前，其余是**可见窗口 ±2 张**。
  ///
  /// 目录里 121 支胶片，全量渲是十几秒的活、还要把几十 MB 的小样常驻内存。
  /// 用户真正会看的就是眼前那三四个，所以顺序表只装窗口内的；滑到别处时
  /// [ScrollController] 会把它重新算一遍。
  List<String> _windowOrder() {
    final films = _films;
    if (films.isEmpty) return const [];
    final wanted = _dev.settings?.filmStock;
    // 选中的那支可能不在当前分类里（用户切到别的类看样片）：那种情况下
    // 没必要为它渲一张看不见的小样。
    final current = films.any((f) => f.id == wanted) ? wanted : null;

    var first = 0;
    var last = films.length;
    if (_stockScroll.hasClients) {
      final pos = _stockScroll.position;
      final stride = _filmCardStride;
      first = (pos.pixels / stride).floor() - 2;
      last = ((pos.pixels + pos.viewportDimension) / stride).ceil() + 2;
    } else {
      last = 6;
    }
    first = first.clamp(0, films.length - 1);
    last = last.clamp(first + 1, films.length);

    return [
      ?current,
      for (var i = first; i < last; i++)
        if (films[i].id != current) films[i].id,
    ];
  }

  Future<void> _renderThumb(String stock) async {
    final watch = Stopwatch()..start();
    final image = await _dev.renderStockThumb(stock);
    if (image == null) throw StateError('小样渲染返回空');
    if (!mounted) {
      image.dispose();
      return;
    }
    // 低频诊断日志：一张小样一行，帮你在真机上看出单张成本与命中情况。
    // ignore: avoid_print
    print('[thumb] $stock ${image.width}x${image.height} ${watch.elapsedMilliseconds}ms');
    _remember(stock, image);
    if (mounted) setState(() {});
  }

  /// 存一张小样，顺手按 LRU 淘汰最老的。
  void _remember(String stock, ui.Image image) {
    _thumbs[stock]?.dispose();
    _thumbs[stock] = image;
    _thumbAge
      ..remove(stock)
      ..add(stock);
    while (_thumbAge.length > _thumbCacheLimit) {
      final old = _thumbAge.removeAt(0);
      if (old == stock) continue;
      _thumbs.remove(old)?.dispose();
      // 淘汰了就得让它能重渲，否则滑回去是一格空白。
      _thumbQueue?.forget(old);
    }
  }

  void _onStockScroll() {
    final queue = _thumbQueue;
    if (queue == null) return;
    queue.setOrder(_windowOrder());
  }

  void _onChanged() {
    if (!mounted) return;
    // 换了胶片就把顺序重排：用户刚点的那支要第一个渲（还没渲过的话）。
    _thumbQueue?.setOrder(_windowOrder());
    setState(() {});
  }

  void _showToast(String text, {int seconds = 2}) {
    _toastTimer?.cancel();
    setState(() => _toast = text);
    _toastTimer = Timer(Duration(seconds: seconds), () {
      if (mounted) setState(() => _toast = null);
    });
  }

  @override
  void dispose() {
    _toastTimer?.cancel();
    _stockScroll.removeListener(_onStockScroll);
    _stockScroll.dispose();
    _thumbQueue?.dispose();
    for (final image in _thumbs.values) {
      image.dispose();
    }
    _thumbs.clear();
    _dev.removeListener(_onChanged);
    _dev.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        backgroundColor: t.bg,
        iconTheme: IconThemeData(color: t.text),
        title: Text(widget.title, style: TextStyle(color: t.text, fontSize: 16)),
        actions: [
          TextButton(
            onPressed: _exporting || !_dev.opened ? null : _export,
            child: Text(
              _exporting ? '导出中…' : '导出',
              style: TextStyle(
                color: _dev.opened ? t.accent : t.subtext,
                fontSize: 13.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
      body: Stack(
        children: [
          Column(
            children: [
              Expanded(child: _canvas(t)),
              // 面板收起时这一整块（状态行 + 工具卡）高度归零，照片拿走全部
              // 空间。用 `AnimatedSize` 而不是直接删节点：高度突变会让画面
              // 一帧跳一下，像闪屏；190 ms 的收放读起来是「面板缩回去了」。
              AnimatedSize(
                duration: const Duration(milliseconds: 190),
                curve: Curves.easeOutCubic,
                alignment: Alignment.topCenter,
                clipBehavior: Clip.hardEdge,
                child: !_panelVisible
                    ? const SizedBox(width: double.infinity, height: 0)
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _statusLine(t),
                          // **面板是一张浮起来的圆角卡，页签是一条独立的长条**。
                          // 真机上 SpektraLens 的面板左右各留 14 dp、圆角 18、底色比页面
                          // 亮一档（页面 #000 / 面板 #16141A / 药丸 #241F28）；页签是另一条
                          // 同色长条，落在这张卡下面。三档底色把「照片 / 工具 / 导航」分成
                          // 三层，比通铺到底的一整块更容易读。
                          Container(
                            height: 322,
                            margin: const EdgeInsets.fromLTRB(14, 0, 14, 0),
                            decoration: BoxDecoration(
                              color: t.surface,
                              borderRadius: BorderRadius.circular(18),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: _panelBody(t),
                          ),
                        ],
                      ),
              ),
              const SizedBox(height: 8),
              _panelTabs(t),
            ],
          ),
          if (_toast != null)
            Positioned(
              left: 16,
              right: 16,
              bottom: 16,
              child: _toastBar(t, _toast!),
            ),
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 画布
  // -------------------------------------------------------------------------

  Widget _canvas(AppTheme t) {
    final image = _compare ? _dev.source : _dev.image;
    return GestureDetector(
      onLongPressStart: (_) => setState(() => _compare = true),
      onLongPressEnd: (_) => setState(() => _compare = false),
      child: Container(
        color: t.bg,
        alignment: Alignment.center,
        // 面板收起时内边距一起撤掉：照片多半是宽度受限的（横向画幅或
        // 4:3 竖屏照），少了这 10 dp，画面能再宽 2%——比起空出来的高度，
        // 这几像素是唯一真的能变大的一边。
        padding: EdgeInsets.all(_panelVisible ? 10 : 0),
        child: image == null
            ? _placeholder(t)
            : Stack(
                fit: StackFit.expand,
                children: [
                  Center(
                    child: RawImage(image: image, fit: BoxFit.contain),
                  ),
                  if (_dev.busy && _dev.image != null)
                    const Positioned(
                      right: 4,
                      top: 4,
                      child: SizedBox(
                        width: 12,
                        height: 12,
                        child: CircularProgressIndicator(strokeWidth: 1.6),
                      ),
                    ),
                  if (_compare)
                    Positioned(
                      left: 8,
                      top: 8,
                      child: _tag(t, '原图'),
                    ),
                  // 面板收起后状态行一起收走，名字改成一枚压在画面左下角的小
                  // 标签：铺满屏幕是为了看细节，但「现在看的是哪一支」不能丢。
                  if (!_panelVisible && _stockLabel.isNotEmpty)
                    Positioned(
                      left: 6,
                      bottom: 4,
                      child: IgnorePointer(
                        child: _tag(t, _stockLabel, maxWidth: 250),
                      ),
                    ),
                  // 长按提示：从状态行搬到这里。画布右下角本来就空着，而
                  // 它在状态行里会把胶片名挤成半截。
                  Positioned(
                    right: 6,
                    bottom: 4,
                    child: IgnorePointer(
                      child: Text(
                        '长按看原图',
                        style: TextStyle(
                          color: t.subtext.withValues(alpha: 0.55),
                          fontSize: 9.5,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  Widget _placeholder(AppTheme t) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      SizedBox(
        width: 18,
        height: 18,
        child: CircularProgressIndicator(
          strokeWidth: 1.8,
          color: t.accent,
        ),
      ),
      const SizedBox(height: 12),
      Text(
        _dev.error ?? '正在冲洗第一帧…',
        textAlign: TextAlign.center,
        style: TextStyle(color: _dev.error == null ? t.subtext : t.danger, fontSize: 12),
      ),
    ],
  );

  Widget _tag(AppTheme t, String text, {double? maxWidth}) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
    constraints: maxWidth == null ? null : BoxConstraints(maxWidth: maxWidth),
    decoration: BoxDecoration(
      color: t.bg.withValues(alpha: 0.72),
      borderRadius: BorderRadius.circular(4),
    ),
    child: Text(
      text,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(color: t.subtext, fontSize: 10.5),
    ),
  );

  /// 「Portra 400 · Fujifilm Crystal Archive」——收起面板时压在画面角上的
  /// 那一行。相纸没选（直接扫描）就只写胶片名。
  String get _stockLabel {
    final s = _dev.settings;
    final stock = _dev.catalog?.stock(s?.filmStock ?? '');
    if (stock == null) return '';
    final paper = _dev.catalog?.stock(s?.printStock ?? '');
    return paper == null
        ? stock.shortName
        : '${stock.shortName} · ${paper.shortName}';
  }

  /// 一行状态：这张底片现在过的是哪支胶片、哪张相纸，右边是这一帧的成本。
  ///
  /// 原来右边还挤着「长按看原图」，三段抢一条 411 dp 的线，结果胶片名被截成
  /// `Portra 400 · P...`——名字只剩一半，等于没写。提示语挪到画布右下角
  /// （那里本来就空着），这一行只留真正在变的东西。
  Widget _statusLine(AppTheme t) {
    final s = _dev.settings;
    final stock = _dev.catalog?.stock(s?.filmStock ?? '');
    final paper = _dev.catalog?.stock(s?.printStock ?? '');
    final engrave = [_dev.lastTier, if (_dev.lastRenderMs > 0) '${_dev.lastRenderMs} ms']
        .join(' · ');
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: Text.rich(
              TextSpan(
                children: [
                  TextSpan(
                    text: stock?.shortName ?? '—',
                    style: TextStyle(color: t.text, fontSize: 11.5),
                  ),
                  if (paper != null)
                    TextSpan(
                      text: '  ·  ${paper.shortName}',
                      style: TextStyle(color: t.subtext, fontSize: 11.5),
                    ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (engrave.isNotEmpty) ...[
            const SizedBox(width: 10),
            Text(
              engrave,
              style: TextStyle(
                color: t.subtext,
                fontSize: 10.5,
                fontFamily: AppTheme.kMonoFamily,
              ),
            ),
          ],
        ],
      ),
    );
  }

  // -------------------------------------------------------------------------
  // 栏目
  // -------------------------------------------------------------------------

  /// 面板真的占着位置吗。引擎还没起来时面板里是空的（`_panelBody` 返回
  /// `SizedBox.shrink()`），留一张 322 dp 的白卡在那儿只会挡住照片。
  bool get _panelVisible => _panelOpen && _dev.opened;

  /// 点页签：换栏；点**当前这一栏**则收起。
  ///
  /// 收起之后页签不再高亮任何一格——没有药丸，才读得出「面板关着」。
  /// 点别的栏一定展开：不能让用户觉得点了没反应。
  void _tapPanel(FilmPanel panel) {
    setState(() {
      if (_panelVisible && panel == _panel) {
        _panelOpen = false;
      } else {
        _panel = panel;
        _panelOpen = true;
      }
    });
  }

  /// 六个页签：**底部一条圆角长条，等分六格，选中的那一格是一枚提亮的药丸**。
  ///
  /// 真机上的 SpektraLens 就是这样（截图里「胶片」是一枚比底槽更亮的圆角
  /// 药丸 + 强调色文字，其余三格是灰字）。它是 iOS 分段控件（segmented
  /// control）的形状：外槽一个圆角，选中项在槽里滑动。
  Widget _panelTabs(AppTheme t) {
    final open = _panelVisible;
    return Container(
      margin: const EdgeInsets.fromLTRB(14, 0, 14, 10),
      height: 46,
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(23),
      ),
      child: Row(
        children: [
          for (final panel in FilmPanel.values)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => _tapPanel(panel),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  curve: Curves.easeOut,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: open && panel == _panel
                        ? t.chip
                        : Colors.transparent,
                    borderRadius: BorderRadius.circular(19),
                  ),
                  child: Text(
                    panel.label,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: open && panel == _panel
                          ? FontWeight.w600
                          : FontWeight.w400,
                      color: open && panel == _panel ? t.accent : t.subtext,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _panelBody(AppTheme t) {
    if (!_dev.opened) {
      return const SizedBox.shrink();
    }
    // 效果栏里的画幅格式由自定义胶囊块渲染（带 16 个画幅的中文名），
    // 字段行里那一项要排掉，否则「画幅格式」这一行会出现两次；胶片/相纸同理，
    // 换胶片、换相纸都由卡片包办，再留一行下拉就是同一件事的两个入口。
    final fields = [
      for (final f in _dev.fieldsOf(_panel))
        if (!(_panel == FilmPanel.effects && f.name == 'overscan_format'))
          if (!(_panel == FilmPanel.film && f.name == 'film_stock'))
            if (!(_panel == FilmPanel.print && f.name == 'print_stock')) f,
    ];
    // 标签列与数值列整栏统一：逐行自适应会让轨道左右端参差不齐，
    // 一栏里十几条滑杆并排时特别显眼。
    final labelWidth = _labelWidthOf(fields);
    final valueWidth = _valueWidthOf(fields);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
      children: [
        if (_panel == FilmPanel.film) ..._filmPickers(t),
        if (_panel == FilmPanel.print) ..._printPickers(t),
        if (_panel == FilmPanel.effects) ..._edgePickers(t),
        for (final f in fields)
          _row(t, f, labelWidth: labelWidth, valueWidth: valueWidth),
      ],
    );
  }

  /// 本栏最长的滑杆标签需要多宽。
  ///
  /// [sliderLabelWidth] 把上限压在 66，是为了老面板那批 4~5 字标签；
  /// 这里的标签有 6~7 字的（"镜头像差柔化"），压到 66 就会截成"镜头像差…"，
  /// 两个参数一眼分不出来。
  double _labelWidthOf(List<FilmParamField> fields) {
    var maxLen = 0;
    for (final f in fields) {
      if (!f.isSlider) continue;
      if (f.label.runes.length > maxLen) maxLen = f.label.runes.length;
    }
    if (maxLen == 0) return 66;
    return (maxLen * 11.5 + 6).clamp(26.0, 82.0);
  }

  double _valueWidthOf(List<FilmParamField> fields) {
    final ranges = <SliderRange>[
      for (final f in fields)
        if (f.isSlider) (min: f.lo!, max: f.hi!, decimals: _decimalsFor(f)),
    ];
    if (ranges.isEmpty) return 34;
    return sliderValueWidth(ranges);
  }

  // -------------------------------------------------------------------------
  // 胶片 / 相纸卡片
  // -------------------------------------------------------------------------

  List<Widget> _filmPickers(AppTheme t) {
    final catalog = _dev.catalog;
    final settings = _dev.settings;
    if (catalog == null || settings == null) return const [];
    final films = _films;
    return [
      // 不再重复一个「胶片 / 50 种」的小标题：上面那排页签已经写着「胶片」，
      // 再叠一行只会把分类栏和卡片一起往下推（面板只有 252 dp）。
      _categoryBar(t),
      SizedBox(
        height: _filmRowHeight,
        child: ListView.builder(
          controller: _stockScroll,
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(top: 8, bottom: 8),
          itemExtent: _filmCardStride,
          itemCount: films.length,
          itemBuilder: (_, i) => Padding(
            padding: const EdgeInsets.only(right: _filmCardGap),
            child: _stockCard(
              t,
              stock: films[i],
              selected: films[i].id == settings.filmStock,
              thumb: _thumbs[films[i].id],
              onTap: () => _dev.setFilm(films[i].id),
            ),
          ),
        ),
      ),
      const SizedBox(height: 6),
    ];
  }

  /// 分类行：**五等分铺满，选中给一枚圆角药丸**。
  ///
  /// 这是真机上 SpektraLens 的样子（截图上「全部」是深色药丸 + 强调色文字，
  /// 其余四项是灰字，五格均分到两端）。之前我按桌面版猜成"靠左一簇 +
  /// 文字下划线"，是错的——桌面版是 macOS 的侧栏，手机版是另一套。
  Widget _categoryBar(AppTheme t) {
    return SizedBox(
      height: 36,
      child: Row(
        children: [
          for (final category in _filmCategories)
            Expanded(
              child: Center(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () => _setCategory(category),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: category == _filmCategory
                          ? t.chip
                          : Colors.transparent,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Text(
                      category,
                      maxLines: 1,
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: category == _filmCategory
                            ? t.accent
                            : t.subtext,
                        fontWeight: category == _filmCategory
                            ? FontWeight.w600
                            : FontWeight.w400,
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  /// 相纸放在「打印」栏：胶片栏只留一卷一卷的样片，和参考应用的
  /// 「胶片 / 相纸」两个入口对齐。相纸是印相材料，属于打印工序。
  List<Widget> _printPickers(AppTheme t) {
    final catalog = _dev.catalog;
    final settings = _dev.settings;
    if (catalog == null || settings == null) return const [];
    final papers = catalog.papersFor(settings.filmStock);
    if (papers.isEmpty) {
      return [
        _sectionTitle(t, '相纸'),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: t.surface,
            borderRadius: BorderRadius.circular(7),
            border: Border.all(color: t.line),
          ),
          child: Text(
            '反转片不印相纸，成片直接扫描——这是它该有的样子。',
            style: TextStyle(color: t.subtext, fontSize: 11.5),
          ),
        ),
        const SizedBox(height: 14),
      ];
    }
    return [
      _sectionTitle(t, '相纸', trailing: '${papers.length} 种'),
      SizedBox(
        height: _paperRowHeight,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.only(top: 6, bottom: 6),
          itemCount: papers.length,
          separatorBuilder: (_, _) => const SizedBox(width: _filmCardGap),
          itemBuilder: (_, i) => _stockCard(
            t,
            stock: papers[i],
            selected: papers[i].id == settings.printStock,
            onTap: () => _dev.setPrint(papers[i].id),
            compact: true,
          ),
        ),
      ),
      const SizedBox(height: 6),
    ];
  }

  /// 一张胶片样片：**圆角方块 + 下方居中的名称**。
  ///
  /// 这是真机上 SpektraLens 的样子（`refs/spektra/main/screenshots` 是桌面版，
  /// 手机版截图见 `refs/spektra-android-ui.md`）：圆角 14、图正方形、
  /// 选中时套一圈强调色描边（2 dp），名称在图下方的空白里、居中、两行。
  Widget _stockCard(
    AppTheme t, {
    required FilmStock stock,
    required bool selected,
    required VoidCallback onTap,
    ui.Image? thumb,
    bool compact = false,
  }) {
    const width = _filmCardWidth;
    final imageHeight = compact
        ? _paperCardImageHeight
        : _filmCardImageHeight;
    final nameHeight = compact ? _paperCardNameHeight : _filmCardNameHeight;
    final colour = _parseHex(stock.swatch);
    final ink = readableOn(t.text, colour);
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: SizedBox(
        width: width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: width,
              height: imageHeight,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                // 底色先铺上：小样还没渲出来的那几秒，卡片是这支胶片
                // 原来的色卡，而不是一块空灰。
                color: colour,
                borderRadius: BorderRadius.circular(_filmCardRadius),
              ),
              // 描边画在画面之上：`decoration` 的边框会被子节点盖住，
              // 选中框就只剩外侧半像素，看着像褪色。
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(_filmCardRadius),
                border: selected
                    ? Border.all(color: t.accent, width: 2)
                    : null,
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (thumb != null)
                    RawImage(image: thumb, fit: BoxFit.cover)
                  else if (stock.iso != null)
                    Center(
                      child: Text(
                        '${stock.iso}',
                        style: TextStyle(
                          color: ink.withValues(alpha: 0.85),
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          fontFamily: AppTheme.kMonoFamily,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              width: width,
              height: nameHeight,
              child: Center(
                child: Text(
                  stock.shortName,
                  maxLines: compact ? 2 : 1,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: selected ? t.accent : t.text,
                    fontSize: compact ? 10 : 10.5,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  static Color _parseHex(String hex) {
    final clean = hex.replaceFirst('#', '');
    final value = int.tryParse(clean, radix: 16) ?? 0x888888;
    return Color(0xFF000000 | value);
  }

  // -------------------------------------------------------------------------
  // 片边
  // -------------------------------------------------------------------------

  List<Widget> _edgePickers(AppTheme t) {
    final settings = _dev.settings;
    if (settings == null) return const [];
    final format = settings.text('overscan_format', '135');
    final on = settings.flag('overscan_active');
    return [
      _sectionTitle(t, '画幅格式', trailing: on ? null : '先打开片边'),
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Wrap(
          spacing: 16,
          runSpacing: 4,
          children: [
            for (final f in kOverscanFormats)
              _choiceChip(
                t,
                label: f.label,
                selected: f.value == format,
                enabled: on,
                onTap: () {
                  _dev.set('overscan_format', f.value);
                  // 引擎不会替你裁：画幅比例不符时 spk_render 直接报错。
                  _dev.cropToGate(
                    f.value,
                    width: widget.source.width,
                    height: widget.source.height,
                  );
                },
              ),
          ],
        ),
      ),
    ];
  }

  // -------------------------------------------------------------------------
  // 参数行
  // -------------------------------------------------------------------------

  Widget _row(
    AppTheme t,
    FilmParamField f, {
    required double labelWidth,
    required double valueWidth,
  }) {
    final settings = _dev.settings!;
    final inactive = _dev.isInactive(f.name);
    final reason = inactive ? _dev.inactiveReason(f.name) : null;
    final body = _rowBody(
      t,
      f,
      settings,
      inactive,
      labelWidth: labelWidth,
      valueWidth: valueWidth,
    );
    if (reason == null) return body;
    // 置灰必须带理由，否则用户只会看到"拖不动"——这一行是统一出口，
    // 开关/滑杆/胶囊/文字都走这里，免得漏掉某一种就没有说明。
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        body,
        Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Text(
            reason,
            style: TextStyle(color: t.subtext, fontSize: 10.5),
          ),
        ),
      ],
    );
  }

  Widget _rowBody(
    AppTheme t,
    FilmParamField f,
    dynamic settings,
    bool inactive, {
    required double labelWidth,
    required double valueWidth,
  }) {
    switch (f.type) {
      case FilmFieldType.boolean:
        return _toggleRow(t, f, settings.flag(f.name), inactive: inactive);
      case FilmFieldType.float:
      case FilmFieldType.integer:
        if (f.isSlider) {
          return _sliderRow(
            t,
            f,
            settings,
            inactive,
            labelWidth: labelWidth,
            valueWidth: valueWidth,
          );
        }
        return _numberRow(t, f, settings, inactive);
      case FilmFieldType.text:
        if (f.options.isNotEmpty) return _optionRow(t, f, settings, inactive);
        return _textRow(t, f, settings, inactive);
    }
  }

  Widget _toggleRow(
    AppTheme t,
    FilmParamField f,
    bool value, {
    bool inactive = false,
  }) {
    return Opacity(
      opacity: inactive ? 0.45 : 1,
      child: InkWell(
        onTap: inactive ? null : () => _toggle(f, !value),
        child: SizedBox(
          height: 42,
          child: Row(
            children: [
              Text(f.label, style: TextStyle(color: t.text, fontSize: 12)),
              const Spacer(),
              SizedBox(
                height: 26,
                child: Switch(
                  value: value,
                  onChanged: inactive ? null : (v) => _toggle(f, v),
                  materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 开关的统一入口，带着两个"打开就得有人做"的副作用：
  /// * 打开片边先把画面裁到片门比例（引擎不替你裁，比例不符直接报错）；
  /// * 打开日期后背时若日期还空着，填今天的日期——否则开关打开了而画面上
  ///   什么都没印，用户会以为功能坏了。日期后背的老写法是 `'26 11 23`。
  void _toggle(FilmParamField f, bool value) {
    if (value && f.name == 'overscan_active') {
      final format = _dev.settings?.text('overscan_format', '135') ?? '135';
      _dev.cropToGate(
        format,
        width: widget.source.width,
        height: widget.source.height,
      );
    }
    if (value && f.name == 'date_imprint_active') {
      final current = _dev.settings?.text('date_imprint_text') ?? '';
      if (current.trim().isEmpty) {
        final now = DateTime.now();
        String two(int n) => n.toString().padLeft(2, '0');
        _dev.set('date_imprint_text', "'${two(now.year % 100)} "
            '${two(now.month)} ${two(now.day)}');
      }
    }
    _dev.set(f.name, value);
  }

  Widget _sliderRow(
    AppTheme t,
    FilmParamField f,
    dynamic settings,
    bool inactive, {
    required double labelWidth,
    required double valueWidth,
  }) {
    final value = settings.number(f.name, f.lo ?? 0);
    final decimals = _decimalsFor(f);
    final lo = f.lo!;
    final hi = f.hi!;
    return Opacity(
      opacity: inactive ? 0.45 : 1,
      child: LrSlider(
        label: f.label,
        value: value.clamp(lo, hi),
        min: lo,
        max: hi,
        // 允许负值的滑杆要显式给中性点，否则"零"不在中间，手感是错的。
        center: lo < 0 && hi > 0 ? 0 : null,
        resetValue: _resetFor(f),
        decimals: decimals,
        enabled: !inactive,
        labelWidth: labelWidth,
        valueWidth: valueWidth,
        onChanged: (v) => _dev.set(f.name, v),
        onFeedback: (_) {},
        onChangedEnd: () {},
      ),
    );
  }

  int _decimalsFor(FilmParamField f) {
    if (f.type == FilmFieldType.integer) return 0;
    final span = (f.hi! - f.lo!).abs();
    if (span >= 200) return 0;
    if (span >= 20) return 1;
    return 2;
  }

  double _resetFor(FilmParamField f) {
    final d = f.defaultValue;
    if (d is num) return d.toDouble();
    return f.lo! <= 0 && f.hi! >= 0 ? 0 : f.lo!;
  }

  Widget _numberRow(
    AppTheme t,
    FilmParamField f,
    dynamic settings,
    bool inactive,
  ) {
    final value = settings.number(f.name, f.lo ?? 0);
    final text = f.type == FilmFieldType.integer
        ? '${value.round()}'
        : value.toStringAsFixed(_decimalsFor(f));
    return Opacity(
      opacity: inactive ? 0.45 : 1,
      child: InkWell(
        onTap: inactive ? null : () => _editNumber(t, f, value),
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              Text(f.label, style: TextStyle(color: t.text, fontSize: 12)),
              const Spacer(),
              Text(
                text,
                style: TextStyle(
                  color: t.subtext,
                  fontSize: 12,
                  fontFamily: AppTheme.kMonoFamily,
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.chevron_right, size: 15, color: t.subtext),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editNumber(AppTheme t, FilmParamField f, double value) async {
    final controller = TextEditingController(
      text: f.type == FilmFieldType.integer
          ? '${value.round()}'
          : value.toStringAsFixed(_decimalsFor(f)),
    );
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: t.surface,
        title: Text(f.label, style: TextStyle(fontSize: 15, color: t.text)),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(
            decimal: true,
            signed: true,
          ),
          style: TextStyle(color: t.text),
          decoration: InputDecoration(
            helperText: '范围 ${f.lo!.toStringAsFixed(0)} ~ ${f.hi!.toStringAsFixed(0)}',
            helperStyle: TextStyle(color: t.subtext, fontSize: 11),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消', style: TextStyle(color: t.subtext)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text('确定', style: TextStyle(color: t.accent)),
          ),
        ],
      ),
    );
    if (result == null) return;
    final parsed = double.tryParse(result.trim());
    if (parsed == null) {
      _showToast('「$result」不是数字');
      return;
    }
    final clamped = parsed.clamp(f.lo!, f.hi!);
    _dev.set(
      f.name,
      f.type == FilmFieldType.integer ? clamped.round() : clamped,
    );
  }

  Widget _optionRow(
    AppTheme t,
    FilmParamField f,
    dynamic settings,
    bool inactive,
  ) {
    final current = settings.text(f.name, f.options.first.value);
    return Opacity(
      opacity: inactive ? 0.45 : 1,
      child: Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Text(
                f.label,
                style: TextStyle(color: t.text, fontSize: 12),
              ),
            ),
            // 一行横滑，不换行：参考应用的 `subBar` 就是一条横滑的选项行。
            // 用 `Wrap` 时选项一多就长到第二行，而面板只有 292 dp——第二行
            // 正好落在页签栏底下，「中央加权（旧）」只剩被切掉的一半。
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final option in f.options)
                    Padding(
                      padding: const EdgeInsets.only(right: 16),
                      child: _choiceChip(
                        t,
                        label: option.label,
                        selected: option.value == current,
                        enabled: !inactive,
                        onTap: () => _dev.set(f.name, option.value),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 一个选项：**文字 + 选中下划线**，不是填色胶囊。
  ///
  /// 参考应用的 `ChipRow` 把整个 App 的选择语言定在这一条上——影调/色彩、
  /// 裁切/旋转、测光、品牌行，全是「强调色文字 + 底下一根线」，没有底框。
  /// 底框一多，一屏里就有三四层「按钮」，谁也不比谁重要；页签已经改成这套
  /// 语言了，选项再留着胶囊就是两套。
  Widget _choiceChip(
    AppTheme t, {
    required String label,
    required bool selected,
    required bool enabled,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: enabled ? onTap : null,
      behavior: HitTestBehavior.opaque,
      child: Opacity(
        opacity: enabled ? 1 : 0.45,
        // 进 `Wrap` 的盒子必须自己收缩：`Container` 一旦带上 `alignment`
        // 就会按 `Align` 撑满整行，第一个选项独占一行、其余被挤到下一行
        // （屏幕上只剩一个居中的「均衡」）。`widthFactor: 1` 才是内容宽。
        child: SizedBox(
          height: 28,
          child: Center(
            widthFactor: 1,
            heightFactor: 1,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: selected ? t.accent : t.subtext,
                fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                decoration: selected
                    ? TextDecoration.underline
                    : TextDecoration.none,
                decorationColor: t.accent,
                decorationThickness: 1.6,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _textRow(
    AppTheme t,
    FilmParamField f,
    dynamic settings,
    bool inactive,
  ) {
    final value = settings.text(f.name);
    return Opacity(
      opacity: inactive ? 0.45 : 1,
      child: InkWell(
        onTap: inactive ? null : () => _editText(t, f, value),
        child: SizedBox(
          height: 44,
          child: Row(
            children: [
              Text(f.label, style: TextStyle(color: t.text, fontSize: 12)),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  value.isEmpty ? '（空）' : value,
                  textAlign: TextAlign.right,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: t.subtext,
                    fontSize: 12,
                    fontFamily: AppTheme.kMonoFamily,
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Icon(Icons.chevron_right, size: 15, color: t.subtext),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _editText(AppTheme t, FilmParamField f, String value) async {
    final controller = TextEditingController(text: value);
    final result = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: t.surface,
        title: Text(f.label, style: TextStyle(fontSize: 15, color: t.text)),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLines: 2,
          style: TextStyle(color: t.text, fontFamily: AppTheme.kMonoFamily),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('取消', style: TextStyle(color: t.subtext)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, controller.text),
            child: Text('确定', style: TextStyle(color: t.accent)),
          ),
        ],
      ),
    );
    if (result != null) _dev.set(f.name, result);
  }

  Widget _sectionTitle(AppTheme t, String text, {String? trailing}) => Padding(
    padding: const EdgeInsets.only(bottom: 7),
    child: Row(
      children: [
        Text(
          text,
          style: TextStyle(
            color: t.text,
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
          ),
        ),
        if (trailing != null) ...[
          const Spacer(),
          Text(trailing, style: TextStyle(color: t.subtext, fontSize: 10.5)),
        ],
      ],
    ),
  );

  Widget _toastBar(AppTheme t, String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: t.surface,
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: t.line),
    ),
    child: Text(text, style: TextStyle(color: t.text, fontSize: 12)),
  );

  // -------------------------------------------------------------------------
  // 导出
  // -------------------------------------------------------------------------

  Future<void> _export() async {
    setState(() => _exporting = true);
    // 导出这一帧是全尺寸的，几秒起步；缩略图要是在中间插一张，不但白烧时间，
    // 它的临时会话还会把池子 trim 掉，导出的那帧得重新分配。先停手。
    _thumbQueue?.pause();
    _showToast('正在冲洗全尺寸…', seconds: 30);
    try {
      final image = await _dev.renderFull();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) throw StateError('编码 PNG 失败');
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.\-]'), '')
          .substring(0, 14);
      await GalleryService().saveToGallery(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        '${widget.fileBase}_film_$stamp.png',
        format: 'png',
      );
      _showToast('已导出到相册（Pictures/CamImg）');
    } catch (e) {
      _showToast('导出失败：$e');
    } finally {
      _thumbQueue?.start();
      if (mounted) setState(() => _exporting = false);
    }
  }
}
