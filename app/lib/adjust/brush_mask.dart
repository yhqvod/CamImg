import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// 笔触上的一个点，坐标相对成片画面归一化到 0..1（左上为原点）。
///
/// 用归一化坐标而不是像素，理由和几何蒙版一样：同一份 sidecar 在缩略图、
/// 预览、全尺寸导出上涂到的位置必须完全一致。
class StrokePoint {
  final double x;
  final double y;

  const StrokePoint(this.x, this.y);

  Map<String, dynamic> toJson() => {'x': x, 'y': y};

  factory StrokePoint.fromJson(Map<dynamic, dynamic> json) => StrokePoint(
        (json['x'] as num?)?.toDouble() ?? 0,
        (json['y'] as num?)?.toDouble() ?? 0,
      );

  @override
  bool operator ==(Object other) => other is StrokePoint && other.x == x && other.y == y;

  @override
  int get hashCode => Object.hash(x, y);
}

/// 一笔涂抹。
///
/// 笔刷参数在落笔那一刻就固定下来（存进这一笔里），之后调整笔刷大小只影响
/// 新笔触——这和绘画软件的习惯一致，也让历史回退不会因为「改了笔刷大小」
/// 而把之前画好的宽度一起改掉。
class BrushStroke {
  /// 途经点，至少 1 个。
  final List<StrokePoint> points;

  /// 笔刷半径，相对画面短边（0.01 = 短边的 1%）。
  final double radius;

  /// 单笔覆盖度 0..1。
  final double flow;

  /// 硬度 0..1：1 = 硬边，0 = 很软。
  final double hardness;

  /// 是否为擦除（在权重图上做 dstOut）。
  final bool erase;

  const BrushStroke({
    required this.points,
    this.radius = 0.06,
    this.flow = 0.8,
    this.hardness = 0.5,
    this.erase = false,
  });

  bool get isEmpty => points.isEmpty;

  BrushStroke copyWith({
    List<StrokePoint>? points,
    double? radius,
    double? flow,
    double? hardness,
    bool? erase,
  }) =>
      BrushStroke(
        points: points ?? this.points,
        radius: radius ?? this.radius,
        flow: flow ?? this.flow,
        hardness: hardness ?? this.hardness,
        erase: erase ?? this.erase,
      );

  Map<String, dynamic> toJson() => {
        // 点用扁平数组存，比 [{x,y},…] 小一半左右——一笔几百个点很常见。
        'p': [
          for (final p in points) ...[
            double.parse(p.x.toStringAsFixed(4)),
            double.parse(p.y.toStringAsFixed(4)),
          ],
        ],
        'r': double.parse(radius.toStringAsFixed(4)),
        'f': double.parse(flow.toStringAsFixed(3)),
        'h': double.parse(hardness.toStringAsFixed(3)),
        if (erase) 'e': 1,
      };

