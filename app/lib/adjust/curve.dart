import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

/// 单条色调曲线：横轴输入亮度、纵轴输出亮度，均为 0..1。
///
/// 首尾固定为 (0,0) 与 (1,1)，中间控制点可拖动；分段使用平滑插值，
/// 保证曲线在数据点上连续且单调观感自然。
class ToneCurve {
  final List<ui.Offset> points;

  const ToneCurve(this.points);

  static const linear = ToneCurve([
    ui.Offset(0, 0),
    ui.Offset(0.25, 0.25),
    ui.Offset(0.5, 0.5),
    ui.Offset(0.75, 0.75),
    ui.Offset(1, 1),
  ]);

  /// 控制点最多能加到多少个（含两个固定端点）。
  ///
  /// 上限不是算力限制，是手指限制：点数再多，相邻圆点在小屏上根本分不
  /// 清也拖不准，最后只会得到一个到处是毛刺的曲线。16 个足够画出任意
  /// 形状的双色调曲线。
  static const int maxPoints = 16;

  /// 新点与既有控制点的最小横向间距（归一化）。
  ///
  /// 比这个更近就别新建了——两个点叠在一起时，视觉上就是「点了一下
  /// 没反应」，还会让相邻点间距小到无法再编辑。
  static const double minGap = 0.02;

  /// 是否是一条直线（不管有几个点）。
  ///
  /// 判据只看「每个点是否落在对角线上」，不看点数是 5 还是 9：用户加完
  /// 点又拖回对角线，曲线确实是直的，「重置此通道」此时应当变灰。
  bool get isLinear {
    for (final p in points) {
      if ((p.dy - p.dx).abs() > 0.001) return false;
    }
    return true;
  }

  double eval(double x) {
    x = x.clamp(0.0, 1.0);
    final pts = points;
    if (pts.isEmpty) return x;
    for (var i = 0; i < pts.length - 1; i++) {
      final a = pts[i];
      final b = pts[i + 1];
      if (x <= b.dx || i == pts.length - 2) {
        // 三次 Hermite（Catmull-Rom 切线）：过点且一阶连续。
        // 关键在于线性控制点会精确还原成直线，不会像 smoothstep
        // 那样把「线性」曲线画成 S 形、无意中改变原图。
        final h = (b.dx - a.dx).clamp(0.0001, 1.0);
        final t = ((x - a.dx) / h).clamp(0.0, 1.0);
        final p0 = pts[i > 0 ? i - 1 : 0];
        final p3 = pts[(i + 2) < pts.length ? i + 2 : pts.length - 1];
        final m1 = (b.dy - p0.dy) / (b.dx - p0.dx).clamp(0.0001, 2.0);
        final m2 = (p3.dy - a.dy) / (p3.dx - a.dx).clamp(0.0001, 2.0);
        final t2 = t * t;
        final t3 = t2 * t;
        final y = (2 * t3 - 3 * t2 + 1) * a.dy +
            (t3 - 2 * t2 + t) * h * m1 +
            (-2 * t3 + 3 * t2) * b.dy +
            (t3 - t2) * h * m2;
        return y.clamp(0.0, 1.0);
      }
    }
    return pts.last.dy;
  }

  /// 拖动控制点。
  ///
  /// 中间点可以在相邻点之间自由移动；**两个端点也能拖，但只改纵坐标**
  /// （黑场 / 白场）。横轴是「输入亮度」，端点一旦横向移动，曲线在
  /// 0 或 1 处就没有定义了，直方图两端会出现一条垂直的假边。
  ///
  /// 端点纵向也被夹在相邻点的同一侧：黑场不能高过它右边那个点，
  /// 白场不能低于它左边那个点，否则曲线会回折（同一输入两个输出）。
  ToneCurve movePoint(int index, double x, double y) {
    if (points.length < 2 || index < 0 || index >= points.length) return this;
    final ny = y.clamp(0.0, 1.0);
    final updated = List<ui.Offset>.from(points);
    if (index == 0) {
      updated[0] = ui.Offset(0, ny.clamp(0.0, points[1].dy));
      return ToneCurve(updated);
    }
    if (index == points.length - 1) {
      updated[index] =
          ui.Offset(1, ny.clamp(points[index - 1].dy, 1.0));
      return ToneCurve(updated);
    }
    final prev = points[index - 1].dx;
    final next = points[index + 1].dx;
    // 相邻点挨得太近时两个边界会交叉（lower > upper），clamp 会直接抛
    // ArgumentError。导入的 XMP 曲线完全可能是这种密度，所以这里退回
    // 「两个邻居的中点」，至少不会崩，也不会把点甩到邻居身上。
    final lo = prev + 0.02;
    final hi = next - 0.02;
    final nx = hi > lo ? x.clamp(lo, hi) : (prev + next) / 2;
    updated[index] = ui.Offset(nx, ny);
    return ToneCurve(updated);
  }

  /// 在输入亮度 [x] 处新增一个控制点。
  ///
  /// [y] 一般传 `eval(x)`：新点落回曲线上，曲线形状一点没变，用户看到
  /// 的那个圆点就是他要拖的把手。若按手指的纵坐标建点，手指只要偏一点
  /// 曲线就会当场跳一下——小屏上这个偏向特别明显。
  ///
  /// 返回新曲线与新点下标；点数已满、或与既有控制点横向距离小于
  /// [minGap] 时返回 null（前者说明「到上限了」，后者说明「这里已经
  /// 有点，直接拖它」）。
  (ToneCurve, int)? addPoint(double x, double y) {
    if (points.length >= maxPoints) return null;
    // 端点不能移动横坐标，所以新点必须留出 [minGap] 的余量。
    final nx = x.clamp(minGap, 1 - minGap).toDouble();
    for (final p in points) {
      // 用 <=：刚好落在 minGap 上也不新建，否则贴着端点点一下会多出一枚
      // 几乎压住端点的点。容差是必要的——0.25 + 0.02 在浮点里比 0.27 略
      // 大，光靠 <= 拦不住这种「刚好相等」的边界。
      if ((p.dx - nx).abs() <= minGap + 1e-9) return null;
    }
    final list = <ui.Offset>[...points, ui.Offset(nx, y.clamp(0.0, 1.0))]
      ..sort((a, b) => a.dx.compareTo(b.dx));
    var at = 1;
    for (var i = 0; i < list.length; i++) {
      if (list[i].dx == nx) {
        at = i;
        break;
      }
    }
    return (ToneCurve(list), at);
  }

