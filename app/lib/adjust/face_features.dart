import 'dart:math' as math;
import 'dart:ui' show Offset;

import 'portrait_anchor.dart';

/// 「面部重塑」真正需要的那二十几个点。
///
/// 478 点里有 450 多个是用不上的网格点。把它们塞进 sidecar 会让每张人像
/// 的编辑记录多出十几 KB，而真正驱动几何的只有一组**解剖地标**：两只瞳、
/// 上下眼睑、两眉峰、鼻尖鼻根、两只鼻翼、两个嘴角、上下唇缘、下颌角、
/// 颧最宽、额顶、下巴。
///
/// 所以这个类只做一件事：把 478 点压成 24 个地标（JSON 约 400 字节），
/// 让缩略图、导出、重开编辑页在**没有感知结果**时也能重建同一张位移场。
/// 不压这一步，编辑页里笑得很自然的脸到了导出就成了另一张脸——这是
/// 「预览与成品不一致」里最难解释的一种。
///
/// 命名一律按**画面**：`left` 就是 x 小的那一侧。解剖学左右在正面照里是
/// 反的，按被拍者命名过一次就会镜像整张脸，而且只在自拍上看得出来。
class FaceFeatures {
  final Offset eyeLeft;
  final Offset eyeRight;
  final Offset lidTopLeft;
  final Offset lidBottomLeft;
  final Offset lidTopRight;
  final Offset lidBottomRight;
  final Offset browLeft;
  final Offset browRight;
  final Offset noseTip;
  final Offset noseRoot;
  final Offset alaLeft;
  final Offset alaRight;
  final Offset mouthLeft;
  final Offset mouthRight;
  final Offset lipTop;
  final Offset lipBottom;
  final Offset chin;
  final Offset forehead;
  final Offset jawLeft;
  final Offset jawRight;
  final Offset cheekLeft;
  final Offset cheekRight;
  /// 内 / 外眼角。做「眼长、眼角、倾斜」必须知道这两个点：只用眼中心和
  /// 上下睑做不出「拉长眼尾」——那需要横向的两个端点。
  final Offset eyeInnerLeft;
  final Offset eyeOuterLeft;
  final Offset eyeInnerRight;
  final Offset eyeOuterRight;
  /// 眉头（鼻侧端）/ 眉尾（外端）。眉毛的五项全靠这两个端点定作用区，
  /// 只用一个「眉毛中心」会把眉距和眉长做成同一件事。
  final Offset browHeadLeft;
  final Offset browTailLeft;
  final Offset browHeadRight;
  final Offset browTailRight;
  /// 内唇轮廓的四点：上唇内缘中点、下唇内缘中点、左右两个内嘴角。
  ///
  /// 「牙齿」要用它围出**口腔内部**这块多边形：唇红上的高光落在多边形
  /// 之外，于是永远不会被当成牙——这是椭圆做不到的（椭圆只知道嘴在哪，
  /// 不知道唇有多厚）。
  ///
  /// 默认 [Offset.zero] 表示「这一版没有这四个点」（旧文档、外部构造）。
  /// 消费方看到 zero 就该退回椭圆判据，而不是把多边形画到画面左上角。
  final Offset lipInnerTop;
  final Offset lipInnerBottom;
  final Offset lipInnerLeft;
  final Offset lipInnerRight;

  const FaceFeatures({
    required this.eyeLeft,
    required this.eyeRight,
    required this.lidTopLeft,
    required this.lidBottomLeft,
    required this.lidTopRight,
    required this.lidBottomRight,
    required this.browLeft,
    required this.browRight,
    required this.noseTip,
    required this.noseRoot,
    required this.alaLeft,
    required this.alaRight,
    required this.mouthLeft,
    required this.mouthRight,
    required this.lipTop,
    required this.lipBottom,
    required this.chin,
    required this.forehead,
    required this.jawLeft,
    required this.jawRight,
    required this.cheekLeft,
    required this.cheekRight,
    required this.eyeInnerLeft,
    required this.eyeOuterLeft,
    required this.eyeInnerRight,
    required this.eyeOuterRight,
    required this.browHeadLeft,
    required this.browTailLeft,
    required this.browHeadRight,
    required this.browTailRight,
    this.lipInnerTop = Offset.zero,
    this.lipInnerBottom = Offset.zero,
    this.lipInnerLeft = Offset.zero,
    this.lipInnerRight = Offset.zero,
  });

