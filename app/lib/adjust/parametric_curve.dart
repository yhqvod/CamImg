import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'curve.dart';

/// Lightroom PV2012 参数曲线（Shadows / Darks / Lights / Highlights）。
///
/// 输入是 4 个区域滑块（-100..100）加 3 个分割点（0..100）。以前这里用
/// 「4 个固定半宽 0.08 的重叠软窗口」近似，有三个毛病：
/// ① 同一个 x 会同时吃到多个区域的位移，极端滑块下能叠到 ±0.8 亮度；
/// ② 软窗口宽度不随分割点变化，ShadowSplit=10 时 Shadows 会越过边界串到
///    Darks 区，滑块与「区域」不再对应；
/// ③ 负滑块过大时曲线会回折（不再是单调映射）。
///
/// 现在按分区结构构造真正的分段三次插值：每条分割曲线的两个**端点固定不动**，
/// 每个区域的滑块只抬/压自己那一段的中点，再用单调三次 Hermite
/// （PCHIP / Fritsch–Carlson）串起 9 个节点。这样曲线严格单调递增、段与段
/// 之间一阶连续、每个滑块的影响严格限制在自己的分区内。
///
/// 说明：Adobe 没有公开参数曲线的精确系数，第三方实现都是对其分区结构的拟合。
/// 这里保证的是「分区语义 + 单调 + C1 连续」，不宣称与 Lightroom 逐像素相同。
class ParametricCurve {
  /// 5 个分区边界，严格递增，首尾恒为 0 / 1。
  final List<double> edges;

  /// 4 个区域滑块，-100..100。
  final List<double> amounts;

  /// 单调三次插值的节点。9 个：e0, m0, e1, m1, e2, m2, e3, m3, e4。
  final List<double> _xs;
  final List<double> _ys;

  /// 每个节点处的一阶导数（PCHIP 切线）。
  final List<double> _slopes;

  ParametricCurve._(this.edges, this.amounts, this._xs, this._ys, this._slopes);

  /// 滑块满量程（±100）对应的亮度位移上限。与旧版单窗口量级一致。
  static const double fullScale = 0.20;

  /// 从 XMP 属性表构造；4 个滑块全为 0 或分割点非法时返回 null（等于无曲线）。
  static ParametricCurve? from(Map<String, String> a) {
    double num(String key, double fallback) =>
        double.tryParse((a[key] ?? '').trim().replaceAll(',', '.')) ?? fallback;

    final amounts = [
      num('ParametricShadows', 0),
      num('ParametricDarks', 0),
      num('ParametricLights', 0),
      num('ParametricHighlights', 0),
    ];
    if (amounts.every((v) => v.abs() < 0.001)) return null;

    final edges = [
      0.0,
      num('ParametricShadowSplit', 25).clamp(1.0, 99.0) / 100.0,
      num('ParametricMidtoneSplit', 50).clamp(1.0, 99.0) / 100.0,
      num('ParametricHighlightSplit', 75).clamp(1.0, 99.0) / 100.0,
      1.0,
    ];
    for (var i = 1; i < edges.length; i++) {
      if (edges[i] <= edges[i - 1]) return null;
    }
    return build(edges, amounts);
  }

  /// 直接按边界与滑块构造，供单元测试和将来的曲线面板使用。
  static ParametricCurve build(List<double> edges, List<double> amounts) {
    assert(edges.length == 5 && amounts.length == 4);
    final xs = <double>[edges[0]];
    final ys = <double>[edges[0]];
    for (var i = 0; i < 4; i++) {
      final lo = edges[i];
      final hi = edges[i + 1];
      final mid = (lo + hi) / 2;
      final delta = (amounts[i] / 100.0).clamp(-1.0, 1.0) * fullScale;
      xs.add(mid);
      xs.add(hi);
      ys.add(mid + delta);
      ys.add(hi);
    }

    // 端点不允许被推过相邻分区边界：这是单调性的硬保证。滑块再极端，
    // 中点也只能落在 (上一个端点, 下一个端点) 之间，曲线不会回折。
    for (var k = 1; k < ys.length - 1; k += 2) {
      final lo = ys[k - 1];
      final hi = ys[k + 1];
      final eps = math.max((hi - lo) * 1e-4, 1e-9);
      ys[k] = ys[k].clamp(lo + eps, hi - eps);
    }

    final slopes = _pchipSlopes(xs, ys);
    return ParametricCurve._(
        List.unmodifiable(edges), List.unmodifiable(amounts), xs, ys, slopes);
  }

  /// PCHIP 切线：相邻两段增量同号时取加权调和平均，异号（极值点）置 0。
  /// 这样插值多项式不会越过节点值，整条曲线保持单调。
  static List<double> _pchipSlopes(List<double> xs, List<double> ys) {
    final n = xs.length;
    final h = List<double>.generate(n - 1, (i) => xs[i + 1] - xs[i]);
    final d = List<double>.generate(n - 1, (i) => (ys[i + 1] - ys[i]) / h[i]);
    final m = List<double>.filled(n, 0.0);
    m[0] = d[0];
    m[n - 1] = d[n - 2];
    for (var k = 1; k < n - 1; k++) {
      if (d[k - 1] * d[k] <= 0) {
        m[k] = 0.0;
      } else {
        final w1 = 2 * h[k] + h[k - 1];
        final w2 = h[k] + 2 * h[k - 1];
        m[k] = (w1 + w2) / (w1 / d[k - 1] + w2 / d[k]);
      }
    }
    // 端点切线也做一次单调限制，避免首末端过冲。
    m[0] = _limitEndpoint(d[0], d[1], m[0]);
    m[n - 1] = _limitEndpoint(d[n - 2], d[n - 3], m[n - 1]);
    return m;
  }

  static double _limitEndpoint(double d0, double d1, double m) {
    if (d0 * m <= 0) return 0.0;
    if (d0 * d1 < 0 && m.abs() > 3 * d0.abs()) return 3 * d0;
    return m;
  }

  /// 精确求值（不是采样后二次插值）。x 落在哪一段就用那一段的三次 Hermite。
  double eval(double x) {
    final t = x.clamp(0.0, 1.0);
    var k = 0;
    while (k < _xs.length - 2 && t > _xs[k + 1]) {
      k++;
    }
    final h = _xs[k + 1] - _xs[k];
    final u = ((t - _xs[k]) / h).clamp(0.0, 1.0);
    final u2 = u * u;
    final u3 = u2 * u;
    final y = (2 * u3 - 3 * u2 + 1) * _ys[k] +
        (u3 - 2 * u2 + u) * h * _slopes[k] +
        (-2 * u3 + 3 * u2) * _ys[k + 1] +
        (u3 - u2) * h * _slopes[k + 1];
    return y.clamp(0.0, 1.0);
  }

  /// 采样成 [ToneCurve] 供 CamImg 的曲线查找表使用。
  /// [samples] 是分段数，返回 samples+1 个等距控制点。
  ToneCurve toToneCurve(int samples) => ToneCurve([
        for (var i = 0; i <= samples; i++)
          Offset(i / samples, eval(i / samples)),
      ]);
}
