import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import 'brand_marks.dart';
import 'frame_template.dart';

/// 画布几何（设计空间，未乘输出缩放）。
///
/// 抽出来是为了能单独测：模板的留白比例、照片落位、成品尺寸都是纯算术，
/// 不该非要先渲一张图才能验。
class FrameLayout {
  final double photoW;
  final double photoH;

  /// 照片短边，所有 ratio 的基准。
  final double shortSide;

  /// 四边留白（像素，设计空间）。
  final double top;
  final double right;
  final double bottom;
  final double left;

  /// 成品尺寸（未含 [outputScale]）。
  final double width;
  final double height;

  /// 输出缩放（把超出 [FrameCompositor.maxOutputEdge] 的成品整体压回来）。
  final double outputScale;

  const FrameLayout({
    required this.photoW,
    required this.photoH,
    required this.shortSide,
    required this.top,
    required this.right,
    required this.bottom,
    required this.left,
    required this.width,
    required this.height,
    required this.outputScale,
  });

  ui.Rect get canvasRect => ui.Rect.fromLTWH(0, 0, width, height);

  ui.Rect get photoRect => ui.Rect.fromLTWH(left, top, photoW, photoH);

  int get outWidth => math.max(1, (width * outputScale).round());

  int get outHeight => math.max(1, (height * outputScale).round());

  bool get hasMatte => top > 0.5 || right > 0.5 || bottom > 0.5 || left > 0.5;

  FrameLayout scaled(double k) => FrameLayout(
        photoW: photoW,
        photoH: photoH,
        shortSide: shortSide,
        top: top,
        right: right,
        bottom: bottom,
        left: left,
        width: width,
        height: height,
        outputScale: outputScale * k,
      );
}

/// 一次合成的耗时（性能验收用，见需求文档 §4.5）。
class FrameTiming {
  final int layoutUs;
  final int drawUs;
  final int totalUs;

  const FrameTiming({
    required this.layoutUs,
    required this.drawUs,
    required this.totalUs,
  });

  @override
  String toString() =>
      '[FrameCompose] layout=${(layoutUs / 1000).toStringAsFixed(1)}ms '
      'draw=${(drawUs / 1000).toStringAsFixed(1)}ms '
      'total=${(totalUs / 1000).toStringAsFixed(1)}ms';
}

/// 图层落位：锚点 + 朝内偏移。
///
/// 拖拽结束后要回答的问题就是「它现在算哪一格」，用这个结构带出来，
/// 而不是在界面层再抄一遍符号规则。
class FramePlacement {
  final FrameAnchor anchor;
  final double dx;
  final double dy;

  const FramePlacement(this.anchor, this.dx, this.dy);

  @override
  String toString() => '${anchor.key} dx=${dx.toStringAsFixed(4)} '
      'dy=${dy.toStringAsFixed(4)}';
}

/// 相框合成器：把「调色成品」按模板加上留白与文字，得到新的 [ui.Image]。
///
/// 为什么不用 shader：文字排版（换行、字距、字重、竖排）shader 做不了，
/// 而且水印只能在**导出时**参与，不能在调色预览里盖住画面。
///
/// 与色域的先后：合成必须在色域转换**之前**（见 `ExportEncoder`），
/// 水印按 sRGB 画，随后整体转 P3。反过来先转 P3 再画 sRGB 文字会偏色。
class FrameCompositor {
  const FrameCompositor._();

  /// 成品最长边硬上限。33MP 加留白后峰值内存已经到 ~700MB，再大低端机会 OOM。
  static const int maxOutputEdge = 8192;

  /// 排版缓存条数上限。批量同模板同尺寸时，除第一张外全部命中。
  static const int layoutCacheLimit = 64;

  /// 普通字体最小像素高度（画布极小或比例极小时不至于画成一条线）。
  static const double _minFontSize = 3.5;

  /// 测试专用：把字体族换成测试里已加载的族名。
  ///
  /// `flutter_test` 的运行环境只带 Ahem（任何字符都画成方块），模板预览
  /// 图里中文会全成方块，肉眼根本判断不了排版。渲染脚本用 `FontLoader`
  /// 装上 Noto 后往这里塞一份映射，得到的画面才接近真机。
  /// 生产环境恒为 `null`，不影响任何一条渲染路径。
  static Map<FrameFont, String>? fontFamilyOverride;

  static final Map<String, TextPainter> _layouts = {};

  /// 图片 logo 的解码缓存：路径 → 图片（解码失败的记 null）。
  ///
  /// 必须缓存：编辑器里拖一次滑杆会重渲几十次，每次都读盘 + 解码会把预览
  /// 拖成幻灯片。失败也记一笔，否则「文件已被删」的模板每帧都要白读一次。
  static final Map<String, ui.Image?> _logos = {};

  /// logo 缓存上限。模板最多 4 个 logo 图层，8 条足够覆盖「刚换过一张」。
  static const int logoCacheLimit = 8;

  static int layoutHits = 0;
  static int layoutMisses = 0;

  /// 最近一次合成的耗时，供性能测试读取。
  static FrameTiming? lastTiming;

