import 'package:flutter/material.dart' show IconData, Icons;

import 'adjust_schema.dart';

/// 一键风格档：一套固定的参数值，点一下把整张脸往某个方向推一档。
///
/// **为什么要有这个东西。** 参数已经 147 个，普通用户不会一个个拖。但四档
/// 不能做成「同一个效果的四级强度」——那样它本质上就是一个滑杆，用户点哪
/// 个都差不多，还会怀疑「是不是没生效」。四档的区别必须是**侧重不同**：
///
/// - 原生肌：只做「干净」。皮肤 + 一点点瘦脸大眼，**不碰光影、不碰妆**；
/// - 质感和：皮肤 + 五官小修 + 浅层丰盈。轮廓动一点，**不碰妆**；
/// - 奶油肌：**皮肤最柔、阴影最浅**。靠磨皮 + 四项丰盈把硬阴影填平，
///   中间调提亮（`sculpt` 只给 26——强对比与「奶」正好相反）；
/// - 写真：轮廓 + 妆 + 亮眼牙齿，出片用。
///
/// **只写与默认值不同的键。** 不是为了省行数：`values.length` 就是「这一档
/// 动了几项」，界面提示直接用它（「精致 · 17 项」），用户对「它改了多少」
/// 心里有数，才敢点。
///
/// **不碰身形（`AdjustGroup.body`）。** 身形参数要人体锚点，而一键风格是
/// 「脸」这件事；混进收腰长腿会让一档效果取决于照片里有没有拍到腿。
class BeautyStyle {
  /// 稳定标识，用于提示文案与测试；不进文档，换名字不影响已存工程。
  final String id;

  /// 胶囊上的文字，两字为限（360dp 上四颗两字胶囊刚好一行）。
  final String title;

  final IconData icon;

  /// 应用后的一行提示，说清「这一档到底改了什么」。
  final String tip;

  /// 参数键 → 目标值（有效值空间）。只列非默认项。
  final Map<String, double> values;

  const BeautyStyle({
    required this.id,
    required this.title,
    required this.icon,
    required this.tip,
    required this.values,
  });

  /// 这一档动几项。
  int get count => values.length;
}

