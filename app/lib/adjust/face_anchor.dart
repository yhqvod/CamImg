import 'dart:math' as math;
import 'dart:ui' show Offset;

/// 人脸锚点。
///
/// 美颜第二阶段里的「区域型」效果——大眼、亮眼、黑眼圈、牙齿、红润、
/// 立体、瘦脸——都靠它定位：着色器拿一个圆心加一个眼睛间距，推出两只
/// 眼睛、嘴、两颊的位置，再按椭圆区域作画。
///
/// 为什么不做完整的 68 点关键点：那要么需要 ML 模型（几十 MB 的第三方
/// 依赖），要么需要一个训练好的回归器。本项目零第三方依赖，只能用系统
/// 自带的 `android.media.FaceDetector`，它给的正是「中心 + 眼睛间距」。
/// 五官位置按人体比例从这两个量外推，误差在软门限下完全够用。
///
/// 坐标系：中心是**画面归一化**（0..1），眼睛间距按**短边**归一化。
/// 用短边是因为五官圆区必须是圆的：按 uv 比例算，横构图下眼睛会被拉成
/// 一条横椭圆。短边归一化还让预览（1024）与导出（6000）完全等价。
class FaceAnchor {
  /// 两眼连线的中点，画面归一化坐标。
  final double x;
  final double y;

  /// 两眼间距 ÷ 画面短边。成人正面照通常在 0.10–0.22 之间。
  final double eye;

  /// 是否手点校准的。自动检测的结果在下次打开时可以重新检测覆盖，
  /// 手点的必须留着——那是用户亲手摆的位置。
  final bool manual;

  const FaceAnchor({
    required this.x,
    required this.y,
    required this.eye,
    this.manual = false,
  });

  /// 能用来算五官的锚点：间距太小说明是误检（或只是一个点），
  /// 这种锚点宁可不用，也好过在脸上乱涂一圈。
  bool get isValid =>
      eye >= 0.02 && eye <= 0.60 && x > 0.0 && x < 1.0 && y > 0.0 && y < 1.0;

  /// 由两个眼睛位置（画面归一化）算出锚点。
  ///
  /// [aspect] 是画面宽 ÷ 高，用来把 uv 里的距离换算成短边单位——
  /// 少了它，横构图下的 `eye` 会比竖构图小一半，五官整体缩水。
  factory FaceAnchor.fromEyes(
    Offset a,
    Offset b, {
    required double aspect,
    bool manual = true,
  }) {
    final dx = (b.dx - a.dx) * aspect;
    final dy = b.dy - a.dy;
    // 横构图：短边是高，x 要乘 aspect；竖构图：短边是宽，y 要除 aspect。
    final eye = aspect >= 1
        ? math.sqrt(dx * dx + dy * dy)
        : math.sqrt(
            (b.dx - a.dx) * (b.dx - a.dx) +
                (dy / aspect) * (dy / aspect),
          );
    return FaceAnchor(
      x: (a.dx + b.dx) / 2,
      y: (a.dy + b.dy) / 2,
      eye: eye,
      manual: manual,
    );
  }

  /// 两只眼睛的画面归一化坐标（左右按锚点推算）。
  (Offset, Offset) eyes({required double aspect}) {
    final half = aspect >= 1 ? eye / aspect : eye;
    return (Offset(x - half / 2, y), Offset(x + half / 2, y));
  }

  Map<String, dynamic> toJson() => {
        'x': double.parse(x.toStringAsFixed(5)),
        'y': double.parse(y.toStringAsFixed(5)),
        'eye': double.parse(eye.toStringAsFixed(5)),
        if (manual) 'manual': true,
      };

  factory FaceAnchor.fromJson(Map<dynamic, dynamic> json) => FaceAnchor(
        x: (json['x'] as num?)?.toDouble() ?? 0.5,
        y: (json['y'] as num?)?.toDouble() ?? 0.4,
        eye: (json['eye'] as num?)?.toDouble() ?? 0.12,
        manual: json['manual'] == true,
      );

  FaceAnchor copyWith({double? x, double? y, double? eye, bool? manual}) =>
      FaceAnchor(
        x: x ?? this.x,
        y: y ?? this.y,
        eye: eye ?? this.eye,
        manual: manual ?? this.manual,
      );

  @override
  bool operator ==(Object other) =>
      other is FaceAnchor &&
      other.x == x &&
      other.y == y &&
      other.eye == eye &&
      other.manual == manual;

  @override
  int get hashCode => Object.hash(x, y, eye, manual);

  @override
  String toString() => 'FaceAnchor(${x.toStringAsFixed(3)}, '
      '${y.toStringAsFixed(3)}, eye ${eye.toStringAsFixed(3)}'
      '${manual ? ', 手动' : ''})';
}
