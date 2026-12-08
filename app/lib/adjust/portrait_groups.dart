import 'package:flutter/material.dart' show IconData, Icons;

import 'adjust_schema.dart';
import 'body_groups.dart';
import 'brow_shape.dart';
import 'skin_tone.dart';
import 'face_warp.dart';

/// 人像分类里的第二层（面部重塑的脸型 / 鼻子 / 嘴唇，或身体塑形的四组）。
///
/// 二级分类是**数据**：加一个子分类只改 [portraitGroups] 这张表，
/// 面板顶部的胶囊行、项行、置灰规则、单测全部自动跟上。
class PortraitSub {
  /// 面板上的文字。
  final String title;

  /// 这一组包含的参数键，**顺序即面板里的项顺序**。
  final List<String> keys;

  /// 二级分类的图标。放在数据里，避免「第 i 个分类配第 i 个图标」那种
  /// 一调顺序就全错位、还不报错的写法。
  final IconData icon;

  const PortraitSub(this.title, this.keys, this.icon);
}

/// 人像工作区里的一个分类。
///
/// 分类是**数据**，不是页面里的 switch：加一项美颜参数只改这里，项行、
/// 底部栏、置灰规则、单测四处自动跟上。参数键必须存在于 [AdjustSchema]
/// 里，且整张表必须把所有 `AdjustGroup.beauty` 参数各覆盖一次——这两条
/// 都有测试盯着。
class PortraitGroup {
  /// 面板与底部栏上显示的名字。
  final String title;

  /// 这一组包含的参数键，**顺序即面板里的项顺序**。
  ///
  /// 为空表示这一组不直接列参数：要么分二级（见 [subs]），要么是
  /// 「人像预设」那种整块给四档的入口（见 [isPreset]）。
  final List<String> keys;

  /// 二级分类。为空时如果 [usesBodyGroups] 成立，就用身形的四组顶上。
  final List<PortraitSub> subs;

  /// 底部栏上的图标。
  ///
  /// 以前是页面里一张 `_kPortraitIcons` 按下标配——分类一改顺序就整体
  /// 错位，而且不报错。图标跟数据放一起就没有这个类问题。
  final IconData icon;

  /// 参数来自 [bodyGroups]（而不是本表的 [subs]）。
  ///
  /// 写成一个布尔而不是「标题是不是身形」：标题是给人看的文案，改文案
  /// 不该悄悄改掉行为。项目里已经有 `_portraitBodyTab` 按标题找分类的
  /// 旧写法，那正是这一轮要消掉的东西。
  final bool usesBodyGroups;

  /// 这一组是「人像预设」：不列参数，整块给四档风格卡片。
  final bool isPreset;

  const PortraitGroup(
    this.title,
    this.keys, {
    this.subs = const [],
    this.icon = Icons.tune,
    this.usesBodyGroups = false,
    this.isPreset = false,
  });

  /// 这一组是二级分类（自己不列参数）。
  bool get isNested => keys.isEmpty && !isPreset;

  /// 二级分类清单。
  ///
  /// 身形那四组定义在 [bodyGroups] 里（它们还带「需要裆线」这类语义，
  /// 不能只搬 keys），所以这里现转一次，而不是在 data 表里复制一遍。
  List<PortraitSub> get subTabs => usesBodyGroups
      ? [for (final g in bodyGroups) PortraitSub(g.title, g.keys, g.icon)]
      : subs;
}