/// 四档，按「从轻到重」排：原生肌 → 质感和 → 奶油肌 → 写真。
///
/// 这一版把四个名字换成了人像修图里**约定俗成的那四个词**（v1.3.24）。
/// 原来的「自然 / 精致 / 立体 / 上镜」描述的是**改动程度**——用户读到的是
/// 「轻 / 中 / 中 / 重」，四个词的区别要靠点开对比才知道。四个新词描述的
/// 是**皮肤的质地**，用户见到「奶油肌」三个字就知道大概长什么样，不需要
/// 试。这一条比「名字好听」重要得多：一键档的全部价值就是「不试也知道」。
///
/// 顺序即胶囊顺序。数值都在 8..52 这一段：单项拉到 100 是「演示用」的
/// 极限值（真人脸上会假），一键档必须落在「明显但不像修过」的区间里，
/// 用户点完还能自己往上推。
const List<BeautyStyle> beautyStyles = [
  // ——— 原生肌：不修，只是把脸洗干净 ———
  //
  // 这是唯一一档连 sculpt 都不碰的。磨皮 32 在真机上刚好抹掉毛孔，
  // 但鼻子两侧的阴影、法令纹的转折都还在——「皮肤本来就好」而不是
  // 「脸被修过」。黑眼圈给 22 是因为它和磨皮互相加强：磨皮把眼下的
  // 纹理抹平之后，那道青色反而更显眼。
  BeautyStyle(
    id: 'natural',
    title: '原生肌',
    icon: Icons.eco_outlined,
    tip: '几乎不修，只把皮肤弄干净',
    values: {
      'skinSmooth': 32,
      // 原生肌要「皮肤本来就好」：磨完把毛孔纹理回加回来，不碰低频光影。
      // 明暗平整不写（保持默认 0）：从奶油肌切过来时，切档逻辑会拿
      // 「上一档写过、这一档没写」自动把它复位成 0，写 0 反而多余。
      'skinDetail': 30,
      'skinEven': 28,
      'skinWhiten': 12,
      'skinWarm': -6,
      'darkCircle': 22,
      'slimFace': 10,
      'bigEyes': 8,
      // 祛瑕：「把脸洗干净」本来就该顺手把痘点掉。这一档给得轻，
      // 留着斑与毛孔——原生肌要的是「皮肤好」，不是「皮肤被抹平」。
      'blemish': 40,
      'blemishSpot': 26,
      'blemishShine': 18,
      'blemishVein': 26,
      'blemishTape': 18,
      'redEye': 22,
    },
  ),

  // ——— 质感和：皮肤通透、纹理留着、骨头不动 ———
  //
  // 和原生肌的差别不只是「更重」，而是**开始动五官与丰盈**：眼睛开一点、
  // 下颌线收一点、法令纹压一点。仍然不碰妆——妆是写真档的事。
  // 这里刻意不加 vFace：V 脸是风格化操作，混进「质感和」会让日常自拍
  // 变成网红脸。
  BeautyStyle(
    id: 'refined',
    title: '质感和',
    icon: Icons.auto_fix_high_outlined,
    tip: '皮肤通透 + 五官微调，质感留着',
    values: {
      'skinSmooth': 46,
      // 质感和 = 「纹理留着」：高频回加到接近原图，低频色块压掉两成。
      // 这两项此前四档一个都没设，所以「质感和」只调了磨皮力度，
      // 观感和「原生肌」拉不开——名字说质感，参数里却没有质感。
      'skinDetail': 42,
      'skinLevel': 20,
      'skinEven': 40,
      'skinWhiten': 20,
      'skinWarm': -8,
      'darkCircle': 34,
      'brightEyes': 12,
      'slimFace': 18,
      'jawSlim': 14,
      'bigEyes': 16,
      'eyeHeight': 8,
      'noseSlim': 12,
      'lipThick': 8,
      'smile': 10,
      'cheekbone': 10,
      'foreheadFull': 14,
      'nasolabial': 18,
      'eyeSocket': 10,
      'blemish': 55,
      'blemishSpot': 40,
      'blemishShine': 28,
      'blemishVein': 40,
      'blemishTape': 28,
      'redEye': 34,
    },
  ),

  // ——— 奶油肌：皮肤柔、阴影浅、不通透不行 ———
  //
  // 「奶油」这个观感的两个来源，缺一个就不成立：
  // 1. **皮肤柔滑**——磨皮给到 50，比质感和重一档，毛孔基本不见；
  // 2. **阴影浅**——脸颊、额头、下巴的丰盈一起开，把法令纹与眼下的
  //    凹陷填平。奶油肌不是「亮」，是**没有硬阴影**。
  //
  // 这一档原来是「立体」（唯一一档不瘦脸大眼、只重排明暗）。改成奶油肌
  // 之后 `sculpt` 从 58 压到 26：奶油肌要的是「浅」，不是「强对比」，
  // 58 那种强分区对比会在下颌拉出一条硬边，与「奶」正好相反。
  //
  // **id 保留 `sculpt`。** 它是存档里记的标识，换掉会让老工程的那一档
  // 变成「找不到的档」（`beautyStyleById` 返回 null，标签消失）。
  BeautyStyle(
    id: 'sculpt',
    title: '奶油肌',
    icon: Icons.blur_on,
    tip: '皮肤柔滑 + 阴影填平，没有硬阴影',
    values: {
      'skinSmooth': 50,
      // 奶油肌 = 「柔滑 + 没有硬阴影」：高频压到最细腻（负值），
      // 低频明暗起伏压到四档最高。这一档的「奶」靠这两项落地，
      // 光靠磨皮 50 只会得到一张没有光影的塑料脸。
      'skinDetail': -15,
      'skinLevel': 46,
      'skinEven': 46,
      'skinWhiten': 26,
      'skinWarm': -6,
      'darkCircle': 30,
      'sculpt': 26,
      'cheekbone': 18,
      'foreheadFull': 14,
      'cheekFull': 12,
      'chinFull': 8,
      'nasolabial': 22,
      'eyeSocket': 12,
      'brightEyes': 10,
      'slimFace': 8,
      // 「奶油肌」的前提是没有痘印：脸上有红点时，磨得再柔也不像奶油。
      'blemish': 58,
      'blemishSpot': 46,
      'blemishShine': 38,
      'blemishVein': 46,
      'blemishTape': 34,
      'redEye': 40,
    },
  ),

  // ——— 写真：轮廓 + 妆 + 亮眼牙齿 ———
  //
  // 「写真」的意思是「缩到手机屏幕上一眼能看出来」。手机屏幕小、
  // 距离远，所以轮廓要更硬、妆要更显。现实中这么修是过头的，这正是
  // 这一档存在的意义。
  //
  // 口红给 75 而不是 32：真机上 32 的唇部饱和度只从 0.655 掉到 0.608
  // （口红本身会压 8% 亮度，净效果是「看起来没涂」）。这一项跟位移类
  // 不同——它的混合率是 `w × lip × amt × 0.85`，55 的实际覆盖只有三成，
  // 和「涂了口红」差得远；75 才落在能一眼看出的区间。
  // 腮红同理留在 30 以上——薄薄一层在手机上看不见。
  //
  // lipWidth 给 -8 而不是正数：口红的视觉效果会把嘴唇放大，宽度再
  // 加就变成「香肠嘴」。负值是给「写真妆」收一点边。
  BeautyStyle(
    id: 'glam',
    title: '写真',
    icon: Icons.photo_camera_outlined,
    tip: '轮廓 + 妆 + 亮眼牙齿，适合出片',
    values: {
      'skinSmooth': 54,
      // 写真要「一眼能看出」：高频回加一点保住皮肤真实感（缩到手机上
      // 才不像蜡像），低频轻压即可，立体感交给轮廓与妆。
      'skinDetail': 36,
      'skinLevel': 16,
      'skinEven': 48,
      'skinWhiten': 30,
      'skinWarm': -10,
      'darkCircle': 40,
      'brightEyes': 22,
      'teethWhite': 26,
      'slimFace': 26,
      'jawSlim': 22,
      'vFace': 18,
      'bigEyes': 22,
      'eyeWidth': 8,
      'noseSlim': 16,
      'lipThick': 12,
      'smile': 14,
      'lipWidth': -8,
      'sculpt': 22,
      'nasolabial': 26,
      'blush': 30,
      'lipTint': 75,
      'lipHue': 6,
      'blemish': 62,
      'blemishSpot': 52,
      'blemishShine': 44,
      'blemishVein': 52,
      'blemishTape': 42,
      'redEye': 50,
    },
  ),
];

