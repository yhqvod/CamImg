import 'dart:ui' show Offset;

import '../adjust/curve.dart';
import '../adjust/parametric_curve.dart';

/// 从 Lightroom XMP 里还原色调曲线。
///
/// 一份预设最多带 5 套曲线数据：
/// - `ToneCurvePV2012`：RGB 主点曲线
/// - `ToneCurvePV2012Red/Green/Blue`：三个单通道点曲线
/// - `ParametricShadows/Darks/Lights/Highlights` + 3 个 Split：参数曲线
///
/// Lightroom 里参数曲线与点曲线是**串联**的（先参数、后点曲线），而 CamImg
/// 只有一条 RGB 曲线，所以这里把两条复合成一条采样曲线。以前整套曲线都被
/// 当成「未导入」丢掉，导入后只剩下滑块参数，影调跟原预设完全对不上。
class XmpCurves {
  XmpCurves._();

  /// 复合曲线统一采样成 17 个控制点：比原来 5 个点更贴原曲线，
  /// 又不至于多到让曲线编辑器上的控制点挤成一团。
  static const int samples = 16;

  static XmpCurveResult parse(String text, Map<String, String> attrs) {
    final master = _pointCurve(text, 'ToneCurvePV2012');
    final red = _pointCurve(text, 'ToneCurvePV2012Red');
    final green = _pointCurve(text, 'ToneCurvePV2012Green');
    final blue = _pointCurve(text, 'ToneCurvePV2012Blue');
    final parametric = ParametricCurve.from(attrs);

    var channelCount = 0;
    for (final c in [master, red, green, blue]) {
      if (c != null) channelCount++;
    }

    final base = master ?? ToneCurve.linear;
    final composed = parametric == null
        ? base
        : _compose(base, parametric, samples);

    return XmpCurveResult(
      curves: CurveSet([
        composed,
        red ?? ToneCurve.linear,
        green ?? ToneCurve.linear,
        blue ?? ToneCurve.linear,
      ]),
      pointCurveCount: channelCount,
      hasParametric: parametric != null,
    );
  }

  /// 解析 `<crs:ToneCurvePV2012><rdf:Seq><rdf:li>0, 56</rdf:li>…`。
  ///
  /// XMP 里的坐标是 0..255 的整数，CamImg 用 0..1。端点横轴必须严格是
  /// 0 和 1（[ToneCurve.eval] 靠它保证 0/1 处有定义），缺失时补上对角点；
  /// 横坐标不单调的怪文件直接放弃，不能让曲线回折。
  static ToneCurve? _pointCurve(String text, String tag) {
    final block = RegExp('<crs:$tag>([\\s\\S]*?)</crs:$tag>').firstMatch(text);
    if (block == null) return null;
    final pts = <Offset>[];
    for (final m in RegExp(r'<rdf:li>\s*(-?[\d.]+)\s*,\s*(-?[\d.]+)\s*</rdf:li>')
        .allMatches(block.group(1)!)) {
      final x = double.tryParse(m.group(1)!) ?? -1;
      final y = double.tryParse(m.group(2)!) ?? -1;
      pts.add(Offset(x / 255.0, (y / 255.0).clamp(0.0, 1.0)));
    }
    if (pts.length < 2) return null;
    for (var i = 1; i < pts.length; i++) {
      if (pts[i].dx <= pts[i - 1].dx) return null;
    }
    // 端点补齐：Lightroom 一般写全 0 和 255，第三方工具可能省掉。
    if (pts.first.dx > 0) pts.insert(0, const Offset(0, 0));
    if (pts.last.dx < 1) pts.add(const Offset(1, 1));
    if (pts.first.dx != 0 || pts.last.dx != 1) return null;
    return ToneCurve(pts);
  }

  /// 两条曲线串联：先过参数曲线，再过点曲线。
  ///
  /// 参数曲线直接用 [ParametricCurve.eval] 的精确三次插值，不先采样成 17 点
  /// 再插值，避免两次近似把分区形状抹平。
  static ToneCurve _compose(
      ToneCurve point, ParametricCurve param, int n) {
    return ToneCurve([
      for (var i = 0; i <= n; i++)
        Offset(
          i / n,
          point.eval(param.eval(i / n)).clamp(0.0, 1.0),
        ),
    ]);
  }

  /// 判断 4 条曲线里有没有真正偏离直线的（用于导入提示 / 修复判定）。
  static bool hasContent(CurveSet curves) => !curves.isDefault;
}

/// 曲线解析结果。[pointCurveCount] 是读到的点曲线条数（最多 4），
/// [hasParametric] 表示参数曲线滑块有没有参与复合。
class XmpCurveResult {
  final CurveSet curves;
  final int pointCurveCount;
  final bool hasParametric;

  const XmpCurveResult({
    required this.curves,
    required this.pointCurveCount,
    required this.hasParametric,
  });

  bool get isEmpty => pointCurveCount == 0 && !hasParametric;
  bool get hasContent => !curves.isDefault;
}
