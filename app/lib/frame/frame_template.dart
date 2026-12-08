/// 水印相框的模板数据模型。
///
/// 设计原则：**模板是数据，渲染器是解释器**。内置模板与用户自建模板走
/// 同一条渲染路径，加一套模板只是加一段 JSON，不用改代码、不用发版。
/// 详见 `docs/watermark-frame-spec.md` §2。
///
/// 坐标系：所有尺寸与偏移都以**照片短边**为基准（`短边 × ratio`），
/// 位置以画布锚点 + 朝内偏移表达。这样横构图、竖构图、全景都不用单独调。
library;

import 'dart:ui';

/// 图层附着点。九宫格，横竖各三档。
enum FrameAnchor {
  topLeft,
  topCenter,
  topRight,
  centerLeft,
  center,
  centerRight,
  bottomLeft,
  bottomCenter,
  bottomRight;

  bool get isLeft => this == topLeft || this == centerLeft || this == bottomLeft;
  bool get isRight =>
      this == topRight || this == centerRight || this == bottomRight;
  bool get isTop => this == topLeft || this == topCenter || this == topRight;
  bool get isBottom =>
      this == bottomLeft || this == bottomCenter || this == bottomRight;

  /// 偏移的横向符号：正值恒代表「朝画面内侧」。
  ///
  /// 这是刻意的设计——模板里所有 dx/dy 都填正数，读起来就是「离这个角
  /// 往里缩多少」，不用为左右两侧各记一套正负号。
  double get inwardX => isRight ? -1 : 1;

  /// 偏移的纵向符号，同样正值朝内。
  double get inwardY => isBottom ? -1 : 1;

  String get key => switch (this) {
        FrameAnchor.topLeft => 'topLeft',
        FrameAnchor.topCenter => 'topCenter',
        FrameAnchor.topRight => 'topRight',
        FrameAnchor.centerLeft => 'centerLeft',
        FrameAnchor.center => 'center',
        FrameAnchor.centerRight => 'centerRight',
        FrameAnchor.bottomLeft => 'bottomLeft',
        FrameAnchor.bottomCenter => 'bottomCenter',
        FrameAnchor.bottomRight => 'bottomRight',
      };

  static FrameAnchor parse(String? raw) {
    if (raw == null) return FrameAnchor.bottomLeft;
    final s = raw.trim().toLowerCase();
    for (final a in FrameAnchor.values) {
      if (a.key.toLowerCase() == s) return a;
    }
    // 容忍 'bottom-left' / 'bottom_left' 这类写法。
    final norm = s.replaceAll('-', '').replaceAll('_', '');
    for (final a in FrameAnchor.values) {
      if (a.key.toLowerCase() == norm) return a;
    }
    return FrameAnchor.bottomLeft;
  }
}

/// 字体族。`sans` 用系统默认（中文落到思源黑），`mono` 用于参数串，
/// `serif` 用于画廊标签，`brand` 是品牌字标的样式（粗 + 大字距）。
enum FrameFont {
  sans,
  mono,
  serif,
  brand;

  /// 交给 Flutter 的 family 名。null = 系统默认。
  String? get family => switch (this) {
        FrameFont.sans => null,
        FrameFont.mono => 'monospace',
        FrameFont.serif => 'serif',
        FrameFont.brand => null,
      };

  int get weight => switch (this) {
        FrameFont.brand => 800,
        _ => 500,
      };

  String get key => name;

  static FrameFont parse(String? raw) {
    final s = raw?.trim().toLowerCase();
    for (final f in FrameFont.values) {
      if (f.name == s) return f;
    }
    return FrameFont.sans;
  }
}

/// 文字对齐方式。
enum FrameTextAlign { left, center, right }

FrameTextAlign _alignFrom(String? raw) => switch (raw?.trim().toLowerCase()) {
      'center' => FrameTextAlign.center,
      'right' => FrameTextAlign.right,
      _ => FrameTextAlign.left,
    };

/// 模板分组。模板一多，一条横滑条就装不下了——分组是「找得到」的前提。
///
/// 四个名字都来自**用户会用来形容一张纸的词**，不是设计术语：
/// 纸感（米白、做旧、木框）、暗调（黑底、影院、字幕条）、白净（白纸、
/// 极简、登机牌）、彩色（照片色块、暖橙胶卷）。分成「票根/画框/杂志」这种
/// 按版式的分法反而没人对得上号——用户找的是「我想要那种感觉」。
enum FrameCategory {
  paper,
  dark,
  clean,
  color;