  /// 序列化顺序。改这里等于改 JSON 格式，老文档会读错位——
  /// 所以只允许在**末尾追加**，且 [fromJson] 按长度容错。
  ///
  /// 22 是 v1.3.17 的定长（眼角与眉头眉尾是 v1.3.19 追加的）。旧文档
  /// 只有 22 个点，缺的那 8 个按瞳距推算——**不能因为缺就整条记录作废**：
  /// 用户半年前存的人像编辑记录不该因为升级而丢。
  static const int _legacyPointCount = 22;

  /// 当前完整点数（22 + 眼角 4 + 眉头眉尾 4）。
  static const int _pointCount = 34;

  // —— 眼睛轮廓（MediaPipe FACEMESH_RIGHT_EYE / LEFT_EYE 的点集）——
  //
  // 取整圈而不是固定上睑点：眨眼、微微低头时单个点会飘到睫毛上，
  // 整圈取极值稳得多。
  static const _eyeRingLeft = <int>[
    33, 7, 163, 144, 145, 153, 154, 155, 133, 246, 161, 160, 159, 158, 157, 173,
  ];
  static const _eyeRingRight = <int>[
    263, 249, 390, 373, 374, 380, 381, 382, 362, 466, 388, 387, 386, 385, 384,
    398,
  ];

  // —— 眉毛（FACEMESH_RIGHT_EYEBROW / LEFT_EYEBROW）——
  static const _browLeft = <int>[46, 53, 52, 65, 55, 107, 66, 105, 63, 70];
  static const _browRight = <int>[276, 283, 282, 295, 285, 336, 296, 334, 293, 300];

  // —— 虹膜（468–477，MediaPipe 带虹膜的 478 点版本才有）——
  static const _irisLeft = <int>[468, 469, 470, 471, 472];
  static const _irisRight = <int>[473, 474, 475, 476, 477];

  // —— 嘴唇外缘 ——
  static const _lipOuterTop = <int>[0, 37, 267, 39, 269, 40, 270, 185, 409];
  static const _lipOuterBottom = <int>[17, 84, 314, 181, 405];

