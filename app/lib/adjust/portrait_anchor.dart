import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Offset, Rect;

import 'body_anchor.dart';
import 'face_anchor.dart';
import 'seg_mask.dart';

/// 人像感知的原始结果：**一套几何，喂所有人像修饰功能**。
///
/// 这个类是重构的核心。以前每个功能各写一套定位：
/// `FaceDetector` 给「中心 + 眼距」，五官靠比例外推；身形靠手写泛洪找轮廓；
/// 磨皮靠亮度阈值。三套东西互相不知道对方存在，加一个功能就要重写一遍
/// 启发式，换张照片就失效。
///
/// 现在只有一个来源：MediaPipe 的 478 个人脸点 + 33 个身体点 + 6 类分割。
/// 所有修饰参数都从 [facePoints] / [pose] / [seg] 上读几何，因此
/// 「加一个功能」退化成「在已知点之间算一个位移」。
///
/// 坐标约定与全项目一致：
/// - 点位置是**画面归一化**（x ÷ 宽、y ÷ 高），可以直接与 uv 比较；
/// - 涉及「圆的半径」时用**短边**归一化，否则横构图会把五官拉成横椭圆。
///
/// 它**不落盘**：478×2 + 33×4 个浮点塞进 sidecar 会让历史记录爆掉。
/// 需要跟着文档走的是从它派生出来的 [asFace] / [asBody]（各十几个标量）。
class PortraitAnchor {
  /// 478 个面部点，画面归一化。索引遵循 MediaPipe FaceMesh（含虹膜）。
  final List<Offset> facePoints;

  /// 与 [facePoints] 等长的相对深度，z 越小越靠近镜头。可用来判断
  /// 「鼻子朝左还是朝右」，做侧脸时的左右不对称效果。
  final List<double> faceZ;

  /// 人脸包围盒（画面归一化）。
  final Rect faceBox;

  /// 画面里有几张脸。>1 时只取最大那张，其余不用但要在 UI 上提示。
  final int faceCount;

  /// 52 个表情系数（ARKit 命名顺序）。用得到的几个：
  /// `eyeBlinkL/R`（闭眼）、`jawOpen`（张嘴）、`mouthSmileL/R`（微笑）、
  /// `browDownL/R`（皱眉）。牙齿美化要知道嘴张没张，否则会在闭着的
  /// 嘴唇上刷一层白。
  final List<double> blendshapes;

  /// 33 个身体点，见 [Pose]。空列表表示没识别到人体。
  final List<PosePoint> pose;

  /// 6 类分割：每像素一个字节，0 背景 / 1 头发 / 2 身体皮肤 / 3 面部皮肤
  /// / 4 衣服 / 5 其他。null 表示分割失败（不影响其它功能）。
  final Uint8List? seg;
  final int segW;
  final int segH;

  const PortraitAnchor({
    required this.facePoints,
    required this.faceZ,
    required this.faceBox,
    this.faceCount = 1,
    this.blendshapes = const [],
    this.pose = const [],
    this.seg,
    this.segW = 0,
    this.segH = 0,
  });

  static const int facePointCount = 478;
  static const int blendCount = 52;

  bool get hasFace => facePoints.length >= 468;

  bool get hasPose => pose.length >= 33;

  bool get hasSeg => seg != null && segW > 0 && segH > 0;

