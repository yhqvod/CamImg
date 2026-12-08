import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// 一条检测出来的直线。
///
/// [angle] 是这条线的方向角（度）：
/// - 水平线：往右下斜几度（+5 表示右边比左边低）。
/// - 竖直线：底部相对顶部往右偏了几度（+3 表示下端往右甩）。
///
/// 两种都用同一套「顺时针为正」的习惯，符合 `CropSpec.angle` 的约定。
class DetectedLine {
  final double angle;

  /// 这条线上的边缘点平均横坐标（分析尺度下的像素）。
  final double xAtMid;

  /// 强度：0..1，越大说明这条线越可能是画面的主导直线。
  final double strength;

  /// 是否接近竖直。
  final bool isVertical;

  const DetectedLine({
    required this.angle,
    required this.xAtMid,
    required this.strength,
    required this.isVertical,
  });

  @override
  String toString() => 'DetectedLine(angle=${angle.toStringAsFixed(2)}, '
      'x=${xAtMid.toStringAsFixed(1)}, s=${strength.toStringAsFixed(3)}, '
      'vertical=$isVertical)';
}

/// 自动摆平的检测结果。
class StraightenResult {
  /// 需要旋转的角度（度，**顺时针为正**）：把它加到画面上就能把那条线摆正。
  ///
  /// 水平线往右下斜 +5° 时要逆时针转 5°，所以这里是 −5；
  /// 竖直线底部往右甩 +3° 时要顺时针转 3°，所以这里是 +3。
  final double correction;

  /// 置信度 0..1。低于阈值说明画面里没有足够明显的线，应当拒绝自动修正。
  final double confidence;

  /// 检测到的主线（调试与展示用）。
  final DetectedLine? line;

  const StraightenResult({
    required this.correction,
    required this.confidence,
    this.line,
  });

  bool get isReliable => confidence >= kMinConfidence;

  /// 自动摆平的最低置信度。低于这个值宁可不动，也不要把歪的画面转得更歪。
  static const double kMinConfidence = 0.08;

  /// 竖直线的最低置信度。
  ///
  /// 比水平线低：一条竖直线在画面里占的边缘权重天然比地平线少（地平线横贯
  /// 整幅图，竖线只有一根柱子那么长），但它是「自动竖直」唯一的依据，
  /// 阈值定太高建筑照片就永远摆不正。
  static const double kMinVerticalConfidence = 0.04;
}

/// 四点透视自动吸附的结果。
///
/// [corners] 是按「左上 → 右上 → 右下 → 左下」排好的归一化坐标（0..1），
/// 与 [CropSpec.corners] 的约定一致。null 表示没找到可信的边框，
/// 此时 [failure] 是给用户看的一句话原因。
class QuadSnapResult {
  final List<ui.Offset>? corners;
  final double confidence;
  final String? failure;
  final List<DetectedLine> lines;

  const QuadSnapResult({
    this.corners,
    this.confidence = 0,
    this.failure,
    this.lines = const [],
  });

  bool get ok => corners != null;
}

/// 从像素里找直线，并把画面摆正。
///
/// 为什么不用「逐像素梯度方向直方图」：
/// 一条斜 6° 的边在像素网格上是一串台阶，绝大多数像素的局部梯度指向是
/// **水平**的（台阶的踏面），直方图的峰会堆在 0°，真实角度被淹没。
/// 这是硬边斜线的通病，不是实现细节能绕过去的。
///
/// 所以改成**全局拟合**：
/// 1. 缩到长边 ≤ [_maxSide]，转灰度，算 Sobel 梯度。
/// 2. 取梯度足够强的像素作为边缘点（自带权重 = 梯度幅度）。
/// 3. 对每个候选角度，把所有边缘点按「到过中心、方向为该角度的直线的
///    垂距」做累加（就是 Hough 变换）：方向对的那条线，垂距会挤成一团，
///    峰值最高。角度错了，边缘点就散开，峰值掉下去。
/// 4. 峰值附近的角度再用加权最小二乘（主轴拟合）细化到亚度精度。
///
/// 之所以先降采样：一张 1600px 的图逐像素算梯度在手机上要几十毫秒，
/// 而「地平线歪了几度」这件事 512px 就足够判定了。
class LineDetector {
  LineDetector._();