  /// 从感知结果提取。缺眼睛或下巴时返回 null——半个脸的地标比没有更糟，
  /// 位移会被「猜出来的」方向拉歪，而且歪得很有说服力。
  static FaceFeatures? from(PortraitAnchor anchor) {
    if (!anchor.hasFace) return null;
    final pts = anchor.facePoints;

    Offset? at(int i) => i < pts.length ? pts[i] : null;

    Offset? avg(List<int> idx) {
      var x = 0.0, y = 0.0, n = 0;
      for (final i in idx) {
        final p = at(i);
        if (p == null) continue;
        x += p.dx;
        y += p.dy;
        n++;
      }
      return n == 0 ? null : Offset(x / n, y / n);
    }

    /// 一组点里按 [score] 取极值。[min] 决定取最小还是最大。
    Offset? pick(List<int> idx, double Function(Offset) score,
        {bool min = true}) {
      Offset? best;
      var bestV = 0.0;
      for (final i in idx) {
        final p = at(i);
        if (p == null) continue;
        final v = score(p);
        if (best == null || (min ? v < bestV : v > bestV)) {
          best = p;
          bestV = v;
        }
      }
      return best;
    }

    // 虹膜中心优先：468/473 是官方给的虹膜中心，五个点平均更抗抖动。
    // 没有虹膜的模型版本（468 点）退回眼环均值。
    final rawL = avg(_irisLeft) ?? avg(_eyeRingLeft);
    final rawR = avg(_irisRight) ?? avg(_eyeRingRight);
    if (rawL == null || rawR == null) return null;
    // 这里开始就是非空 `Offset` 了。用两个新局部变量而不是继续用它俩：
    // 原变量后面还要被交换，一旦被重新赋值，类型提升立刻失效，
    // `pick(...) ?? eyeL` 会退化成 `Offset?`——编译期报的是一堆
    // argument_type_not_assignable，根因却在几行之外的交换。
    var el = rawL;
    var er = rawR;
    // 按画面左右校正一次：索引写反了也不会镜像。
    if (el.dx > er.dx) {
      final t = el;
      el = er;
      er = t;
    }

    final chin = at(FaceIdx.chin) ?? pick(FaceIdx.jawLine, (p) => p.dy, min: false);
    final forehead = at(FaceIdx.foreheadTop);
    if (chin == null || forehead == null) return null;

    final browL = pick(_browLeft, (p) => p.dy) ?? avg(_browLeft);
    final browR = pick(_browRight, (p) => p.dy) ?? avg(_browRight);
    // 眼角：眼环上 x 的两个极值就是内 / 外眼角。取极值而不是写死索引
    // （33 / 133 / 362 / 263）：这是 FaceMesh 的「人的右 / 左眼」，和画面
    // 左右是反的，写反了整只眼会朝外拉，而且只在没镜像的照片上看得出来。
    // 左眼（x 小的那只）的内眼角在 x 大的那一端，右眼相反。
    final eyeInL = pick(_eyeRingLeft, (p) => p.dx, min: false) ?? el;
    final eyeOutL = pick(_eyeRingLeft, (p) => p.dx) ?? el;
    final eyeInR = pick(_eyeRingRight, (p) => p.dx) ?? er;
    final eyeOutR = pick(_eyeRingRight, (p) => p.dx, min: false) ?? er;
    // 眉头 / 眉尾同理：x 靠近中轴的一端是眉头。**必须放在下面那次
    // 空值校验之后**——校验之前 `browL` 还是 `Offset?`。
    final noseTip = at(FaceIdx.noseTip) ?? at(FaceIdx.noseBase);
    final noseRoot = at(168) ?? at(FaceIdx.noseBridge);
    // 鼻翼外缘：129 / 358 是 FACEMESH_NOSE 最外侧的两个点。
    final alaL = at(129) ?? at(98);
    final alaR = at(358) ?? at(327);
    final mouthL = at(FaceIdx.mouthRight); // 61 = 画面左嘴角
    final mouthR = at(FaceIdx.mouthLeft); // 291 = 画面右嘴角
    final jawL = at(172);
    final jawR = at(397);
    final cheekL = at(FaceIdx.cheekLeft);
    final cheekR = at(FaceIdx.cheekRight);
    final lipTop = pick(_lipOuterTop, (p) => p.dy);
    final lipBottom = pick(_lipOuterBottom, (p) => p.dy, min: false);

    if (browL == null ||
        browR == null ||
        noseTip == null ||
        mouthL == null ||
        mouthR == null ||
        jawL == null ||
        jawR == null ||
        cheekL == null ||
        cheekR == null ||
        lipTop == null ||
        lipBottom == null) {
      return null;
    }

    // 眉头（鼻侧端）/ 眉尾（外端）：眉环上 x 的两个极值。放在校验之后
    // 才拿得到非空的 `browL` / `browR`。
    final browHeadL = pick(_browLeft, (p) => p.dx, min: false) ?? browL;
    final browTailL = pick(_browLeft, (p) => p.dx) ?? browL;
    final browHeadR = pick(_browRight, (p) => p.dx) ?? browR;
    final browTailR = pick(_browRight, (p) => p.dx, min: false) ?? browR;

    return FaceFeatures(
      eyeLeft: el,
      eyeRight: er,
      lidTopLeft: pick(_eyeRingLeft, (p) => p.dy) ?? el,
      lidBottomLeft: pick(_eyeRingLeft, (p) => p.dy, min: false) ?? el,
      lidTopRight: pick(_eyeRingRight, (p) => p.dy) ?? er,
      lidBottomRight: pick(_eyeRingRight, (p) => p.dy, min: false) ?? er,
      browLeft: browL,
      browRight: browR,
      noseTip: noseTip,
      noseRoot: noseRoot ?? Offset((browL.dx + browR.dx) / 2, (browL.dy + browR.dy) / 2),
      alaLeft: alaL ?? noseTip,
      alaRight: alaR ?? noseTip,
      mouthLeft: mouthL,
      mouthRight: mouthR,
      lipTop: lipTop,
      lipBottom: lipBottom,
      chin: chin,
      forehead: forehead,
      jawLeft: jawL,
      jawRight: jawR,
      cheekLeft: cheekL,
      cheekRight: cheekR,
      eyeInnerLeft: eyeInL,
      eyeOuterLeft: eyeOutL,
      eyeInnerRight: eyeInR,
      eyeOuterRight: eyeOutR,
      browHeadLeft: browHeadL,
      browTailLeft: browTailL,
      browHeadRight: browHeadR,
      // 内唇四点直接取 MediaPipe 的内唇轮廓端点：13 / 14 是上下唇内缘的
      // 中点，78 / 308 是两个内嘴角。**不要用外唇缘**（0 / 17 / 61 / 291）
      // ——那是唇红外沿，拿它围多边形会把整片嘴唇圈进「口腔」，牙齿美白
      // 会把唇也一起提亮，笑开时能看见一圈发白的唇线。
      lipInnerTop: at(13) ?? lipTop,
      lipInnerBottom: at(14) ?? lipBottom,
      lipInnerLeft: at(78) ?? mouthL,
      lipInnerRight: at(308) ?? mouthR,
      browTailRight: browTailR,
    );
  }