  /// 解析原生返回。**任何一个必需字段坏掉都只影响自己**：没有人脸仍然
  /// 可以做身形，没有身形仍然可以做皮肤——这正是把三件事分开返回的理由。
  static PortraitAnchor? fromNative(Map<dynamic, dynamic> raw) {
    // —— 人脸 ——
    var points = const <Offset>[];
    var zs = const <double>[];
    var box = Rect.zero;
    var count = 0;
    final rawFace = raw['face'];
    if (rawFace is Float64List && rawFace.length >= 4) {
      final n = rawFace.length ~/ 2;
      final list = List<Offset>.filled(n, Offset.zero, growable: false);
      for (var i = 0; i < n; i++) {
        list[i] = Offset(rawFace[i * 2], rawFace[i * 2 + 1]);
      }
      points = list;
      final rawZ = raw['faceZ'];
      if (rawZ is Float64List && rawZ.length == n) zs = rawZ;
      final b = raw['faceBox'];
      if (b is Float64List && b.length == 4) {
        box = Rect.fromLTRB(b[0], b[1], b[2], b[3]);
      }
      count = (raw['faceCount'] as int?) ?? 1;
    }

    // —— 表情系数 ——
    var blends = const <double>[];
    final rawBlend = raw['blends'];
    if (rawBlend is Float64List && rawBlend.isNotEmpty) {
      blends = rawBlend;
    }

    // —— 身体 ——
    var posePts = const <PosePoint>[];
    final rawPose = raw['pose'];
    if (rawPose is Float64List && rawPose.length >= 33 * 4) {
      final list = List<PosePoint>.generate(
        33,
        (i) => PosePoint(
          Offset(rawPose[i * 4], rawPose[i * 4 + 1]),
          rawPose[i * 4 + 2],
          rawPose[i * 4 + 3],
        ),
        growable: false,
      );
      posePts = list;
    }

    // —— 分割 ——
    Uint8List? seg;
    final rawSeg = raw['seg'];
    if (rawSeg is Uint8List && rawSeg.isNotEmpty) seg = rawSeg;
    final sw = (raw['segW'] as int?) ?? 0;
    final sh = (raw['segH'] as int?) ?? 0;

    if (points.isEmpty && posePts.isEmpty) return null;
    return PortraitAnchor(
      facePoints: points,
      faceZ: zs,
      faceBox: box,
      faceCount: count,
      blendshapes: blends,
      pose: posePts,
      seg: seg,
      segW: sw,
      segH: sh,
    );
  }

  // —— 派生：人脸 ——

  /// 转成老的 [FaceAnchor]（中心 + 眼距）。
  ///
  /// 留着它是因为渲染侧的八个五官参数、手点校准面板、文档序列化全都按
  /// 「一个圆 + 一个眼距」工作。有了 478 点之后这两个量算得比 `FaceDetector`
  /// 准得多，但它们仍是兼容层的唯一输入，改这里等于一次改完所有老功能。
  FaceAnchor? asFace({required double aspect}) {
    if (!hasFace) return null;
    final a = _eyeCenter(FaceIdx.rightIris) ?? _eyeCenter(FaceIdx.rightEye);
    final b = _eyeCenter(FaceIdx.leftIris) ?? _eyeCenter(FaceIdx.leftEye);
    if (a == null || b == null) return null;
    final anchor = FaceAnchor.fromEyes(a, b, aspect: aspect, manual: false);
    return anchor.isValid ? anchor : null;
  }

  /// 一只眼睛的中心（四点围成的眶中心，比单点稳）。
  Offset? _eyeCenter(List<int> idx) {
    if (idx.length < 4) return null;
    for (final i in idx) {
      if (i >= facePoints.length) return null;
    }
    var x = 0.0, y = 0.0;
    for (final i in idx) {
      x += facePoints[i].dx;
      y += facePoints[i].dy;
    }
    return Offset(x / idx.length, y / idx.length);
  }

  /// 某个人脸点，越界返回 null（不同模型版本点数可能不同）。
  Offset? point(int i) =>
      (i >= 0 && i < facePoints.length) ? facePoints[i] : null;

  double? blend(int i) =>
      (i >= 0 && i < blendshapes.length) ? blendshapes[i] : null;

  // —— 派生：身体 ——