  String get label => switch (this) {
        FrameCategory.paper => '纸感',
        FrameCategory.dark => '暗调',
        FrameCategory.clean => '白净',
        FrameCategory.color => '彩色',
      };

  String get hint => switch (this) {
        FrameCategory.paper => '米白、做旧、木框，像一张纸质印刷品',
        FrameCategory.dark => '黑底与暗边，适合夜景和高反差',
        FrameCategory.clean => '白纸留白，最不容易出错',
        FrameCategory.color => '跟着照片取色，风格更活',
      };

  String get key => name;

  static FrameCategory parse(String? raw) {
    final s = raw?.trim().toLowerCase();
    for (final c in FrameCategory.values) {
      if (c.name == s || c.label == raw?.trim()) return c;
    }
    return FrameCategory.clean;
  }
}

/// 画布留白与底色。
///
/// 四个方向各自独立：宝丽来是「下边 18%、其余 6%」，杂志是「左边 22%」，
/// 都用同一组字段表达，不需要为每种版式开一个模板类型。
class FrameCanvas {
  /// 留白宽度 / 照片短边。
  final double top;
  final double right;
  final double bottom;
  final double left;

  /// 留白底色，`#RRGGBB`。
  final String color;

  /// 底色取照片平均色（双色块模板用）。开启时 [color] 只是兜底。
  final bool colorFromPhoto;

  /// 照片圆角 / 短边。0 = 直角。
  final double radius;

  /// 照片投影。留白版式加一点点会有纸感，黑边版式必须关掉。
  final bool shadow;

  const FrameCanvas({
    this.top = 0.055,
    this.right = 0.055,
    this.bottom = 0.055,
    this.left = 0.055,
    this.color = '#FFFFFF',
    this.colorFromPhoto = false,
    this.radius = 0,
    this.shadow = false,
  });

  bool get isZero =>
      top <= 0 && right <= 0 && bottom <= 0 && left <= 0 && radius <= 0;

  FrameCanvas copyWith({
    double? top,
    double? right,
    double? bottom,
    double? left,
    String? color,
    bool? colorFromPhoto,
    double? radius,
    bool? shadow,
  }) =>
      FrameCanvas(
        top: top ?? this.top,
        right: right ?? this.right,
        bottom: bottom ?? this.bottom,
        left: left ?? this.left,
        color: color ?? this.color,
        colorFromPhoto: colorFromPhoto ?? this.colorFromPhoto,
        radius: radius ?? this.radius,
        shadow: shadow ?? this.shadow,
      );

  Map<String, dynamic> toJson() => {
        'top': top,
        'right': right,
        'bottom': bottom,
        'left': left,
        'color': color,
        'colorFromPhoto': colorFromPhoto,
        'radius': radius,
        'shadow': shadow,
      };

  factory FrameCanvas.fromJson(dynamic json) {
    if (json is! Map) return const FrameCanvas();
    return FrameCanvas(
      top: _d(json['top'], 0.055),
      right: _d(json['right'], 0.055),
      bottom: _d(json['bottom'], 0.055),
      left: _d(json['left'], 0.055),
      color: _str(json['color'], '#FFFFFF'),
      colorFromPhoto: json['colorFromPhoto'] == true,
      radius: _d(json['radius'], 0),
      shadow: json['shadow'] == true,
    );
  }
}

/// 图层基类。
sealed class FrameLayer {
  final FrameAnchor anchor;

  /// 朝内偏移，单位＝照片短边。正数恒代表「往里缩」。
  final double dx;
  final double dy;
  final double opacity;

  const FrameLayer({
    this.anchor = FrameAnchor.bottomLeft,
    this.dx = 0,
    this.dy = 0,
    this.opacity = 1,
  });

  String get type;

  Map<String, dynamic> toJson();

  Map<String, dynamic> _base() => {
        'type': type,
        'anchor': anchor.key,
        'dx': dx,
        'dy': dy,
        'opacity': opacity,
      };

  static FrameLayer? fromJson(dynamic json) {
    if (json is! Map) return null;
    final type = _str(json['type'], 'text');
    return switch (type) {
      'text' => FrameTextLayer.fromJson(json),
      'rect' => FrameRectLayer.fromJson(json),
      'line' => FrameLineLayer.fromJson(json),
      'logo' => FrameLogoLayer.fromJson(json),
      _ => null,
    };
  }
}

/// 文本图层。参数串、品牌字标、标题都走它。
class FrameTextLayer extends FrameLayer {
  /// 可以含 `{变量}`，渲染时替换；缺失变量会连同多余分隔符一起塌缩。
  final String content;

  final FrameTextAlign align;
  final FrameFont font;