  /// 删除一个中间控制点；两个端点删不得（删了曲线在 0/1 处就没有定义
  /// 了），此时返回 null。
  ToneCurve? removePoint(int index) {
    if (index <= 0 || index >= points.length - 1) return null;
    final list = List<ui.Offset>.from(points)..removeAt(index);
    return ToneCurve(list);
  }

  List<List<double>> toJson() =>
      points.map((p) => [p.dx, p.dy]).toList();

  factory ToneCurve.fromJson(dynamic json) {
    if (json is! List || json.length < 2) return linear;
    try {
      final pts = json
          .map<ui.Offset>((e) => ui.Offset(
                (e[0] as num).toDouble(),
                (e[1] as num).toDouble(),
              ))
          .toList();
      if (pts.first.dx != 0 || pts.last.dx != 1) return linear;
      return ToneCurve(pts);
    } catch (_) {
      return linear;
    }
  }

  @override
  bool operator ==(Object other) {
    if (other is! ToneCurve || other.points.length != points.length) {
      return false;
    }
    for (var i = 0; i < points.length; i++) {
      if (points[i] != other.points[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(points);
}

/// 4 条曲线：RGB 总曲线 + 红/绿/蓝通道曲线。
class CurveSet {
  /// 通道顺序：0=RGB 主曲线，1=R，2=G，3=B。
  final List<ToneCurve> channels;

  const CurveSet(this.channels);

  static const linear = CurveSet([
    ToneCurve.linear,
    ToneCurve.linear,
    ToneCurve.linear,
    ToneCurve.linear,
  ]);

  static const channelNames = ['亮度', '红色', '绿色', '蓝色'];
  static const channelColors = [
    ui.Color(0xFFF2F2F5),
    ui.Color(0xFFE85C55),
    ui.Color(0xFF65C878),
    ui.Color(0xFF5B8DEF),
  ];

  bool get isDefault => channels.every((c) => c.isLinear);

  CurveSet withChannel(int index, ToneCurve curve) {
    final next = List<ToneCurve>.from(channels);
    next[index] = curve;
    return CurveSet(List.unmodifiable(next));
  }

  List<dynamic> toJson() => channels.map((c) => c.toJson()).toList();

  factory CurveSet.fromJson(dynamic json) {
    if (json is! List || json.length != 4) return linear;
    return CurveSet(List.unmodifiable(
      json.map<ToneCurve>((e) => ToneCurve.fromJson(e)).toList(),
    ));
  }

  /// 生成 256×4 的查找表纹理：第 0 行 RGB 总曲线，1/2/3 行 R/G/B 通道。
  Future<ui.Image> buildLut() async {
    const width = 256;
    const height = 4;
    final pixels = Uint8List(width * height * 4);
    for (var row = 0; row < height; row++) {
      final curve = channels[row];
      for (var x = 0; x < width; x++) {
        final value = (curve.eval(x / 255.0) * 255).round().clamp(0, 255);
        final offset = (row * width + x) * 4;
        pixels[offset] = value;
        pixels[offset + 1] = value;
        pixels[offset + 2] = value;
        pixels[offset + 3] = 255;
      }
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      width,
      height,
      ui.PixelFormat.rgba8888,
      (image) => completer.complete(image),
    );
    return completer.future;
  }

  @override
  bool operator ==(Object other) {
    if (other is! CurveSet) return false;
    for (var i = 0; i < 4; i++) {
      if (channels[i] != other.channels[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hashAll(channels);
}

/// 常用曲线形状预设。
class CurvePresets {
  static final softContrast = ToneCurve([
    const ui.Offset(0, 0),
    const ui.Offset(0.25, 0.20),
    const ui.Offset(0.5, 0.5),
    const ui.Offset(0.75, 0.80),
    const ui.Offset(1, 1),
  ]);
  static final strongContrast = ToneCurve([
    const ui.Offset(0, 0.01),
    const ui.Offset(0.25, 0.12),
    const ui.Offset(0.5, 0.5),
    const ui.Offset(0.75, 0.88),
    const ui.Offset(1, 0.99),
  ]);
  static final fade = ToneCurve([
    const ui.Offset(0, 0.10),
    const ui.Offset(0.25, 0.24),
    const ui.Offset(0.5, 0.48),
    const ui.Offset(0.75, 0.76),
    const ui.Offset(1, 0.94),
  ]);
  static final film = ToneCurve([
    const ui.Offset(0, 0.03),
    const ui.Offset(0.25, 0.22),
    const ui.Offset(0.5, 0.54),
    const ui.Offset(0.75, 0.82),
    const ui.Offset(1, 0.97),
  ]);

  static const List<(String, String)> all = [
    ('linear', '线性'),
    ('soft', '柔和对比'),
    ('strong', '强对比'),
    ('fade', '褪色'),
    ('film', '胶片'),
  ];

  static ToneCurve of(String id) => switch (id) {
        'soft' => softContrast,
        'strong' => strongContrast,
        'fade' => fade,
        'film' => film,
        _ => ToneCurve.linear,
      };
}