  /// 当前完整点数（22 + 眼角 4 + 眉头眉尾 4 + 内唇 4）。
  ///
  /// 序列化长度必须等于它——少一个点就是某个算子悄悄读到别人的坐标，
  /// 表现是「一拖眉长，眼睛跟着动」。
  static int get pointCount => _pointCount;

  /// 所有点在 JSON 里的固定顺序。
  List<Offset> get _points => [
        eyeLeft,
        eyeRight,
        lidTopLeft,
        lidBottomLeft,
        lidTopRight,
        lidBottomRight,
        browLeft,
        browRight,
        noseTip,
        noseRoot,
        alaLeft,
        alaRight,
        mouthLeft,
        mouthRight,
        lipTop,
        lipBottom,
        chin,
        forehead,
        jawLeft,
        jawRight,
        cheekLeft,
        cheekRight,
        eyeInnerLeft,
        eyeOuterLeft,
        eyeInnerRight,
        eyeOuterRight,
        browHeadLeft,
        browTailLeft,
        browHeadRight,
        browTailRight,
        lipInnerTop,
        lipInnerBottom,
        lipInnerLeft,
        lipInnerRight,
      ];

  /// 五个小数够用：画面归一化下的 1e-5 在 8000px 的成品上不到 0.1 像素，
  /// 而全精度 double 会让这条记录胖三倍。
  static double _q(double v) => (v * 100000).roundToDouble() / 100000;

  Map<String, dynamic> toJson() {
    final p = _points;
    return {
      'v': 1,
      'p': [
        for (final o in p) ...[_q(o.dx), _q(o.dy)],
      ],
    };
  }

