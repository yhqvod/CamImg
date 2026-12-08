/// 身形锚点：一粒照片里「人体轮廓」的关键横线。
///
/// 全部按画面归一化（x / 宽、y / 高），和 [FaceAnchor] 同一套坐标约定，
/// 这样着色器里可以直接拿 uv 比较，不需要再乘任何东西。
///
/// 它**不是**骨骼点。像素蛋糕用的是几十 MB 的 3D 骨骼点模型，CamImg 不许
/// 引第三方依赖，所以改走几何路线：原生侧先估背景色、切出前景掩码，再逐行
/// 读左右边界，从宽度曲线上认「肩（骤宽）→ 腰（最窄）→ 臀（次宽）」，
/// 以及「中轴出现缺口」的那一行就是裆线。
///
/// 因此它天然有三种成色，用 [coverage] 表达：
/// - `full`：找到裆线且人体纵向占画面 55% 以上，腿类参数可用；
/// - `half`：只找到肩以上（半身 / 坐姿 / 长裙遮腿），腿类参数必须置灰；
/// - `none`：没找到（复杂背景、多人、贴墙站），整组身形参数置灰。
///
/// 置灰而不是「照算」是刻意的：锚点错了还硬算，出来的是整个人被拉歪，
/// 比不能修更糟。
class BodyAnchor {
  /// `full` / `half` / `none`。
  final String coverage;

  /// 身体中轴（各有效行中心的中位数，比平均值抗遮挡）。
  final double cx;

  /// 头顶。
  final double topY;

  /// 下巴 / 颈根。
  final double chinY;

  /// 肩线（宽度第一次超过「头宽 ×1.55」的那行）。
  final double shoulderY;

  /// 腰线（肩到画面底部之间偏上段最窄的一行）。
  final double waistY;

  /// 臀线。半身照拿不到，记 -1。
  final double hipY;

  /// 裆线（中轴附近第一次出现背景缺口）。-1 表示没有。
  final double crotchY;

  /// 膝线。按裆线到画面底部的 45% 估的，不是真检测。
  final double kneeY;

  /// 脚底 / 画面里人体的下沿。
  final double bottomY;

  /// 头高（头顶到下巴）。
  final double headH;

  /// 头宽。
  final double headW;

  /// 三个宽度的一半（画面归一化）。
  final double shoulderHalf;
  final double waistHalf;
  final double hipHalf;

  /// 置信度 0..1，用来在面板上决定要不要提示「可能不准」。
  final double conf;

  /// 这段锚点是不是用户手点的（身形目前只有自动检测，留着给以后手调）。
  final bool manual;

  const BodyAnchor({
    required this.coverage,
    required this.cx,
    required this.topY,
    required this.chinY,
    required this.shoulderY,
    required this.waistY,
    required this.hipY,
    required this.crotchY,
    required this.kneeY,
    required this.bottomY,
    required this.headH,
    required this.headW,
    required this.shoulderHalf,
    required this.waistHalf,
    required this.hipHalf,
    required this.conf,
    this.manual = false,
  });

  /// 解析原生返回的那张表。任何一个必需字段缺失就返回 null——宁可置灰，
  /// 也不要拿半份锚点去算位移。
  static BodyAnchor? fromNative(Map<dynamic, dynamic> raw) {
    final coverage = raw['coverage'] as String? ?? 'none';
    if (coverage == 'none') return null;
    double need(String k) {
      final v = (raw[k] as num?)?.toDouble();
      if (v == null) throw const FormatException('missing');
      return v;
    }

    try {
      return BodyAnchor(
        coverage: coverage,
        cx: need('cx'),
        topY: need('topY'),
        chinY: need('chinY'),
        shoulderY: need('shoulderY'),
        waistY: need('waistY'),
        hipY: need('hipY'),
        crotchY: need('crotchY'),
        kneeY: need('kneeY'),
        bottomY: need('bottomY'),
        headH: need('headH'),
        headW: need('headW'),
        shoulderHalf: need('shoulderHalf'),
        waistHalf: need('waistHalf'),
        hipHalf: need('hipHalf'),
        conf: (raw['conf'] as num?)?.toDouble() ?? 0.5,
      );
    } on FormatException {
      return null;
    }
  }

