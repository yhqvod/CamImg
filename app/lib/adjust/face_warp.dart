import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Offset;

import 'face_features.dart';

/// 面部整形的几何引擎：**一个采样点，一组强度，一个位移**。
///
/// 为什么不再往着色器里堆椭圆：着色器里每加一个整形参数就要多占几个
/// uniform 槽位，而槽位是硬契约（错一位就是「滑杆在动、画面不动」，
/// 而且 analyze 和测试都不会红）。更麻烦的是「瘦脸」和「瘦鼻」的
/// 衰减区在着色器里只能靠手调系数试着不互相污染，改一个就得把另一个
/// 重看一遍。
///
/// 现在所有算子都在 Dart 里，单位统一是**短边归一化的面部坐标**
/// （原点在脸中心）：
/// - 加一个功能 = 加一个算子，不动着色器、不动槽位契约；
/// - 每个算子都能单独写单测（给点、给量、看位移方向）；
/// - 多个算子按矢量相加，边界天然连续，不需要互相避让。
///
/// 位移的语义与着色器一致：返回值是**采样坐标的偏移**，不是内容位移。
///
/// 着色器拿到偏移之后做的是 `suv = suv + offset` 再取色，所以：
/// **内容位移 = -采样偏移**。这一条是整个文件里最容易写反的地方，写反之后
/// 滑杆照样有反应、画面照样在动，只是方向相反——单测若也按错的约定写，
/// 就会一起绿（v1.3.20 之前的九个纵向算子就是这样）。
///
/// 记忆用的三句话：
/// - 采样点朝眼中心收 ⇒ 眼睛放大（内容被推到四周）；
/// - 采样点朝脸缘外取 ⇒ 脸变窄（内容被拉向中线）；
/// - **内容往上移 ⇒ 采样点朝下（dy > 0）**。
///
/// 下面每个纵向算子都按第三句写：想「内容上提」就 `dy += amt`，想「内容
/// 下压」就 `dy -= amt`。
class FaceWarpGeometry {
  FaceWarpGeometry(this.f, {required this.aspect});

  final FaceFeatures f;

  /// 画面宽 ÷ 高。所有「圆」的判据都靠它：直接用 uv 距离算，横构图下
  /// 眼睛会被判成一个横躺的椭圆。
  final double aspect;

  double get _a => (aspect.isFinite && aspect > 0.01) ? aspect : 1.0;

  // 所有特征点都换成**短边归一化的面部坐标**（原点在脸中心）。
  // 用 late final 串起来：写一次公式，后面每个算子读到的都是算好的值，
  // 没有「忘了初始化某个点」的可能。
  late final Offset _c = f.center;
  late final Offset _eL = _toFace(f.eyeLeft);
  late final Offset _eR = _toFace(f.eyeRight);
  late final Offset _nose = _toFace(f.noseTip);
  late final Offset _noseRoot = _toFace(f.noseRoot);
  late final Offset _alaL = _toFace(f.alaLeft);
  late final Offset _alaR = _toFace(f.alaRight);
  late final Offset _mouthL = _toFace(f.mouthLeft);
  late final Offset _mouthR = _toFace(f.mouthRight);
  late final Offset _lipTop = _toFace(f.lipTop);
  late final Offset _lipBottom = _toFace(f.lipBottom);
  late final Offset _chin = _toFace(f.chin);
  late final Offset _forehead = _toFace(f.forehead);
  late final Offset _jawL = _toFace(f.jawLeft);
  late final Offset _jawR = _toFace(f.jawRight);
  late final Offset _cheekL = _toFace(f.cheekLeft);
  late final Offset _cheekR = _toFace(f.cheekRight);
  late final Offset _browL = _toFace(f.browLeft);
  late final Offset _browR = _toFace(f.browRight);
  late final Offset _lidTopL = _toFace(f.lidTopLeft);
  late final Offset _lidBotL = _toFace(f.lidBottomLeft);
  late final Offset _lidTopR = _toFace(f.lidTopRight);
  late final Offset _lidBotR = _toFace(f.lidBottomRight);
  late final Offset _eyeInL = _toFace(f.eyeInnerLeft);
  late final Offset _eyeOutL = _toFace(f.eyeOuterLeft);
  late final Offset _eyeInR = _toFace(f.eyeInnerRight);
  late final Offset _eyeOutR = _toFace(f.eyeOuterRight);
  late final Offset _browHeadL = _toFace(f.browHeadLeft);
  late final Offset _browTailL = _toFace(f.browTailLeft);
  late final Offset _browHeadR = _toFace(f.browHeadRight);
  late final Offset _browTailR = _toFace(f.browTailRight);

  /// 一只眼要用到的全部点，打包成一条记录。
  ///
  /// [side] 是**画面侧**：-1 = 画面左（x 小的那只），+1 = 画面右。好几项
  /// 眼睛算子需要「往外」这个方向，而「外」在两只眼上是相反的——所以
  /// 每个算子都是写一遍循环两只眼，靠 side 翻转，而不是复制两段代码
  /// （复制的那份迟早会有一边忘了改符号，而且只在半边脸上看得出来）。
  late final List<
      ({
        Offset c,
        Offset inner,
        Offset outer,
        Offset top,
        Offset bottom,
        double side
      })> _eyes = [
    (c: _eL, inner: _eyeInL, outer: _eyeOutL, top: _lidTopL, bottom: _lidBotL, side: -1.0),
    (c: _eR, inner: _eyeInR, outer: _eyeOutR, top: _lidTopR, bottom: _lidBotR, side: 1.0),
  ];

  /// 一条眉要用到的点。`center` 用眉峰（最高点），不是眉头眉尾的中点——
  /// 挑眉的人眉峰靠外，用中点当锚会把粗细做成斜的。
  late final List<({Offset center, Offset head, Offset tail, double side})>
      _brows = [
    (center: _browL, head: _browHeadL, tail: _browTailL, side: -1.0),
    (center: _browR, head: _browHeadR, tail: _browTailR, side: 1.0),
  ];

  /// 瞳距（短边归一化）。五官所有尺度都以它为单位，换脸型不会失真。
  late final double span = math.max((_eR - _eL).distance, 1e-4);

  /// 脸半宽（到颧最宽处）。
  late final double halfW =
      math.max((_cheekR.dx - _cheekL.dx) / 2, span * 0.5);

  /// 脸高（额顶到下巴）。
  late final double fh = math.max(_chin.dy - _forehead.dy, span * 0.6);

  /// 两眼连线的高度。
  late final double eyeY = (_eL.dy + _eR.dy) / 2;

  /// 嘴宽（嘴角到嘴角）。下限取 0.12 个瞳距：侧脸时两个嘴角会靠得很近，
  /// 不设下限的话衰减半径会缩到一两个像素，效果完全消失。
  late final double mouthW =
      math.max((_mouthR.dx - _mouthL.dx).abs(), span * 0.12);

  /// 嘴中心 x 与嘴缝（上下唇之间那条线）的高度。
  late final double mouthCx = (_mouthL.dx + _mouthR.dx) / 2;
  late final double mouthY = (_lipTop.dy + _lipBottom.dy) / 2;

  /// 鼻底（两鼻翼下缘再往下一点）的高度。
  ///
  /// 所有「鼻子到嘴」的分界都用它：中庭的下界、人中的上界、鼻基底的作用区
  /// 中心。写成「鼻子下面两成脸高」会在低头和大笑时整体跑偏。
  late final double noseBottomY = _nose.dy + span * 0.10;

  /// 两眉连线的高度。做「额头」和「脸宽」的纵向分界：眉心比鼻根更靠上，
  /// 用它当界，额头那一段才不会把眉毛一起拉走。
  late final double _browY = (_browL.dy + _browR.dy) / 2;

  Offset _toFace(Offset p) {
    final d = p - _c;
    return _a >= 1 ? Offset(d.dx * _a, d.dy) : Offset(d.dx, d.dy / _a);
  }

