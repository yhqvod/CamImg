import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';

import 'adjust_shader.dart';
import 'adjustments.dart';
import 'body_anchor.dart';
import 'face_anchor.dart';
import 'face_features.dart';
import 'mask.dart';

/// 用调整着色器渲染图片的 CustomPainter。
///
/// 约定：CustomPaint 的 size 必须与 [image] 像素尺寸一致（外层用 SizedBox
/// 指定 + FittedBox 缩放显示），这样 shader 里 `uv = FragCoord/uSize` 才正确。
class AdjustPainter extends CustomPainter {
  AdjustPainter({
    required this.image,
    required this.curveLut,
    required this.shader,
    required this.adjustments,
    this.cube,
    this.masks = const [],
    this.brush,
    this.heal,
    this.warp,
    this.faceWarp,
    this.faceWarpRect,
    this.segMask,
    this.blemish,
    this.tooth,
    this.makeup,
    this.wrinkle,
    this.face,
    this.body,
    this.features,
    this.flipImageY = false,
    this.peekMask,
    this.peekColor = 0x4A9EFF,
  });

  final ui.Image image;
  final ui.Image curveLut;
  final AdjustShader shader;
  final Adjustments adjustments;
  final CubeLutBinding? cube;

  /// 局部蒙版，按顺序依次叠加。
  final List<Mask> masks;

  /// 画笔蒙版的权重纹理（[BrushRaster.build] 的产物），没有画笔时为 null。
  final ui.Image? brush;

  /// 修复画笔的偏移场，没有点涂时为 null。
  final ui.Image? heal;

  /// 液化的位移场，没有推挤时为 null。
  final ui.Image? warp;

  /// 面部整形的位移场（[FaceWarpRaster.build] 的产物）。
  ///
  /// 与 [warp] 分开：那个是用户手推的液化，这个是 478 点算出来的整形。
  /// 两者可以同时存在，叠加顺序固定为「先液化、后整形」——顺序反了，
  /// 用户推过的地方会被整形再搬一次，观感是「推不动的橡皮泥」。
  final ui.Image? faceWarp;

  /// [faceWarp] 覆盖的画面 uv 矩形。
  final Rect? faceWarpRect;

  /// 语义分割掩码（RGBA = 皮肤 / 头发 / 衣服 / 背景）。
  ///
  /// null = 没做过分割，此时磨皮退回颜色判据，背景虚化 / 头发柔顺 /
  /// 衣服平整整组关闭。它不随参数变化，只在换照片或重新识别时重建。
  final ui.Image? segMask;

  /// 瑕疵分布图（BlemishField 的产物）：R 痘 / G 斑 / B 亮斑。
  /// 没有检测结果时为空，着色器整段跳过。
  final ui.Image? blemish;

  /// 牙齿掩码（[ToothField] 的产物）：R = 这个像素是牙的权重。
  /// 没有检测结果（闭嘴、侧脸、没脸）时为空，着色器退回椭圆判据。
  final ui.Image? tooth;

  /// 妆区图（[MakeupField] 的产物）：R 眼影 / G 睫毛线 / B 唇 / A 颊。
  /// 纯几何，不依赖像素内容；没有就是「画不出妆区」，妆容整段跳过。
  final ui.Image? makeup;

  /// 纹路图（[WrinkleField] 的产物）：R 额 / G 眼周 / B 中脸 / A 下脸颈部。
  final ui.Image? wrinkle;

  /// 人脸锚点。五官类美颜靠它定位；null = 没有锚点，整组效果关闭。
  final FaceAnchor? face;

  /// 身形锚点。和 [face] 一样只影响取样坐标（身体美型的横向收窄 / 纵向
  /// 拉伸），null 表示没检测到轮廓，整组身形效果关闭。
  final BodyAnchor? body;

  /// 面部地标（[FaceFeatures]）。眉妆要它：色带是沿「眉头 → 眉峰 → 眉尾」
  /// 三点连成的曲线画的，没有这三点的位置就无从下手。
  final FaceFeatures? features;

  /// 输入图是离屏渲染（toImage）产物时置 true：这类纹理的行序与解码图相反，
  /// 由着色器负责翻回来。保持默认 false 就是「解码出来的图」。
  final bool flipImageY;

  /// 要在画面上高亮显示覆盖范围的蒙版（编辑蒙版时的「叠加预览」）。
  /// null = 不显示。只影响屏幕预览，导出永远不传。
  final Mask? peekMask;

  /// 叠加染色的颜色（24 位 RGB），与蒙版卡片上的圆点同色。
  final int peekColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (image.width == 0 || image.height == 0) return;
    final s = shader.configure(
      image,
      curveLut,
      adjustments,
      cube: cube,
      masks: masks,
      flipImageY: flipImageY,
      brush: brush,
      heal: heal,
      warp: warp,
      faceWarp: faceWarp,
      faceWarpRect: faceWarpRect,
      segMask: segMask,
      blemish: blemish,
      tooth: tooth,
      makeup: makeup,
      wrinkle: wrinkle,
      face: face,
      body: body,
      features: features,
      peekMask: peekMask,
      peekColor: peekColor,
    );
    canvas.drawRect(
      Rect.fromLTWH(0, 0, size.width, size.height),
      Paint()..shader = s,
    );
  }

  @override
  bool shouldRepaint(covariant AdjustPainter old) =>
      old.image != image ||
      old.curveLut != curveLut ||
      old.adjustments != adjustments ||
      old.cube != cube ||
      old.brush != brush ||
      old.heal != heal ||
      old.warp != warp ||
      old.faceWarp != faceWarp ||
      old.faceWarpRect != faceWarpRect ||
      old.segMask != segMask ||
      old.blemish != blemish ||
      old.tooth != tooth ||
      old.makeup != makeup ||
      old.wrinkle != wrinkle ||
      old.face != face ||
      old.body != body ||
      old.features != features ||
      old.peekMask != peekMask ||
      old.peekColor != peekColor ||
      !_sameMasks(old.masks, masks) ||
      old.flipImageY != flipImageY;

  static bool _sameMasks(List<Mask> a, List<Mask> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