  /// 分析用的最长边。
  static const int _maxSide = 512;

  /// 参与搜索的方向范围（度）：水平 ±[_horizonSpan]，竖直 ±[_verticalSpan]。
  static const double _horizonSpan = 32;
  static const double _verticalSpan = 28;

  /// 梯度幅度的绝对下限。
  static const double _minGradient = 14;

  /// 梯度幅度还要达到全图最大值的这个比例，避免平坦画面里的噪点被当边缘。
  static const double _relGradient = 0.08;

  /// 参与拟合的边缘点上限（超出就等间隔抽样），控制手机上���计算量。
  static const int _maxEdgePoints = 24000;

  /// 累加器的子像素分辨率（每格 0.5px）。
  static const double _subScale = 2;

  /// 判定「落在这条线上」的宽度（像素）。
  static const double _inlierHalfWidth = 1.6;

  /// 找出画面里最明显的水平线，算出摆平它需要旋转多少度。
  ///
  /// [rgba] 是 rawRgba 像素（每像素 4 字节），[width]/[height] 是它的尺寸。
  static StraightenResult detectLevel({
    required Uint8List rgba,
    required int width,
    required int height,
  }) {
    final edges = _edges(rgba, width, height);
    final fit = _fitLine(edges, target: 0, span: _horizonSpan);
    if (fit == null) {
      return const StraightenResult(correction: 0, confidence: 0);
    }
    // 线往右下斜 +5°，要摆平就得逆时针转 5° → 修正量取负。
    return StraightenResult(
      correction: -fit.angle,
      confidence: fit.strength,
      line: DetectedLine(
        angle: fit.angle,
        xAtMid: fit.xAtMid,
        strength: fit.strength,
        isVertical: false,
      ),
    );
  }

  /// 找出画面里最明显的几条竖直线。
  ///
  /// 给「自动吸附竖线」用：建筑照片里最强的那条竖线通常就是墙棱。
  static List<DetectedLine> detectVerticals({
    required Uint8List rgba,
    required int width,
    required int height,
    int maxCount = 4,
  }) {
    final edges = _edges(rgba, width, height);
    if (edges.count == 0) return const [];
    final out = <DetectedLine>[];
    for (var i = 0; i < maxCount; i++) {
      final fit = _fitLine(
        edges,
        target: 90,
        span: _verticalSpan,
        alive: edges.alive,
      );
      if (fit == null ||
          fit.strength < StraightenResult.kMinVerticalConfidence) {
        break;
      }
      out.add(DetectedLine(
        // 线方向角接近 90°；换算成「底部往右偏几度」才是对外的约定。
        angle: 90 - fit.angle,
        xAtMid: fit.xAtMid,
        strength: fit.strength,
        isVertical: true,
      ));
      // 这条线上的点已经用掉，剔掉后再找下一条。
      edges.removeNear(fit.angle, fit.r0);
    }
    return out;
  }

  // ————————————————————————— 内部实现 —————————————————————————

  /// 在边缘点里拟合一条方向接近 [target]（±[span] 度）的直线。
  static _Fit? _fitLine(
    _EdgeSet e, {
    required double target,
    required double span,
    Uint8List? alive,
  }) {
    if (e.count == 0) return null;
    final step = 1.0;
    final n = (2 * span / step).round() + 1;
    final bins = (2 * _maxSide * _subScale).round() + 64;
    final acc = Float64List(bins);

    var bestAngle = target;
    var bestScore = 0.0;
    var bestBin = 0;

    for (var k = 0; k < n; k++) {
      final ang = target - span + k * step;
      final rad = ang * math.pi / 180;
      final s = math.sin(rad);
      final c = math.cos(rad);
      acc.fillRange(0, bins, 0);
      for (var i = 0; i < e.count; i++) {
        if (alive != null && alive[i] == 0) continue;
        final r = ((e.xs[i] - e.cx) * (-s) + (e.ys[i] - e.cy) * c) * _subScale;
        final ri = r.round();
        if (ri >= 0 && ri < bins) acc[ri] += e.ws[i];
      }
      // 允许 ±0.5px 的容差：真实边缘不是一根零宽的线。
      var bestLocal = 0.0;
      var bestLocalBin = 0;
      for (var b = 1; b < bins - 1; b++) {
        final sum = acc[b - 1] + acc[b] + acc[b + 1];
        if (sum > bestLocal) {
          bestLocal = sum;
          bestLocalBin = b;
        }
      }
      if (bestLocal > bestScore) {
        bestScore = bestLocal;
        bestAngle = ang;
        bestBin = bestLocalBin;
      }
    }
    if (bestScore <= 0) return null;

    final r0 = bestBin / _subScale;
    final refined = _refine(e, bestAngle, r0, alive);
    final angle = refined?.angle ?? bestAngle;

    // 强度：这条线上的边缘权重占全部边缘权重的比例。
    final total = e.activeWeight;
    final strength = total > 0 ? (refined?.weight ?? 0) / total : 0.0;

    return _Fit(
      angle: angle,
      r0: r0,
      strength: strength,
      xAtMid: refined?.xAtMid ?? e.cx,
    );
  }

