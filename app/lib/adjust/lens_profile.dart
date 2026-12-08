/// 镜头畸变的「参考值」估算。
///
/// 这里没有、也做不出真正的镜头数据库：精确校正需要每支镜头在若干焦段上的
/// 实测畸变曲线，厂商不公开，自己标定得有测试靶。所以这里只做一件诚实的
/// 事——按 **135 等效焦距** 给一个起点：广角端普遍桶形（画面向外鼓），
/// 长焦端偏枕形（向内缩），50mm 附近接近笔直。用户拿到起点后对着画面里的
/// 直线微调，比从 0 开始左右瞎试快得多。
///
/// 千万别把它说成「自动匹配镜头 profile」：数值是经验值，不是标定值。
class LensProfile {
  const LensProfile({
    required this.equivalentFocal,
    required this.distort,
    required this.note,
  });

  /// 这一档对应的 135 等效焦距（mm）。
  final double equivalentFocal;

  /// 建议的「镜头畸变」参数值（-100..100，负 = 修桶形）。
  final double distort;

  /// 一句人话说明这一档是什么情况。
  final String note;

  /// 焦距 → 建议值。数值由「变焦镜头广角端 / 长焦端的典型残余畸变」
  /// 归纳而来，只求起点合理，不求精确。
  static const List<LensProfile> table = [
    LensProfile(equivalentFocal: 14, distort: -55, note: '超广角，桶形最重'),
    LensProfile(equivalentFocal: 18, distort: -46, note: '超广角，桶形明显'),
    LensProfile(equivalentFocal: 24, distort: -33, note: '广角，典型桶形'),
    LensProfile(equivalentFocal: 28, distort: -25, note: '广角偏中，轻度桶形'),
    LensProfile(equivalentFocal: 35, distort: -14, note: '人文焦段，轻微桶形'),
    LensProfile(equivalentFocal: 50, distort: -4, note: '标准焦段，基本笔直'),
    LensProfile(equivalentFocal: 70, distort: 4, note: '中长焦，几乎笔直'),
    LensProfile(equivalentFocal: 85, distort: 8, note: '人像焦段，极轻枕形'),
    LensProfile(equivalentFocal: 135, distort: 12, note: '长焦，轻度枕形'),
    LensProfile(equivalentFocal: 200, distort: 16, note: '长焦，枕形明显'),
  ];

  /// 按焦距给建议。[focal35] 是 EXIF 的 135 等效焦距，优先用它；
  /// 没有时退回真实焦距，但手机主摄的真实焦距只有几毫米（4~8mm），
  /// 直接查表会被当成 14mm 超广角，给出 -55 这种夸张值，所以 <12mm
  /// 一律按 24mm 主摄处理。
  ///
  /// 返回 null 表示「连焦距都没有」，调用方应提示用户手动调。
  static LensProfile? suggest({double? focalMm, int? focal35}) {
    double? eq;
    if (focal35 != null && focal35 > 0) {
      eq = focal35.toDouble();
    } else if (focalMm != null && focalMm > 0) {
      eq = focalMm < 12 ? 24 : focalMm;
    }
    if (eq == null) return null;

    final clamped = eq.clamp(
      table.first.equivalentFocal,
      table.last.equivalentFocal,
    );
    // 落在两档之间就线性插值，省得 20mm 和 27mm 给出同一个值。
    for (var i = 0; i < table.length - 1; i++) {
      final a = table[i];
      final b = table[i + 1];
      if (clamped >= a.equivalentFocal && clamped <= b.equivalentFocal) {
        final span = b.equivalentFocal - a.equivalentFocal;
        final t = span <= 0 ? 0.0 : (clamped - a.equivalentFocal) / span;
        return LensProfile(
          equivalentFocal: clamped.toDouble(),
          distort: a.distort + (b.distort - a.distort) * t,
          note: t < 0.5 ? a.note : b.note,
        );
      }
    }
    return table.last;
  }
}
