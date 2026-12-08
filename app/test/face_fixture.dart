import 'dart:ui' show Offset;

import 'package:camimg/adjust/face_features.dart';

/// 一组几何上说得通的正脸地标，给结构测试与几何测试共用。
///
/// 刻意写成「正脸 + 合理比例」，而不是随手填数：`FaceFeatures.isValid`
/// 要求下巴在额顶之下、脸宽超过 0.8 个眼距、瞳距别小到看不见。随手填
/// 的数字会让断言悄悄绕开真正想测的那条路径——测试全绿而功能没跑。
///
/// 基准值（画面归一化，原点在左上）：
/// - 两瞳 (0.40, 0.40) / (0.60, 0.40)，瞳距 0.20；
/// - 额顶 0.30、下巴 0.62，脸高 0.32；
/// - 颧最宽 0.33 / 0.67，脸宽 0.34。
FaceFeatures syntheticFeatures(
    {double shift = 0, double scale = 1, double innerLipScale = 1, bool innerLip = true}) {
  Offset at(double x, double y) =>
      Offset(0.5 + (x - 0.5) * scale + shift, 0.46 + (y - 0.46) * scale + shift);
  // 内唇菱形。默认按真实比例（高 0.02、宽 0.07 画面）——那是「闭嘴微张」
  // 的样子。牙齿掩码的测试要把它放大：256 的分析分辨率下 0.02 只有
  // 六个像素，开运算直接吃掉，测出来是「检测不到」而不是「判据错了」。
  final halfH = 0.010 * innerLipScale;
  final halfW = 0.035 * innerLipScale;
  return FaceFeatures(
    eyeLeft: at(0.40, 0.40),
    eyeRight: at(0.60, 0.40),
    lidTopLeft: at(0.40, 0.385),
    lidBottomLeft: at(0.40, 0.415),
    lidTopRight: at(0.60, 0.385),
    lidBottomRight: at(0.60, 0.415),
    browLeft: at(0.40, 0.36),
    browRight: at(0.60, 0.36),
    noseTip: at(0.50, 0.47),
    noseRoot: at(0.50, 0.42),
    alaLeft: at(0.47, 0.475),
    alaRight: at(0.53, 0.475),
    mouthLeft: at(0.45, 0.53),
    mouthRight: at(0.55, 0.53),
    lipTop: at(0.50, 0.52),
    lipBottom: at(0.50, 0.55),
    chin: at(0.50, 0.62),
    forehead: at(0.50, 0.30),
    jawLeft: at(0.36, 0.50),
    jawRight: at(0.64, 0.50),
    cheekLeft: at(0.33, 0.45),
    cheekRight: at(0.67, 0.45),
    // 眼角与眉头眉尾（v1.3.19）。眼宽取 0.48 个瞳距（真人比例），
    // 左眼内眼角在 x 大的那一端，右眼相反。
    eyeInnerLeft: at(0.448, 0.40),
    eyeOuterLeft: at(0.352, 0.40),
    eyeInnerRight: at(0.552, 0.40),
    eyeOuterRight: at(0.648, 0.40),
    browHeadLeft: at(0.45, 0.36),
    browTailLeft: at(0.31, 0.36),
    browHeadRight: at(0.55, 0.36),
    browTailRight: at(0.69, 0.36),
    // 内唇四点（MediaPipe 13 / 308 / 14 / 78 的位置）。[innerLip] 为 false
    // 时留 Offset.zero，模拟旧文档 / 外部构造——牙齿掩码据此退回椭圆判据。
    lipInnerTop:
        innerLip ? Offset(0.5 + shift, 0.535 + shift - halfH) : Offset.zero,
    lipInnerBottom:
        innerLip ? Offset(0.5 + shift, 0.535 + shift + halfH) : Offset.zero,
    lipInnerLeft:
        innerLip ? Offset(0.5 + shift - halfW, 0.535 + shift) : Offset.zero,
    lipInnerRight:
        innerLip ? Offset(0.5 + shift + halfW, 0.535 + shift) : Offset.zero,
  );
}