  /// 字号 / 短边。
  final double sizeRatio;
  final String color;

  /// 字距 / 字号。品牌字标需要拉开来才像标。
  final double letterSpacingRatio;

  /// 行高倍数。
  final double lineHeight;

  /// 文本框最大宽度 / 画布宽。0 = 到画布另一侧为止。
  final double maxWidthRatio;

  /// 竖排（逐字堆叠）。杂志版式用。
  final bool vertical;

  /// 最多几行，超出截断加省略号。0 = 不限。
  final int maxLines;

  /// 旋转角度（度，顺时针，绕自身中心）。
  ///
  /// 这一个字段撑起三种「不是排版而是印上去」的东西：橡皮图章（-8° 的
  /// 朱红方框 + 字）、手写日期（-1.5° 的轻微歪斜）、胶片边缘字（90°）。
  /// 没有它，所有字都端端正正，一眼就是程序生成的。
  final double rotation;

  const FrameTextLayer({
    required this.content,
    this.align = FrameTextAlign.left,
    this.font = FrameFont.sans,
    this.sizeRatio = 0.016,
    this.color = '#111111',
    this.letterSpacingRatio = 0,
    this.lineHeight = 1.35,
    this.maxWidthRatio = 0,
    this.vertical = false,
    this.maxLines = 0,
    this.rotation = 0,
    super.anchor,
    super.dx,
    super.dy,
    super.opacity,
  });

  FrameTextLayer copyWith({
    String? content,
    String? color,
    double? sizeRatio,
    FrameTextAlign? align,
    FrameAnchor? anchor,
    double? dx,
    double? dy,
    double? opacity,
    bool? vertical,
    double? letterSpacingRatio,
    double? lineHeight,
    double? maxWidthRatio,
    FrameFont? font,
    int? maxLines,
    double? rotation,
  }) =>
      FrameTextLayer(
        content: content ?? this.content,
        align: align ?? this.align,
        font: font ?? this.font,
        sizeRatio: sizeRatio ?? this.sizeRatio,
        color: color ?? this.color,
        letterSpacingRatio: letterSpacingRatio ?? this.letterSpacingRatio,
        lineHeight: lineHeight ?? this.lineHeight,
        maxWidthRatio: maxWidthRatio ?? this.maxWidthRatio,
        vertical: vertical ?? this.vertical,
        maxLines: maxLines ?? this.maxLines,
        rotation: rotation ?? this.rotation,
        anchor: anchor ?? this.anchor,
        dx: dx ?? this.dx,
        dy: dy ?? this.dy,
        opacity: opacity ?? this.opacity,
      );

  @override
  String get type => 'text';

  @override
  Map<String, dynamic> toJson() => {
        ..._base(),
        'content': content,
        'align': align.name,
        'font': font.key,
        'sizeRatio': sizeRatio,
        'color': color,
        'letterSpacingRatio': letterSpacingRatio,
        'lineHeight': lineHeight,
        'maxWidthRatio': maxWidthRatio,
        'vertical': vertical,
        'maxLines': maxLines,
        if (rotation != 0) 'rotation': rotation,
      };

  factory FrameTextLayer.fromJson(Map json) => FrameTextLayer(
        content: _str(json['content'], ''),
        align: _alignFrom(json['align'] as String?),
        font: FrameFont.parse(json['font'] as String?),
        sizeRatio: _d(json['sizeRatio'], 0.016),
        color: _str(json['color'], '#111111'),
        letterSpacingRatio: _d(json['letterSpacingRatio'], 0),
        lineHeight: _d(json['lineHeight'], 1.35),
        maxWidthRatio: _d(json['maxWidthRatio'], 0),
        vertical: json['vertical'] == true,
        maxLines: _i(json['maxLines'], 0),
        rotation: _d(json['rotation'], 0),
        anchor: FrameAnchor.parse(json['anchor'] as String?),
        dx: _d(json['dx'], 0),
        dy: _d(json['dy'], 0),
        opacity: _d(json['opacity'], 1),
      );
}

/// 矩形图层：信息条底色、内描边、色块。
class FrameRectLayer extends FrameLayer {
  /// true = 整块画布按 [inset] 内缩；false = 用 [width]/[height] 定位。
  final bool fullBleed;

  /// 内缩量 / 短边（[fullBleed] 时生效）。
  final double inset;

  /// 宽 / 画布宽、高 / 画布高。
  ///
  /// [short] 打开时改成「宽 / 短边、高 / 短边」——邮票、胶带、印章框这类
  /// **实物**不能跟着画布比例拉伸：同一枚印章在横构图里被拉宽 40% 就露馅了。
  final double width;
  final double height;