  /// 所有会改变几何的参数键。渲染侧据此判断「要不要烘位移场」——
  /// 只调磨皮时不该白白重算一张 256×256 的纹理。
  static const List<String> keys = [
    'slimFace',
    'bigEyes',
    'faceWidth',
    'jawSlim',
    'chinLength',
    'foreheadHeight',
    'cheekbone',
    'eyeDistance',
    'noseSlim',
    'noseLength',
    'lipThick',
    'lipWidth',
    'smile',
    // v1.3.19：眼睛形态八项
    'eyeHeight',
    'eyeWidth',
    'eyeTilt',
    'eyeInnerCorner',
    'eyeOuterCorner',
    'eyeUnderLid',
    'pupilSize',
    'eyePosition',
    // v1.3.19：眉毛五项
    'browThick',
    'browDistance',
    'browTilt',
    'browHeight',
    'browLength',
    // v1.3.20：鼻唇与脸型补充十五项
    'noseBridge',
    'noseTipSize',
    'noseTipHeight',
    'noseBase',
    'lipUpper',
    'lipLower',
    'lipPeak',
    'mouthPosition',
    'philtrum',
    'faceLength',
    'vFace',
    'chinPoint',
    'temples',
    'midFace',
    'foreheadWidth',
    // v1.3.34：双下巴。它和上面三十七项不同——作用区在**下巴以下**，
    // 也就是 `warp_support_test` 那条「谁都不许越到下巴以下」的通用断言
    // 之外。测试里单独给了一条：它必须在下巴以下，但不许超过 0.20 脸高。
    'doubleChin',
  ];

  /// 大眼的幅度系数：值为 100 时采样朝瞳孔收 0.40，内容放大 1/(1-0.40)。
  ///
  /// **必须与 `_displaceFace` 里真正乘上去的那个系数是同一个数**。
  /// 曾经这里是 0.34、渲染那边写死 0.40，于是「一键拉平」把 9% 的差
  /// 补成了 1.21 倍（过度 12%）；而单测是拿这个常量自己算一遍再和自己
  /// 比（`zoom = 1/(1-v/100*bigEyeGain)` 然后断言等于 1+diff），两处
  /// 一起错也一起绿。现在渲染改为引用它，单测另有一条静态守卫盯着
  /// 源码里不许再出现第二个 0.4。
  static const double bigEyeGain = 0.40;

  /// 分侧取值：`<key>` 是基础值（两侧共用），`<key>.L` / `.R` 是单侧覆盖，
  /// 非零时盖过基础值。
  ///
  /// 抽成静态方法是为了让页面那边算「拉平后还差多少」时用**同一套**约定。
  /// 各写一份的结果是提示行和画面各按一套规则理解单侧值，用户点完拉平
  /// 会看到数字和眼睛对不上。
  static double sideValueOf(
      double Function(String) read, String key, double side) {
    final o = read('$key.${side < 0 ? 'L' : 'R'}');
    return o.abs() > 0.002 ? o : read(key);
  }

  /// 把「两只眼的原始开度」和「已写入的大眼值」换算成**当前画面**上的
  /// 开度差（正值 = 画面左侧更大）。
  ///
  /// 提示行必须走这里，不能只看地标：地标是原图的，参数改完地标不动，
  /// 于是「一键拉平」写入 50 之后顶部还写着「右眼比左眼大 21%」——
  /// 用户以为没生效，再点一次就又加一遍。
  static double? openAsymmetry(
      double openL, double openR, double vL, double vR) {
    if (openL < 1e-4 || openR < 1e-4) return null;
    double mag(double v) => 1.0 / (1.0 - (v / 100.0) * bigEyeGain);
    return openL * mag(vL) / (openR * mag(vR)) - 1.0;
  }

  /// 一只眼的「开度」= 上下睑距离 ÷ 内外眼角距离。
  ///
  /// 用比值而不是绝对距离：脸离远、脸偏一侧时两个量同时缩小，比值不变；
  /// 只看高度的话，歪一点头就会判出 20% 的假差异。
  static double eyeOpenness(
      Offset lidTop, Offset lidBottom, Offset inner, Offset outer) {
    final h = (lidTop - lidBottom).distance;
    final w = (inner - outer).distance;
    return w < 1e-6 ? 0 : h / w;
  }

  /// 把「两只眼开度差（相对值，正 = 左侧更大）」换算成大眼滑杆该给的值。
  ///
  /// 推导：值为 v 时内容放大 1/(1 - v/100 × gain)，要让放大倍数等于
  /// 1/(1-ratio) 这种相对差，即放大 d = |ratio| 的比例：
  ///   v = (d / (1 + d)) / gain × 100
  ///
  /// 上限 60：再大就不是「拉平」而是「把眼睛做成另一副形状」。
  static double evenEyesAmount(double ratioDiff) {
    final d = ratioDiff.abs();
    if (d < 0.005) return 0;
    final v = (d / (1 + d)) / bigEyeGain * 100;
    return v.clamp(6.0, 60.0);
  }

  /// 可以分左右单独调的参数：眼睛九项 + 眉形五项。
  ///
  /// 面板据此决定要不要显示「双侧 / 左 / 右」那个三态开关。脸宽、鼻子
  /// 这些没有单侧语义，给它们摆个左右开关只会让人以为能调。
  ///
  /// 存储约定见 `_displaceFace` 里的 `sideValue`：基础值 + `.L` / `.R`
  /// 单侧覆盖。所以这里列的每个键都可以在文档里多出两个后缀键。
  static const List<String> sidedKeys = [
    'bigEyes',
    'eyeHeight',
    'eyeWidth',
    'eyeTilt',
    'eyeInnerCorner',
    'eyeOuterCorner',
    'eyeUnderLid',
    'pupilSize',
    'eyePosition',
    'browThick',
    'browDistance',
    'browTilt',
    'browHeight',
    'browLength',
    // 脸型三项：作用区本来就是「按 q.dx 正负分左右」的椭圆/侧带，
    // 换成单侧覆盖只影响那一侧，不需要新算子（v1.3.48）。
    'slimFace',
    'chinPoint',
    'temples',
  ];

  /// 肩颈四项的分侧覆盖：走着色器对称算子，**不在位移场里**。
  /// 和上面那张表分开，是因为 [anyActive] / [amountsKey] 只关心真正
  /// 会重烘位移场的键；把它们混进去会给每张图白白重算一张纹理。
  static const List<String> bodySidedKeys = [
    'slimNeck',
    'neckLength',
    'swanNeck',
    'rightShoulder',
  ];

  /// 面板侧别开关的真源：位移场十七项 + 肩颈四项。
  static const List<String> uiSidedKeys = [...sidedKeys, ...bodySidedKeys];

  /// 「这组调整里有没有任何一项会动到几何。」
  ///
  /// 单侧覆盖键也参与判断：基础值是 0、只有 `.L` 非零时，几何一样要重算。
  static bool anyActive(double Function(String key) read) {
    for (final k in keys) {
      if (read(k).abs() > 0.01) return true;
    }
    // 只调了单侧时基础值仍是 0：漏这两行，位移场不会被重烘，
    // 表现是「选了左眼拖滑杆，画面一动不动」。
    for (final k in sidedKeys) {
      if (read('$k.L').abs() > 0.01 || read('$k.R').abs() > 0.01) return true;
    }
    return false;
  }

  /// 面部坐标里的位移（uv → 画面 uv）。
  Offset _toUv(Offset d) =>
      _a >= 1 ? Offset(d.dx / _a, d.dy) : Offset(d.dx, d.dy * _a);

  /// 采样点 [p]（画面 uv）的总位移（画面 uv）。
  ///
  /// [read] 用来取参数值（-100..100），渲染侧直接传 `Adjustments.get`。
  Offset displace(Offset p, double Function(String key) read) {
    final d0 = p - _c;
    final q = _a >= 1 ? Offset(d0.dx * _a, d0.dy) : Offset(d0.dx, d0.dy / _a);
    final dq = _displaceFace(q, read);
    if (dq == Offset.zero) return Offset.zero;
    return _toUv(dq);
  }