/// 人像分类：**按「要解决什么问题」分**，不按部位分。
///
/// 这是 v1.3.24 改的。之前是「皮肤 / 面部 / 妆容 / 身形 / 环境」五格，
/// 依据是解剖位置——用户要先想「这个痘算皮肤还是算面部」，再去找。
/// 像素蛋糕那一类是反过来问的：**你想解决什么**。有痘 → 祛除瑕疵；
/// 有纹 → 祛纹；皮肤黄 → 肤色；脸大 → 面部重塑 + 瘦脸瘦身。
///
/// 两种分法放一起看，差别不在「谁的名字好听」，而在**读界面的成本**：
/// 任务名是用户脑子里现成的词，部位名要用户先做一次映射。
///
/// 分类顺序照着「一次修人像的走法」排：先看预设（有没有一套现成的），
/// 再修皮（面积最大），再修瑕疵与纹，再动骨相，再补妆，最后处理身材
/// 与背景。这也就是像素蛋糕底部那条横条的排法。
///
/// **有几格现在只有一两项，这是设计如此。** 它的每个分类只装几个「点」，
/// 而不是几根滑杆——「牙齿美化」在它那里也就一张牙。为了凑数把不相关的
/// 项塞进来（比如把口红塞进牙齿），反而毁掉「按问题分」这个唯一的好处。
const List<PortraitGroup> portraitGroups = [
  // ——— 0. 人像预设：四档，一键给一套 ———
  PortraitGroup('人像预设', const [], icon: Icons.auto_awesome, isPreset: true),

  // ——— 1. 皮肤美化：整片处理，不需要任何锚点 ———
  //
  // 顺序是「一键 → 磨皮 → 匀肤 → 美白 → 肤色」：先给总控，再给手法，
  // 最后才是色温。与像素蛋糕「皮肤美化」那一屏的读法一致。
  PortraitGroup('皮肤美化', const [
    'beautyAuto',
    'skinSmooth',
    // 磨皮的两档紧跟在磨皮后面：它们改的是「怎么磨」，不是「磨多少」。
    // 摆到美白后面（按「整片处理」的顺序排）会出现「想调质感得先滑过
    // 三项颜色」这种断层。
    'skinDetail',
    'skinLevel',
    'skinEven',
    // 光泽度（v1.3.34）：排在「明暗平整」之后、「美白」之前——它和
    // 平整是同一类（改质感与受光），美白与色温是另一类（改色）。
    'skinGloss',
    'skinWhiten',
    'skinWarm',
  ], icon: Icons.water_drop_outlined),

  // ——— 2. 祛除瑕疵：一个个「点」，不是一个整体 ———
  //
  // 五项靠瑕疵检测（`lib/adjust/blemish.dart`：DoG 找局部极值 + 连通域
  // 过滤 → 256×256 权重图 → sampler 8）。检测不到东西时它们会置灰并说明
  // 原因，而不是让人拖了半天空调。
  //
  // 检测分两条路，因为「点」和「线」的判据是相反的：
  // - 点（痘 / 斑 / 汗珠）：接近圆形，长宽比 < 3.2，写 R/G/B 三个通道；
  // - 线（红血丝 / 双眼皮贴）：必须细长，长边 ≥ 9、短边 ≤ 7、填充率
  //   ≤ 0.62，沿线条撒一串小点，统一写 A 通道。着色器再按像素自身的
  //   颜色分派：偏红的走去红，偏亮的换成暗邻域。
  //
  // 祛红眼不在这张图里：巩膜泛红是一整片弥漫的色调，缩到分析分辨率后
  // 只剩十来个像素，连一个连通域都凑不出来。它走几何（巩膜椭圆 + 颜色
  // 门控），和「亮眼」同一套模板，所以不依赖任何检测结果。
  PortraitGroup('祛除瑕疵', const [
    'blemish',
    'blemishSpot',
    'blemishShine',
    'blemishVein',
    'blemishTape',
    'redEye',
    // 眼镜反光排在红眼之后：两者都是「眼睛那一块的白／亮」，用户找的时候
    // 也是一个词。区别写在 hint 里（红眼削红，反光削白）。
    // 它**不进** `_blemishKeys`：判据全在着色器里（镜片椭圆 + 很亮无彩），
    // 不依赖瑕疵图，没戴眼镜的图上拖它就该零变化。
    'glassGlare',
    'darkCircle',
    // 眼袋跟着黑眼圈走：两者都是「眼下那一片」，用户找的时候也是一个词。
    // 区别写在 hint 里（黑眼圈提暗处，眼袋压鼓包）。
    'eyeBag',
  ], icon: Icons.healing),

  // ——— 3. 祛纹 ———
  //
  // 三项都是「把一条凹陷的阴影提起来」，手段同属一类。法令纹与眼窝在
  // 像素蛋糕里分在「祛纹」和「丰盈」两处，这里合在一起是因为它们在本
  // 项目的实现里都是**减阴影**（同一套 sculpt 系数），拆开反而是假的。
  PortraitGroup('祛纹', const [
    'nasolabial',
    // —— 第十六批：九条纹 ——
    //
    // 它们排在法令纹后面、眼窝与平面之前：前九项是**同一张纹路图**的
    // 九个区域（检测跑一次），后两项是光影手段。混排会让人以为拖
    // 「抬头纹」时「眼窝丰盈」也跟着动——它们其实毫无关系。
    'foreheadLine',
    'glabellaLine',
    'crowFeet',
    'noseLine',
    'cheekLine',
    'perioralLine',
    'marionetteLine',
    'neckLine',
    'lipLine',
    'eyeSocket',
    'faceFlat',
  ], icon: Icons.leak_remove),

  // ——— 4. 丰盈提拉：只改光影，不动轮廓 ———
  //
  // 和「祛纹」的区别：祛纹是消掉一条线的凹陷，丰盈是让一块面鼓起来。
  // 五个键共用一套光影手段（`sculpt` 按五官分区重打光，其余四项在沟槽
  // 里补光），所以必须放在一起调——分开摆会让用户把其中一项拉到 100
  // 而把另一项拉成 -50，互相抵掉。
  PortraitGroup('丰盈提拉', const [
    'sculpt',
    'cheekbone',
    'foreheadFull',
    'cheekFull',
    'chinFull',
  ], icon: Icons.contrast),

  // ——— 5. 面部重塑：所有「改骨相」的项 ———
  //
  // 24 项要分三层，因为项行一屏只放得下五六个：脸型 11 / 鼻子 6 / 嘴唇 7。
  // 分层依据仍是「从上到下」：先整张脸，再鼻子（脸的中央），再嘴。
  // 眼睛与眉毛单独成了分类（见下），不在这里——它们是脸上最容易被单独
  // 讨论的两处，混进「面部重塑」会让这一格变成 40 项。
  PortraitGroup('面部重塑', const [], subs: [
    PortraitSub('脸型', const [
      'slimFace',
      'faceWidth',
      'faceLength',
      'jawSlim',
      'vFace',
      'chinLength',
      'chinPoint',
      // 双下巴紧跟下巴两项：它是同一块（下巴与下颌），只是改的是下面那坨
      // 软组织而不是骨点。
      'doubleChin',
      'jawLine',
      'temples',
      'midFace',
      'foreheadWidth',
      'foreheadHeight',
    ], Icons.face),
    PortraitSub('鼻子', const [
      'noseSlim',
      'noseBridge',
      'noseLength',
      'noseTipSize',
      'noseTipHeight',
      'noseBase',
    ], Icons.air),
    PortraitSub('嘴唇', const [
      'lipThick',
      'lipUpper',
      'lipLower',
      'lipPeak',
      'lipWidth',
      'mouthPosition',
      'philtrum',
    ], Icons.favorite_border),
  ], icon: Icons.face_retouching_natural),

  // ——— 6. 眼部美化 ———
  //
  // 十一项里十项走位移场（要 478 点），只有亮眼是颜色处理。全放在一格
  // 是因为用户想的是「把眼睛弄好看」，不会先分「这是形状还是亮度」。
  PortraitGroup('眼部美化', const [
    'bigEyes',
    'eyeHeight',
    'eyeWidth',
    'eyeTilt',
    'eyeUnderLid',
    'pupilSize',
    'eyeDistance',
    'eyeInnerCorner',
    'eyeOuterCorner',
    'eyePosition',
    'brightEyes',
    // —— 第十九批：颜色与光学五项 ——
    //
    // 前十一项改形状（位移场），这五项改「眼睛本身的样子」：
    // 眼白、虹膜、褶、眼神光。用户拖的时候不会想「这是几何还是颜色」，
    // 所以仍放一格；但排在后面，因为形状是第一步。
    'eyeWhite',
    'irisFix',
    'doubleLid',
    'catchLight',
    'catchAngle',
  ], icon: Icons.remove_red_eye_outlined),

  // ——— 7. 眉形（几何）———
  //
  // 五项都是「把眉毛搬到别处」，走位移场；眉影 / 眉峰 / 眉粗细 / 眉色
  // 在「美妆」里——那四项是**画颜料**，和搬像素是两回事，这也是上一轮
  // 眉妆四档留下的一条线。
  PortraitGroup('眉形', const [
    'browThick',
    'browDistance',
    'browTilt',
    'browHeight',
    'browLength',
  ], icon: Icons.horizontal_rule),

  // ——— 8. 美妆：在皮肤上「加颜色」的项 ———
  //
  // 十八项要分四层，因为项行一屏只放得下五六个。分法照「上妆的顺序」：
  // 眉 → 眼 → 唇颊 → 特效。这也是化妆师的实际顺序。
  //
  // 为什么不再是平铺一格：第七版只有七项时平铺刚好；补到十七项之后，
  // 横向滚动要滑四次才能看到口红，而口红是这一格用得最多的一项。
  PortraitGroup('美妆', const [], subs: [
    PortraitSub('眉妆', const [
      'browTint',
      'browArch',
      'browWeight',
      'browTone',
    ], Icons.horizontal_rule),
    PortraitSub('眼妆', const [
      'eyeShadow',
      'eyeShadowHue',
      'eyeLiner',
      'lashLine',
      'contactLens',
      'contactHue',
    ], Icons.visibility_outlined),
    PortraitSub('唇颊', const [
      'blush',
      'lipTint',
      'lipHue',
      'lipGloss',
      'aegyoSal',
    ], Icons.favorite_outline),
    PortraitSub('特效', const [
      'contour',
      'freckleArt',
    ], Icons.auto_fix_high_outlined),
  ], icon: Icons.brush_outlined),

  // ——— 8.5 祛妆：反向能力 ———
  //
  // 单独一格而不是塞进「美妆」：加妆与去妆是相反的操作，混在一格会
  // 出现「口红 60 + 唇色减淡 60」这种互相抵消、屏幕上什么都看不出来
  // 的状态，而两根滑杆都在非零位上。
  PortraitGroup('祛妆', const [
    'removeMakeup',
    'removeLip',
    'removeEye',
    'removeBlush',
    'removeBrow',
  ], icon: Icons.format_color_reset_outlined),

  // ——— 9/10. 牙齿与表情：各一项，但都值得一格 ———
  //
  // 之所以不合并成「其它」：这两个词用户会主动找。塞进「面部重塑」
  // 之后没有人会想到去那里找「微笑」。
  PortraitGroup('牙齿美化', const [
    'teethWhite',
    'teethAlign',
    'teethEdge',
    'teethSpot',
  ], icon: Icons.sentiment_satisfied),
  PortraitGroup('表情管理', const [
    'smile',
  ], icon: Icons.emoji_emotions_outlined),

  // ——— 11. 身体塑形：16 项，二级分类来自 bodyGroups ———
  PortraitGroup('身体塑形', const [],
      icon: Icons.accessibility_new, usesBodyGroups: true),

  // ——— 12. 背景环境：靠语义分割的二十一项 ———
  //
  // 名字从「环境」改成「背景环境」，与像素蛋糕的「背景」对齐：这一组
  // 处理的是**人与背景的关系**，头发与衣服虽然附在人身上，手段相同
  // （掩码内的低频处理），放在一起才符合「按手段分组」。
  //
  // 第六版三项平铺还看得过来，补到二十一项必须分四级：背景 / 天空 /
  // 头发 / 衣物。「天空」单列而不是并进「背景」：换背景把整块背景换成
  // 一个色，换天空只在**上方那片蓝灰**里贴天（判据多两条：颜色与高度），
  // 手段不同，混在一页里用户会以为它们是同一根滑杆的两个强度。
  PortraitGroup('背景环境', const [], subs: [
    PortraitSub('背景', const [
      'bgBlur',
      // 「虚化焦点」紧跟其后：模糊量本身是它的一半，分开放会让人以为
      // 那是另一个不相干的效果。
      'bgFocus',
      'bgSwap',
      'bgHue',
      'bgBright',
      'bgShadow',
      'bgEdge',
    ], Icons.landscape_outlined),
    PortraitSub('天空', const [
      'skyAmt',
      'skyTone',
      'skyDepth',
    ], Icons.cloud_outlined),
    PortraitSub('头发', const [
      'hairSmooth',
      'hairPart',
      'hairFull',
      'hairGloss',
      'hairGray',
      'hairTone',
    ], Icons.content_cut),
    PortraitSub('衣物', const [
      'clothSmooth',
      'clothCrease',
      'clothFine',
      'clothSweat',
      'clothEdge',
    ], Icons.checkroom),
  ], icon: Icons.landscape_outlined),
];