  /// 用短边而不是画布边长做宽度基准。
  final bool short;

  /// 宽度横贯整幅（忽略 [width] 与 [short]），高度照旧。
  ///
  /// 顶部/底部色带必须用它：只写 `width: 1` 时宽度基准是**短边**，横构图里
  /// 色带会缩成中间一截、两头露白——这不是设计，是算错了。
  final bool fullWidth;

  final String color;

  /// 圆角 / 短边。
  final double radius;

  /// 描边宽度 / 短边。0 = 实心填充。
  final double stroke;

  /// 渐变终点色。非空时这一块从 [color] 渐变到它。
  ///
  /// 字幕压黑带、照片下方的渐隐、纸面的微微压暗都靠它——硬边色块一眼假，
  /// 真实的印刷品与银幕都有个过渡。透明端直接用 8 位色号（`#00000000`）。
  final String? color2;

  /// 渐变方向（度，顺时针，0 = 左→右，90 = 上→下）。
  final double gradientAngle;

  /// 投影（纸片/胶带压在另一层上的那道阴影）。描边模式忽略。
  final bool shadow;

  /// 旋转角度（度，顺时针，绕自身中心）。胶带、印章框用。
  final double rotation;

  const FrameRectLayer({
    this.fullBleed = false,
    this.inset = 0,
    this.width = 1,
    this.height = 0.1,
    this.short = false,
    this.fullWidth = false,
    this.color = '#FFFFFF',
    this.radius = 0,
    this.stroke = 0,
    this.color2,
    this.gradientAngle = 90,
    this.shadow = false,
    this.rotation = 0,
    super.anchor,
    super.dx,
    super.dy,
    super.opacity,
  });

  FrameRectLayer copyWith({
    bool? fullBleed,
    double? inset,
    double? width,
    double? height,
    bool? short,
    bool? fullWidth,
    String? color,
    double? radius,
    double? stroke,
    String? color2,
    double? gradientAngle,
    bool? shadow,
    double? rotation,
    FrameAnchor? anchor,
    double? dx,
    double? dy,
    double? opacity,
  }) =>
      FrameRectLayer(
        fullBleed: fullBleed ?? this.fullBleed,
        inset: inset ?? this.inset,
        width: width ?? this.width,
        height: height ?? this.height,
        short: short ?? this.short,
        fullWidth: fullWidth ?? this.fullWidth,
        color: color ?? this.color,
        radius: radius ?? this.radius,
        stroke: stroke ?? this.stroke,
        color2: color2 ?? this.color2,
        gradientAngle: gradientAngle ?? this.gradientAngle,
        shadow: shadow ?? this.shadow,
        rotation: rotation ?? this.rotation,
        anchor: anchor ?? this.anchor,
        dx: dx ?? this.dx,
        dy: dy ?? this.dy,
        opacity: opacity ?? this.opacity,
      );

  @override
  String get type => 'rect';

  @override
  Map<String, dynamic> toJson() => {
        ..._base(),
        'fullBleed': fullBleed,
        'inset': inset,
        'width': width,
        'height': height,
        if (short) 'short': true,
        if (fullWidth) 'fullWidth': true,
        'color': color,
        'radius': radius,
        'stroke': stroke,
        if (color2 != null) 'color2': color2,
        if (gradientAngle != 90) 'gradientAngle': gradientAngle,
        if (shadow) 'shadow': true,
        if (rotation != 0) 'rotation': rotation,
      };

  factory FrameRectLayer.fromJson(Map json) => FrameRectLayer(
        fullBleed: json['fullBleed'] == true,
        inset: _d(json['inset'], 0),
        width: _d(json['width'], 1),
        height: _d(json['height'], 0.1),
        short: json['short'] == true,
        fullWidth: json['fullWidth'] == true,
        color: _str(json['color'], '#FFFFFF'),
        radius: _d(json['radius'], 0),
        stroke: _d(json['stroke'], 0),
        color2: json['color2'] as String?,
        gradientAngle: _d(json['gradientAngle'], 90),
        shadow: json['shadow'] == true,
        rotation: _d(json['rotation'], 0),
        anchor: FrameAnchor.parse(json['anchor'] as String?),
        dx: _d(json['dx'], 0),
        dy: _d(json['dy'], 0),
        opacity: _d(json['opacity'], 1),
      );
}

/// 直线图层：分隔线、装饰线。
///
/// 端点用**画布归一化坐标**（0..1）而不是锚点 + 偏移——一条从左上到右下的
/// 斜线用锚点表达会绕，归一化坐标一眼能看懂。
class FrameLineLayer extends FrameLayer {
  final double fromX;
  final double fromY;
  final double toX;
  final double toY;