  factory FaceFeatures.fromJson(Map<dynamic, dynamic> json) {
    final raw = json['p'];
    if (raw is! List || raw.length < _legacyPointCount * 2) {
      throw const FormatException('face features 点数不足');
    }
    final nums = [for (final v in raw) (v as num).toDouble()];
    Offset at(int i) => Offset(nums[i * 2], nums[i * 2 + 1]);

    final eyeL = at(0);
    final eyeR = at(1);
    final browL = at(6);
    final browR = at(7);
    // 旧文档只有 22 个点。缺的眼角 / 眉端按瞳距推算——**不能因为缺就
    // 整条记录作废**，否则升级之后用户之前存的人像编辑全部失效。
    final span = (eyeR - eyeL).distance;
    Offset opt(int i, Offset fallback) =>
        (i * 2 + 1) < nums.length ? at(i) : fallback;

    return FaceFeatures(
      eyeLeft: eyeL,
      eyeRight: eyeR,
      lidTopLeft: at(2),
      lidBottomLeft: at(3),
      lidTopRight: at(4),
      lidBottomRight: at(5),
      browLeft: browL,
      browRight: browR,
      noseTip: at(8),
      noseRoot: at(9),
      alaLeft: at(10),
      alaRight: at(11),
      mouthLeft: at(12),
      mouthRight: at(13),
      lipTop: at(14),
      lipBottom: at(15),
      chin: at(16),
      forehead: at(17),
      jawLeft: at(18),
      jawRight: at(19),
      cheekLeft: at(20),
      cheekRight: at(21),
      eyeInnerLeft: opt(22, eyeL + Offset(span * 0.24, 0)),
      eyeOuterLeft: opt(23, eyeL - Offset(span * 0.24, 0)),
      eyeInnerRight: opt(24, eyeR - Offset(span * 0.24, 0)),
      eyeOuterRight: opt(25, eyeR + Offset(span * 0.24, 0)),
      browHeadLeft: opt(26, browL + Offset(span * 0.25, 0)),
      browTailLeft: opt(27, browL - Offset(span * 0.45, 0)),
      browHeadRight: opt(28, browR - Offset(span * 0.25, 0)),
      browTailRight: opt(29, browR + Offset(span * 0.45, 0)),
      // 内唇四点：上面那批文档没有（30 点之前）。按上下唇缘与嘴角插值——
      // 比「给个 zero」好：zero 会让牙齿掩码整块落在画面左上角，而插值
      // 出来的多边形至少落在嘴附近，只是边界比真实唇形粗糙一点。
      lipInnerTop: opt(30, Offset.lerp(at(14), at(15), 0.42)!),
      lipInnerBottom: opt(31, Offset.lerp(at(14), at(15), 0.58)!),
      lipInnerLeft: opt(32, Offset.lerp(at(12), at(13), 0.14)!),
      lipInnerRight: opt(33, Offset.lerp(at(12), at(13), 0.86)!),
    );
  }

  /// 中轴 x：用两眼与鼻尖的中点，比「脸框中心」稳——脸框会随侧脸一起偏。
  double get axisX => (eyeLeft.dx + eyeRight.dx + noseTip.dx) / 3;

  /// 瞳距（uv 距离，未按短边归一化）。
  double get eyeSpanUv => (eyeRight - eyeLeft).distance;

  /// 脸高（额顶到下巴，uv）。
  double get faceHeightUv => (chin - forehead).dy.abs();

  /// 几何是否可信：眼睛挤在一起 / 下巴跑到额头上方，都说明点全乱了。
  bool get isValid =>
      eyeSpanUv > 0.004 &&
      faceHeightUv > 0.02 &&
      chin.dy > forehead.dy &&
      (cheekRight.dx - cheekLeft.dx) > eyeSpanUv * 0.8;

  /// 「脸中心」——不是 bbox 中点，而是五官的重心，做区域衰减时用它当原点，
  /// 这样侧脸也能落在正确的一侧。
  Offset get center => Offset(axisX, (forehead.dy + chin.dy) / 2);