/// 眉形四档（原眉 / 平眉 / 挑眉 / 柳叶）该不该画在**当前这一页**。
///
/// 四档写的是 `browTint` / `browArch` / `browWeight` / `browTone` 四个
/// **妆面**参数，所以它们属于美妆里的「眉妆」那一页，不属于眼妆、唇颊、
/// 特效。判据必须是「这一页的参数里有没有四档要写的键」，而不是「这一格
/// 是不是美妆」——v1.3.32 之前正是后者，导致切到眼影、眼线、口红时，
/// 顶上那四颗眉毛选项照样常驻，看着像当前页也在改眉。
///
/// 用数据判还有一个好处：以后美妆加二级页，四档不会自动跟过去。
bool showsBrowShapeRow(PortraitGroup g, int sub) {
  if (!g.isNested) return false;
  final tabs = g.subTabs;
  if (tabs.isEmpty) return false;
  final i = sub.clamp(0, tabs.length - 1);
  return tabs[i].keys.any(browShapeKeys.contains);
}

/// 肤色四档该不该画在**当前这一格**。
///
/// 四档写的是 `skinWhiten` / `skinWarm` / `skinEven` / `skinGloss` 四个
/// **皮肤色感**参数，所以它们属于「皮肤美化」那一格，不属于祛纹、面部
/// 重塑、美妆——那些格子挂上四颗「自然 / 粉白 / 暖白 / 健康」，用户会
/// 以为点它能改脸型。
///
/// 判据用**数据**（这一格的键里有没有四档要写的全部键），不用分类标题：
/// 标题是给人看的文案，改文案不该悄悄改掉行为。眉形四档当年常驻在所有
/// 二级页，就是因为判据写成了「这一格是不是美妆」。
bool showsSkinToneRow(PortraitGroup g) {
  if (g.isNested) return false;
  return g.keys.toSet().containsAll(skinToneKeys);
}