  /// 有意义的锚点：肩线与腰线都在画面里，且顺序对。
  ///
  /// 顺序检查不是洁癖：原生侧算出来的 waistY 在肩线之上时（穿蓬松衣服、
  /// 手臂挡住腰），按它做收腰会把胸收窄，一眼假。
  bool get isValid =>
      coverage != 'none' &&
      shoulderY > topY &&
      waistY > shoulderY &&
      waistY < bottomY &&
      shoulderHalf > 0 &&
      waistHalf > 0;

  /// 能不能做腿部的效果。
  bool get hasLegs => coverage == 'full' && crotchY > 0 && kneeY > crotchY;

  /// 全身照（能算身高比例）。
  bool get isFull => coverage == 'full' && hasLegs;

  /// 头高占画面高度的比例，小头效果按它做尺度。
  double get headRatio => headH <= 0 ? 0.16 : headH;

  BodyAnchor copyWith({bool? manual}) => BodyAnchor(
        coverage: coverage,
        cx: cx,
        topY: topY,
        chinY: chinY,
        shoulderY: shoulderY,
        waistY: waistY,
        hipY: hipY,
        crotchY: crotchY,
        kneeY: kneeY,
        bottomY: bottomY,
        headH: headH,
        headW: headW,
        shoulderHalf: shoulderHalf,
        waistHalf: waistHalf,
        hipHalf: hipHalf,
        conf: conf,
        manual: manual ?? this.manual,
      );

  Map<String, dynamic> toJson() => {
        'coverage': coverage,
        'cx': cx,
        'topY': topY,
        'chinY': chinY,
        'shoulderY': shoulderY,
        'waistY': waistY,
        'hipY': hipY,
        'crotchY': crotchY,
        'kneeY': kneeY,
        'bottomY': bottomY,
        'headH': headH,
        'headW': headW,
        'shoulderHalf': shoulderHalf,
        'waistHalf': waistHalf,
        'hipHalf': hipHalf,
        'conf': conf,
        'manual': manual,
      };

  static BodyAnchor? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final m = raw.cast<String, dynamic>();
    final coverage = m['coverage'];
    if (coverage is! String || coverage == 'none') return null;
    double d(String k) => (m[k] as num?)?.toDouble() ?? 0;
    final a = BodyAnchor(
      coverage: coverage,
      cx: d('cx'),
      topY: d('topY'),
      chinY: d('chinY'),
      shoulderY: d('shoulderY'),
      waistY: d('waistY'),
      hipY: d('hipY'),
      crotchY: d('crotchY'),
      kneeY: d('kneeY'),
      bottomY: d('bottomY'),
      headH: d('headH'),
      headW: d('headW'),
      shoulderHalf: d('shoulderHalf'),
      waistHalf: d('waistHalf'),
      hipHalf: d('hipHalf'),
      conf: d('conf'),
      manual: m['manual'] == true,
    );
    return a.isValid ? a : null;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is BodyAnchor &&
        other.coverage == coverage &&
        other.cx == cx &&
        other.topY == topY &&
        other.chinY == chinY &&
        other.shoulderY == shoulderY &&
        other.waistY == waistY &&
        other.hipY == hipY &&
        other.crotchY == crotchY &&
        other.kneeY == kneeY &&
        other.bottomY == bottomY &&
        other.headH == headH &&
        other.headW == headW &&
        other.shoulderHalf == shoulderHalf &&
        other.waistHalf == waistHalf &&
        other.hipHalf == hipHalf &&
        other.conf == conf &&
        other.manual == manual;
  }

  @override
  int get hashCode => Object.hash(
        coverage,
        cx,
        topY,
        chinY,
        shoulderY,
        waistY,
        hipY,
        crotchY,
        kneeY,
        bottomY,
        headH,
        headW,
        shoulderHalf,
        waistHalf,
        hipHalf,
        conf,
        manual,
      );

  @override
  String toString() => 'BodyAnchor($coverage, cx ${cx.toStringAsFixed(3)}, '
      '肩 ${shoulderY.toStringAsFixed(3)}, 腰 ${waistY.toStringAsFixed(3)}, '
      '裆 ${crotchY.toStringAsFixed(3)})';
}