  /// 转成老的 [BodyAnchor]（肩 / 腰 / 髋 / 裆 / 膝那一组横线）。
  ///
  /// 以前这些线是从宽度剖面上猜的，现在直接读骨骼点：
  /// 肩 = 11/12、髋 = 23/24、膝 = 25/26、踝 = 27/28。剩下的（腰、裆、头）
  /// 用解剖比例从这几个点插值，但基准是**真实的关节位置**，不会像泛洪
  /// 那样被「手放下的那一行比腰低半个头」带偏。
  BodyAnchor? asBody() {
    if (!hasPose) return null;
    final lSh = pose[Pose.leftShoulder];
    final rSh = pose[Pose.rightShoulder];
    final lHip = pose[Pose.leftHip];
    final rHip = pose[Pose.rightHip];
    // 肩髋都不可见 = 这张照片里没有可用的人体。
    if (lSh.vis < 0.35 || rSh.vis < 0.35) return null;

    final shoulderY = (lSh.p.dy + rSh.p.dy) / 2;
    final shoulderHalf = ((lSh.p.dx - rSh.p.dx).abs()) / 2;
    if (shoulderHalf <= 0.005) return null;

    final hipsKnown = lHip.vis >= 0.35 && rHip.vis >= 0.35;
    final hipY = hipsKnown ? (lHip.p.dy + rHip.p.dy) / 2 : -1.0;
    final hipHalf =
        hipsKnown ? ((lHip.p.dx - rHip.p.dx).abs()) / 2 : shoulderHalf * 0.92;

    // 头：优先用 478 点里的脸（最准），否则用鼻子与耳朵估。
    double topY;
    double chinY;
    double headW;
    if (hasFace && faceBox.height > 0.01) {
      // 脸框只到下巴，头顶要往上补半个额头高度：眉到下巴 ≈ 脸高的 0.78，
      // 头顶到眉还有 0.22。用脸框反推比固定系数稳。
      chinY = faceBox.bottom;
      final faceH = faceBox.height;
      topY = chinY - faceH / 0.78;
      headW = faceBox.width;
    } else {
      final nose = pose[Pose.nose];
      final mouthL = pose[Pose.mouthLeft];
      final mouthR = pose[Pose.mouthRight];
      final mouthY = (mouthL.p.dy + mouthR.p.dy) / 2;
      chinY = mouthY + (mouthY - nose.p.dy) * 0.55;
      // 7 头身：头高 ≈ 身高 / 7.4，但身高未知。用「鼻子到肩」反推：
      // 正面照鼻子到肩线 ≈ 1.1 个头高。
      final headH = math.max((shoulderY - nose.p.dy) / 1.1, 0.02);
      topY = chinY - headH;
      headW = headH * 0.72;
    }
    if (topY < -0.05) topY = -0.05;

    // 裆线：髋中点略下。髋点标在股骨大转子，裆在它下面约 0.55 个头高。
    final hipMidY = hipsKnown ? hipY : shoulderY + shoulderHalf * 2.6;
    final headH = math.max(chinY - topY, 0.02);
    final crotchY = hipsKnown ? hipMidY + headH * 0.18 : -1.0;

    // 膝 / 踝 / 脚底。
    final lKnee = pose[Pose.leftKnee];
    final rKnee = pose[Pose.rightKnee];
    final kneesKnown = lKnee.vis >= 0.35 && rKnee.vis >= 0.35;
    final kneeY = kneesKnown ? (lKnee.p.dy + rKnee.p.dy) / 2 : -1.0;

    var bottomY = 1.0;
    final lAnk = pose[Pose.leftAnkle];
    final rAnk = pose[Pose.rightAnkle];
    final anklesKnown = lAnk.vis >= 0.35 && rAnk.vis >= 0.35;
    if (anklesKnown) {
      // 脚底：取脚踝与脚趾里更靠下的那个，再补 0.02 个身高的鞋厚。
      final lFoot = pose[Pose.leftFootIndex];
      final rFoot = pose[Pose.rightFootIndex];
      final ys = <double>[
        lAnk.p.dy,
        rAnk.p.dy,
        if (lFoot.vis >= 0.35) lFoot.p.dy,
        if (rFoot.vis >= 0.35) rFoot.p.dy,
      ];
      bottomY = ys.reduce(math.max) + 0.015;
    }

    // 腰线：肩髋之间偏上。人体腰最细处大约在「肩到髋」的 0.42 处，
    // 比几何中点高一截——用 0.5 会把腰收到胯上。
    final waistY = hipsKnown ? shoulderY + (hipY - shoulderY) * 0.42 : shoulderY + 0.12;
    // 腰宽：没有腰点，用肩宽与胯宽插值。真人腰宽大约是肩宽的 0.74、
    // 胯宽的 0.80，取两者较小值再留一点余量。
    final waistHalf = math.min(shoulderHalf * 0.74, hipHalf * 0.80);

    // 能不能做腿：踝可见 + 膝可见 + 裆在膝之上。
    final hasLegs = anklesKnown &&
        kneesKnown &&
        crotchY > 0 &&
        kneeY > crotchY &&
        bottomY > kneeY;
    // 全身：头顶到脚底占画面 45% 以上，且腿找得到。
    final full = hasLegs && (bottomY - topY) > 0.45;

    return BodyAnchor(
      coverage: full ? 'full' : 'half',
      cx: (lSh.p.dx + rSh.p.dx) / 2,
      topY: topY,
      chinY: chinY,
      shoulderY: shoulderY,
      waistY: waistY,
      hipY: hipsKnown ? hipY : -1,
      crotchY: full ? crotchY : -1,
      kneeY: full ? kneeY : -1,
      bottomY: full ? math.min(bottomY, 1.0) : bottomY,
      headH: headH,
      headW: headW,
      shoulderHalf: shoulderHalf,
      waistHalf: waistHalf,
      hipHalf: hipHalf,
      // 关节可见度直接当置信度：侧身照里被挡住的那侧肩会给 0.4 左右，
      // 这时候算出来的肩宽是「露出来的那一半」，必须让上层知道。
      conf: ((lSh.vis + rSh.vis) / 2).clamp(0.0, 1.0).toDouble(),
    );
  }