  /// 找出画面里的上 / 下 / 左 / 右四条边，求交点得到四点透视的初始角点。
  ///
  /// 与「自动摆平」共用同一套边缘点与 Hough 累加，区别只在**分区域**找线：
  ///
  /// - 上下两条线各自只看画面上 / 下半区的水平边缘点；
  /// - 左右两条线各自只看左 / 右半区的竖直边缘点。
  ///
  /// 不分区域是不行的：一次纸张/屏幕的边框四条边强度相近，全局 Hough 只会
  /// 反复找到同一条最强边，四条线退化成一条，交点全在无穷远。
  ///
  /// 局限（写进文档，不假装没有）：画面里必须有**真的框**（纸张、屏幕、
  /// 白板、门框）。纯风景照没有四条边，会明确返回失败原因，而不是硬凑
  /// 一个歪四边形——那比不吸附更糟。
  static QuadSnapResult detectQuad({
    required Uint8List rgba,
    required int width,
    required int height,
  }) {
    final e = _edges(rgba, width, height);
    if (e.count < 240) {
      return const QuadSnapResult(failure: '画面里没有足够的边缘，无法自动吸附');
    }
    final dw = e.cx * 2;
    final dh = e.cy * 2;

    // 上下用水平线、左右用竖直线；±25° 足够覆盖手持拍纸 / 拍屏幕的倾角。
    final top = _fitHalf(e, horizontal: true, upper: true, target: 0, span: 25);
    final bottom =
        _fitHalf(e, horizontal: true, upper: false, target: 0, span: 25);
    final left =
        _fitHalf(e, horizontal: false, upper: true, target: 90, span: 25);
    final right =
        _fitHalf(e, horizontal: false, upper: false, target: 90, span: 25);
    final fits = [top, bottom, left, right];
    final names = ['上边', '下边', '左边', '右边'];
    for (var i = 0; i < fits.length; i++) {
      if (fits[i] == null) {
        return QuadSnapResult(failure: '没找到${names[i]}，画面里可能没有完整的框');
      }
    }

    final tl = _intersect(top!, left!);
    final tr = _intersect(top, right!);
    final br = _intersect(bottom!, right);
    final bl = _intersect(bottom, left);
    if (tl == null || tr == null || br == null || bl == null) {
      return const QuadSnapResult(failure: '四条边几乎平行，无法求交点');
    }

    final corners = <ui.Offset>[
      ui.Offset((tl.x / dw).clamp(0.0, 1.0), (tl.y / dh).clamp(0.0, 1.0)),
      ui.Offset((tr.x / dw).clamp(0.0, 1.0), (tr.y / dh).clamp(0.0, 1.0)),
      ui.Offset((br.x / dw).clamp(0.0, 1.0), (br.y / dh).clamp(0.0, 1.0)),
      ui.Offset((bl.x / dw).clamp(0.0, 1.0), (bl.y / dh).clamp(0.0, 1.0)),
    ];

    // 面积太小说明四条线挤在一起（比如只拍到了框的一个角），
    // 拿它去做单应变换会把画面放大成一团糊。
    final area = _quadArea(corners);
    if (area < 0.20) {
      return const QuadSnapResult(failure: '找到的边框太小，请在更完整的画面里再试');
    }
    final conf = (top.strength + bottom.strength + left.strength + right.strength) / 4;
    return QuadSnapResult(
      corners: corners,
      confidence: conf,
      lines: [
        for (var i = 0; i < 4; i++)
          DetectedLine(
            angle: fits[i]!.angle,
            xAtMid: fits[i]!.xAtMid,
            strength: fits[i]!.strength,
            isVertical: i >= 2,
          ),
      ],
    );
  }