  Offset _displaceFace(Offset q, double Function(String) read) {
    var dx = 0.0;
    var dy = 0.0;

    // ——— 分侧取值 ———
    //
    // 一只大一只小是真实存在的不对称。共用一个滑杆时用户**没有任何办法**
    // 把它们调成一样大——这正是「分侧」必须存在的原因。
    //
    // 存法：`<key>` 是基础值（两侧共用），`<key>.L` / `<key>.R` 是单侧
    // 覆盖值，非零时盖过基础值。不用「基础值 × 侧向系数」：那样把左眼
    // 调到 80 右眼也会跟着变，等于没分开。也不用「基础值 + 偏移」：面板
    // 上只放得下一根滑杆，绑定到绝对值的滑杆拖起来才是所见即所得。
    //
    // 单侧覆盖写 0 表示「跟随基础值」——0 在五官几何里本来就是恒等，
    // 让「清零」和「取消单侧」共用同一个状态是安全的。
    double sideValue(String key, double side) =>
        FaceWarpGeometry.sideValueOf(read, key, side);

    // ——————————————— 眼睛 ———————————————
    //
    // 大眼：采样点朝瞳孔收 ⇒ 视网膜上成像变大。0.40 是「瞳孔处 1/(1-0.40)
    // ≈ 1.67 倍、眼角处 1.19 倍」——放大集中在虹膜，眼角只被带着走一点。
    //
    // **作用区是椭圆，不是圆**：旧版用 0.80 个瞳距的圆形衰减，真机上把
    // 眉毛内侧、鼻梁两侧、下眼睑以下一大片都带着动了（差异阈值 30 以上
    // 还有 3.6 万像素，包围盒一直伸到鼻翼），观感是「整张脸在轻微膨胀」，
    // 跟「把眼睛弄大」不是一回事。
    //
    // 眼睛是横长的，衰减也该是横长：横向 0.66 个瞳距刚好盖住眼角外一点，
    // 纵向 0.46 个瞳距到眉下就收干净。纵向收得比横向狠，是因为鼻梁就在
    // 两眼正下方——同一片位移一旦落到鼻梁上，鼻子会跟着变宽。
    //
    // **v1.3.32 再收一次：0.66/0.46 → 0.46 ／按眉眼间距封顶。** 换成椭圆
    // 之后复查作用区的 5% 支撑集，仍然从额头（0.05 个脸高）铺到鼻底，
    // 横向两边各越过颧骨 0.15 个脸宽——一只眼的衰减半径有 1.3 个眼宽，
    // 眉毛整个落在半强度区里，拉满时眉骨跟着一起鼓。眼宽只有 0.48 个
    // 瞳距（半宽 0.24），0.46 正好是「眼角外再加半个眼宽」。纵向更直接：
    // **半径不许越过眉毛**，按实测眉眼间距封顶——眉眼只隔几毫米，写死
    // 系数在高眉/低眉的人身上必然翻车。
    //
    // 半径缩了，梯度必须跟着算：位移峰值 0.009 个画面高，最大变化段约
    // 0.3r（r = 0.092 个画面宽），梯度 ≈0.33，仍在 0.45 的条纹门槛之下。
    // 分侧：两侧幅度各算一份。用「共同幅度 × 侧向系数」不行——两眼的
    // 衰减区在中点重叠，同一个系数下两侧会一起缩放；这里每只眼拿自己
    // 的有效值，中点处是两条不同强度的衰减相加，仍是连续过渡。
    final bigEyeL = sideValue('bigEyes', -1.0) / 100.0;
    final bigEyeR = sideValue('bigEyes', 1.0) / 100.0;
    if (bigEyeL.abs() > 0.002 || bigEyeR.abs() > 0.002) {
      final rx = span * 0.46;
      final ry =
          math.min(span * 0.30, math.max(eyeY - _browY, span * 0.08) * 0.90);
      for (final e in _eyes) {
        final v = e.side < 0 ? bigEyeL : bigEyeR;
        if (v.abs() <= 0.002) continue;
        // 系数只在这里出现一次，反向换算（evenEyesAmount）读同一个常量。
        final amt = v * FaceWarpGeometry.bigEyeGain;
        final rel = q - e.c;
        final ax = rel.dx / rx;
        final ay = rel.dy / ry;
        final fall = 1.0 - _smoothstep(0.0, 1.0, math.sqrt(ax * ax + ay * ay));
        if (fall <= 0) continue;
        dx -= rel.dx * fall * amt;
        dy -= rel.dy * fall * amt;
      }
    }

    // 眼距：整只眼连同眼周一起左右平移。与大眼分开是因为「眼睛大」和
    // 「两眼离得远」是两个完全不同的观感，合成一个滑杆就两头都做不好。
    //
    // **作用区必须和眼型一致（v1.3.32）**：原来是「以眼心为圆心、半径
    // 0.62 个瞳距」的圆。瞳距 0.2 时那个圆从眼心往外铺 0.124，左眼的
    // 圆直接盖到鼻梁（x=0.5），往上盖到眉毛、往下盖到鼻尖——拖「眼距」
    // 出来的是「半边脸横向拉长」。改成椭圆（0.46 × 0.24），纵向只在
    // 眼皮上下，横向停在眼尾外半个眼宽，鼻梁上严格为 0。
    final eyeDist = read('eyeDistance') / 100.0;
    if (eyeDist.abs() > 0.002) {
      final amt = eyeDist * span * 0.14;
      for (final e in _eyes) {
        final w = _ellipse(q, e.c, span * 0.46, span * 0.24, 0.20);
        // 正值 = 眼距变宽：左眼（side=-1）内容左移 ⇒ 采样朝右。
        if (w > 0) dx -= e.side * amt * w;
      }
    }

    // ——————————— 眼睛形态（八项，作用区互不重叠）———————————
    //
    // 这八项都落在同一只眼上，区分它们的是**作用区形状**：
    // - 眼高 / 眼睑下至：贴着上、下睑的两条水平椭圆
    // - 眼长 / 内眼角 / 外眼角：落在三个眼角上的小圆
    // - 倾斜 / 眼睛高低：整只眼的仿射（剪切 / 平移）
    // - 眼瞳：最小的一个圆，只覆盖虹膜
    //
    // 和「大眼」的分工：大眼是整只眼各向同性放大（0.8 个瞳距的衰减），
    // 这八项各管一个方向。先放大再拉长眼尾，是化妆里两步不同的动作。
    for (final e in _eyes) {
      // 眼高：上睑上提 + 下睑下压。中间（瞳孔那条线）必须不动——
      // 只提上睑会变成「一直瞪着眼」，只压下睑会变成「累」。
      //
      // 幅度必须**远小于衰减半径**：第一版取 0.10 个瞳距、衰减半高也是
      // 0.10，等于梯度 1——拉满时上睑直接翻下来盖住眼睛，眼白被抹成一道
      // 黑缝。0.034 配 0.13 的软半径，梯度 0.26。
      //
      // v1.3.20 修符号：原来写的是 `dy -=`（内容下移），正负两边都反了，
      // 拖到 100 眼睛反而眯起来。真机实测上睑下移 5px、眼白面积不增反降。
      final eyeH = sideValue('eyeHeight', e.side) / 100.0;
      if (eyeH.abs() > 0.002) {
        final amt = eyeH * span * 0.034;
        final up = _ellipse(q, e.top, span * 0.34, span * 0.11, 0.15);
        final dn = _ellipse(q, e.bottom, span * 0.34, span * 0.11, 0.15);
        if (up > 0) dy += amt * up; // 上睑内容上提 = 采样朝下
        if (dn > 0) dy -= amt * dn; // 下睑内容下压 = 采样朝上
      }

      // 眼长：两个眼角各自往外让。中点不动，所以眼白不会跟着平移。
      // 半径也要收紧：0.16 个瞳距伸到虹膜上，拉长时会把瞳孔横向拖出一道
      // 重影。0.13 刚好停在虹膜外缘。
      final eyeW = sideValue('eyeWidth', e.side) / 100.0;
      if (eyeW.abs() > 0.002) {
        final amt = eyeW * span * 0.030;
        final iw = _ellipse(q, e.inner, span * 0.13, span * 0.09, 0.20);
        final ow = _ellipse(q, e.outer, span * 0.13, span * 0.09, 0.20);
        // 内眼角朝中轴让：左眼是 +x（content），采样取反就是 side*amt。
        if (iw > 0) dx += e.side * amt * iw;
        if (ow > 0) dx -= e.side * amt * ow;
      }

      // 倾斜：以眼中心为轴做纵向剪切。正值 = 外眼角上提。
      // 用剪切而不是「把外眼角往上搬」：搬一个点会把眼角拉成一个尖，
      // 剪切是整只眼一起转，虹膜还是圆的。
      //
      // 幅度 0.075 → 0.095（v1.3.32）：剪切的有效量还要乘「离眼心的
      // 横向距离（以瞳距计）」，眼角处只有 0.24，实测峰值位移 0.0028 个
      // 画面高——1000px 宽的图上 3px，等于没反应。0.095 给到 4px，
      // 眼角位移约半个瞳孔直径，肉眼可辨但仍不会把眼睛扭成三角形。
      final eyeT = sideValue('eyeTilt', e.side) / 100.0;
      if (eyeT.abs() > 0.002) {
        final amt = eyeT * span * 0.095;
        final w = _ellipse(q, e.c, span * 0.46, span * 0.20, 0.30);
        if (w > 0) {
          final v = ((q.dx - e.c.dx) / span * e.side).clamp(-1.2, 1.2);
          dy += amt * v * w;
        }
      }

      // 内眼角：只横向。开内眦是做延长，不是「往下拉」——自己加个纵向
      // 分量会把内眼角压低，出来是「没睡醒」而不是「开了眼角」。
      final eyeIC = sideValue('eyeInnerCorner', e.side) / 100.0;
      if (eyeIC.abs() > 0.002) {
        final amt = eyeIC * span * 0.028;
        final w = _ellipse(q, e.inner, span * 0.15, span * 0.10, 0.20);
        if (w > 0) dx += e.side * amt * w;
      }

      // 外眼角：只动眼尾那三分之一，半径比「眼长」大一半。
      // 两者的区别在作用区宽度，不在幅度：眼长是整只眼对称拉，眼尾是
      // 从瞳孔外侧开始往外带。
      final eyeOC = sideValue('eyeOuterCorner', e.side) / 100.0;
      if (eyeOC.abs() > 0.002) {
        final amt = eyeOC * span * 0.030;
        final w = _ellipse(q, e.outer, span * 0.20, span * 0.12, 0.22);
        if (w > 0) dx -= e.side * amt * w;
      }

      // 眼睑下至：只压下睑。这条是「开眼尾 + 显年轻」的核心动作，
      // 和眼高的下半段重叠是故意的——单独拖它才够力度。
      final underLid = sideValue('eyeUnderLid', e.side) / 100.0;
      if (underLid.abs() > 0.002) {
        final amt = underLid * span * 0.030;
        final w = _ellipse(q, e.bottom, span * 0.30, span * 0.12, 0.25);
        if (w > 0) dy -= amt * w; // 下睑内容下移 = 采样朝上
      }

      // 眼瞳：只放大虹膜，半径 0.11 个瞳距。这块区域比「大眼」小一个
      // 数量级——大眼放大整只眼，眼瞳只换虹膜占眼白的比例。
      final pupil = sideValue('pupilSize', e.side) / 100.0;
      if (pupil.abs() > 0.002) {
        final amt = pupil * 0.22; // 1/(1-0.22) ≈ 1.28 倍
        final rel = q - e.c;
        final fall = 1.0 - _smoothstep(span * 0.05, span * 0.12, rel.distance);
        if (fall > 0) {
          dx -= rel.dx * fall * amt;
          dy -= rel.dy * fall * amt;
        }
      }

      // 眼睛高低：整只眼（含眼睑、眼角）上下平移。正值 = 上移。
      //
      // 纵向半径必须小于「眼睛到眉毛」的距离（0.2 个脸高都不到）：原来
      // 用 0.22 个瞳距，眉毛在作用区内侧，一提眼睛眉毛就跟着动——实测
      // 漏了 0.00096 画幅，眼睛上移、眉毛也上移，看着像「整张脸被剪掉
      // 一截」。0.16 之后眉毛处严格为 0，上睑仍在满强度区内。
      final eyePos = sideValue('eyePosition', e.side) / 100.0;
      if (eyePos.abs() > 0.002) {
        final amt = eyePos * span * 0.055;
        final w = _ellipse(q, e.c, span * 0.38, span * 0.18, 0.30);
        if (w > 0) dy += amt * w; // 正值上移 = 采样朝下
      }
    }

    // ——————————————— 眉毛（五项）———————————————
    //
    // 「眉毛中心」取的是眉峰（最高点）。用眉头眉尾的中点当锚看着更自然，
    // 但挑眉的人眉峰明显靠外，中点会落在眉毛下缘下方——按它做「粗细」
    // 会变成斜着加厚，一边粗一边细。
    for (final b in _brows) {
      // 粗细：以眉峰那条水平线为锚做**纵向拉伸**，不是整体平移。
      // 平移会把整条眉连同上眼皮一起搬走（眉毛和眼皮之间只有几毫米），
      // 拉伸则是上下缘各自往外长，眼皮一动不动。
      final browT = sideValue('browThick', b.side) / 100.0;
      if (browT.abs() > 0.002) {
        final amt = browT * span * 0.030;
        final x0 = math.min(b.head.dx, b.tail.dx) - span * 0.04;
        final x1 = math.max(b.head.dx, b.tail.dx) + span * 0.04;
        final bx = _band(q.dx, x0, x1, span * 0.07);
        final ey = q.dy - b.center.dy;
        final vy = 1.0 - _smoothstep(span * 0.035, span * 0.09, ey.abs());
        final k = bx * vy * (ey.abs() / (span * 0.09)).clamp(0.0, 1.0);
        if (k > 0) dy += (ey < 0 ? 1.0 : -1.0) * amt * k;
      }

      // 眉距：两个眉头各往外让。正值 = 眉距变宽。
      final browD = sideValue('browDistance', b.side) / 100.0;
      if (browD.abs() > 0.002) {
        final amt = browD * span * 0.055;
        final w = _ellipse(q, b.head, span * 0.22, span * 0.12, 0.25);
        if (w > 0) dx += -b.side * amt * w;
      }

      // 倾斜：和眼睛同一套剪切，正值 = 眉尾上提（挑眉）。
      final browTi = sideValue('browTilt', b.side) / 100.0;
      if (browTi.abs() > 0.002) {
        final amt = browTi * span * 0.06;
        final w = _ellipse(q, b.center, span * 0.50, span * 0.16, 0.30);
        if (w > 0) {
          final v = ((q.dx - b.center.dx) / span * b.side).clamp(-1.2, 1.2);
          dy += amt * v * w;
        }
      }

      // 高低：整条眉上下平移。正值 = 上移。
      final browH = sideValue('browHeight', b.side) / 100.0;
      if (browH.abs() > 0.002) {
        final amt = browH * span * 0.045;
        final w = _ellipse(q, b.center, span * 0.48, span * 0.16, 0.30);
        if (w > 0) dy += amt * w; // 正值上移 = 采样朝下
      }

      // 长短：只动眉尾。半径比眉距小，免得连着眉头一起拖。
      // 半径 0.17（v1.3.32，原 0.26）：眉尾到鬓角只有半个眉长，0.26 个
      // 瞳距的圆铺出去正好压在太阳穴的碎发上，拖「眉毛长短」时太阳穴
      // 的头发跟着横移。
      final browLen = sideValue('browLength', b.side) / 100.0;
      if (browLen.abs() > 0.002) {
        final amt = browLen * span * 0.045;
        final w = _ellipse(q, b.tail, span * 0.17, span * 0.10, 0.22);
        if (w > 0) dx += -b.side * amt * w;
      }
    }

    // ——————————————— 脸型 ———————————————
    //
    // **六个侧向算子的外沿一起从 1.6~1.85 收到 1.42~1.50。**
    //
    // `_sideWeight` 的第四、五个参数是「离中线多远开始退、多远退干净」，
    // 单位是**半脸宽**。原来退到 1.75 才归零，意思是位移一直铺到 0.875
    // 个脸宽以外——真机上瘦脸拉满，变化范围从 x120 一直到 x959（画面宽
    // 1080，脸只有 300..780），也就是**头发和背景都被推动了**。换背景、
    // 或者与原图来回对比时，那圈背景在动，用户会立刻发现「这不是只改脸」。
    // 位移场的纹理本来就只覆盖脸的包围盒（外扩 55%），不需要铺这么远。
    //
    // 梯度复核：瘦脸 25px 位移 / (0.44×半脸宽=106px) ≈ 0.24，下颌线
    // 20px/79px ≈ 0.26，都在 0.45 的条纹门槛以下，不会拉花。
    //
    // 瘦脸：只动「嘴角到下巴」这一段的脸缘。起点放在鼻根之上一点，
    // 因为再往上就是颧骨——那里一起收会变成「整颗头被夹扁」。
    final slim = sideValue('slimFace', q.dx < 0 ? -1.0 : 1.0) / 100.0;
    if (slim.abs() > 0.002) {
      final amt = slim * halfW * 0.105;
      final w = _sideWeight(q, halfW, 0.30, 0.76, 0.98, 1.42);
      final band = _band(q.dy, _noseRoot.dy + fh * 0.02, _chin.dy, fh * 0.26);
      final k = amt * w * band;
      if (k != 0) dx += (q.dx < 0 ? -1.0 : 1.0) * k;
    }

    // 脸宽：动颧骨那一带的整条竖带。正值加宽（采样朝内），负值收窄。
    //
    // 系数从 0.085 提到 0.115：原值在 100% 时几乎看不出变化（实测差异像素
    // 9.4 万，但幅度全落在头发阴影里，肉眼读不出来），滑杆因此显得「失灵」。
    final faceW = read('faceWidth') / 100.0;
    if (faceW.abs() > 0.002) {
      final amt = -faceW * halfW * 0.115;
      final w = _sideWeight(q, halfW, 0.32, 0.80, 1.00, 1.45);
      final band = _band(q.dy, _browY - fh * 0.02, _noseRoot.dy + fh * 0.10,
          fh * 0.22);
      final k = amt * w * band;
      if (k != 0) dx += (q.dx < 0 ? -1.0 : 1.0) * k;
    }

    // 下颌线：下颌角往里上方收，做出 V 形。只横向收会变成「脸变瘦但
    // 下颌还是方的」——方脸要消掉的是那个角，不是整条边。
    //
    // 高度直接读两侧下颌角的**真实**位置（172 / 397）：写成「嘴角以下
    // 若干个脸高」会在大笑或低头时整条带子跑偏，而这正是最常拍的两张脸。
    final jaw = read('jawSlim') / 100.0;
    if (jaw.abs() > 0.002) {
      final amtX = jaw * halfW * 0.085;
      final amtY = jaw * fh * 0.030;
      // 横向作用区收紧到脸缘一侧（0.58 起）。原来从 0.42 起，嘴角外侧
      // 那圈皮肤也被内收，看起来像「整张嘴跟着往里缩」；下颌角本身在
      // 0.9 个半脸宽处，收窄之后一点没少。
      final w = _sideWeight(q, halfW, 0.58, 0.98, 1.12, 1.45);
      final jawY = (_jawL.dy + _jawR.dy) / 2;
      final band = _band(q.dy, jawY - fh * 0.24, jawY + fh * 0.12, fh * 0.15);
      final k = w * band;
      if (k != 0) {
        final side = q.dx < 0 ? -1.0 : 1.0;
        dx += side * amtX * k;
        dy += amtY * k; // 内容上提 = 采样朝上
      }
    }

    // 下巴：纵向拉长 / 收短。
    //
    // 作用区的上界必须卡在**下唇之下**。原来用 `_ellipse` 配 `fh * 0.30`
    // 的纵向半径，上界一路覆盖到上唇：实测下巴拉满时下唇被整块拽下去，
    // 嘴形跟着变宽变扁——下巴再长也不该动嘴。
    final chin = read('chinLength') / 100.0;
    if (chin.abs() > 0.002) {
      final amt = chin * fh * 0.055;
      // 渐变段必须**比位移本身长**：原来 soft 取 0.05fh ≈ 27px、位移 30px，
      // 梯度超过 1，下巴那片皮肤纹理被真的拉长一倍，出来的是密集竖条纹
      // （不是采样伪影，放大后能看到毛孔被拉成线）。0.11fh 后梯度降到 0.5。
      final top = _lipBottom.dy + fh * 0.13;
      final band = _band(q.dy, top, _chin.dy + fh * 0.02, fh * 0.11);
      final lat = 1.0 - _smoothstep(halfW * 0.55, halfW * 1.10, q.dx.abs());
      final k = band * lat;
      // 正值 = 拉长 = 内容下移 = 采样朝上（dy < 0）。
      if (k > 0) dy -= amt * k;
    }

    // 额头：眉毛到额顶这一段被拉长，额顶以上再回落到 0。
    //
    // 不能用「整段平移」：眉毛那条线是硬的，平移会在眉上留一道台阶。
    // 权重从眉毛的 0 升到额顶的 1，等于把额头这一段拉伸。
    //
    // 权重必须是 `1 - smoothstep(额顶, 眉毛, y)`：额顶的 y **比眉毛小**，
    // 直接把两个参数按「上小下大」写反而会得到一个在眉毛以下恒为 1 的
    // 阶梯函数——实测下巴处位移 0.032 画幅，比额头本身还大。
    //
    // 但只有这一项还不够：`1 - smoothstep` 在额顶以上**恒为 1**，整片
    // 头顶（一直到画布边缘）都按满强度上移，实测把发际线以上的头发拉成
    // 一片竖向条纹——额头确实变高了，代价是半张照片失真。所以额顶之上
    // 必须再压一道 [cap]，让位移在 0.22 个脸高之内落回零。
    //
    // v1.3.20 修符号：这一项原来写成 `dy -=`，等于把额头**压矮**——
    // 真机实测「+100」发际线往下走了 41px。方向反了之后，上一轮把它当成
    // 「幅度太大」来减小系数是没有用的，问题不在幅度。
    final fore = read('foreheadHeight') / 100.0;
    if (fore.abs() > 0.002) {
      // 0.10 → 0.075（v1.3.20）：符号修正之后，同样的幅度变成了「真拉伸」，
      // 0.10 在 0.21 个脸高的爬升段里算出 0.48 的梯度，额头的皮肤纹理
      // 被拉成竖条纹。0.075 之后梯度 0.36，拉满仍有 20px 的抬升。
      final amt = fore * fh * 0.075;
      final up = 1.0 - _smoothstep(_forehead.dy - fh * 0.05, _browY, q.dy);
      final cap = _smoothstep(_forehead.dy - fh * 0.22, _forehead.dy, q.dy);
      final lat = 1.0 - _smoothstep(halfW * 0.85, halfW * 1.45, q.dx.abs());
      final k = up * cap * lat;
      // 正值 = 额头变高 = 内容上移 = 采样朝下（dy > 0）。
      if (k > 0) dy += amt * k;
    }

    // 颧骨（苹果肌）：颧骨下方那一片往上提。纯几何做不出「饱满」，
    // 但把面中整体上提一点，配上「立体」的高光就已经很像了。
    //
    // 系数从 0.045 提到 0.068：同「脸宽」，100% 时原来只有 25px 上提，
    // 并且被颧骨区的高光吃掉，看着像没反应。
    final cheek = read('cheekbone') / 100.0;
    if (cheek.abs() > 0.002) {
      final amt = cheek * fh * 0.068;
      for (final c in [_cheekL, _cheekR]) {
        final w = _ellipse(
            q, c + Offset(0, fh * 0.06), halfW * 0.34, fh * 0.20, 0.35);
        if (w > 0) dy += amt * w; // 上提 = 采样朝下
      }
    }

    // ——————————— 脸型补充（v1.3.20）———————————
    //
    // 这一批的划分靠**纵向的带**，不靠半径：额头宽在眉以上，中庭在眉到
    // 鼻底，V 脸在嘴到下巴，脸长是眉到下巴的整段。带与带之间靠 soft 段
    // 交叠，所以同时拖「脸长」和「中庭」不会出现一条硬缝。

    // 额头宽：眉毛以上那一片的横向伸缩。正值加宽。
    //
    // 与「脸宽」的分工在纵向：脸宽只管颧骨那一带，额头宽管眉以上——
    // 中庭宽的人真正想改的是额头，而脸宽一动就会连颧骨一起带过去。
    final foreW = read('foreheadWidth') / 100.0;
    if (foreW.abs() > 0.002) {
      final amt = foreW * halfW * 0.040;
      final w = _sideWeight(q, halfW, 0.40, 0.90, 1.05, 1.45);
      final band =
          _band(q.dy, _forehead.dy - fh * 0.02, _browY - fh * 0.03, fh * 0.12);
      final k = w * band;
      if (k != 0) dx -= (q.dx < 0 ? -1.0 : 1.0) * amt * k; // 变宽 = 内容外移
    }

    // 太阳穴：眉尾外侧那块凹进去的地方往外填，只在 0..100。
    //
    // 横向起点压在 0.62 个半脸宽：眼睛在 0.59 左右，再往里就会把眼尾
    // 一起拖出去，出来是「眼睛被拉长」而不是「太阳穴鼓起来」。
    final temple = sideValue('temples', q.dx < 0 ? -1.0 : 1.0) / 100.0;
    if (temple.abs() > 0.002) {
      final amt = temple * halfW * 0.040;
      final w = _sideWeight(q, halfW, 0.62, 1.02, 1.22, 1.50);
      final band = _band(q.dy, _browY - fh * 0.10, _browY, fh * 0.06);
      final k = w * band;
      if (k != 0) dx -= (q.dx < 0 ? -1.0 : 1.0) * amt * k; // 填充 = 内容外移
    }

    // 中庭：眉毛到鼻底这一段纵向伸缩，正值变长（鼻子整体往下走）。
    //
    // 下界必须卡在鼻底：再往下就是人中与嘴唇，那一段归「人中」管。
    // 两个滑杆一起拉时各管一段，不会把嘴一起推下去。
    final mid = read('midFace') / 100.0;
    if (mid.abs() > 0.002) {
      final amt = mid * fh * 0.028;
      final up = _smoothstep(_browY + fh * 0.02, noseBottomY, q.dy);
      final cap = 1.0 - _smoothstep(noseBottomY, noseBottomY + fh * 0.12, q.dy);
      final lat = 1.0 - _smoothstep(halfW * 0.55, halfW * 1.05, q.dx.abs());
      final k = up * cap * lat;
      if (k > 0) dy -= amt * k; // 变长 = 内容下移 = 采样朝上
    }

    // V 脸：嘴角到下巴这条下缘往里收，下颌角略上提。只在 0..100。
    //
    // 与「下颌线」的区别是纵向范围：下颌线只收那个角（下颌角上下各
    // 0.24/0.12 个脸高），V 脸从嘴角一直管到下巴尖。方脸要的是前者，
    // 「整张脸看着大」要的是后者。
    final vface = read('vFace') / 100.0;
    if (vface.abs() > 0.002) {
      final amtX = vface * halfW * 0.055;
      final amtY = vface * fh * 0.012;
      final w = _sideWeight(q, halfW, 0.60, 0.98, 1.12, 1.45);
      final band = _band(q.dy, mouthY, _chin.dy, fh * 0.14);
      final k = w * band;
      if (k != 0) {
        dx += (q.dx < 0 ? -1.0 : 1.0) * amtX * k; // 内收 = 内容朝中线
        dy += amtY * k; // 上提 = 采样朝下
      }
    }

    // 下巴形状：正值变尖（横向收窄下巴尖），负值变圆。
    //
    // 必须乘一个「离中线多远」的因子：只看 `q.dx` 的正负，中线两侧的位移
    // 会在 x=0 处从 +amt 跳到 -amt，下巴正中裂开一条缝。乘以 t 之后位移
    // 在中线上严格为 0，两侧各自往外收——这才是「变尖」的几何。
    final chinP = sideValue('chinPoint', q.dx < 0 ? -1.0 : 1.0) / 100.0;
    if (chinP.abs() > 0.002) {
      final amt = chinP * halfW * 0.072;
      final rx = halfW * 0.34;
      final w = _ellipse(q, _chin, rx, fh * 0.11, 0.20);
      final t = (q.dx.abs() / rx).clamp(0.0, 1.0);
      final k = w * t;
      if (k > 0) dx += (q.dx < 0 ? -1.0 : 1.0) * amt * k;
    }

    // 双下巴：下巴下方的软组织整块往上收。
    //
    // 真人的双下巴是「下巴尖往下三四厘米」的一坨软组织，不是一条线，
    // 所以拿椭圆整块推。上边界卡在下巴尖——再往上就是嘴唇，推了会把
    // 嘴一起带上去；下边界自然衰减到零，脖子以下一动不动。
    //
    // 幅度按**脸高**算而不是脸宽：这块软组织的高度跟脸宽几乎无关，高瘦
    // 的人按脸宽给量会推出「下巴缩进脖子」的效果。
    //
    // 梯度复核：位移 3.2% 脸高、跨度 11% 脸高 ⇒ ≈0.29，远低于 0.45 的
    // 条纹门槛（0.45 起一圈圈同心纹，1.0 起拉花）。
    final chinDouble = read('doubleChin') / 100.0;
    if (chinDouble.abs() > 0.002) {
      final center = Offset(_chin.dx, _chin.dy + fh * 0.055);
      final rx = halfW * 0.78;
      final ry = fh * 0.11;
      final amt = chinDouble * fh * 0.032;
      final w = _ellipse(q, center, rx, ry, 0.22);
      // 侧向再收一刀：椭圆横向铺到 0.78 个半脸宽，那里已经有下颌角与
      // 鬓角头发，不设界会把发丝一起往上拽（瘦脸那次的教训）。
      final lat = 1.0 - _smoothstep(halfW * 0.85, halfW * 1.20, q.dx.abs());
      final k = w * lat;
      if (k > 0) dy += amt * k; // 正值 = 收紧 = 内容上移（采样朝下）
    }

    // 脸长：眉毛以下整段纵向伸缩，正值变长。
    //
    // 上界卡在眉毛：眉以上一起拉就成了「整颗头变长」，发际线会跟着跑。
    // 下界在下巴下方落回零，否则脖子也被拉长——一件修身大衣能看出那个。
    final faceLen = read('faceLength') / 100.0;
    if (faceLen.abs() > 0.002) {
      final amt = faceLen * fh * 0.035;
      final up = _smoothstep(_browY - fh * 0.02, _chin.dy, q.dy);
      final cap = 1.0 - _smoothstep(_chin.dy, _chin.dy + fh * 0.14, q.dy);
      final lat = 1.0 - _smoothstep(halfW * 0.90, halfW * 1.50, q.dx.abs());
      final k = up * cap * lat;
      if (k > 0) dy -= amt * k; // 变长 = 下巴内容下移 = 采样朝上
    }

    // ——————————————— 鼻子 ———————————————
    //
    // 瘦鼻：只收鼻翼，绝不碰鼻梁。判据用「到鼻翼的水平距离」而不是
    // 到中轴的距离——中轴判据会把鼻梁一起收窄，出来是「鼻子变细长」。
    final noseSlim = read('noseSlim') / 100.0;
    if (noseSlim.abs() > 0.002) {
      final amt = noseSlim * span * 0.085;
      final r = span * 0.26;
      for (final ala in [_alaL, _alaR]) {
        final rel = q - ala;
        final fall = 1.0 - _smoothstep(0.0, r, rel.distance);
        if (fall <= 0) continue;
        // 方向按**鼻翼在哪一侧**定，不是按采样点的正负。
        //
        // 用采样点判断的版本在两翼之间会得到两个同号位移：中线处不是
        // 相互抵消而是叠加，整根鼻梁被平移 0.005 画幅——鼻子看起来
        // 「挪了个位置」，而宽度一点没变。
        dx += (ala.dx < 0 ? -1.0 : 1.0) * amt * fall;
      }
    }

    // 鼻长：只拉鼻尖到鼻底这一小段。作用区上界卡在鼻根，否则会把
    // 两眼之间也拉长，变成「鼻子长到额头里」。
    final noseLen = read('noseLength') / 100.0;
    if (noseLen.abs() > 0.002) {
      final amt = noseLen * span * 0.075;
      final band = _band(q.dy, _noseRoot.dy + fh * 0.05, _nose.dy + fh * 0.03,
          span * 0.22);
      final lat = 1.0 - _smoothstep(span * 0.30, span * 0.52, q.dx.abs());
      final k = band * lat;
      if (k > 0) dy -= amt * k; // 正值 = 变长 = 内容下移
    }

    // ——————————— 鼻子补充（v1.3.20）——————————

    // 鼻梁宽：只动鼻背那一条的两侧边，中线与鼻翼都不动。
    //
    // 乘 t（离中线的距离）有两个作用：中线上位移严格为 0（否则正负号在
    // 中线跳变，鼻梁正中会裂开），以及「宽窄」本来就该由两条边往外走
    // 来实现——整条平移只会让鼻子挪位置。
    final bridge = read('noseBridge') / 100.0;
    if (bridge.abs() > 0.002) {
      final amt = bridge * span * 0.045;
      final band =
          _band(q.dy, _noseRoot.dy - span * 0.04, _nose.dy, span * 0.08);
      final lat = 1.0 - _smoothstep(span * 0.08, span * 0.22, q.dx.abs());
      final t = (q.dx.abs() / (span * 0.08)).clamp(0.0, 1.0);
      final k = band * lat * t;
      if (k > 0) dx -= (q.dx < 0 ? -1.0 : 1.0) * amt * k; // 变宽 = 内容外移
    }

    // 鼻头大小：以鼻尖为中心的各向同性缩放，正值变大。
    // 半径 0.13 个瞳距刚好停在鼻翼内侧，再大会把鼻翼一起缩放。
    final tipSize = read('noseTipSize') / 100.0;
    if (tipSize.abs() > 0.002) {
      final amt = tipSize * 0.34;
      final rel = q - _nose;
      final fall = 1.0 - _smoothstep(span * 0.05, span * 0.15, rel.distance);
      if (fall > 0) {
        dx -= rel.dx * fall * amt;
        dy -= rel.dy * fall * amt;
      }
    }

    // 鼻尖高低：鼻头那一小块整体上下移，正值上提。
    final tipH = read('noseTipHeight') / 100.0;
    if (tipH.abs() > 0.002) {
      final amt = tipH * span * 0.048;
      final w = _ellipse(q, _nose, span * 0.22, span * 0.16, 0.25);
      if (w > 0) dy += amt * w; // 上提 = 采样朝下
    }

    // 鼻基底：鼻翼下方往上填。法令纹的起点就在这儿，填起来人显年轻。
    // 单个椭圆（不是左右各一个）：两个会在中线叠加成双倍位移，
    // 鼻小柱被抬得比两翼高，出来是个尖。
    final noseB = read('noseBase') / 100.0;
    if (noseB.abs() > 0.002) {
      final amt = noseB * span * 0.036;
      final c = Offset((_alaL.dx + _alaR.dx) / 2, (_alaL.dy + _alaR.dy) / 2 +
          span * 0.05);
      final w = _ellipse(q, c, span * 0.28, span * 0.14, 0.25);
      if (w > 0) dy += amt * w; // 上提 = 采样朝下
    }

    // ——————————————— 嘴唇 ———————————————
    //
    // 唇厚：上唇上提、下唇下压，唇线本身不动。上下唇之间那条缝是
    // 一个天然的硬边界，权重必须在这里归零，否则牙齿会跟着被拉开。
    final lipThick = read('lipThick') / 100.0;
    if (lipThick.abs() > 0.002) {
      final amt = lipThick * fh * 0.020;
      final up = _ellipse(q, _lipTop, span * 0.34, fh * 0.030, 0.30);
      final down = _ellipse(q, _lipBottom, span * 0.34, fh * 0.030, 0.30);
      if (up > 0) dy += amt * up; // 上唇缘上提 = 采样朝下
      if (down > 0) dy -= amt * down; // 下唇缘下压 = 采样朝上
    }

    // 唇宽：嘴角往外拉。中间不动的做法和唇厚一致。
    final lipW = read('lipWidth') / 100.0;
    if (lipW.abs() > 0.002) {
      final amt = lipW * span * 0.10;
      final r = span * 0.22;
      dx -= amt * (1.0 - _smoothstep(0.0, r, (q - _mouthL).distance));
      dx += amt * (1.0 - _smoothstep(0.0, r, (q - _mouthR).distance));
    }

    // 微笑：嘴角上提 + 微微外放。这是整个「面部重塑」里最容易被一眼
    // 看出假的一项——嘴角一提，人中和法令纹会跟着走，所以作用半径
    // 刻意压到 0.26 个瞳距，只动嘴角那一小块。
    //
    // v1.3.20 修符号：原来整项是反的，拉满之后两个嘴角往下垂（真机对比
    // 一眼就能看出来），等于把「微笑」做成了「撇嘴」。
    final smile = read('smile') / 100.0;
    if (smile.abs() > 0.002) {
      final amtY = smile * fh * 0.030;
      final amtX = smile * span * 0.045;
      final r = span * 0.26;
      final wl = 1.0 - _smoothstep(0.0, r, (q - _mouthL).distance);
      final wr = 1.0 - _smoothstep(0.0, r, (q - _mouthR).distance);
      dy += amtY * wl + amtY * wr; // 内容上提 = 采样朝下
      dx -= amtX * wl;
      dx += amtX * wr;
    }

    // ——————————— 唇形补充（v1.3.20）——————————

    // 上唇厚 / 下唇厚：把「唇厚」拆成两条。
    //
    // 上唇略薄于下唇才是常见审美，合成一条滑杆只能两头都做不好：想加厚
    // 下唇就得连上唇一起加厚，出来是「香肠嘴」。两条各自的范围都比
    // 原来的「唇厚」小一半，同时拉满才等于原来的力度。
    final lipU = read('lipUpper') / 100.0;
    if (lipU.abs() > 0.002) {
      final amt = lipU * fh * 0.016;
      final w = _ellipse(q, _lipTop, span * 0.34, fh * 0.040, 0.20);
      if (w > 0) dy += amt * w; // 上唇缘上提 = 采样朝下
    }
    final lipL = read('lipLower') / 100.0;
    if (lipL.abs() > 0.002) {
      final amt = lipL * fh * 0.016;
      final w = _ellipse(q, _lipBottom, span * 0.30, fh * 0.040, 0.20);
      if (w > 0) dy -= amt * w; // 下唇缘下压 = 采样朝上
    }

    // 唇峰：上唇中间那一点单独抬，做出 M 唇的尖。
    // 半径只有 0.13 个瞳距（半个上唇），够不到嘴角。
    final peak = read('lipPeak') / 100.0;
    if (peak.abs() > 0.002) {
      final amt = peak * fh * 0.020;
      final w = _ellipse(q, _lipTop, span * 0.15, fh * 0.036, 0.15);
      if (w > 0) dy += amt * w;
    }

    // 嘴位置：整张嘴上下移。作用区要包住上下唇，纵向不能再往上吃到鼻子。
    final mouthPos = read('mouthPosition') / 100.0;
    if (mouthPos.abs() > 0.002) {
      final amt = mouthPos * span * 0.045;
      final w = _ellipse(
          q, Offset(mouthCx, mouthY), mouthW * 0.70, span * 0.20, 0.30);
      if (w > 0) dy += amt * w; // 正值上移 = 采样朝下
    }

    // 人中：上唇连同唇缘整体上下移，正值缩短人中。
    //
    // 只动上唇（中心放在唇峰上方 0.05 个瞳距），下唇留在原地——人中长度
    // 由「鼻底到上唇缘」决定，跟下唇没有关系。纵向半径 0.12 个瞳距，
    // 下缘刚好停在下唇之前。
    final phil = read('philtrum') / 100.0;
    if (phil.abs() > 0.002) {
      final amt = phil * span * 0.042;
      final c = Offset(mouthCx, _lipTop.dy - span * 0.05);
      final w = _ellipse(q, c, mouthW * 0.45, span * 0.16, 0.30);
      if (w > 0) dy += amt * w; // 缩短 = 上唇上移 = 采样朝下
    }

    return Offset(dx, dy);
  }