/// 这一组里的参数对象，顺序与 [PortraitGroup.keys] 一致。
///
/// [sub] 只在一级分类是二级结构时才需要传。
List<AdjustParam> portraitParams(int index, {int sub = 0}) {
  final g = portraitGroups[index];
  if (!g.isNested) {
    return [for (final k in g.keys) AdjustSchema.byKey[k]!];
  }
  final tabs = g.subTabs;
  if (tabs.isEmpty) return const [];
  final i = sub.clamp(0, tabs.length - 1);
  return [for (final k in tabs[i].keys) AdjustSchema.byKey[k]!];
}

/// 身形分类在面板上还有一层二级分类，用哪几组。
List<BodyGroup> get portraitBodyGroups => bodyGroups;

/// 只有拿到 478 点地标（`FaceFeatures`）才有效的参数键。
///
/// 十一个「新」几何量走的是位移场，没有地标就烘不出来，只能置灰；
/// 而瘦脸 / 大眼还留着解析式降级路径，所以它们不在这张表里。
Set<String> get portraitFieldOnlyKeys => {
      for (final k in FaceWarpGeometry.keys)
        if (k != 'slimFace' && k != 'bigEyes') k,
    };

/// 身形分类下必须有人体锚点才能用的参数键（腿类）。
Set<String> get portraitLegKeys =>
    {for (final g in bodyGroups) ...g.keys}.where(_needsLegs).toSet();

bool _needsLegs(String key) {
  for (final g in bodyGroups) {
    if (g.needsLegs && g.keys.contains(key)) return true;
  }
  return false;
}

/// 「人像预设」在 [portraitGroups] 里的下标。
int get portraitPresetTab => portraitGroups.indexWhere((g) => g.isPreset);

/// 「身体塑形」在 [portraitGroups] 里的下标。
///
/// 用 [PortraitGroup.usesBodyGroups] 找，不用标题：标题是文案。
int get portraitBodyTab =>
    portraitGroups.indexWhere((g) => g.usesBodyGroups);