  /// 在半区里拟合一条线。
  ///
  /// [horizontal] 为真时取上下半区的点按接近水平的角度累加，否则取左右
  /// 半区的点按接近竖直的角度累加。[upper] 选哪一半。
  static _Fit? _fitHalf(
    _EdgeSet e, {
    required bool horizontal,
    required bool upper,
    required double target,
    required double span,
  }) {
    // 原点要挪到半区**外侧**，让 r 恒为正。
    //
    // `_fitLine` 的累加数组只装 r ≥ 0（bin 下标 = r×2，负数被直接丢弃），
    // 所以原点必须落在所有点的同侧：找上边时原点在上方，找左边时原点在
    // 左侧。留 120px 余量吸收角度倾斜带来的 ±(x−cx)·sin a 摆动。
    const double margin = 120;
    final double ox;
    final double oy;
    if (horizontal) {
      ox = e.cx;
      oy = (upper ? 0.0 : e.cy) - margin;
    } else {
      ox = (upper ? e.cx : e.cx * 2) + margin;
      oy = e.cy;
    }

    final xs = <double>[];
    final ys = <double>[];
    final ws = <double>[];
    for (var i = 0; i < e.count; i++) {
      final inHalf = horizontal
          ? (upper ? e.ys[i] < e.cy : e.ys[i] >= e.cy)
          : (upper ? e.xs[i] < e.cx : e.xs[i] >= e.cx);
      if (!inHalf) continue;
      xs.add(e.xs[i]);
      ys.add(e.ys[i]);
      ws.add(e.ws[i]);
    }
    if (xs.length < 40) return null;
    final sub = _EdgeSet(
      xs: Float64List.fromList(xs),
      ys: Float64List.fromList(ys),
      ws: Float64List.fromList(ws),
      alive: Uint8List(xs.length)..fillRange(0, xs.length, 1),
      cx: ox,
      cy: oy,
      count: xs.length,
    );
    final coarse = _fitLine(sub, target: target, span: span);
    if (coarse == null) return null;
    // 用粗角度的近邻点细化角度，再按细化后的角度重算垂距——
    // 只信粗量化（1° 一档）会在 3000px 的画面上偏出十几个像素。
    final refined = _refine(sub, coarse.angle, coarse.r0, null);
    final angle = refined?.angle ?? coarse.angle;
    final rad = angle * math.pi / 180;
    final s = math.sin(rad);
    final c = math.cos(rad);
    var sw = 0.0;
    var sr = 0.0;
    var mx = 0.0;
    for (var i = 0; i < sub.count; i++) {
      final r = (sub.xs[i] - ox) * (-s) + (sub.ys[i] - oy) * c;
      if ((r - coarse.r0).abs() > _inlierHalfWidth * 1.6) continue;
      sw += sub.ws[i];
      sr += sub.ws[i] * r;
      mx += sub.ws[i] * sub.xs[i];
    }
    if (sw <= 0) return null;
    final r0 = sr / sw;
    // 把「相对半区中心」的垂距换成「n·p」这个与原点无关的常量：
    // 上下左右四条线各有各的半区中心，只有换算到同一个量纲才能求交。
    final d = r0 + (-s * ox + c * oy);
    // 强度按**全区**边缘权重归一，和 detectLevel 同一口径：
    // 只用半区的总量做分母会让每条边都接近 1，强弱就分不出来了。
    final total = e.activeWeight;
    return _Fit(
      angle: angle,
      r0: d,
      strength: total > 0 ? sw / total : 0.0,
      xAtMid: mx / sw,
    );
  }