  /// 横向的「脸缘带」权重：中轴附近为 0，脸缘附近到 1，再往外缓慢衰减。
  ///
  /// 衰减段绝不能短。位移的**梯度**才是让碎发变成条纹的原因：如果在
  /// 0.1 个脸宽里从满值掉到 0，脸缘外每一根头发都会被横向拉开一道。
  double _sideWeight(Offset q, double hw, double rise0, double rise1,
      double fall0, double fall1) {
    final t = q.dx.abs() / math.max(hw, 1e-4);
    return _smoothstep(rise0, rise1, t) * (1.0 - _smoothstep(fall0, fall1, t));
  }

  /// 一条 y 带的权重：带内 1，带外按 [soft] 平滑到 0。
  double _band(double y, double a, double b, double soft) {
    final s = math.max(soft, 1e-4);
    return _smoothstep(a - s, a + s, y) * (1.0 - _smoothstep(b - s, b + s, y));
  }

  /// 椭圆软权重：[inner] 以内为 1，到 1.0（即半径处）衰减到 0。
  double _ellipse(Offset q, Offset c, double rx, double ry, double inner) {
    final nx = (q.dx - c.dx) / math.max(rx, 1e-4);
    final ny = (q.dy - c.dy) / math.max(ry, 1e-4);
    final d = math.sqrt(nx * nx + ny * ny);
    return 1.0 - _smoothstep(inner, 1.0, d);
  }