  /// 线宽 / 短边。
  final double lineWidth;
  final String color;

  /// 虚线：实段长度 / 短边。0 = 实线。
  ///
  /// 这一个字段撑起三种版式元素——票根的齿孔撕线（线粗、实段短）、
  /// 登机牌的撕口虚线（线细、段长）、票面上的抽象条码（线粗、段极短）。
  /// 圆角端点让它天然像打孔，不用另造一个「齿孔图层」。
  final double dash;

  /// 虚线的空段长度 / 短边。
  final double gap;

  /// 两端是否画圆点（票根的半圆缺口、齿孔的两端收口）。
  final bool roundCap;

  /// 段长抖动（0..1）。虚线时每段宽度按它随机缩放。
  ///
  /// 条码的全部真实感就在「条宽不等」这一件事上：等宽等距的虚线画出来是
  /// 一把梳子，抖动 0.55 之后才像扫描码。齿孔、撕纸毛边也用同一个字段。
  final double jitter;

  /// 抖动种子。同一模板里两条条码要长得不一样，就换个数。
  final int seed;

  /// 端点坐标改用**照片矩形**而不是画布。
  ///
  /// 画布是「照片 + 留白」，横竖构图的留白占比不同，归一化坐标算出来的
  /// 位置会跟着漂——撕线在竖构图贴着照片、横构图却离了半厘米。改成相对
  /// 照片之后，`y = 1.02` 恒等于「照片下沿再往下 2% 照片高度」，
  /// 两种构图都稳。超出 0..1 是合法的：齿孔本来就该落在照片外的白边里。
  final bool photoX;
  final bool photoY;

  const FrameLineLayer({
    this.fromX = 0.1,
    this.fromY = 0.9,
    this.toX = 0.9,
    this.toY = 0.9,
    this.lineWidth = 0.0012,
    this.color = '#111111',
    this.dash = 0,
    this.gap = 0,
    this.roundCap = false,
    this.jitter = 0,
    this.seed = 7,
    this.photoX = false,
    this.photoY = false,
    super.anchor,
    super.dx,
    super.dy,
    super.opacity,
  });

  bool get isDashed => dash > 0;

  FrameLineLayer copyWith({
    double? fromX,
    double? fromY,
    double? toX,
    double? toY,
    double? lineWidth,
    String? color,
    double? dash,
    double? gap,
    bool? roundCap,
    double? jitter,
    int? seed,
    bool? photoX,
    bool? photoY,
    FrameAnchor? anchor,
    double? dx,
    double? dy,
    double? opacity,
  }) =>
      FrameLineLayer(
        fromX: fromX ?? this.fromX,
        fromY: fromY ?? this.fromY,
        toX: toX ?? this.toX,
        toY: toY ?? this.toY,
        lineWidth: lineWidth ?? this.lineWidth,
        color: color ?? this.color,
        dash: dash ?? this.dash,
        gap: gap ?? this.gap,
        roundCap: roundCap ?? this.roundCap,
        jitter: jitter ?? this.jitter,
        seed: seed ?? this.seed,
        photoX: photoX ?? this.photoX,
        photoY: photoY ?? this.photoY,
        anchor: anchor ?? this.anchor,
        dx: dx ?? this.dx,
        dy: dy ?? this.dy,
        opacity: opacity ?? this.opacity,
      );

  @override
  String get type => 'line';

  @override
  Map<String, dynamic> toJson() => {
        ..._base(),
        'fromX': fromX,
        'fromY': fromY,
        'toX': toX,
        'toY': toY,
        'lineWidth': lineWidth,
        'color': color,
        if (dash > 0) 'dash': dash,
        if (dash > 0) 'gap': gap,
        if (roundCap) 'roundCap': true,
        if (jitter > 0) 'jitter': jitter,
        if (jitter > 0) 'seed': seed,
        if (photoX) 'photoX': true,
        if (photoY) 'photoY': true,
      };

  factory FrameLineLayer.fromJson(Map json) => FrameLineLayer(
        fromX: _d(json['fromX'], 0.1),
        fromY: _d(json['fromY'], 0.9),
        toX: _d(json['toX'], 0.9),
        toY: _d(json['toY'], 0.9),
        lineWidth: _d(json['lineWidth'], 0.0012),
        color: _str(json['color'], '#111111'),
        dash: _d(json['dash'], 0),
        gap: _d(json['gap'], 0),
        roundCap: json['roundCap'] == true,
        jitter: _d(json['jitter'], 0),
        seed: _i(json['seed'], 7),
        photoX: json['photoX'] == true,
        photoY: json['photoY'] == true,
        anchor: FrameAnchor.parse(json['anchor'] as String?),
        dx: _d(json['dx'], 0),
        dy: _d(json['dy'], 0),
        opacity: _d(json['opacity'], 1),
      );
}