  /// 用于缓存比较的指纹。浮点逐项比，不用 hashCode——位移场一旦错位，
  /// 画面上是整张脸歪掉，不是少一点效果。
  bool sameAs(FaceFeatures o) =>
      eyeLeft == o.eyeLeft &&
      eyeRight == o.eyeRight &&
      lidTopLeft == o.lidTopLeft &&
      lidBottomLeft == o.lidBottomLeft &&
      lidTopRight == o.lidTopRight &&
      lidBottomRight == o.lidBottomRight &&
      browLeft == o.browLeft &&
      browRight == o.browRight &&
      noseTip == o.noseTip &&
      noseRoot == o.noseRoot &&
      alaLeft == o.alaLeft &&
      alaRight == o.alaRight &&
      mouthLeft == o.mouthLeft &&
      mouthRight == o.mouthRight &&
      lipTop == o.lipTop &&
      lipBottom == o.lipBottom &&
      chin == o.chin &&
      forehead == o.forehead &&
      jawLeft == o.jawLeft &&
      jawRight == o.jawRight &&
      cheekLeft == o.cheekLeft &&
      cheekRight == o.cheekRight &&
      eyeInnerLeft == o.eyeInnerLeft &&
      eyeOuterLeft == o.eyeOuterLeft &&
      eyeInnerRight == o.eyeInnerRight &&
      eyeOuterRight == o.eyeOuterRight &&
      browHeadLeft == o.browHeadLeft &&
      browTailLeft == o.browTailLeft &&
      browHeadRight == o.browHeadRight &&
      browTailRight == o.browTailRight;

  @override
  bool operator ==(Object other) => other is FaceFeatures && sameAs(other);

  /// 只用四个点算哈希：它们决定整张脸的规模，撞了也不过多比一次 [sameAs]。
  @override
  int get hashCode => Object.hash(eyeLeft, eyeRight, chin, forehead);

  /// 给位移场缓存用的稳定 key：地标 + 画幅比。
  ///
  /// 不用 [hashCode] 是因为缓存错了的代价是「脸歪在上一张照片的位置上」，
  /// 这种错不会崩、不会报，只会让人以为「软件坏了」。
  String signature([double aspect = 0]) {
    final b = StringBuffer(aspect.toStringAsFixed(4));
    for (final p in _points) {
      b.write('|');
      b.write(_q(p.dx));
      b.write(',');
      b.write(_q(p.dy));
    }
    return b.toString();
  }

  /// 脸的包围盒（uv），向外扩 [margin] 倍（相对宽高）。
  ///
  /// 位移场纹理只覆盖这一块——人脸在画面里通常只占两三成，把 256×256
  /// 摊到整幅画面上，一只眼睛只剩三四个像素，大眼会糊成一团。
  (Offset, Offset) rect({double margin = 0.55}) {
    var x0 = forehead.dx, x1 = forehead.dx;
    var y0 = forehead.dy, y1 = forehead.dy;
    for (final p in _points) {
      if (p.dx < x0) x0 = p.dx;
      if (p.dx > x1) x1 = p.dx;
      if (p.dy < y0) y0 = p.dy;
      if (p.dy > y1) y1 = p.dy;
    }
    // 眉毛和颧骨之外还要留出发际线、脖颈、耳前的余量，否则瘦脸在脸缘
    // 突然断掉，那一圈会看到一道「脸上的皮被剪了一刀」的接缝。
    final w = math.max(x1 - x0, 1e-4);
    final h = math.max(y1 - y0, 1e-4);
    final ex = w * margin;
    final ey = h * margin;
    return (
      Offset((x0 - ex).clamp(0.0, 1.0), (y0 - ey).clamp(0.0, 1.0)),
      Offset((x1 + ex).clamp(0.0, 1.0), (y1 + ey).clamp(0.0, 1.0)),
    );
  }

  @override
  String toString() => 'FaceFeatures(eye ${eyeSpanUv.toStringAsFixed(3)}, '
      'h ${faceHeightUv.toStringAsFixed(3)})';
}