  /// 两条「法向量 + 常数」形式的直线求交点（像素坐标）。
  ///
  /// `_Fit.r0` 在这里已经是 `n·p`，与原点无关，所以不需要图像中心。
  static ({double x, double y})? _intersect(_Fit a, _Fit b) {
    final ar = a.angle * math.pi / 180;
    final br = b.angle * math.pi / 180;
    // 法向量 n = (-sin, cos)；直线方程 n·p = r0。
    final n1x = -math.sin(ar), n1y = math.cos(ar);
    final n2x = -math.sin(br), n2y = math.cos(br);
    final det = n1x * n2y - n1y * n2x;
    if (det.abs() < 1e-6) return null;
    return (
      x: (a.r0 * n2y - b.r0 * n1y) / det,
      y: (n1x * b.r0 - n2x * a.r0) / det,
    );
  }

  /// 四边形面积（鞋带公式，归一化坐标）。
  static double _quadArea(List<ui.Offset> q) {
    var sum = 0.0;
    for (var i = 0; i < q.length; i++) {
      final p = q[i];
      final n = q[(i + 1) % q.length];
      sum += p.dx * n.dy - n.dx * p.dy;
    }
    return (sum.abs() / 2).clamp(0.0, 1.0);
  }

  /// 用主轴（加权协方差）把角度细化到亚度精度。
  static ({double angle, double weight, double xAtMid})? _refine(
    _EdgeSet e,
    double angle,
    double r0,
    Uint8List? alive,
  ) {
    final rad = angle * math.pi / 180;
    final s = math.sin(rad);
    final c = math.cos(rad);
    var sw = 0.0;
    var mx = 0.0;
    var my = 0.0;
    final inliers = <int>[];
    for (var i = 0; i < e.count; i++) {
      if (alive != null && alive[i] == 0) continue;
      final r = (e.xs[i] - e.cx) * (-s) + (e.ys[i] - e.cy) * c;
      if ((r - r0).abs() > _inlierHalfWidth) continue;
      final w = e.ws[i];
      sw += w;
      mx += w * e.xs[i];
      my += w * e.ys[i];
      inliers.add(i);
    }
    if (inliers.length < 8 || sw <= 0) return null;

    final mxc = mx / sw;
    final myc = my / sw;
    var sxx = 0.0;
    var sxy = 0.0;
    var syy = 0.0;
    for (final i in inliers) {
      final w = e.ws[i];
      final dx = e.xs[i] - mxc;
      final dy = e.ys[i] - myc;
      sxx += w * dx * dx;
      sxy += w * dx * dy;
      syy += w * dy * dy;
    }
    // 协方差矩阵最大特征值对应的方向 = 点的分布主轴 = 线的方向。
    var dir = 0.5 * math.atan2(2 * sxy, sxx - syy) * 180 / math.pi;
    // 主轴角与目标角可能差 180°（同一条线的两个方向），归一到同一支。
    while (dir - angle > 90) dir -= 180;
    while (dir - angle < -90) dir += 180;
    return (angle: dir, weight: sw, xAtMid: mxc);
  }

  /// 提取边缘点。
  static _EdgeSet _edges(Uint8List rgba, int width, int height) {
    final gray = _toGray(rgba, width, height);
    final scale = _scaleFor(width, height);
    final dw = math.max(1, (width * scale).round());
    final dh = math.max(1, (height * scale).round());
    final small = _downscale(gray, width, height, dw, dh);

    final gx = Float64List(dw * dh);
    final gy = Float64List(dw * dh);
    final mag = Float64List(dw * dh);
    var maxMag = 0.0;
    for (var y = 1; y < dh - 1; y++) {
      for (var x = 1; x < dw - 1; x++) {
        final i = y * dw + x;
        final a = small[i - dw - 1];
        final b = small[i - dw];
        final c = small[i - dw + 1];
        final d = small[i - 1];
        final f = small[i + 1];
        final g = small[i + dw - 1];
        final h = small[i + dw];
        final k = small[i + dw + 1];
        final sx = (c + 2 * f + k) - (a + 2 * d + g);
        final sy = (g + 2 * h + k) - (a + 2 * b + c);
        gx[i] = sx.toDouble();
        gy[i] = sy.toDouble();
        final m = math.sqrt(sx * sx + sy * sy);
        mag[i] = m;
        if (m > maxMag) maxMag = m;
      }
    }

    final threshold = math.max(_minGradient, maxMag * _relGradient);
    var total = 0;
    for (final m in mag) {
      if (m > threshold) total++;
    }
    // 点太多就等间隔抽样：点是在扫描顺序里收集的，间隔抽样不会偏向某一行。
    final stride = total > _maxEdgePoints
        ? (total / _maxEdgePoints).ceil()
        : 1;

    final xs = Float64List(total);
    final ys = Float64List(total);
    final ws = Float64List(total);
    var seen = 0;
    var n = 0;
    for (var i = 0; i < mag.length; i++) {
      final m = mag[i];
      if (m <= threshold) continue;
      seen++;
      if (seen % stride != 0) continue;
      final x = i % dw;
      final y = i ~/ dw;
      xs[n] = x.toDouble();
      ys[n] = y.toDouble();
      ws[n] = m;
      n++;
    }

    return _EdgeSet(
      xs: xs,
      ys: ys,
      ws: ws,
      alive: Uint8List(n)..fillRange(0, n, 1),
      cx: dw / 2,
      cy: dh / 2,
      count: n,
    );
  }

