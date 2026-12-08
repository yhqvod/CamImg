import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

/// 构图要用到的三个量（源图像素坐标）。
///
/// 刻意不复用 `FaceFeatures`：证件照只需要「眼睛在哪、下巴在哪」，把
/// 十几个五官点搬进来反而让这段逻辑难测——这里的每一条规则都要能用
/// 三个数手算出来。
class IdPhotoFace {
  /// 两眼连线的中点。
  final double eyeX;
  final double eyeY;

  /// 下巴最低点。
  final double chinY;

  const IdPhotoFace({
    required this.eyeX,
    required this.eyeY,
    required this.chinY,
  });

  /// 眼睛到下巴的距离。证件照构图真正依赖的就是它。
  double get eyeToChin => chinY - eyeY;
}

/// 构图结果：从源图上裁哪一块。
class IdPhotoFraming {
  final Rect srcRect;

  /// 人脸是否来自真实检测。false 表示用的兜底构图，界面要提示。
  final bool detected;

  const IdPhotoFraming({required this.srcRect, required this.detected});
}

/// 眼睛到下巴 ≈ 头高的 0.44（成人正面，含头顶）。
///
/// 为什么用「眼—下巴」而不是「额头点—下巴」：额头点（FaceFeatures.forehead）
/// 落在额头中部，不是发际线，更不是头顶，拿它算头高每次都少一截，裁出来
/// 头顶留白过多。眼睛到下巴是骨骼上最稳的一段，误差主要来自夸张表情，
/// 而恰好人像表情不会太大。
const double kEyeToChinOverHead = 0.44;

/// 头高占画面高的比例。证件照通行标准 0.60–0.70，取中间。
const double kHeadHeightRatio = 0.66;

/// 眼睛落在画面高度的位置。稍高于中线，是证件照的常规构图。
const double kEyeLineRatio = 0.44;

/// 眼到下巴的上下限（占源图高的比例）。超出这个范围说明检测结果离谱
/// （把眼当成了下巴，或者点落在画面外），宁可退回兜底构图。
const double _kMinFaceRatio = 0.045;
const double _kMaxFaceRatio = 0.78;

/// 算证件照的裁切框。
///
/// [canvas] 是目标画布像素尺寸（决定宽高比，与模板一一对应）；
/// [zoom] 大于 1 人更大，[shift] 是画面高的百分比（正数往下移）。
///
/// 裁切框不保证落在源图内：构图本来就可能需要「补边」（比如头顶离画面
/// 上沿太近）。绘制时按边缘像素钳制，比强行把框平移进图里更不容易出现
/// 「人贴边」的怪构图。
IdPhotoFraming idPhotoFraming({
  required Size src,
  required Size canvas,
  IdPhotoFace? face,
  double zoom = 1.0,
  double shift = 0.0,
}) {
  final safeZoom = zoom.clamp(0.6, 1.8);
  final z = shift.clamp(-0.25, 0.25);

  IdPhotoFace? use;
  if (face != null && src.height > 0) {
    final ratio = face.eyeToChin / src.height;
    final inside = face.eyeX > -src.width &&
        face.eyeX < src.width * 2 &&
        face.eyeY > -src.height &&
        face.eyeY < src.height * 2;
    if (ratio > _kMinFaceRatio && ratio < _kMaxFaceRatio && inside) use = face;
  }

  // 兜底：把画面当成「眼睛在中上部、脸占中间」的正面照。
  final eyeY = use?.eyeY ?? src.height * 0.38;
  final eyeX = use?.eyeX ?? src.width * 0.5;
  final eyeToChin = use?.eyeToChin ?? src.height * 0.24;

  final headH = eyeToChin / kEyeToChinOverHead;
  // 缩放系数：多少源像素对应一个画布像素。
  //
  // zoom 乘在这里而不是除：用户把「人像大小」往右拖，是要人**更大**，
  // 那就要从源图上裁**更小**的一块。写成除以 zoom 会得到相反的效果，
  // 而两边的画布尺寸都不变，界面上看不出谁错了。
  final k = kHeadHeightRatio * canvas.height / headH * safeZoom;
  var w = canvas.width / k;
  var h = canvas.height / k;

  // 宽高比必须严格等于画布，否则人像会被拉扁。
  final targetAspect = canvas.width / canvas.height;
  if (w / h > targetAspect) {
    w = h * targetAspect;
  } else {
    h = w / targetAspect;
  }

  final left = eyeX - w * 0.5;
  final top = eyeY - h * kEyeLineRatio + z * h;
  return IdPhotoFraming(
    srcRect: Rect.fromLTWH(left, top, math.max(1, w), math.max(1, h)),
    detected: use != null,
  );
}

/// 从源图取像素时把框钳进图内。
///
/// 越界只发生在「源图分辨率不够」的极端情况（人脸在画面里特别大）。这时
/// 必须**等比缩小整个框**，不能单边夹住——单边夹会让裁切框的宽高比变掉，
/// 输出的人像被横向拉扁，而那正好是最难一眼看出来的失真（证件照本来就
/// 是竖长条，脸宽一点点不刺眼，但拿去和本人比就不像了）。
Rect clampSourceRect(Rect rect, Size image) {
  if (image.width <= 0 || image.height <= 0) return Rect.zero;
  var w = math.min(rect.width, image.width);
  var h = math.min(rect.height, image.height);
  // 先分别夹到图内，再按「谁更吃紧」等比收一次，比例回到原值。
  final aspect = rect.width / rect.height;
  if (w / h > aspect) {
    w = h * aspect;
  } else {
    h = w / aspect;
  }
  var left = rect.center.dx - w * 0.5;
  var top = rect.center.dy - h * 0.5;
  if (left < 0) left = 0;
  if (top < 0) top = 0;
  if (left + w > image.width) left = image.width - w;
  if (top + h > image.height) top = image.height - h;
  return Rect.fromLTWH(left, top, w, h);
}

/// 人像中心在画布上的落点（0–1），用来画参考线。
Offset idPhotoCenterOnCanvas(Rect srcRect, IdPhotoFace face) {
  final fx = (face.eyeX - srcRect.left) / srcRect.width;
  final fy = ((face.eyeY + face.chinY) * 0.5 - srcRect.top) / srcRect.height;
  return Offset(fx, fy);
}