  // —— 分割查询 ——

  /// 某个归一化坐标处的分割类别，越界返回 0（背景）。
  int segAt(double u, double v) {
    final s = seg;
    if (s == null || segW <= 0 || segH <= 0) return 0;
    final x = (u * segW).floor().clamp(0, segW - 1);
    final y = (v * segH).floor().clamp(0, segH - 1);
    final i = y * segW + x;
    return (i >= 0 && i < s.length) ? s[i] : 0;
  }

  /// 皮肤像素占整幅的比例（含脸与身体皮肤）。用来判断「这张照片里人
  /// 占多大」——占比过小时磨皮会把背景一起磨，应该压低强度。
  double get skinRatio {
    final s = seg;
    if (s == null) return 0;
    var n = 0;
    for (var i = 0; i < s.length; i++) {
      if (s[i] == 2 || s[i] == 3) n++;
    }
    return n / s.length;
  }

  /// 头发像素占比。做「头发顺滑 / 蓬松」时按它决定要不要提示用户。
  double get hairRatio {
    final s = seg;
    if (s == null) return 0;
    var n = 0;
    for (var i = 0; i < s.length; i++) {
      if (s[i] == 1) n++;
    }
    return n / s.length;
  }

  /// 降采样后的类别图（[SegMask.size]×[SegMask.size]，每格一个类别码）。
  ///
  /// 这是「存进文档」的那一份：相框页、批量导出、编辑缩略图都要在没有
  /// 相机通道的情况下重建同一张掩码，而类别图比 RGBA 小四分之三。
  Uint8List? segReduced() => SegMask.reduce(seg, segW, segH);

  /// 直接给着色器用的 RGBA 掩码字节（R 皮肤 / G 头发 / B 衣服 / A 背景）。
  ///
  /// 具体打包规则在 [SegMask.pack] 里，那里同时说明了为什么脸和身体
  /// 要给不同的皮肤权重。
  Uint8List? segPack() {
    final grid = segReduced();
    return grid == null ? null : SegMask.pack(grid);
  }
}