  /// 灰度化。
  static Float64List _toGray(Uint8List rgba, int width, int height) {
    final n = math.min(width * height, rgba.length ~/ 4);
    final g = Float64List(n);
    for (var i = 0; i < n; i++) {
      final o = i * 4;
      g[i] = 0.299 * rgba[o] + 0.587 * rgba[o + 1] + 0.114 * rgba[o + 2];
    }
    return g;
  }

  /// 降采样比例（≤1）。
  static double _scaleFor(int width, int height) {
    final longest = math.max(width, height);
    if (longest <= _maxSide) return 1.0;
    return _maxSide / longest;
  }

  /// 盒式降采样。
  static Float64List _downscale(
    Float64List src,
    int sw,
    int sh,
    int dw,
    int dh,
  ) {
    final out = Float64List(dw * dh);
    final sx = sw / dw;
    final sy = sh / dh;
    for (var y = 0; y < dh; y++) {
      final y0 = (y * sy).floor();
      final y1 = math.min(sh, math.max(y0 + 1, ((y + 1) * sy).ceil()));
      for (var x = 0; x < dw; x++) {
        final x0 = (x * sx).floor();
        final x1 = math.min(sw, math.max(x0 + 1, ((x + 1) * sx).ceil()));
        var sum = 0.0;
        var count = 0;
        for (var yy = y0; yy < y1; yy++) {
          for (var xx = x0; xx < x1; xx++) {
            sum += src[yy * sw + xx];
            count++;
          }
        }
        out[y * dw + x] = count > 0 ? sum / count : 0;
      }
    }
    return out;
  }
}

/// 一条拟合出来的直线。
class _Fit {
  /// 线方向角（度，顺时针为正）。水平线接近 0，竖直线接近 90。
  final double angle;

  /// 线到画面中心的垂距（分析尺度）。
  final double r0;

  /// 这条线上的边缘点占总边缘权重的比例。
  final double strength;

  /// 线上边缘点的平均横坐标。
  final double xAtMid;

  const _Fit({
    required this.angle,
    required this.r0,
    required this.strength,
    required this.xAtMid,
  });
}

/// 边缘点集合（分析尺度下的坐标）。
class _EdgeSet {
  final Float64List xs;
  final Float64List ys;
  final Float64List ws;
  final Uint8List alive;
  final double cx;
  final double cy;
  final int count;

  /// 当前还活着的边缘点权重总和。
  double activeWeight = 0;

  _EdgeSet({
    required this.xs,
    required this.ys,
    required this.ws,
    required this.alive,
    required this.cx,
    required this.cy,
    required this.count,
  }) {
    for (var i = 0; i < count; i++) {
      activeWeight += ws[i];
    }
  }

  /// 去掉贴着某条线的点。
  void removeNear(double angle, double r0) {
    final rad = angle * math.pi / 180;
    final s = math.sin(rad);
    final c = math.cos(rad);
    for (var i = 0; i < count; i++) {
      if (alive[i] == 0) continue;
      final r = (xs[i] - cx) * (-s) + (ys[i] - cy) * c;
      if ((r - r0).abs() <= 3.0) {
        alive[i] = 0;
        activeWeight -= ws[i];
      }
    }
  }
}