  factory BrushStroke.fromJson(Map<dynamic, dynamic> json) {
    final raw = json['p'];
    final points = <StrokePoint>[];
    if (raw is List) {
      for (var i = 0; i + 1 < raw.length; i += 2) {
        final x = (raw[i] as num?)?.toDouble();
        final y = (raw[i + 1] as num?)?.toDouble();
        if (x == null || y == null) continue;
        points.add(StrokePoint(x, y));
      }
    }
    return BrushStroke(
      points: points,
      radius: (json['r'] as num?)?.toDouble() ?? 0.06,
      flow: (json['f'] as num?)?.toDouble() ?? 0.8,
      hardness: (json['h'] as num?)?.toDouble() ?? 0.5,
      erase: (json['e'] as num?) != null && (json['e'] as num) != 0,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is BrushStroke &&
      other.radius == radius &&
      other.flow == flow &&
      other.hardness == hardness &&
      other.erase == erase &&
      _samePoints(other.points, points);

  @override
  int get hashCode =>
      Object.hash(radius, flow, hardness, erase, Object.hashAll(points));

  static bool _samePoints(List<StrokePoint> a, List<StrokePoint> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

/// 把笔触列表栅格化成一张权重纹理，交给 `adjust.frag` 当蒙版用。
///
/// 权重写进 RGB 三通道（同值）、alpha 恒 255，着色器直接
/// `texture(uBrush, uv).r` 就能拿到 0..1 的蒙版权重，不必处理预乘。
///
/// **纯 CPU 生成像素，不用 `Picture.toImage`。** 真机 Impeller 上，
/// `PictureRecorder` 里用 Canvas 图元（drawCircle / drawPath + saveLayer）
/// 烘出来的离屏纹理是**全透明**的，而单元测试跑在 CPU 后端不会暴露；
/// 之前 `uFlipY` 那次踩的也是同一个离屏产物坑。改用
/// `decodeImageFromPixels` 之后它就是一张普通「解码图」，行序确定、
/// 任何后端都能采样，也不用再猜 y 要不要翻。
///
/// **不缓存**：纹理的生命周期交给调用方（预览持有一张、导出用完即弃）。
/// 缓存反而危险——画笔随手一涂就变，命中率低，而 evict 时正在被着色器
/// 引用的图一旦 dispose 就会黑屏。
class BrushRaster {
  BrushRaster._();

  /// 画布尺寸：按画面比例把最长边限制到 [maxDim]。
  static ui.Size sizeFor(double aspect, int maxDim) {
    final a = (aspect.isFinite && aspect > 0.01) ? aspect : 1.0;
    var w = maxDim.toDouble();
    var h = w / a;
    if (h > maxDim) {
      h = maxDim.toDouble();
      w = h * a;
    }
    return ui.Size(math.max(8, w.roundToDouble()), math.max(8, h.roundToDouble()));
  }

  /// 生成权重纹理。
  ///
  /// [aspect] = 宽 / 高。[maxDim] 决定精度：预览 1024 足够，导出给 2048。
  static Future<ui.Image> build(
    List<BrushStroke> strokes, {
    required double aspect,
    int maxDim = 1024,
  }) async {
    final size = sizeFor(aspect, maxDim);
    final w = size.width.round();
    final h = size.height.round();
    final weights = Float32List(w * h);
    final scratch = Float32List(w * h);

    for (final stroke in strokes) {
      if (stroke.points.isEmpty) continue;
      scratch.fillRange(0, scratch.length, 0.0);
      final box = _rasterize(scratch, w, h, stroke);
      if (box == null) continue;
      // 同一笔内部取最大值（一次 drawPath 不会自己叠深），
      // 笔与笔之间按 srcOver 累加，擦除按 dstOut 扣掉。
      for (var y = box[1]; y <= box[3]; y++) {
        var idx = y * w + box[0];
        for (var x = box[0]; x <= box[2]; x++, idx++) {
          final add = scratch[idx];
          if (add <= 0) continue;
          weights[idx] = stroke.erase
              ? weights[idx] * (1.0 - add)
              : 1.0 - (1.0 - weights[idx]) * (1.0 - add);
        }
      }
    }

    final pixels = Uint8List(w * h * 4);
    for (var i = 0; i < weights.length; i++) {
      final v = (weights[i].clamp(0.0, 1.0) * 255).round();
      final o = i * 4;
      pixels[o] = v;
      pixels[o + 1] = v;
      pixels[o + 2] = v;
      pixels[o + 3] = 255; // 不透明，避免预乘把权重吃掉
    }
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

  /// 把一笔栅格化到 [dst]，返回受影响像素的包围盒 [x0,y0,x1,y1]。
  ///
  /// 做法是沿路径按笔刷半径的一部分为步长落「圆章」，每个圆章只在自己的
  /// 包围盒里算距离。比起逐像素遍历全图 × 所有线段，笔触多时快得多。
  static List<int>? _rasterize(
    Float32List dst,
    int w,
    int h,
    BrushStroke stroke,
  ) {
    final shortSide = math.min(w, h);
    final r = math.max(0.5, stroke.radius * shortSide);
    // 硬度映射到边缘软宽：sigmaFor 是原来给高斯模糊用的量，
    // 这里按 2σ 当过渡带，上限 0.9r 保证中心始终有实色核。
    final soft = math.min(
      math.max(sigmaFor(r, stroke.hardness) * 2.0, 0.75),
      r * 0.9,
    );
    final inner = r - soft;
    final flow = stroke.flow.clamp(0.0, 1.0);
    final step = math.max(1.0, r * 0.35);

    final stamps = <List<double>>[];
    void add(double px, double py) => stamps.add(<double>[px * w, py * h]);
    final pts = stroke.points;
    add(pts.first.x, pts.first.y);
    for (var i = 1; i < pts.length; i++) {
      final a = pts[i - 1];
      final b = pts[i];
      final dx = (b.x - a.x) * w;
      final dy = (b.y - a.y) * h;
      final len = math.sqrt(dx * dx + dy * dy);
      final n = len <= step ? 1 : (len / step).ceil();
      for (var k = 1; k <= n; k++) {
        add(a.x + (b.x - a.x) * k / n, a.y + (b.y - a.y) * k / n);
      }
    }

    var minX = w, minY = h, maxX = -1, maxY = -1;
    for (final st in stamps) {
      final cx = st[0];
      final cy = st[1];
      final x0 = math.max(0, (cx - r).floor());
      final x1 = math.min(w - 1, (cx + r).ceil());
      final y0 = math.max(0, (cy - r).floor());
      final y1 = math.min(h - 1, (cy + r).ceil());
      if (x0 > x1 || y0 > y1) continue;
      if (x0 < minX) minX = x0;
      if (y0 < minY) minY = y0;
      if (x1 > maxX) maxX = x1;
      if (y1 > maxY) maxY = y1;
      for (var y = y0; y <= y1; y++) {
        final ddy = y + 0.5 - cy;
        for (var x = x0; x <= x1; x++) {
          final ddx = x + 0.5 - cx;
          final d = math.sqrt(ddx * ddx + ddy * ddy);
          if (d >= r) continue;
          // smoothstep(inner, r, d)：中心区满权重，边缘平滑衰减
          final t = soft <= 0.001
              ? 0.0
              : ((d - inner) / soft).clamp(0.0, 1.0);
          final fall = 1.0 - t * t * (3.0 - 2.0 * t);
          final v = flow * fall;
          final idx = y * w + x;
          if (v > dst[idx]) dst[idx] = v;
        }
      }
    }
    return maxX < 0 ? null : <int>[minX, minY, maxX, maxY];
  }

  /// 硬度 → 边缘软宽。上限压在半径的 0.35 倍以内，
  /// 再软下去峰值覆盖会被摊到看不见，用户只会觉得「画笔没反应」。
  static double sigmaFor(double radiusPx, double hardness) {
    final hd = hardness.clamp(0.0, 1.0);
    final sigma = (1 - hd) * radiusPx * 0.35 + 0.5;
    return math.min(sigma, radiusPx * 0.35);
  }
}

/// 权重纹理采样时是否需要翻 y。
///
/// 纹理由 `decodeImageFromPixels` 生成，是普通解码图，行序与显示方向一致，
/// 直接用显示空间 uv 采样即可。保留这个开关是为了换渲染后端时能一处调整。
const bool kBrushTextureFlipY = false;

/// 采样点抽稀：太密的点对结果没有贡献，却会把 sidecar 撑大。
///
/// 阈值按短边归一化（0.4% 短边），1080 短边约 4px——比一个像素粗，
/// 肉眼看不出折线。
const double kBrushMinPointStep = 0.004;

/// 是否需要把 [p] 记进这一笔（和上一个点距离足够远）。
bool shouldAppendPoint(StrokePoint last, StrokePoint p, double step) {
  final dx = p.x - last.x;
  final dy = p.y - last.y;
  return dx * dx + dy * dy >= step * step;
}