/// 一个身体点：位置 + 相对深度 + 可见度。
class PosePoint {
  final Offset p;
  final double z;

  /// 0..1。侧面照里被挡住的那侧关节会给低值，低到 0.35 以下就该当它
  /// 不存在，而不是拿一个「大概在那儿」的坐标去收腰。
  final double vis;

  const PosePoint(this.p, this.z, this.vis);
}

/// BlazePose 的 33 点索引。
///
/// 注意 `left` 指**被拍摄者的左**：正面照里它出现在画面右侧。所有
/// 「左右不对称」的功能（瘦脖子左右、直角肩左右）都必须按这个约定，
/// 按 x 大小分左右会得到镜像的结果。
class Pose {
  Pose._();
  static const int nose = 0;
  static const int leftEyeInner = 1;
  static const int leftEye = 2;
  static const int leftEyeOuter = 3;
  static const int rightEyeInner = 4;
  static const int rightEye = 5;
  static const int rightEyeOuter = 6;
  static const int leftEar = 7;
  static const int rightEar = 8;
  static const int mouthLeft = 9;
  static const int mouthRight = 10;
  static const int leftShoulder = 11;
  static const int rightShoulder = 12;
  static const int leftElbow = 13;
  static const int rightElbow = 14;
  static const int leftWrist = 15;
  static const int rightWrist = 16;
  static const int leftHip = 23;
  static const int rightHip = 24;
  static const int leftKnee = 25;
  static const int rightKnee = 26;
  static const int leftAnkle = 27;
  static const int rightAnkle = 28;
  static const int leftHeel = 29;
  static const int rightHeel = 30;
  static const int leftFootIndex = 31;
  static const int rightFootIndex = 32;
}

/// FaceMesh 常用索引（478 点版本，含虹膜）。
///
/// 只列出真正会用到的。取「四点围成眶」而不是单点，是因为眨眼、侧脸时
/// 单点会飘到睫毛上，四点平均稳得多。
class FaceIdx {
  FaceIdx._();

  // 轮廓
  static const int foreheadTop = 10;
  static const int chin = 152;
  static const int cheekLeft = 234; // 画面左侧（被拍者右侧）
  static const int cheekRight = 454;

  // 眼睛（右 = 画面左）
  static const rightEye = <int>[33, 133, 159, 145];
  static const leftEye = <int>[362, 263, 386, 374];
  static const rightIris = <int>[468, 469, 470, 471];
  static const leftIris = <int>[473, 474, 475, 476];

  // 眉毛
  static const int browRightInner = 70;
  static const int browRightPeak = 105;
  static const int browRightOuter = 107;
  static const int browLeftInner = 300;
  static const int browLeftPeak = 334;
  static const int browLeftOuter = 336;

  // 鼻
  static const int noseTip = 1;
  static const int noseBase = 4;
  static const int noseBridge = 6;

  // 嘴
  static const int mouthRight = 61;
  static const int mouthLeft = 291;
  static const int lipTopInner = 13;
  static const int lipBottomInner = 14;
  static const int lipTopOuter = 0;
  static const int lipBottomOuter = 17;

  // 下颌线（从左耳下到下巴到右耳下的一段弧）
  static const jawLine = <int>[
    172, 136, 150, 149, 176, 148, 152, 377, 400, 378, 379, 365, 397,
  ];

  /// 表情系数里的几个索引（MediaPipe 的 52 个按字母序，这里按名字取）。
  static const int blendEyeBlinkLeft = 9;
  static const int blendEyeBlinkRight = 10;
  static const int blendJawOpen = 25;
  static const int blendMouthSmileLeft = 44;
  static const int blendMouthSmileRight = 45;
  static const int blendBrowDownLeft = 3;
  static const int blendBrowDownRight = 4;
}