/// 品牌标识图层。两档：**字标**（把 `{brandMark}` 用粗体 + 大字距画出来，
/// 零依赖、任意缩放不糊）与**图片**（用户自己带的 PNG，[imagePath]）。
///
/// 图片优先、字标兜底：图片读不到（换机、文件被清）时自动退回字标，
/// 不让模板变成一个空白洞——这是模板要能跨设备交换的前提。
class FrameLogoLayer extends FrameLayer {
  /// 用品牌字标（按 EXIF Make 自动映射）。
  final bool brand;

  /// 自定义文字（brand 为 false 时生效）。
  final String text;

  /// 本地图片路径。非空时优先画图片。
  final String? imagePath;

  /// 高度 / 短边（文字档是字号）。
  final double heightRatio;
  final String color;

  /// 外框（细边框，做出「角标」的盒子感）。
  final bool framed;

  const FrameLogoLayer({
    this.brand = true,
    this.text = '',
    this.imagePath,
    this.heightRatio = 0.03,
    this.color = '#111111',
    this.framed = false,
    super.anchor,
    super.dx,
    super.dy,
    super.opacity,
  });

  bool get hasImage => (imagePath ?? '').trim().isNotEmpty;

  /// [clearImage] 是必需的：copyWith 传 null 表示「不改」，而用户点
  /// 「清除图片」要的正是「改成没有」。
  FrameLogoLayer copyWith({
    bool? brand,
    String? text,
    String? imagePath,
    bool clearImage = false,
    double? heightRatio,
    String? color,
    bool? framed,
    FrameAnchor? anchor,
    double? dx,
    double? dy,
    double? opacity,
  }) =>
      FrameLogoLayer(
        brand: brand ?? this.brand,
        text: text ?? this.text,
        imagePath: clearImage ? null : (imagePath ?? this.imagePath),
        heightRatio: heightRatio ?? this.heightRatio,
        color: color ?? this.color,
        framed: framed ?? this.framed,
        anchor: anchor ?? this.anchor,
        dx: dx ?? this.dx,
        dy: dy ?? this.dy,
        opacity: opacity ?? this.opacity,
      );

  @override
  String get type => 'logo';

  @override
  Map<String, dynamic> toJson() => {
        ..._base(),
        'brand': brand,
        'text': text,
        if (hasImage) 'imagePath': imagePath,
        'heightRatio': heightRatio,
        'color': color,
        'framed': framed,
      };

  factory FrameLogoLayer.fromJson(Map json) => FrameLogoLayer(
        brand: json['brand'] != false,
        text: _str(json['text'], ''),
        imagePath: json['imagePath'] as String?,
        heightRatio: _d(json['heightRatio'], 0.03),
        color: _str(json['color'], '#111111'),
        framed: json['framed'] == true,
        anchor: FrameAnchor.parse(json['anchor'] as String?),
        dx: _d(json['dx'], 0),
        dy: _d(json['dy'], 0),
        opacity: _d(json['opacity'], 1),
      );
}

/// 换锚点 / 偏移，其余字段原样保留。
///
/// 拖拽与九宫格吸附都要改位置，而位置字段散在四个子类里——写一个 switch
/// 兜住，调用方（编辑器、吸附算法）就不必为每种图层各写一遍。
FrameLayer placedLayer(
  FrameLayer layer, {
  FrameAnchor? anchor,
  double? dx,
  double? dy,
}) {
  final a = anchor ?? layer.anchor;
  final x = dx ?? layer.dx;
  final y = dy ?? layer.dy;
  return switch (layer) {
    FrameTextLayer l => l.copyWith(anchor: a, dx: x, dy: y),
    FrameRectLayer l => l.copyWith(anchor: a, dx: x, dy: y),
    FrameLineLayer l => l.copyWith(anchor: a, dx: x, dy: y),
    FrameLogoLayer l => l.copyWith(anchor: a, dx: x, dy: y),
  };
}

/// 一套水印模板。
class FrameTemplate {
  final String id;
  final String name;

  /// 一句话说明，选择页显示在名字下面。
  final String hint;

  /// 内置模板不能删；编辑时另存为副本。
  final bool builtIn;
  final int version;