  static double _smoothstep(double e0, double e1, double x) {
    if (e1 <= e0) return x < e0 ? 0.0 : 1.0;
    final t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
  }
}

/// 位移场的栅格化。
///
/// 纹理只覆盖**脸的包围盒**（外扩 55%），而不是整幅画面。人脸在照片里
/// 通常只占两三成，把 256×256 摊到整幅上，一只眼睛只剩三四个像素，
/// 大眼会糊成一团。坐标由 [rectOf] 交给着色器做一次线性映射。
class FaceWarpRaster {
  FaceWarpRaster._();

  /// 纹理边长。256 已经够：位移场本身是低频的，而这里是双线性采样，
  /// 真正的陡变（眼缘、唇线）也只在几个像素内完成。
  static const int dim = 256;

  /// 编码范围，必须与 `shaders/adjust.frag` 里的 `kFaceWarpMax` 一致。
  ///
  /// 0.06 → 0.08（v1.3.19）：眼睛与眉毛那十三项加进来之后，**全部拉满**
  ///（26 个参数同时 100）的极端组合实测到 0.0731，超出 0.06 会被 8 位
  /// 量化钳住——表现是「拖过某一点就没反应」，而且只在各项都开到很大的
  /// 照片上出现。0.08 给极端组合留出余量，量化的台阶从 0.00024 涨到
  /// 0.00031（8000px 成品上 1.9px → 2.5px），位移场本身是低频的，
  /// 双线性插值之后看不出来。
  ///
  /// v1.3.20 复核：41 个参数同时拉满实测 **0.0561**，比 0.0731 还低——
  /// 不是参数变少了，是那一轮把九个纵向算子的符号改正之后，原本同向
  /// 叠加的位移有一部分变成互抵（上睑上提与下睑下压不再同向推同一个
  /// 采样点）。0.08 保持不动，余量 30%。
  static const double maxOffset = 0.08;