  /// 清空缓存（主题切换 / 内存吃紧时调用）。
  static void clearCaches() {
    _layouts.clear();
    for (final img in _logos.values) {
      img?.dispose();
    }
    _logos.clear();
    layoutHits = 0;
    layoutMisses = 0;
    lastTiming = null;
  }

  /// 读取并缓存一张 logo 图片；失败返回 null（调用方回落到字标）。
  ///
  /// 解码时压到 768 高：logo 在成片里的高度通常不到 300px，原图直接进内存
  /// 的话一张 4000×4000 的 PNG 就吃掉 64MB，而它只用来画一个小角标。
  static Future<ui.Image?> _loadLogo(String path) async {
    if (_logos.containsKey(path)) return _logos[path];
    ui.Image? image;
    try {
      final bytes = await File(path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes, targetHeight: 768);
      final frame = await codec.getNextFrame();
      image = frame.image;
      codec.dispose();
    } catch (_) {
      image = null;
    }
    _logos[path] = image;
    while (_logos.length > logoCacheLimit) {
      final oldest = _logos.keys.first;
      if (oldest == path) break;
      final dropped = _logos.remove(oldest);
      dropped?.dispose();
    }
    return image;
  }

  /// 算画布几何。不做任何绘制，纯算术。
  static FrameLayout layoutFor(
    ui.Image photo,
    FrameTemplate template, {
    FrameAdjust adjust = FrameAdjust.none,
  }) =>
      layoutForSize(photo.width.toDouble(), photo.height.toDouble(), template,
          adjust: adjust);

  /// 只按像素尺寸算几何。给测试用——验「超长边压到 8192」不需要真造一张
  /// 48MP 的图（那样光分配内存就把测试机拖垮了）。
  static FrameLayout layoutForSize(
    double pw,
    double ph,
    FrameTemplate template, {
    FrameAdjust adjust = FrameAdjust.none,
  }) {
    final s = math.min(pw, ph);
    final m = adjust.matteScale;
    final c = template.canvas;
    // 模板留白吃倍率、手调的增量不吃：改倍率时用户刚调好的单边差值要留住。
    final top = math.max(0.0, (c.top * m + adjust.padTop) * s);
    final right = math.max(0.0, (c.right * m + adjust.padRight) * s);
    final bottom = math.max(0.0, (c.bottom * m + adjust.padBottom) * s);
    final left = math.max(0.0, (c.left * m + adjust.padLeft) * s);
    final w = pw + left + right;
    final h = ph + top + bottom;
    final longest = math.max(w, h);
    final k = longest > maxOutputEdge ? maxOutputEdge / longest : 1.0;
    return FrameLayout(
      photoW: pw,
      photoH: ph,
      shortSide: s,
      top: top,
      right: right,
      bottom: bottom,
      left: left,
      width: w,
      height: h,
      outputScale: k,
    );
  }

  /// 每个图层在**画布设计空间**里的包围盒，供编辑器画选框与做命中测试。
  ///
  /// `null` 表示这层当前看不见（比如文字被变量塌缩成空）——看不见的东西
  /// 就不该能被拖，否则用户会对着空白拖半天。
  static List<ui.Rect?> layerBounds({
    required ui.Size photoSize,
    required FrameTemplate template,
    FrameVars vars = FrameVars.empty,
    FrameAdjust adjust = FrameAdjust.none,
  }) {
    final layout =
        layoutForSize(photoSize.width, photoSize.height, template, adjust: adjust);
    final full = layout.canvasRect;
    final s = layout.shortSide;
    return [
      for (final layer in template.layers)
        switch (layer) {
          FrameTextLayer() =>
            _textRect(layer, full, layout.width, s, vars, adjust),
          FrameRectLayer() => _rectBox(layer, full, s),
          FrameLineLayer() => _lineBox(layer, full, layout.photoRect, s),
          FrameLogoLayer() => _logoRect(layer, full, s, vars, adjust),
        }
    ];
  }

  /// 把「拖到这里的包围盒」折算回锚点 + 偏移，并按九宫格吸附。
  ///
  /// 三列三行由**图层中心**落在画布哪一格决定，所以从左边拖到右边会自动
  /// 换成右锚点（否则 dx 会变成负数，跟「正值恒朝内」的约定打架）。
  /// [threshold] 是吸附距离，单位＝短边比例；离格子太远就不吸，保留手放的位置。
  static FramePlacement snapPlacement({
    required ui.Rect canvasRect,
    required ui.Rect box,
    required double shortSide,
    double threshold = 0.012,
  }) {
    if (canvasRect.width <= 0 || canvasRect.height <= 0 || shortSide <= 0) {
      return const FramePlacement(FrameAnchor.bottomLeft, 0, 0);
    }
    final relX = (box.center.dx - canvasRect.left) / canvasRect.width;
    final relY = (box.center.dy - canvasRect.top) / canvasRect.height;
    final col = relX < 1 / 3 ? 0 : (relX > 2 / 3 ? 2 : 1);
    final row = relY < 1 / 3 ? 0 : (relY > 2 / 3 ? 2 : 1);
    final anchor = switch ((col, row)) {
      (0, 0) => FrameAnchor.topLeft,
      (1, 0) => FrameAnchor.topCenter,
      (2, 0) => FrameAnchor.topRight,
      (0, 1) => FrameAnchor.centerLeft,
      (1, 1) => FrameAnchor.center,
      (2, 1) => FrameAnchor.centerRight,
      (0, 2) => FrameAnchor.bottomLeft,
      (1, 2) => FrameAnchor.bottomCenter,
      _ => FrameAnchor.bottomRight,
    };

    final p = _anchorPoint(canvasRect, anchor);
    final actualX = anchor.isLeft
        ? box.left
        : anchor.isRight
            ? box.right
            : box.center.dx;
    final actualY = anchor.isTop
        ? box.top
        : anchor.isBottom
            ? box.bottom
            : box.center.dy;
    // dx/dy 是「朝内」的正数；越过画布边缘会算出负数，夹到 0 即贴边。
    var dx = math.max(0.0, (actualX - p.dx) / anchor.inwardX / shortSide);
    var dy = math.max(0.0, (actualY - p.dy) / anchor.inwardY / shortSide);
    if (dx <= threshold) dx = 0;
    if (dy <= threshold) dy = 0;
    return FramePlacement(anchor, dx, dy);
  }