  /// 自动识别：EXIF Make 命中其中任一子串即匹配（小写）。
  final List<String> matchMakes;

  /// 数值大的优先。
  final int matchPriority;

  /// 分组。选择页按它分段，老数据没有这个字段时归到「白净」。
  final FrameCategory category;

  final FrameCanvas canvas;
  final List<FrameLayer> layers;

  const FrameTemplate({
    required this.id,
    required this.name,
    this.hint = '',
    this.builtIn = false,
    this.version = 1,
    this.matchMakes = const [],
    this.matchPriority = 0,
    this.category = FrameCategory.clean,
    this.canvas = const FrameCanvas(),
    this.layers = const [],
  });

  FrameTemplate copyWith({
    String? id,
    String? name,
    String? hint,
    bool? builtIn,
    FrameCategory? category,
    FrameCanvas? canvas,
    List<FrameLayer>? layers,
  }) =>
      FrameTemplate(
        id: id ?? this.id,
        name: name ?? this.name,
        hint: hint ?? this.hint,
        builtIn: builtIn ?? this.builtIn,
        version: version,
        matchMakes: matchMakes,
        matchPriority: matchPriority,
        category: category ?? this.category,
        canvas: canvas ?? this.canvas,
        layers: layers ?? this.layers,
      );

  /// EXIF Make 是否命中这套模板。
  bool matchesMake(String? make) {
    if (matchMakes.isEmpty) return false;
    final m = (make ?? '').toLowerCase();
    if (m.isEmpty) return false;
    for (final key in matchMakes) {
      if (m.contains(key.toLowerCase())) return true;
    }
    return false;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'hint': hint,
        'builtIn': builtIn,
        'version': version,
        'match': {'makes': matchMakes, 'priority': matchPriority},
        'category': category.key,
        'canvas': canvas.toJson(),
        'layers': layers.map((l) => l.toJson()).toList(),
      };

  factory FrameTemplate.fromJson(dynamic json) {
    if (json is! Map) {
      throw const FormatException('模板不是对象');
    }
    final match = json['match'];
    final makes = <String>[];
    var priority = 0;
    if (match is Map) {
      final raw = match['makes'];
      if (raw is List) {
        for (final m in raw) {
          if (m is String && m.trim().isNotEmpty) makes.add(m.trim());
        }
      }
      priority = _i(match['priority'], 0);
    }
    final rawLayers = json['layers'];
    final layers = <FrameLayer>[];
    if (rawLayers is List) {
      for (final l in rawLayers) {
        final parsed = FrameLayer.fromJson(l);
        if (parsed != null) layers.add(parsed);
      }
    }
    return FrameTemplate(
      id: _str(json['id'], ''),
      name: _str(json['name'], '未命名'),
      hint: _str(json['hint'], ''),
      builtIn: json['builtIn'] == true,
      version: _i(json['version'], 1),
      matchMakes: makes,
      matchPriority: priority,
      category: FrameCategory.parse(json['category'] as String?),
      canvas: FrameCanvas.fromJson(json['canvas']),
      layers: layers,
    );
  }
}

/// 用户在选择页做的「微调」：不改模板本身，只在渲染时叠加。
///
/// 与预设的叠加层是同一个思路——模板是资产，微调是本次出片的临时口径，
/// 混在一起会让「重置」变得没法做。
class FrameAdjust {
  /// 留白倍数。1 = 模板原样。
  final double matteScale;

  /// 单边留白增量 / 短边，可负（负 = 把这条边压窄）。
  ///
  /// 为什么不直接改 `FrameCanvas` 的四边：那是**模板**的一部分，改了就跟着
  /// 模板长期生效；而「这张照片底部太空」是这一次的判断。所以这里存的是
  /// 叠加在 `canvas.top × matteScale` 之上的增量——倍率缩整体、四边调单边，
  /// 两者互不覆盖（也曾因此没把手调值卷进倍率里）。
  final double padTop;
  final double padRight;
  final double padBottom;
  final double padLeft;

  /// 字号倍数。
  final double textScale;

  /// 覆盖画布底色（null = 用模板色）。
  final String? canvasColor;

  /// 被用户关掉的变量名（`model` / `lens` / `date` …）。
  ///
  /// 只作用在**渲染时**：把这些键从变量表里摘掉，文字里的分隔符会连着塌缩，
  /// 所以「关掉日期」得到的是 `SONY · ILCE-7M4 · 35mm`，而不是留一个空档。
  /// 模板本身不改——同一套模板换个开关就是另一种署名。
  final List<String> hidden;