  /// 位移场覆盖的 uv 矩形（左, 上, 右, 下）。没有脸时返回 null。
  static (Offset, Offset)? rectOf(FaceFeatures? f) =>
      (f == null || !f.isValid) ? null : f.rect();

  /// 烘一张位移场。没有任何几何参数、或特征不可信时返回 null
  /// （调用方据此把 `uFaceWarpOn` 写 0，着色器退回解析式几何）。
  static Future<ui.Image?> build({
    required FaceFeatures? features,
    required double aspect,
    required double Function(String key) read,
  }) async {
    if (features == null || !features.isValid) return null;
    if (!FaceWarpGeometry.anyActive(read)) return null;

    final rect = features.rect();
    final x0 = rect.$1.dx, y0 = rect.$1.dy;
    final x1 = rect.$2.dx, y1 = rect.$2.dy;
    final rw = x1 - x0;
    final rh = y1 - y0;
    if (rw <= 0.005 || rh <= 0.005) return null;

    // 纹理按矩形的宽高比出图：横长的脸框不该被塞进一个正方形里，
    // 否则眼角方向的位移会被横向拉伸，出来的眼睛是扁的。
    var w = dim;
    var h = dim;
    if (rw >= rh) {
      h = math.max(24, (dim * rh / rw).round());
    } else {
      w = math.max(24, (dim * rw / rh).round());
    }

    final geo = FaceWarpGeometry(features, aspect: aspect);
    final off = Float32List(w * h * 2);
    final weight = Float32List(w * h);

    for (var j = 0; j < h; j++) {
      final v = y0 + rh * (j + 0.5) / h;
      for (var i = 0; i < w; i++) {
        final u = x0 + rw * (i + 0.5) / w;
        final d = geo.displace(Offset(u, v), read);
        if (d == Offset.zero) continue;
        final idx = j * w + i;
        off[idx * 2] = d.dx;
        off[idx * 2 + 1] = d.dy;
        // 权重只用来告诉着色器「这点要不要做」，不做额外淡出——
        // 算子自己已经带了平滑衰减，再乘一层会把效果整体削掉一截。
        weight[idx] = 1.0;
      }
    }

    return _encode(off, weight, w, h);
  }