  /// 合成。返回的新图**不持有** [photo]，调用方仍然负责 dispose 原图。
  static Future<ui.Image> compose({
    required ui.Image photo,
    required FrameTemplate template,
    FrameVars vars = FrameVars.empty,
    FrameAdjust adjust = FrameAdjust.none,
  }) async {
    final sw = Stopwatch()..start();
    final layout = layoutFor(photo, template, adjust: adjust);
    final layoutUs = sw.elapsedMicroseconds;
    final draw = Stopwatch()..start();

    final bg = await _backgroundColor(
      photo,
      template.canvas,
      adjust: adjust,
    );

    // 图片 logo 先解码进缓存（可能 await），再开录制器——录制器别跨 await
    // 持有；绘制阶段是同步的，直接从缓存取。
    for (final layer in template.layers) {
      if (layer is FrameLogoLayer && layer.hasImage) {
        await _loadLogo(layer.imagePath!);
      }
    }

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final k = layout.outputScale;
    if (k != 1) canvas.scale(k);

    final full = layout.canvasRect;
    final rect = layout.photoRect;
    final s = layout.shortSide;

    // 1. 留白底色。整块填充：成品是栅格文件，圆角留白只会得到黑角。
    canvas.drawRect(full, ui.Paint()..color = bg);

    // 2. 照片（可选投影 + 圆角）。
    final radius = template.canvas.radius * s;
    if (template.canvas.shadow) {
      canvas.drawShadow(
        ui.Path()..addRect(rect),
        const ui.Color(0x66000000),
        math.max(1.0, s * 0.012),
        false,
      );
    }
    if (radius > 0.5) {
      canvas.save();
      canvas.clipRRect(
          ui.RRect.fromRectAndRadius(rect, ui.Radius.circular(radius)));
      canvas.drawImageRect(photo, ui.Rect.fromLTWH(0, 0, layout.photoW, layout.photoH),
          rect, ui.Paint()..filterQuality = ui.FilterQuality.high);
      canvas.restore();
    } else {
      canvas.drawImageRect(photo, ui.Rect.fromLTWH(0, 0, layout.photoW, layout.photoH),
          rect, ui.Paint()..filterQuality = ui.FilterQuality.high);
    }

    // 3. 图层。顺序即叠放顺序（先 rect 底色，后文字）。
    for (final layer in template.layers) {
      switch (layer) {
        case FrameRectLayer():
          _paintRect(canvas, layer, full, s);
        case FrameLineLayer():
          _paintLine(canvas, layer, full, layout.photoRect, s);
        case FrameTextLayer():
          _paintText(canvas, layer, full, layout.width, s, vars, adjust);
        case FrameLogoLayer():
          _paintLogo(canvas, layer, full, s, vars, adjust);
      }
    }

    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(layout.outWidth, layout.outHeight);
      draw.stop();
      sw.stop();
      lastTiming = FrameTiming(
        layoutUs: layoutUs,
        drawUs: draw.elapsedMicroseconds,
        totalUs: sw.elapsedMicroseconds,
      );
      return image;
    } finally {
      picture.dispose();
    }
  }

  // ————————————————————————— 底色 —————————————————————————

  /// 画布底色。`colorFromPhoto` 时取照片平均色，并压到足够暗——
  /// 双色块模板要压白字，主色太浅（雪景、天空）会白字糊成一片。
  static Future<ui.Color> _backgroundColor(
    ui.Image photo,
    FrameCanvas canvas, {
    required FrameAdjust adjust,
  }) async {
    final override = adjust.canvasColor;
    if (override != null) return parseFrameColor(override);
    final base = parseFrameColor(canvas.color);
    if (!canvas.colorFromPhoto) return base;

    final avg = await _averageColor(photo);
    if (avg == null) return base;

    // 这张照片到底有没有「颜色」可以借。
    //
    // 只看亮度是不够的：一张黑白照片平均色 (154,154,154)，压到 0.30 之后是
    // (76,76,76)——一块标准的灰卡纸。用户看到的不是「底色取自照片」，而是
    // 「照片贴在一块灰板上」，正是双色块最忌讳的那种脏。彩度取 sRGB 三通道
    // 的极差相对最大值，足够区分「有色调」和「肉眼认作灰」。
    final hi = math.max(avg.r, math.max(avg.g, avg.b));
    final lo = math.min(avg.r, math.min(avg.g, avg.b));
    final chroma = hi <= 0 ? 0.0 : (hi - lo) / hi;

    // 0.12 是「肉眼认作灰」的上限：有色调的照片都在这条线之上（暖白墙 ≈0.18、
    // 阴天天空 ≈0.14），不会被误伤；越接近纯中性，越往模板声明的备用色
    // （`canvas.color`）靠——所以黑白照片得到的是一块暖深棕，不是灰。
    const neutralChroma = 0.12;
    final pull = (1 - chroma / neutralChroma).clamp(0.0, 1.0);
    final tone = pull >= 1
        ? base
        : (pull <= 0 ? avg : (ui.Color.lerp(avg, base, pull) ?? base));

    final lum = 0.2126 * tone.r + 0.7152 * tone.g + 0.0722 * tone.b;
    // 目标：与白字对比度够用（约 4.5:1），同时别把照片色压成纯黑——
    // 双色块的全部魅力就在「底色是这张照片的色调」，压到 0.24 就只剩黑灰了。
    // 0.30 是实测下来白字仍清楚、色相还看得见的折中值。
    const target = 0.30;
    if (lum <= target) return tone;
    final f = target / math.max(lum, 0.0001);
    return ui.Color.from(
      alpha: 1,
      red: tone.r * f,
      green: tone.g * f,
      blue: tone.b * f,
      colorSpace: tone.colorSpace,
    );
  }

  static Future<ui.Color?> _averageColor(ui.Image photo) async {
    try {
      final recorder = ui.PictureRecorder();
      final c = ui.Canvas(recorder);
      c.drawImageRect(
        photo,
        ui.Rect.fromLTWH(0, 0, photo.width.toDouble(), photo.height.toDouble()),
        const ui.Rect.fromLTWH(0, 0, 8, 8),
        ui.Paint()..filterQuality = ui.FilterQuality.low,
      );
      final picture = recorder.endRecording();
      final small = await picture.toImage(8, 8);
      picture.dispose();
      try {
        final data = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
        if (data == null) return null;
        var r = 0, g = 0, b = 0;
        for (var i = 0; i < 64; i++) {
          r += data.getUint8(i * 4);
          g += data.getUint8(i * 4 + 1);
          b += data.getUint8(i * 4 + 2);
        }
        return ui.Color.fromARGB(255, r ~/ 64, g ~/ 64, b ~/ 64);
      } finally {
        small.dispose();
      }
    } catch (_) {
      return null;
    }
  }

  // ————————————————————————— 图层 —————————————————————————

  static ui.Offset _anchorPoint(ui.Rect r, FrameAnchor a) {
    final x = a.isLeft
        ? r.left
        : a.isRight
            ? r.right
            : r.center.dx;
    final y = a.isTop
        ? r.top
        : a.isBottom
            ? r.bottom
            : r.center.dy;
    return ui.Offset(x, y);
  }

  static ui.Rect _insetRect(ui.Rect canvasRect, double s, FrameLayer layer,
      double w, double h) {
    final p = _anchorPoint(canvasRect, layer.anchor) +
        ui.Offset(layer.anchor.inwardX * layer.dx * s,
            layer.anchor.inwardY * layer.dy * s);
    final left = layer.anchor.isRight
        ? p.dx - w
        : layer.anchor.isLeft
            ? p.dx
            : p.dx - w / 2;
    final top = layer.anchor.isBottom
        ? p.dy - h
        : layer.anchor.isTop
            ? p.dy
            : p.dy - h / 2;
    return ui.Rect.fromLTWH(left, top, w, h);
  }

  /// 矩形图层的包围盒。绘制与编辑器选共用，避免两边各算一遍。
  static ui.Rect _rectBox(FrameRectLayer layer, ui.Rect canvasRect, double s) {
    if (layer.fullBleed) return canvasRect.deflate(layer.inset * s);
    // 横贯整幅：宽 = 画布宽，高 = 短边比例。顶部/底部的色带全靠这一支，
    // 否则横构图里宽度按短边算，色带只有画布的三分之二宽。
    if (layer.fullWidth) {
      return _insetRect(canvasRect, s, layer, canvasRect.width, layer.height * s);
    }
    if (layer.short) {
      return _insetRect(
          canvasRect, s, layer, layer.width * s, layer.height * s);
    }
    return _insetRect(canvasRect, s, layer, canvasRect.width * layer.width,
        canvasRect.height * layer.height);
  }

  static void _paintRect(
      ui.Canvas canvas, FrameRectLayer layer, ui.Rect canvasRect, double s) {
    final box = _rectBox(layer, canvasRect, s);
    final radius = math.max(0.0, layer.radius * s);
    final fill = _fillPaint(layer, box, s);
    final rotated = layer.rotation % 360 != 0;

    if (rotated) {
      canvas.save();
      canvas.translate(box.center.dx, box.center.dy);
      canvas.rotate(layer.rotation * math.pi / 180);
      canvas.translate(-box.center.dx, -box.center.dy);
    }
    try {
      // 投影先画：胶带、贴上去的相纸都需要它在下面垫一层，
      // 直接给填充色加阴影属性是画不出来的。
      if (layer.shadow && layer.stroke <= 0) {
        final path = radius > 0.5
            ? (ui.Path()
              ..addRRect(ui.RRect.fromRectAndRadius(box, ui.Radius.circular(radius))))
            : (ui.Path()..addRect(box));
        canvas.drawShadow(path, const ui.Color(0x66000000),
            math.max(1.0, s * 0.008), false);
      }
      if (radius > 0.5) {
        canvas.drawRRect(
            ui.RRect.fromRectAndRadius(box, ui.Radius.circular(radius)), fill);
      } else {
        canvas.drawRect(box, fill);
      }
    } finally {
      if (rotated) canvas.restore();
    }
  }

  /// 填充画笔：纯色或线性渐变。
  ///
  /// 渐变的两个端点按矩形在角度方向上的投影长度算，所以「一块扁横条从上
  /// 到下渐变」和「一条竖带从左到右渐变」都不用调用方操心几何。
  static ui.Paint _fillPaint(FrameRectLayer layer, ui.Rect box, double s) {
    final paint = ui.Paint()
      ..style =
          layer.stroke > 0 ? ui.PaintingStyle.stroke : ui.PaintingStyle.fill
      ..strokeWidth = math.max(0.6, layer.stroke * s);
    final c1 = _ink(layer.color, layer.opacity);
    final second = layer.color2;
    if (second == null || layer.stroke > 0) {
      return paint..color = c1;
    }
    final c2 = _ink(second, layer.opacity);
    final a = layer.gradientAngle * math.pi / 180;
    final dx = math.cos(a);
    final dy = math.sin(a);
    final half = (box.width * dx.abs() + box.height * dy.abs()) / 2;
    final from = box.center - ui.Offset(dx * half, dy * half);
    final to = box.center + ui.Offset(dx * half, dy * half);
    return paint
      ..shader = ui.Gradient.linear(from, to, [c1, c2]);
  }

  /// 线条的包围盒。线可能极细（0.0012×短边），直接量出来高 0，命不中，
  /// 所以至少给 3px 的厚度。
  static ui.Rect _lineBox(
      FrameLineLayer layer, ui.Rect canvasRect, ui.Rect photoRect, double s) {
    final p1 = _linePoint(layer, canvasRect, photoRect, layer.fromX, layer.fromY);
    final p2 = _linePoint(layer, canvasRect, photoRect, layer.toX, layer.toY);
    final w = math.max(3.0, layer.lineWidth * s * 2);
    return ui.Rect.fromPoints(p1, p2).inflate(w / 2);
  }

  /// 线条端点。默认照画布归一化，`photoX` / `photoY` 打开的那一轴改成
  /// 相对照片矩形（0 = 照片边，1 = 另一条边，超出 0..1 落到白边里）。
  static ui.Offset _linePoint(
      FrameLineLayer layer, ui.Rect canvas, ui.Rect photo, double x, double y) {
    final px = layer.photoX
        ? photo.left + x * photo.width
        : canvas.left + x * canvas.width;
    final py = layer.photoY
        ? photo.top + y * photo.height
        : canvas.top + y * canvas.height;
    return ui.Offset(px, py);
  }

  static void _paintLine(ui.Canvas canvas, FrameLineLayer layer,
      ui.Rect canvasRect, ui.Rect photoRect, double s) {
    final p1 = _linePoint(layer, canvasRect, photoRect, layer.fromX, layer.fromY);
    final p2 = _linePoint(layer, canvasRect, photoRect, layer.toX, layer.toY);
    final paint = ui.Paint()
      ..color = _ink(layer.color, layer.opacity)
      ..strokeWidth = math.max(0.6, layer.lineWidth * s)
      // 端点形状必须由 roundCap 决定，**不能**跟着「是不是虚线」走：
      // 圆帽会把每段两端各延长半个线宽，细密的条码（段 1.7px、线宽 14px）
      // 会因此首尾相接地糊成一根黑棍。齿孔要圆点，条码要平头。
      ..strokeCap = layer.roundCap
          ? ui.StrokeCap.round
          : (layer.isDashed ? ui.StrokeCap.butt : ui.StrokeCap.square);

    if (!layer.isDashed) {
      canvas.drawLine(p1, p2, paint);
      return;
    }

    // 齿孔要两端对齐才像「一整排打孔」。先按理想间距数格子，再把每格
    // 等比缩到正好铺满整条线——否则终点会落在半个孔上，一眼看出是程序画的。
    final total = (p2 - p1).distance;
    if (total <= 0.5) return;
    final on = math.max(0.5, layer.dash * s);
    final off = math.max(0.5, layer.gap * s);
    final pitch = on + off;
    final cells = (total / pitch).round().clamp(1, 4000);
    final step = total / cells;
    final dir = (p2 - p1) / total;
    for (var i = 0; i < cells; i++) {
      // 抖动只改「这一段的长度」，格子的起点不动——条码的条宽因此变化，
      // 而整体仍然铺满整条线，不会在末端留下一条大缝。
      var len = step * (on / pitch);
      if (layer.jitter > 0) {
        final k = 1 + (_noise(layer.seed, i) * 2 - 1) * layer.jitter.clamp(0, 1);
        len = (len * k).clamp(step * 0.06, step * 0.94);
      }
      final a = p1 + dir * (i * step);
      canvas.drawLine(a, a + dir * len, paint);
    }
  }

  /// 确定性噪声（0..1）。同一个 seed + 下标恒返回同一个值，
  /// 所以「同一套模板同一张照片」导出多少次条码都长得一模一样。
  static double _noise(int seed, int i) {
    var x = (seed * 1103515245 + i * 12345 + 1013904223) & 0x7FFFFFFF;
    x ^= x >> 13;
    x = (x * 1274126177) & 0x7FFFFFFF;
    return ((x >> 8) % 100000) / 100000.0;
  }

  static double _maxTextWidth(FrameTextLayer layer, double canvasWidth) =>
      layer.maxWidthRatio > 0
          ? canvasWidth * layer.maxWidthRatio
          : canvasWidth * 0.94;

  /// 文字图层的包围盒。内容被变量塌缩成空时返回 null。
  ///
  /// 这里的 clamp 与绘制必须一致：长镜头串在窄画布上会被压回画布内，
  /// 选框要是按未 clamp 的位置画，用户会看到一个漂在画面外的框。
  /// 带旋转时返回的是**旋转后的外接矩形**——选框只需要「能框住」，
  /// 精确的旋转框对拖拽吸附没有帮助，反而更难命中。
  static ui.Rect? _textRect(
    FrameTextLayer layer,
    ui.Rect canvasRect,
    double canvasWidth,
    double s,
    FrameVars vars,
    FrameAdjust adjust,
  ) {
    final box =
        _textBox(layer, canvasRect, canvasWidth, s, vars, adjust);
    if (box == null) return null;
    return _rotateBox(box, layer.rotation);
  }

  /// 未旋转的文字盒子。绘制与包围盒共用同一份算术。
  static ui.Rect? _textBox(
    FrameTextLayer layer,
    ui.Rect canvasRect,
    double canvasWidth,
    double s,
    FrameVars vars,
    FrameAdjust adjust,
  ) {
    final content = vars.resolve(layer.content);
    if (content.trim().isEmpty) return null;

    final size =
        math.max(_minFontSize, layer.sizeRatio * s * adjust.textScale);
    final anchor = _anchorPoint(canvasRect, layer.anchor) +
        ui.Offset(layer.anchor.inwardX * layer.dx * s,
            layer.anchor.inwardY * layer.dy * s);

    if (layer.vertical) {
      return _verticalRect(content, layer, size, anchor);
    }

    final tp = _layoutText(
      content: content,
      font: layer.font,
      size: size,
      color: _ink(layer.color, layer.opacity),
      spacing: layer.letterSpacingRatio * size,
      lineHeight: layer.lineHeight,
      align: layer.align,
      maxWidth: _maxTextWidth(layer, canvasWidth),
      maxLines: layer.maxLines,
    );

    var x = switch (layer.align) {
      FrameTextAlign.left => anchor.dx,
      FrameTextAlign.center => anchor.dx - tp.width / 2,
      FrameTextAlign.right => anchor.dx - tp.width,
    };
    final y = layer.anchor.isTop
        ? anchor.dy
        : layer.anchor.isBottom
            ? anchor.dy - tp.height
            : anchor.dy - tp.height / 2;
    // 长串（镜头型号 + 参数）在窄画布上可能比画布还宽，压回来别裁掉。
    x = x.clamp(0.0, math.max(0.0, canvasWidth - tp.width));
    return ui.Rect.fromLTWH(x, y, tp.width, tp.height);
  }

  /// 绕中心旋转后的外接矩形。
  static ui.Rect _rotateBox(ui.Rect box, double degrees) {
    if (degrees % 360 == 0) return box;
    final a = degrees * math.pi / 180;
    final c = math.cos(a).abs();
    final s = math.sin(a).abs();
    final w = box.width * c + box.height * s;
    final h = box.width * s + box.height * c;
    return ui.Rect.fromCenter(center: box.center, width: w, height: h);
  }

  static void _paintText(
    ui.Canvas canvas,
    FrameTextLayer layer,
    ui.Rect canvasRect,
    double canvasWidth,
    double s,
    FrameVars vars,
    FrameAdjust adjust,
  ) {
    // 位置只算一次：包围盒与绘制必须落在同一处，否则选框和文字会错位。
    final rect =
        _textBox(layer, canvasRect, canvasWidth, s, vars, adjust);
    if (rect == null) return;

    final content = vars.resolve(layer.content);
    final size =
        math.max(_minFontSize, layer.sizeRatio * s * adjust.textScale);
    final color = _ink(layer.color, layer.opacity);

    final rotated = layer.rotation % 360 != 0;
    if (rotated) {
      canvas.save();
      canvas.translate(rect.center.dx, rect.center.dy);
      canvas.rotate(layer.rotation * math.pi / 180);
      canvas.translate(-rect.center.dx, -rect.center.dy);
    }
    try {
      if (layer.vertical) {
        _paintVertical(canvas, content, layer, size, color, rect);
        return;
      }

      final tp = _layoutText(
        content: content,
        font: layer.font,
        size: size,
        color: color,
        spacing: layer.letterSpacingRatio * size,
        lineHeight: layer.lineHeight,
        align: layer.align,
        maxWidth: _maxTextWidth(layer, canvasWidth),
        maxLines: layer.maxLines,
      );
      tp.paint(canvas, rect.topLeft);
    } finally {
      if (rotated) canvas.restore();
    }
  }

  /// 竖排的包围盒：逐字堆叠的总高度。
  static ui.Rect _verticalRect(String content, FrameTextLayer layer,
      double size, ui.Offset anchor) {
    final chars = content.replaceAll('\n', '').split('');
    final step = size * layer.lineHeight;
    final total = chars.length * step;
    final blockCenterX = switch (layer.align) {
      FrameTextAlign.left => anchor.dx + size / 2,
      FrameTextAlign.center => anchor.dx,
      FrameTextAlign.right => anchor.dx - size / 2,
    };
    final startY = layer.anchor.isTop
        ? anchor.dy
        : layer.anchor.isBottom
            ? anchor.dy - total
            : anchor.dy - total / 2;
    final w = size * 1.15;
    return ui.Rect.fromLTWH(blockCenterX - w / 2, startY, w, total);
  }

  /// 竖排：逐字堆叠。杂志版式用它把品牌字标竖着排在左侧留白里。
  static void _paintVertical(
    ui.Canvas canvas,
    String content,
    FrameTextLayer layer,
    double size,
    ui.Color color,
    ui.Rect box,
  ) {
    final chars = content.replaceAll('\n', '').split('');
    final step = size * layer.lineHeight;
    final blockCenterX = box.center.dx;
    final startY = box.top;
    for (var i = 0; i < chars.length; i++) {
      final ch = chars[i];
      if (ch.trim().isEmpty) continue;
      final tp = _layoutText(
        content: ch,
        font: layer.font,
        size: size,
        color: color,
        spacing: 0,
        lineHeight: layer.lineHeight,
        align: FrameTextAlign.center,
        maxWidth: size * 3,
        maxLines: 1,
      );
      tp.paint(canvas,
          ui.Offset(blockCenterX - tp.width / 2, startY + i * step));
    }
  }

  /// 品牌标的包围盒。图片档按图片宽高比，字标档按排版结果。
  ///
  /// 图片解码失败（换机、文件被清）时**无声回落到字标**——模板要能跨设备
  /// 交换，缺一张 PNG 就整块消失是最糟的降级方式。
  static ui.Rect? _logoRect(FrameLogoLayer layer, ui.Rect canvasRect, double s,
      FrameVars vars, FrameAdjust adjust) {
    final image = _imageFor(layer);
    if (image != null) {
      var h = math.max(2.0, layer.heightRatio * s * adjust.textScale);
      var w = h * image.width / image.height;
      // 横向品牌条（宽高比夸张）按画布宽度收一下，否则会顶出画面。
      final maxW = canvasRect.width * 0.5;
      if (w > maxW) {
        final k = maxW / w;
        w = maxW;
        h *= k;
      }
      final anchor = _anchorPoint(canvasRect, layer.anchor) +
          ui.Offset(layer.anchor.inwardX * layer.dx * s,
              layer.anchor.inwardY * layer.dy * s);
      final left = layer.anchor.isRight
          ? anchor.dx - w
          : layer.anchor.isLeft
              ? anchor.dx
              : anchor.dx - w / 2;
      final top = layer.anchor.isBottom
          ? anchor.dy - h
          : layer.anchor.isTop
              ? anchor.dy
              : anchor.dy - h / 2;
      return ui.Rect.fromLTWH(left, top, w, h);
    }

    final content = _logoText(layer, vars);
    if (content.trim().isEmpty) return null;
    final size = math.max(4.0, layer.heightRatio * s * adjust.textScale);
    final tp = _layoutText(
      content: content,
      font: FrameFont.brand,
      size: size,
      color: _ink(layer.color, layer.opacity),
      spacing: size * 0.16,
      lineHeight: 1.2,
      align: FrameTextAlign.center,
      maxWidth: canvasRect.width * 0.4,
      maxLines: 1,
    );
    final anchor = _anchorPoint(canvasRect, layer.anchor) +
        ui.Offset(layer.anchor.inwardX * layer.dx * s,
            layer.anchor.inwardY * layer.dy * s);
    final left = layer.anchor.isRight
        ? anchor.dx - tp.width
        : layer.anchor.isLeft
            ? anchor.dx
            : anchor.dx - tp.width / 2;
    final top = layer.anchor.isBottom
        ? anchor.dy - tp.height
        : layer.anchor.isTop
            ? anchor.dy
            : anchor.dy - tp.height / 2;
    return ui.Rect.fromLTWH(left, top, tp.width, tp.height);
  }

  /// 当前可用的 logo 图片（没设图片、或解码失败时返回 null）。
  static ui.Image? _imageFor(FrameLogoLayer layer) =>
      layer.hasImage ? _logos[layer.imagePath!] : null;

  static String _logoText(FrameLogoLayer layer, FrameVars vars) => layer.brand
      ? (vars['brandMark'].isNotEmpty ? vars['brandMark'] : vars['make'])
      : layer.text;

  static void _paintLogo(ui.Canvas canvas, FrameLogoLayer layer,
      ui.Rect canvasRect, double s, FrameVars vars, FrameAdjust adjust) {
    final rect = _logoRect(layer, canvasRect, s, vars, adjust);
    if (rect == null) return;

    final image = _imageFor(layer);
    if (image != null) {
      if (layer.framed) {
        final pad = rect.height * 0.30;
        canvas.drawRRect(
          ui.RRect.fromRectAndRadius(
            rect.inflate(pad),
            ui.Radius.circular(rect.height * 0.10),
          ),
          ui.Paint()
            ..color = _ink(layer.color, layer.opacity).withValues(
                alpha: _ink(layer.color, layer.opacity).a * 0.9)
            ..style = ui.PaintingStyle.stroke
            ..strokeWidth = math.max(0.6, rect.height * 0.035),
        );
      }
      final opacity = layer.opacity.clamp(0.0, 1.0);
      // 半透明要走 saveLayer：drawImageRect 的 Paint 只有 colorFilter 生效，
      // 直接塞带 alpha 的 color 是不会变淡的（踩过的坑）。
      if (opacity < 0.999) {
        canvas.saveLayer(
            rect.inflate(rect.height * 0.2),
            ui.Paint()
              ..color = ui.Color.fromRGBO(255, 255, 255, opacity));
      }
      canvas.drawImageRect(
        image,
        ui.Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
        rect,
        ui.Paint()..filterQuality = ui.FilterQuality.high,
      );
      if (opacity < 0.999) canvas.restore();
      return;
    }

    final content = _logoText(layer, vars);
    final size = math.max(4.0, layer.heightRatio * s * adjust.textScale);
    final color = _ink(layer.color, layer.opacity);
    final tp = _layoutText(
      content: content,
      font: FrameFont.brand,
      size: size,
      color: color,
      spacing: size * 0.16,
      lineHeight: 1.2,
      align: FrameTextAlign.center,
      maxWidth: canvasRect.width * 0.4,
      maxLines: 1,
    );

    if (layer.framed) {
      final pad = size * 0.42;
      final r = ui.Rect.fromLTWH(rect.left - pad, rect.top - pad,
              rect.width + pad * 2, rect.height + pad * 2)
          .shift(ui.Offset(0, size * 0.02));
      canvas.drawRRect(
        ui.RRect.fromRectAndRadius(r, ui.Radius.circular(size * 0.08)),
        ui.Paint()
          ..color = color.withValues(alpha: color.a * 0.9)
          ..style = ui.PaintingStyle.stroke
          ..strokeWidth = math.max(0.6, size * 0.075),
      );
    }
    tp.paint(canvas, rect.topLeft);
  }

  // ————————————————————————— 排版缓存 —————————————————————————

  static ui.Color _ink(String hex, double opacity) {
    final c = parseFrameColor(hex);
    return c.withValues(alpha: (c.a * opacity).clamp(0.0, 1.0));
  }

  static TextPainter _layoutText({
    required String content,
    required FrameFont font,
    required double size,
    required ui.Color color,
    required double spacing,
    required double lineHeight,
    required FrameTextAlign align,
    required double maxWidth,
    required int maxLines,
  }) {
    final colorKey = '${color.toARGB32()}';
    final key = '$content|${font.key}|${size.toStringAsFixed(2)}|$colorKey|'
        '${spacing.toStringAsFixed(2)}|${lineHeight.toStringAsFixed(2)}|'
        '${align.name}|${maxWidth.round()}|$maxLines';
    final hit = _layouts.remove(key);
    if (hit != null) {
      layoutHits++;
      _layouts[key] = hit; // 重新插入到队尾，实现 LRU
      return hit;
    }
    layoutMisses++;
    final painter = TextPainter(
      text: TextSpan(
        text: content,
        style: TextStyle(
          fontFamily: fontFamilyOverride?[font] ?? font.family,
          fontSize: size,
          color: color,
          letterSpacing: spacing,
          height: lineHeight,
          fontWeight: font.weight >= 700 ? FontWeight.w800 : FontWeight.w500,
          leadingDistribution: TextLeadingDistribution.even,
        ),
      ),
      textAlign: switch (align) {
        FrameTextAlign.left => TextAlign.left,
        FrameTextAlign.center => TextAlign.center,
        FrameTextAlign.right => TextAlign.right,
      },
      textDirection: TextDirection.ltr,
      maxLines: maxLines > 0 ? maxLines : null,
      ellipsis: maxLines > 0 ? '…' : null,
    )..layout(maxWidth: math.max(1, maxWidth));
    _layouts[key] = painter;
    // 只裁剪不 dispose：缓存里的 TextPainter 可能在上一张成品的 Picture
    // 里还被引用，提前 dispose 会让它画成空白。条数上限已经够小。
    while (_layouts.length > layoutCacheLimit) {
      _layouts.remove(_layouts.keys.first);
    }
    return painter;
  }
}