  const FrameAdjust({
    this.matteScale = 1,
    this.padTop = 0,
    this.padRight = 0,
    this.padBottom = 0,
    this.padLeft = 0,
    this.textScale = 1,
    this.canvasColor,
    this.hidden = const [],
  });

  static const none = FrameAdjust();

  /// 单边留白是否被手工调过。
  bool get hasPads =>
      padTop.abs() > 1e-6 ||
      padRight.abs() > 1e-6 ||
      padBottom.abs() > 1e-6 ||
      padLeft.abs() > 1e-6;

  bool get isNone =>
      (matteScale - 1).abs() < 0.001 &&
      (textScale - 1).abs() < 0.001 &&
      canvasColor == null &&
      hidden.isEmpty &&
      !hasPads;

  FrameAdjust copyWith({
    double? matteScale,
    double? padTop,
    double? padRight,
    double? padBottom,
    double? padLeft,
    double? textScale,
    String? canvasColor,
    List<String>? hidden,
    bool clearColor = false,
  }) =>
      FrameAdjust(
        matteScale: matteScale ?? this.matteScale,
        padTop: padTop ?? this.padTop,
        padRight: padRight ?? this.padRight,
        padBottom: padBottom ?? this.padBottom,
        padLeft: padLeft ?? this.padLeft,
        textScale: textScale ?? this.textScale,
        canvasColor: clearColor ? null : (canvasColor ?? this.canvasColor),
        hidden: hidden ?? this.hidden,
      );

  /// 四边同时加同一个增量（「联动」拖动走这里）。
  ///
  /// 是**加法**不是赋同一个值：票根上下留白本来就差 20 倍，赋同一个值会
  /// 把版式抹平；四边各加 0.02 才是用户想的「整体再宽一点」。
  FrameAdjust addPad(double delta) => copyWith(
        padTop: padTop + delta,
        padRight: padRight + delta,
        padBottom: padBottom + delta,
        padLeft: padLeft + delta,
      );

  Map<String, dynamic> toJson() => {
        'matteScale': matteScale,
        if (hasPads) 'pad': [padTop, padRight, padBottom, padLeft],
        'textScale': textScale,
        'canvasColor': canvasColor,
        if (hidden.isNotEmpty) 'hidden': hidden,
      };

  factory FrameAdjust.fromJson(dynamic json) {
    if (json is! Map) return none;
    final rawHidden = json['hidden'];
    final rawPad = json['pad'];
    double pad(int i) {
      if (rawPad is List && rawPad.length > i && rawPad[i] is num) {
        return (rawPad[i] as num).toDouble().clamp(-0.5, 0.5);
      }
      return 0;
    }

    return FrameAdjust(
      matteScale: _d(json['matteScale'], 1).clamp(0.0, 3.0),
      padTop: pad(0),
      padRight: pad(1),
      padBottom: pad(2),
      padLeft: pad(3),
      textScale: _d(json['textScale'], 1).clamp(0.4, 2.4),
      canvasColor: json['canvasColor'] as String?,
      hidden: rawHidden is List
          ? [for (final v in rawHidden) if (v is String && v.isNotEmpty) v]
          : const [],
    );
  }
}

// ————————————————————————— 小工具 —————————————————————————

double _d(dynamic v, double fallback) {
  if (v is num) return v.toDouble();
  if (v is String) return double.tryParse(v) ?? fallback;
  return fallback;
}

int _i(dynamic v, int fallback) {
  if (v is num) return v.toInt();
  if (v is String) return int.tryParse(v) ?? fallback;
  return fallback;
}

String _str(dynamic v, String fallback) {
  if (v is String) return v;
  if (v == null) return fallback;
  return v.toString();
}

/// `#RRGGBB` / `#AARRGGBB` / 不带 `#` 的写法都认。
Color parseFrameColor(String? raw, [Color fallback = const Color(0xFF000000)]) {
  if (raw == null) return fallback;
  var s = raw.trim();
  if (s.isEmpty) return fallback;
  if (s.startsWith('#')) s = s.substring(1);
  if (s.length == 3) {
    s = s.split('').map((c) => '$c$c').join();
  }
  if (s.length == 6) s = 'FF$s';
  if (s.length != 8) return fallback;
  final v = int.tryParse(s, radix: 16);
  if (v == null) return fallback;
  return Color(v);
}

/// 颜色转 `#RRGGBB`（丢掉 alpha，模板只需要不透明色）。
String frameColorHex(Color c) {
  String two(double v) =>
      (v * 255).round().clamp(0, 255).toRadixString(16).padLeft(2, '0');
  return '#${two(c.r)}${two(c.g)}${two(c.b)}'.toUpperCase();
}