  /// 位移（-max..max）→ 0..255 居中编码，A 通道标记「这点有没有位移」。
  ///
  /// 与 [OffsetFieldRaster] 同一个约定，但这里是**绝对 uv 位移**而不是
  /// 「相对某个圆心的偏移」——着色器拿到就能直接加，不用再乘半径。
  static Future<ui.Image> _encode(
    Float32List off,
    Float32List weight,
    int w,
    int h,
  ) {
    final pixels = Uint8List(w * h * 4);
    final scale = 127.0 / maxOffset;
    for (var i = 0; i < w * h; i++) {
      final o = i * 4;
      if (weight[i] <= 0.002) {
        // 没位移的像素写「居中 + A=0」，着色器按 A 门控后等价于原样取色。
        pixels[o] = 128;
        pixels[o + 1] = 128;
        pixels[o + 2] = 128;
        pixels[o + 3] = 0;
        continue;
      }
      pixels[o] = (128.0 + off[i * 2].clamp(-maxOffset, maxOffset) * scale)
          .round()
          .clamp(0, 255);
      pixels[o + 1] = (128.0 + off[i * 2 + 1].clamp(-maxOffset, maxOffset) * scale)
          .round()
          .clamp(0, 255);
      pixels[o + 2] = 128;
      pixels[o + 3] = 255;
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      w,
      h,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }
}

/// 位移场的缓存：**拖动滑杆时不该每次重烘一张 256×256**。
///
/// 一张纹理要跑 256×256 个采样点、每个点十三个算子，重算一次几毫秒到
/// 十几毫秒。滑杆拖起来是每秒几十次，不缓存就会把主 isolate 拖住，
/// 表现是「拖动时画面一顿一顿，松手才跟手」。
///
/// 缓存键是「地标 + 13 个几何参数 + 画幅比」，三样里任何一样变了才重建。
/// 只调磨皮、亮度、蒙版都不会命中重建——那些参数根本不参与几何。
class FaceWarpCache {
  ui.Image? _image;
  ui.Rect? _rect;
  String? _key;