/// 四档涉及的全部参数键（并集）。
///
/// 切档时用来算「上一档写过、这一档不管」的键——那些必须复位，否则
/// 「自然」里会留着「上镜」的妆。
Set<String> get beautyStyleKeys => {
      for (final s in beautyStyles) ...s.values.keys,
    };

/// 按 id 找一档，找不到返回 null（不抛：存档里的旧 id 不该让页面崩）。
BeautyStyle? beautyStyleById(String id) {
  for (final s in beautyStyles) {
    if (s.id == id) return s;
  }
  return null;
}

/// 这一档写进有效值空间之后，哪些键真的会变。
///
/// 没检测到人脸 / 没有 478 点时，一部分参数是置灰的（着色器按 `uFaceOn`
/// 整组门控）。一键档不该往这些键里写值——面板上会显示「有值但画面不动」，
/// 用户只会得出「这个 App 坏了」。
List<String> styleApplicableKeys(BeautyStyle style, Set<String> disabled) => [
      for (final k in style.values.keys)
        if (!disabled.contains(k)) k,
    ];

/// 校验用：把一档里越界的值夹回参数范围。
///
/// 正常不会用到（表里的值都是手写的），但 [AdjustParam] 的范围以后可能
/// 收窄——收窄之后一键档应该继续能用，而不是写进一个着色器要钳住的值。
double styleValueFor(BeautyStyle style, String key) {
  final p = AdjustSchema.byKey[key]!;
  return style.values[key]!.clamp(p.min, p.max).toDouble();
}