  /// 请求序号。`_run` 每次进 resolve 都 +1，用来识别「这次的结果还作不作数」。
  ///
  /// 不能用 `_key` 判断过期：第一次 resolve 时 `_key` 还是 null，会被
  /// 误判成「已经过期」，结果是什么都没缓存上。
  int _run = 0;

  /// 当前可用的位移场；null 表示「没有，着色器请走降级路径」。
  ui.Image? get image => _image;

  /// 位移场覆盖的画面 uv 矩形。
  ui.Rect? get rect => _rect;

  bool get isReady => _image != null && _rect != null;

  /// 按需重建。已经是最新的一份时直接返回，不做任何计算。
  ///
  /// 内部有「期间参数又变了」的保护：推理完发现 key 已经过期就直接丢掉
  /// 这次的产物，不会把一张旧场贴到新参数上。
  Future<void> resolve({
    required FaceFeatures? features,
    required double aspect,
    required double Function(String key) read,
  }) async {
    if (features == null || !features.isValid) {
      clear();
      return;
    }
    final a = (aspect.isFinite && aspect > 0.01) ? aspect : 1.0;
    final key = '${features.signature(a)}#${amountsKey(read)}';
    if (key == _key) return;

    final run = ++_run;
    final img = await FaceWarpRaster.build(
      features: features,
      aspect: a,
      read: read,
    );
    // 烘的过程中又进来一次 resolve：这次的结果已经过期，丢掉。
    if (run != _run) {
      img?.dispose();
      return;
    }
    final old = _image;
    _image = img;
    _rect = img == null ? null : _rectOf(features);
    _key = key;
    old?.dispose();
  }

  void clear() {
    _run++;
    _image?.dispose();
    _image = null;
    _rect = null;
    _key = null;
  }

  static ui.Rect _rectOf(FaceFeatures f) {
    final r = f.rect();
    return ui.Rect.fromLTRB(r.$1.dx, r.$1.dy, r.$2.dx, r.$2.dy);
  }

  /// 参数摘要，缓存命中与否全看它。
  ///
  /// **必须含分侧键**：见函数体内的说明。公开是为了让单测能直接钉住
  /// 「只改单侧时摘要一定不同」——这条断了的表现是「滑杆在动、画面不动」，
  /// 在真机上极难定位到缓存这一层。
  static String amountsKey(double Function(String) read) {
    final b = StringBuffer();
    for (final k in FaceWarpGeometry.keys) {
      b.write(read(k).round());
      b.write(',');
      // 分侧覆盖不在 [FaceWarpGeometry.keys] 里。只算基础值时，切到
      // 「左 / 右」拖滑杆改的是 `bigEyes.L` / `.R`，key 一个字都不变
      // → 缓存命中 → 位移场不重烘 → **滑杆在动、画面一动不动**。
      if (FaceWarpGeometry.sidedKeys.contains(k)) {
        b.write(read('$k.L').round());
        b.write('/');
        b.write(read('$k.R').round());
        b.write(',');
      }
    }
    return b.toString();
  }
}
