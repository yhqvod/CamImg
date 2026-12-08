import 'package:flutter/painting.dart' show Color, HSLColor, HSVColor;

/// 调整参数所属分组（对应 Lightroom 手机版的编辑工具）。
enum AdjustGroup {
  light,
  color,
  mix,
  effects,
  detail,
  optics,
  calibration,
  beauty,
  body,
}

/// 单个调整参数的定义。
///
/// [min]/[max]/[def] 同时驱动 UI 滑块、JSON 持久化、历史 diff 和 shader uniform，
/// 新增一个参数只需在这里加一行，并在 shader 中同名声明。
///
/// [gradient] 是滑杆轨道的渐变色（Lightroom 的色温 / 色调 / 混色器 / 校准
/// 滑杆都带颜色信息）：左端 = 负向极端，右端 = 正向极端。不带颜色的滑杆
/// （曝光 / 对比度 / 锐化 …）留空，走普通灰轨道。
class AdjustParam {
  final String key;
  final String label;
  final double min;
  final double max;
  final double def;
  final int decimals;
  final AdjustGroup group;
  final String? hint;
  final List<Color>? gradient;

  const AdjustParam(
    this.key,
    this.label,
    this.min,
    this.max,
    this.def, {
    this.decimals = 0,
    required this.group,
    this.hint,
    this.gradient,
  });

  bool get isBipolar => min < 0;
}

/// 混色（HSL）的 8 个颜色分区，与 Lightroom 一致。
class HslBand {
  final String key;
  final String name;
  final int hue;
  final Color color;

  const HslBand(this.key, this.name, this.hue, this.color);
}

const List<HslBand> hslBands = [
  HslBand('Red', '红色', 0, Color(0xFFE2483C)),
  HslBand('Orange', '橙色', 30, Color(0xFFE8873A)),
  HslBand('Yellow', '黄色', 60, Color(0xFFE3C63C)),
  HslBand('Green', '绿色', 120, Color(0xFF54A85A)),
  HslBand('Aqua', '浅绿', 180, Color(0xFF3FAFA8)),
  HslBand('Blue', '蓝色', 225, Color(0xFF3B79D6)),
  HslBand('Purple', '紫色', 270, Color(0xFF9060CC)),
  HslBand('Magenta', '洋红', 315, Color(0xFFCC579B)),
];

/// 混色器「色相」滑杆的轨道渐变：以本色带为中心 ±60° 的色相区间，
/// 与 Lightroom 一致——拖动就是把该色带的颜色沿着这段色环搬移。
List<Color> hueSpectrum(int centerHue) => [
      for (var d = -60; d <= 60; d += 30)
        HSVColor.fromAHSV(1, (centerHue + d) % 360, 0.85, 0.95).toColor(),
    ];

/// 「饱和度」滑杆的轨道渐变：暗灰 → 本色带（负向去饱和、正向加饱和）。
/// 左端统一压到 0.42 亮度：八色的固有色亮度差太大（黄 vs 蓝），
/// 不归一化的话黄色带的左端会发白、跟轨道糊在一起。
List<Color> saturationRamp(Color band) {
  final hsl = HSLColor.fromColor(band);
  return [
    hsl.withSaturation(0.22).withLightness(0.42).toColor(),
    band,
  ];
}

/// 参数总表。**顺序必须与 shaders/adjust.frag 中的 uniform 声明顺序一致**。
class AdjustSchema {
  static const int headerFloats = 2; // uniform vec2 uSize 占 2 个 float 槽

  static final List<AdjustParam> params = [
    // —— 光线 ——
    AdjustParam('exposure', '曝光', -3, 3, 0, decimals: 2, group: AdjustGroup.light, hint: '整体亮度'),
    AdjustParam('contrast', '对比度', -100, 100, 0, group: AdjustGroup.light),
    AdjustParam('highlights', '高光', -100, 100, 0, group: AdjustGroup.light, hint: '找回亮部细节'),
    AdjustParam('shadows', '阴影', -100, 100, 0, group: AdjustGroup.light, hint: '提亮暗部细节'),
    AdjustParam('whites', '白色色阶', -100, 100, 0, group: AdjustGroup.light),
    AdjustParam('blacks', '黑色色阶', -100, 100, 0, group: AdjustGroup.light),

    // —— 颜色 ——
    AdjustParam('temperature', '色温', -100, 100, 0, group: AdjustGroup.color,
        // 左冷右暖，与 Lightroom 的色温滑杆同向（负值加蓝、正值加黄）。
        gradient: [Color(0xFF4A90D9), Color(0xFFE8C95A)]),
    AdjustParam('tint', '色调', -100, 100, 0, group: AdjustGroup.color,
        // 负值加绿、正值加洋红（Adobe 官方方向，与白平衡着色器一致）。
        gradient: [Color(0xFF6AB04C), Color(0xFFCC579B)]),
    AdjustParam('vibrance', '自然饱和度', -100, 100, 0, group: AdjustGroup.color),
    AdjustParam('saturation', '饱和度', -100, 100, 0, group: AdjustGroup.color),
    AdjustParam('gradeHueH', '高光色相', 0, 360, 0, group: AdjustGroup.color, hint: '颜色分级'),
    AdjustParam('gradeSatH', '高光浓度', 0, 100, 0, group: AdjustGroup.color),
    AdjustParam('gradeHueS', '阴影色相', 0, 360, 0, group: AdjustGroup.color),
    AdjustParam('gradeSatS', '阴影浓度', 0, 100, 0, group: AdjustGroup.color),
    AdjustParam('gradeBalance', '色彩平衡', -100, 100, 0, group: AdjustGroup.color),

    // —— 混色：8 色 × 色相/饱和度/明亮度 ——
    // **顺序即着色器 uniform 槽位契约**：先 8 个色相、再 8 个饱和度、
    // 再 8 个明亮度，绝不能改成按色带分组（hslRedH/hslRedS/hslRedL）。
    for (final b in hslBands)
      AdjustParam('hsl${b.key}H', '${b.name} 色相', -100, 100, 0,
          group: AdjustGroup.mix, gradient: hueSpectrum(b.hue)),
    for (final b in hslBands)
      AdjustParam('hsl${b.key}S', '${b.name} 饱和度', -100, 100, 0,
          group: AdjustGroup.mix, gradient: saturationRamp(b.color)),
    for (final b in hslBands)
      AdjustParam('hsl${b.key}L', '${b.name} 明亮度', -100, 100, 0,
          group: AdjustGroup.mix,
          gradient: [Color(0xFF1C1C1C), Color(0xFFF2F2F2)]),

    // —— 效果 ——
    AdjustParam('texture', '纹理', -100, 100, 0, group: AdjustGroup.effects, hint: '细部层次'),
    AdjustParam('clarity', '清晰度', -100, 100, 0, group: AdjustGroup.effects, hint: '中间调对比'),
    AdjustParam('dehaze', '去朦胧', -100, 100, 0, group: AdjustGroup.effects),
    AdjustParam('vignette', '晕影', -100, 100, 0, group: AdjustGroup.effects),
    AdjustParam('vignetteFeather', '羽化', 0, 100, 50, group: AdjustGroup.effects),
    AdjustParam('grain', '颗粒', 0, 100, 0, group: AdjustGroup.effects),
    AdjustParam('grainSize', '颗粒大小', 0, 100, 50, group: AdjustGroup.effects),

    // —— 细节 ——
    AdjustParam('sharpen', '锐化', 0, 100, 0, group: AdjustGroup.detail),
    AdjustParam('noiseReduction', '降噪', 0, 100, 0, group: AdjustGroup.detail),
    AdjustParam('colorNoise', '彩色降噪', 0, 100, 0, group: AdjustGroup.detail),

    // —— 光学 ——
    AdjustParam('chromatic', '去除色差', 0, 100, 0, group: AdjustGroup.optics),
    AdjustParam('lensVignette', '镜头暗角', -100, 100, 0, group: AdjustGroup.optics),

    // —— 尾段扩展参数（142 起）——
    // 这些是后来补进来的 Lightroom 面板参数。它们**不能**插进上面 51 个
    // 参数中间：53..141 全部被 3D LUT 配置、蒙版、亮度范围写死了，挪一位
    // 就会让所有老 sidecar 的预设/蒙版整体错位。所以统一挂在着色器末尾。
    // 默认值一律取「恒等变换」——不调时着色器输出与旧版逐像素一致。
    // 颜色分级：中间调与亮度（XMP 的 ColorGrade* / SplitToning*）
    AdjustParam('gradeHueM', '中间调色相', 0, 360, 0, group: AdjustGroup.color, hint: '颜色分级'),
    AdjustParam('gradeSatM', '中间调浓度', 0, 100, 0, group: AdjustGroup.color),
    AdjustParam('gradeLumH', '高光亮度', -100, 100, 0, group: AdjustGroup.color),
    AdjustParam('gradeLumS', '阴影亮度', -100, 100, 0, group: AdjustGroup.color),
    // 效果：颗粒频率
    AdjustParam('grainFrequency', '颗粒频率', 0, 100, 50, group: AdjustGroup.effects),
    // 细节：锐化与彩色降噪的次级参数
    AdjustParam('sharpenRadius', '锐化半径', 0.5, 3, 1, decimals: 1, group: AdjustGroup.detail),
    AdjustParam('sharpenDetail', '锐化细节', 0, 100, 0, group: AdjustGroup.detail),
    AdjustParam('sharpenMasking', '锐化蒙版', 0, 100, 0, group: AdjustGroup.detail),
    AdjustParam('colorNoiseDetail', '降噪细节', 0, 100, 0, group: AdjustGroup.detail),
    AdjustParam('colorNoiseSmooth', '降噪平滑度', 0, 100, 0, group: AdjustGroup.detail),
    // 校准：相机原色（Lightroom 的「校准」面板）。
    // 轨道渐变与 Lightroom 一致：色相滑杆走该原色 ±60° 的色相区间，
    // 饱和度滑杆走暗灰 → 原色；阴影色调左绿右洋红（Adobe 官方方向：
    // 负值加绿、正值加洋红，与「色调」滑杆同向）。
    AdjustParam('calRedHue', '红原色 色相', -100, 100, 0,
        group: AdjustGroup.calibration, gradient: hueSpectrum(0)),
    AdjustParam('calRedSat', '红原色 饱和度', -100, 100, 0,
        group: AdjustGroup.calibration,
        gradient: saturationRamp(const Color(0xFFE2483C))),
    AdjustParam('calGreenHue', '绿原色 色相', -100, 100, 0,
        group: AdjustGroup.calibration, gradient: hueSpectrum(120)),
    AdjustParam('calGreenSat', '绿原色 饱和度', -100, 100, 0,
        group: AdjustGroup.calibration,
        gradient: saturationRamp(const Color(0xFF54A85A))),
    AdjustParam('calBlueHue', '蓝原色 色相', -100, 100, 0,
        group: AdjustGroup.calibration, gradient: hueSpectrum(225)),
    AdjustParam('calBlueSat', '蓝原色 饱和度', -100, 100, 0,
        group: AdjustGroup.calibration,
        gradient: saturationRamp(const Color(0xFF3B79D6))),
    AdjustParam('calShadowTint', '阴影色调', -100, 100, 0,
        group: AdjustGroup.calibration,
        hint: '负偏绿 / 正偏洋红',
        gradient: [Color(0xFF6AB04C), Color(0xFFCC579B)]),

    // —— 第二批（179 起）——
    AdjustParam(
      'lensDistort',
      '镜头畸变',
      -100,
      100,
      0,
      group: AdjustGroup.optics,
      hint: '负值拉直桶形（广角），正值拉直枕形（长焦）',
    ),

    // —— 第三批（180 起）：人像美颜 ——
    //
    // 四项全部只作用于**肤色区域**（着色器里按 R>G>B、饱和度、亮度三重
    // 门限算权重），所以拉到满值也不会把背景一起磨平。
    //
    // 默认值一律 0 = 恒等变换：没开美颜的照片与旧版逐像素一致。
    // 顺序即槽位：180 auto / 181 smooth / 182 even / 183 whiten。
    AdjustParam(
      'beautyAuto',
      '一键美颜',
      0,
      100,
      0,
      group: AdjustGroup.beauty,
      hint: '磨皮 + 匀肤 + 美白，按标准比例一次给足',
    ),
    AdjustParam('skinSmooth', '磨皮', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '保边平滑，保留五官轮廓'),
    AdjustParam('skinEven', '匀肤', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '只压彩色噪点与肤色不均，不动明暗'),
    AdjustParam('skinWhiten', '美白', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '提亮肤色并轻微去黄'),

    // —— 第二期：需要人脸锚点的五官与气色（槽位 184..191）——
    //
    // 这八个都以 EditDoc.face 为圆心定位。没定位人脸时它们整体不生效
    // （着色器按 uFaceOn 门控），所以「没检测到脸」不会变成一场灾难。
    AdjustParam('slimFace', '瘦脸', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '下颌两侧往中线收，脸型不变形'),
    AdjustParam('bigEyes', '大眼', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '以瞳孔为中心放大，眼白不糊'),
    AdjustParam('brightEyes', '亮眼', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '提亮眼白并压掉血丝，瞳孔保持深'),
    AdjustParam('darkCircle', '黑眼圈', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '只提亮眼下那一片阴影'),
    AdjustParam('teethWhite', '牙齿', 0, 100, 0,
        group: AdjustGroup.beauty,
        hint: '只认上下唇之间的牙列（有掩码时不碰唇红与牙龈）'),
    AdjustParam('blush', '红润', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '两颊加血色，只吃肤色'),
    AdjustParam('sculpt', '立体', 0, 100, 0,
        group: AdjustGroup.beauty,
        hint: '按五官分区重打光：额头鼻梁提亮，鼻侧下颌收阴影'),
    AdjustParam('skinWarm', '肤色', -100, 100, 0,
        group: AdjustGroup.beauty,
        hint: '负值偏冷（去黄），正值偏暖（血色）'),

    // —— 第三期：唇色（槽位 192..193）——
    //
    // 两项都落在嘴部椭圆里，且只在「有颜色 + 不是牙齿」的像素上生效，
    // 所以拉满也不会在笑开的牙上留一道红边。
    // 色号用连续滑杆而不是色卡：色卡选完就不能微调了，而且每加一个颜色
    // 就要多一个 uniform 槽位（槽位是硬契约，不能乱花）。
    AdjustParam('lipTint', '口红', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '只染唇部，不碰牙齿与皮肤'),
    AdjustParam('lipHue', '色号', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '负值偏莓紫，正值偏橘红'),

    // —— 身体美型（槽位 194..209）——
    //
    // 全部按「身形锚点」算：原生侧估背景色 → 前景掩码 → 逐行左右边界，
    // 从宽度曲线认肩（骤宽）/ 腰（最窄）/ 臀（次宽），从「中轴出现缺口」
    // 认裆线。拿不到锚点时整组不生效（`uBodyOn` 门控），面板会置灰。
    //
    // 与像素蛋糕的差别：它跑 3D 骨骼点模型，我们只有轮廓。所以
    // 「丰胸 / 提胸 / 美臀」这种**要部位级位置**的没做——位置猜错不是
    // 「不自然」，是直接坏片。
    AdjustParam('bodyAuto', '塑形', -100, 100, 0,
        group: AdjustGroup.body,
        hint: '左丰满、右纤细，整个人沿中轴收放'),
    AdjustParam('waistLength', '腰部长度', -100, 100, 0,
        group: AdjustGroup.body,
        hint: '负值缩短、正值拉长腰段（不是瘦腰）'),
    AdjustParam('slimNeck', '瘦脖子', 0, 100, 0,
        group: AdjustGroup.body, hint: '脖子两侧往中间收'),
    AdjustParam('neckLength', '脖子长度', -100, 100, 0,
        group: AdjustGroup.body, hint: '负值缩短、正值拉长颈段'),
    AdjustParam('swanNeck', '天鹅颈', 0, 100, 0,
        group: AdjustGroup.body, hint: '斜方肌往下压，颈肩线拉出弧度'),
    AdjustParam('rightShoulder', '直角肩', 0, 100, 0,
        group: AdjustGroup.body, hint: '肩头往上提、外侧收平'),
    AdjustParam('shoulderWidth', '肩宽', -100, 100, 0,
        group: AdjustGroup.body, hint: '负值收窄、正值拓宽'),
    AdjustParam('smallHead', '小头', 0, 100, 0,
        group: AdjustGroup.body, hint: '整体缩小头部（含头发）'),
    AdjustParam('slimWaist', '瘦腰', 0, 100, 0,
        group: AdjustGroup.body, hint: '腰线两侧往中线收'),
    AdjustParam('slimArm', '瘦手臂', 0, 100, 0,
        group: AdjustGroup.body, hint: '上臂外缘往内收，不动腰'),
    AdjustParam('slimThigh', '瘦大腿', 0, 100, 0,
        group: AdjustGroup.body, hint: '裆线到膝线之间收窄'),
    AdjustParam('slimShank', '瘦小腿', 0, 100, 0,
        group: AdjustGroup.body, hint: '膝线到脚踝之间收窄'),
    AdjustParam('lengthenLeg', '长腿', 0, 100, 0,
        group: AdjustGroup.body, hint: '裆线以下纵向拉伸，最多 1.25 倍'),
    AdjustParam('legThigh', '大腿', -100, 100, 0,
        group: AdjustGroup.body, hint: '长腿里大腿分到的比例'),
    AdjustParam('legShank', '小腿', -100, 100, 0,
        group: AdjustGroup.body, hint: '长腿里小腿分到的比例'),
    AdjustParam('heighten', '增高', 0, 100, 0,
        group: AdjustGroup.body, hint: '整个人纵向拉长，脚底不动'),

    // —— 第四期：面部重塑（槽位 210..220）——
    //
    // 这一批**不在着色器里算**。它们全部交给 `face_warp.dart`，由 478 点
    // 算出一张位移场纹理，着色器只做「按场取样」一件事。
    //
    // 理由很实际：着色器里每加一个整形参数就要多占几个 uniform，而槽位
    // 是硬契约——错一位的表现是「滑杆在动、画面不动」，analyze 和测试
    // 都不会红。十一个参数各要三到五个控制点，硬塞进去必然撞车。改成
    // 位移场之后，加一项只是 Dart 里多一个算子，着色器一行都不用改。
    //
    // 老的两项（瘦脸 / 大眼）由同一张位移场接管，但着色器里保留了原来的
    // 解析式实现作为降级路径（拿不到 478 点时仍有效果）。
    AdjustParam('faceWidth', '脸宽', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '负值收窄颧骨，正值加宽'),
    AdjustParam('jawSlim', '下颌线', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '下颌角往内上方收，收出 V 形'),
    AdjustParam('chinLength', '下巴', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '负值收短、正值拉长'),
    AdjustParam('foreheadHeight', '额头', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '额头高度，眉毛以下不动'),
    AdjustParam('cheekbone', '苹果肌', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '面中往上提，配「立体」更自然'),
    AdjustParam('eyeDistance', '眼距', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '负值拉近、正值拉远两眼'),
    AdjustParam('noseSlim', '瘦鼻', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '只收鼻翼，鼻梁不动'),
    AdjustParam('noseLength', '鼻长', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '只拉鼻尖到鼻底这一段'),
    AdjustParam('lipThick', '唇厚', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '上唇上提、下唇下压'),
    AdjustParam('lipWidth', '唇宽', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '嘴角往外拉，唇中不动'),
    AdjustParam('smile', '微笑', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '嘴角上提，不动苹果肌'),

    // —— 第八批（221..223）：按分割掩码生效的区域效果 ——
    //
    // 这三项都不需要新的几何：语义分割图（sampler 7）已经知道每一像素
    // 是皮肤 / 头发 / 衣服 / 背景，剩下的只是「在指定通道里做低频处理」。
    //
    // 只在**拿得到掩码**时生效（`uSegOn = 1`）。拿不到就整组置灰——
    // 背景虚化没有背景掩码就是整幅模糊，衣服平整没有衣服掩码就是整幅磨皮，
    // 那是坏片而不是「效果不明显」。
    AdjustParam('bgBlur', '背景虚化', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '只糊背景，人物边缘保持清晰'),
    AdjustParam('hairSmooth', '头发柔顺', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '压掉发丝碎光，保留头发走向'),
    AdjustParam('clothSmooth', '衣服平整', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '压平衣服上的褶皱与汗渍，保留花纹'),

    // —— 眼睛形态（八项）——
    //
    // 和大眼的分工：大眼是整只眼各向同性放大，这八项各管一个方向。
    // 化妆的顺序就是「先放大、再拉眼尾、再压眼睑」，所以全部分开成滑杆，
    // 合成一个「眼睛」总控反而做不出想要的形状。
    AdjustParam('eyeHeight', '眼睛高度', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '上睑上提 + 下睑下压，中间瞳孔线不动'),
    AdjustParam('eyeWidth', '眼睛长度', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '两个眼角各自往外让，眼白不跟着平移'),
    AdjustParam('eyeTilt', '眼睛倾斜', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '正值外眼角上提（上扬），负值下垂'),
    AdjustParam('eyeInnerCorner', '内眼角', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '正值开内眦，负值收窄'),
    AdjustParam('eyeOuterCorner', '外眼角', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '延长眼尾那三分之一'),
    AdjustParam('eyeUnderLid', '眼睑下至', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '只压下睑，显眼睛大而年轻'),
    AdjustParam('pupilSize', '眼瞳大小', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '只放大虹膜，换的是眼白比例'),
    AdjustParam('eyePosition', '眼睛高低', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '整只眼上下移，正值上移'),

    // —— 眉毛（五项）——
    //
    // 眉眼是一家：只做眼睛不做眉毛，出来的脸会「眼睛很精致、眉毛很粗」。
    // 中心锚点取眉峰而不是眉头眉尾的中点，避免挑眉的人越调越斜。
    AdjustParam('browThick', '眉毛粗细', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '上下缘各自往外长，眼皮不动'),
    AdjustParam('browDistance', '眉距', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '正值眉距变宽'),
    AdjustParam('browTilt', '眉毛倾斜', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '正值眉尾上提（挑眉）'),
    AdjustParam('browHeight', '眉毛高低', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '整条眉上下移，正值上移'),
    AdjustParam('browLength', '眉毛长短', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '只动眉尾，眉头不动'),

    // —— 鼻唇与脸型补充（第七期，v1.3.20）——
    //
    // 这一批和眉眼那十三项是同一个模板：几何全在 `face_warp.dart` 里，
    // 着色器只多出十五个**占位** uniform。参数表顺序 = 声明顺序 = 槽位，
    // 所以只能往后追加，不能插到中间。
    //
    // 计划里列了约二十项，落地时砍掉五项与既有滑杆语义重复的：
    // 「鼻翼宽」就是瘦鼻、「下庭」就是下巴、「嘴角外放」就是唇宽、
    // 「颧骨宽」就是脸宽、「小脸」就是身形里的小头。同一个效果有两个
    // 滑杆，用户不知道该拖哪个，而且两个一起拖会互相打架。
    AdjustParam('noseBridge', '鼻梁宽', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '负值收窄鼻梁，正值加宽，不碰鼻翼'),
    AdjustParam('noseTipSize', '鼻头大小', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '只缩鼻头那一小块，鼻梁不动'),
    AdjustParam('noseTipHeight', '鼻尖高低', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '正值上提鼻尖'),
    AdjustParam('noseBase', '鼻基底', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '鼻翼下方往上填，减淡法令纹起点'),
    AdjustParam('lipUpper', '上唇厚', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '只动上唇缘，下唇不动'),
    AdjustParam('lipLower', '下唇厚', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '只动下唇缘，上唇不动'),
    AdjustParam('lipPeak', '唇峰', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '正值唇峰更明显（M 唇）'),
    AdjustParam('mouthPosition', '嘴位置', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '整张嘴上下移，正值上移'),
    AdjustParam('philtrum', '人中', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '正值缩短人中（上唇整体上移）'),
    AdjustParam('faceLength', '脸长', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '眉毛以下整段纵向伸缩，眉以上不动'),
    AdjustParam('vFace', 'V脸', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '嘴角到下巴的下缘往里收'),
    AdjustParam('chinPoint', '下巴形状', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '正值变尖，负值变圆'),
    AdjustParam('temples', '太阳穴', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '填平太阳穴凹陷，只动眉尾外侧'),
    AdjustParam('midFace', '中庭', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '眉毛到鼻底这一段，正值变长'),
    AdjustParam('foreheadWidth', '额头宽', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '眉毛以上的整片额头，横向量'),

    // ——— 面部丰盈（v1.3.21）———
    //
    // 像素蛋糕的「丰盈」是重打光（3D 法线），这里做的是**减阴影**：在指定
    // 区域里只提亮暗部、不动高光。两者观感目的一致（少一道阴影就年轻一
    // 岁），但成因不同——重打光会改变明暗关系，减阴影只是把沟压平。所以
    // 这一组全部是 0..100 的单向滑杆，没有「负值加深」。
    //
    // 全部只在 uFaceOn 段里生效，靠 faceSpace() 的椭圆定位，和黑眼圈 /
    // 牙齿 / 腮红同一套模板。没有 478 点也能用——这是它比位移场那批
    // 便宜的地方。
    AdjustParam('foreheadFull', '额头丰盈', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '额头上半部减淡阴影，不动形状'),
    AdjustParam('eyeSocket', '眼窝丰盈', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '上眼睑上方的凹陷提亮'),
    AdjustParam('cheekFull', '面颊丰盈', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '两颊外侧补光，只提亮不改脸型'),
    AdjustParam('nasolabial', '法令纹', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '鼻翼到嘴角的阴影带，越淡显年轻'),
    AdjustParam('chinFull', '下巴丰盈', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '唇下到下巴尖补光，减淡唇下阴影'),
    AdjustParam('faceFlat', '全脸平整', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '整脸暗部统一提亮，压掉局部阴影'),

    // ——— 眉妆（v1.3.23）———
    //
    // 前四批的七项「眉毛」全是**几何**（厚、距、倾、高、长），改的是真实
    // 眉毛往哪儿挪；这一批是**颜料**，沿眉脊揉一条色带。两者正交：先用
    // 几何把眉毛挪到合适的位置，再用颜料把它补浓、改形、调色。
    //
    // 为什么颜料要做成「按形状算」而不是一个椭圆：眉毛是细长的、带弧度的
    // 一条，椭圆盖上去两头一定会露到皮肤外（嘴角外那片头发被口红染红，
    // 就是同一个坑）。所以这里走一条过眉头 / 眉峰 / 眉尾的二次曲线，
    // 参数只改曲线本身：`browArch` 抬压中段、`browWeight` 缩放线宽。
    //
    // 这四个都只在 `uFaceOn` 段里生效，而且**必须有 478 点地标**——三点
    // 眉毛位置来自地标，没有它连曲线都画不出来（不像丰盈那样能靠椭圆兜底）。
    AdjustParam('browTint', '眉影', 0, 100, 0,
        group: AdjustGroup.beauty,
        hint: '沿眉毛揉一笔：稀疏、断眉的地方补上颜色'),
    AdjustParam('browArch', '眉峰', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '负值压平眉峰，正值挑起'),
    AdjustParam('browWeight', '眉粗细', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '负值收成细眉，正值加宽'),
    AdjustParam('browTone', '眉色', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '负值偏冷灰，正值偏暖棕'),

    // —— 第十三批（262..264）：瑕疵清除 ——
    //
    // 三项共用一个检测结果（[BlemishField]，sampler 8）：R 通道是痘与
    // 红点、G 是斑、B 是汗珠与油光。检测在 Dart 侧做（DoG + 连通域），
    // 着色器只负责「在这些位置上把极端值换掉」。
    //
    // 为什么不是「磨皮拉满」：磨皮是保边平滑，痘印淡了，周围正常的皮肤
    // 纹理也一起没了，整片脸变成橡皮。祛痘是**只换掉那一小块**，邻域
    // 一格不动——这是两件事，必须分开。
    AdjustParam('blemish', '祛痘', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '只换掉痘痘与红点那一小块，周围纹理不动'),
    AdjustParam('blemishSpot', '祛斑', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '压淡褐色斑点与色素沉淀，保留皮肤颗粒'),
    AdjustParam('blemishShine', '祛油光', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '压掉汗珠与油光的高光反光点'),

    // —— 第十四批（265..267）：线状瑕疵与眼白 ——
    //
    // 前三项找的是**圆点**（痘、斑、汗珠），而红血丝和双眼皮贴是**细长的
    // 一条**：连通域的长宽比动辄 5 以上，上一轮那条「长宽比 > 3.2 一律丢」
    // 的过滤正好把它们全挡在外面。所以线状结构单独走一条检测（见
    // [BlemishField] 的 `_collectLines`），结果写进同一张瑕疵图的 A 通道
    // ——两类线状各占 A 的一个半区（红血丝 `[0,0.49]`、双眼皮贴
    // `[0.51,1]`），否则两个滑杆会互相串台。
    //
    // 「祛红眼」不在瑕疵图里：巩膜泛红是一整片弥漫的色调，不是孤立的
    // 斑点，按几何位置 + 颜色判据在着色器里直接算更准，也不依赖检测。
    AdjustParam('blemishVein', '祛红血丝', 0, 100, 0,
        group: AdjustGroup.beauty,
        hint: '把面颊与鼻翼的红色细纹拉回肤色，不动周围皮肤'),
    AdjustParam('blemishTape', '祛双眼皮贴', 0, 100, 0,
        group: AdjustGroup.beauty,
        hint: '压掉上眼皮那条半透明的胶带反光'),
    AdjustParam('redEye', '祛红眼', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '眼白泛红时把红压掉，不加亮不发蓝'),

    // —— 第十四批（268..270）：磨皮的高频 / 低频两档 + 景深焦点 ——
    //
    // 「磨皮」一根滑杆里压着三件事：压高频（毛孔、细纹）、平低频（脸颊
    // 那一片的明暗起伏）、保边（睫毛不能糊）。合成一根的后果是「想留点
    // 毛孔就得少吃一半力度」，只能二选一。所以把高频与低频各给一个方向，
    // `skinSmooth` 退回它该干的活：总强度。
    //
    // 「皮肤质感」只在磨皮已经生效时才有意义（`amtSmooth > 0`）：它改的
    // 是「回加多少细节」，磨皮本身是 0 时它什么都不做。
    // 「明暗平整」不一样，它压的是低频明暗、不靠磨皮，所以**能单独用**。
    // 着色器里那道 `beautyMax` 门必须把它算进去，否则单独拖它一像素不变
    // （实测拉到 94 与原图逐像素相同，而面板上的数字在动）。
    AdjustParam('skinDetail', '皮肤质感', -100, 100, 0,
        group: AdjustGroup.beauty,
        hint: '配合磨皮使用：负值更细腻，正值更真实（磨皮为 0 时看不出变化）'),
    AdjustParam('skinLevel', '明暗平整', 0, 100, 0,
        group: AdjustGroup.beauty,
        hint: '把脸颊额头的明暗不均压平，不动毛孔'),
    // 景深焦点：单张照片没有深度图，所以「纵深」只能拿画面位置代理——
    // 焦平面取人脸中心（没人脸时取画面中心），它上下移动，离它越远糊得
    // 越狠。这不是物理景深，但比「整片背景一个半径」像照片得多。
    AdjustParam('bgFocus', '虚化焦点', -100, 100, 0,
        group: AdjustGroup.beauty,
        hint: '焦平面上下移动，离它越远糊得越狠'),

    // ———————————————— 第十六批（祛纹 9 项）————————————————
    //
    // 九项共用**一张纹路图**（`WrinkleField`，sampler 12）：检测只跑一次，
    // 结果按区域写进四个通道（R 额 / G 眼周 / B 中脸 / A 下脸与颈），
    // 每根滑杆只决定「本区域提多少」。这和像素蛋糕「同一个祛皱模型、
    // 不同区域」是同一个结构——分九个模型跑九次只是浪费 CPU。
    //
    // 为什么先检测再提亮，而不是直接磨皮：纹是一条**凹陷的暗线**，
    // 磨皮会把线两侧的皮也抹了，出来是「一片糊」；只把线本身的暗提回
    // 周围皮肤，纹理还在，线没了。
    AdjustParam('foreheadLine', '抬头纹', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '额头的横向沟，只提沟底不动周围'),
    AdjustParam('glabellaLine', '川字纹', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '两眉之间的竖沟'),
    AdjustParam('crowFeet', '眼周纹', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '眼角外扩的鱼尾纹'),
    AdjustParam('noseLine', '鼻背纹', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '鼻梁上的横纹'),
    AdjustParam('cheekLine', '脸颊纹', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '颧骨下方的斜纹'),
    AdjustParam('perioralLine', '嘴周纹', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '唇周的放射状细纹'),
    AdjustParam('marionetteLine', '木偶纹', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '嘴角往下的那两道'),
    AdjustParam('neckLine', '颈纹', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '脖子上的横向环纹，需要颈部在画面里'),
    AdjustParam('lipLine', '唇纹', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '唇面上的纵向干纹，只唇内生效'),

    // ———————————————— 第十七批（换背景 5 项）————————————————
    //
    // 分割掩码的 A 通道已经是「这个像素是背景」的权重，换背景本质上
    // 只是**按权重换色**。真正决定成败的是三件事，各给一根：
    // 边缘（发丝外沿的半透明像素不能留白边）、阴影（人身上原来有背景
    // 投的暗，抹掉就成贴纸）、颜色。
    AdjustParam('bgSwap', '换背景', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '按分割掩码换掉背景，发丝边缘自动收'),
    AdjustParam('bgHue', '背景色相', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '负偏冷蓝，正偏暖橙'),
    AdjustParam('bgBright', '背景明度', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '换完之后背景的深浅'),
    AdjustParam('bgShadow', '保留阴影', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '把原背景的明暗起伏留在新背景上，脖子上才有影子'),
    AdjustParam('bgEdge', '边缘收边', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '发丝外的半透明像素往内收，去掉一圈白边'),

    // ———————————————— 第十八批（妆容 10 项）————————————————
    //
    // 妆区图（`MakeupField`，sampler 10）由几何光栅化出来，四个通道：
    // R 上眼皮的眼影带、G 睫毛线（眼线/睫毛共用）、B 外唇形、A 面颊。
    // 所以这十项不需要任何美术素材——「眼影」是沿眼睑的软色带，
    // 「眼线」是睫毛线上的一条硬边，「美瞳」是虹膜环上的颜色替换。
    //
    // 这比「整片叠色」强在**跟着眼睛走**：闭眼、眯眼、转头时色带贴着
    // 睑缘，不会糊到眉骨上。
    AdjustParam('eyeShadow', '眼影', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '上眼皮的软色带，跟睑缘走'),
    AdjustParam('eyeShadowHue', '眼影色', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '负偏紫粉，正偏橘棕'),
    AdjustParam('eyeLiner', '眼线', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '沿睫毛线画一条，外眼角自然收细'),
    AdjustParam('lashLine', '睫毛', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '睫毛线往外加一层，靠角度纹理不糊成一条'),
    AdjustParam('contactLens', '美瞳', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '只染虹膜环，瞳孔与外圈留原色'),
    AdjustParam('contactHue', '瞳色', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '负偏冷灰，正偏琥珀'),
    AdjustParam('aegyoSal', '卧蚕', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '下睑下方一条亮带，上缘带一点阴影才有立体'),
    AdjustParam('contour', '修容', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '颧骨下方的阴影带，压出轮廓'),
    AdjustParam('freckleArt', '雀斑妆', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '面颊上撒一层小点，大小位置固定不闪'),
    AdjustParam('lipGloss', '唇釉', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '正值给下唇加高光，负值哑光'),

    // ———————————————— 第十九批（眼睛增强 5 项）————————————————
    AdjustParam('eyeWhite', '眼白净化', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '眼白里的黄与红压掉，不提亮到发蓝'),
    AdjustParam('irisFix', '虹膜矫正', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '把虹膜色拉匀，负值更冷、正值更暖'),
    AdjustParam('doubleLid', '双眼皮', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '睑缘上方压一条浅沟，单眼皮也能出褶'),
    AdjustParam('catchLight', '眼神光', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '虹膜上加一个小亮点，眼神立刻有焦点'),
    AdjustParam('catchAngle', '眼神光位置', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '亮点绕虹膜中心转一圈'),

    // ———————————————— 第二十批（牙齿 3 项）————————————————
    AdjustParam('teethAlign', '牙齿排齐', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '把牙列缝隙与高低差压平，只动掩码内'),
    AdjustParam('teethEdge', '边缘补齐', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '牙列外缘的半透明像素也一起美白，去掉一圈黄边'),
    AdjustParam('teethSpot', '牙齿祛瑕', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '牙面上的暗斑与菜渣，提亮到周围牙色'),

    // ———————————————— 第二十一批（头发 4 项）————————————————
    AdjustParam('hairPart', '发缝填充', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '把发缝那道亮线用两边的发色填上'),
    AdjustParam('hairGloss', '头发光泽', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '高光处再加一层反光，头发不显枯'),
    AdjustParam('hairGray', '祛白发', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '把低饱和的高亮发丝压回发色'),
    AdjustParam('hairTone', '发色', -100, 100, 0,
        group: AdjustGroup.beauty, hint: '只染头发，皮肤与衣服不动'),

    // ———————————————— 第二十二批（衣物 4 项）————————————————
    AdjustParam('clothCrease', '粗褶皱', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '压掉衣服上大块的明暗起伏'),
    AdjustParam('clothFine', '细褶皱', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '压掉细密的布纹，和粗褶皱分开才不会一起糊'),
    AdjustParam('clothSweat', '祛汗渍', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '把衣服上的深色湿痕提回布色'),
    AdjustParam('clothEdge', '边缘平整', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '衣服轮廓内侧压平，边线更利'),

    // ———————————————— 第二十三批（祛妆 5 项）————————————————
    //
    // 反向能力：把「这张脸本来就有妆」这件事减掉。判据是**同一张妆区图**
    // 加饱和度——唇、眼、颊三块里高饱和的像素降饱和、提一点明度。
    // 「全脸祛妆」是这四块的合并，单项可以单独留一点（比如眼妆留、口红去）。
    AdjustParam('removeMakeup', '全脸祛妆', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '唇、眼、颊一起降妆，留一点更自然'),
    AdjustParam('removeLip', '唇色减淡', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '只去口红，唇形不动'),
    AdjustParam('removeEye', '眼妆减淡', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '只去眼影眼线，睫毛不动'),
    AdjustParam('removeBlush', '腮红减淡', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '只去腮红'),
    AdjustParam('removeBrow', '眉色减淡', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '把画出来的眉毛压回肉色'),

    // ———————————————— 第二十四批（身体 4 项）————————————————
    //
    // 这四项走**着色器内位移**而不是 Dart 位移场：它们只需要「以某个
    // 锚点为中心的径向推拉」，而锚点已经在 bodyBase 里（肩/腰/臀线与
    // 三个半宽）。走位移场要多烘一张 256 图，收益一样。
    AdjustParam('chestUp', '提胸', -100, 100, 0,
        group: AdjustGroup.body, hint: '把胸线往上托，正值提、负值压'),
    AdjustParam('chestFull', '丰胸', 0, 100, 0,
        group: AdjustGroup.body, hint: '胸廓横向外扩，靠肩腰线定位'),
    AdjustParam('hipUp', '美臀', 0, 100, 0,
        group: AdjustGroup.body, hint: '臀线上提，需要能拿到臀线'),
    AdjustParam('slimBody', '瘦身', 0, 100, 0,
        group: AdjustGroup.body, hint: '整段躯干收窄，比塑形更狠且不受轮廓限制'),

    // ———————————————— 第二十五批（补缺口 5 项）————————————————
    //
    // 这五项补的是「有入口但缺子项」那一批里最常用的几条。手段分两类，
    // 排在最后而不是插进各自的分类：槽位号 = 声明顺序，插在中间会把
    // 后面所有锚点（face / body / 位移场 / 掩码开关）整体顶偏，而那种
    // 错的表现是「拖这项，别的地方在动」，两边都不报错。
    //
    // - 光影类（前四项 + 发量）：在椭圆或掩码里做加减法，不需要新纹理；
    // - 位移类（双下巴）：走 Dart 位移场，与脸型其余项同一套（见
    //   `face_warp.dart` 的 `doubleChin`），所以它有左右不分的特性——
    //   下巴只有一个，不需要分侧覆盖。
    AdjustParam('skinGloss', '光泽度', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '受光面更亮更透，像打了一层柔光'),
    AdjustParam('eyeBag', '祛眼袋', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '压平眼下鼓包，同时提亮包下的阴影'),
    // 名字必须带「缘」：`jawSlim` 的标签就叫「下颌线」（它走位移场，把
    // 下颌角往内上方收）。两个都叫「下颌线」时，项行里出现两个同名项，
    // 用户点哪一个都说不清——测试脚本也一样：拖「下颌线」实际拖到了
    // 排在前面的 jawSlim，于是量出来的是「脸变窄、脸侧头发被搬走」，
    // 而新参数一个像素都没动。
    AdjustParam('jawLine', '下颌缘', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '沿下颌缘加深并提一道窄高光，轮廓更清楚'),
    AdjustParam('doubleChin', '双下巴', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '下巴下方的软组织往上收'),
    AdjustParam('hairFull', '发量', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '填浅分股的暗沟，头发看着更厚'),

    // ———————————————— 第二十六批（换天空 3 项）————————————————
    //
    // 换天空不是「换背景」的一个色相档，是另一件事：换背景把整块背景换
    // 成一个色（墙、布、房间都行），换天空只在**上方那片蓝/灰**里贴一层
    // 带云的天，人还在原处。所以判据也不同：换背景只认掩码 A，换天空还要
    // 认颜色（蓝 / 高亮低饱和）与「在脸以上」。
    //
    // 天不是贴图而是**程序化生成**：竖直渐变 + 三层值噪声当云。贴图要
    // 素材、要管版权、还得按分辨率缩放，而四档天色（晴空 / 黄昏 / 阴天 /
    // 夜空）用两端的渐变色就能表达，云量给一个常数即可。
    //
    // `skyTone` 是**档位**不是强度：0 / 33.3 / 66.7 / 100 对应四档，胶囊
    // 四档（见 `sky_tones.dart`）直接写这三个键。写成一个连续滑杆也有用
    // ——拖动时四档之间是硬切，用户能直观看到「哪一档更像这张照片」。
    AdjustParam('skyAmt', '换天空', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '只在背景上方那片天空里贴新天，人不动'),
    AdjustParam('skyTone', '天空色调', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '晴空 / 黄昏 / 阴天 / 夜空四档，停在两档之间是硬切'),
    AdjustParam('skyDepth', '天空浓度', 0, 100, 0,
        group: AdjustGroup.beauty, hint: '越高天越蓝、云越清楚；低一点更像雾天'),

    // —— 第二十七批（眼镜反光）——
    //
    // 镜片反光在瑕疵图里**找不到**：它是一大块连续的白（连通域面积上千、
    // 长宽比接近 1），会被「面积 > 900 丢」那条过滤整块滤掉；就算留下来了，
    // 也不能按「换掉一小块」处理——镜片后面是眼睛，邻域里取不到第二只眼睛。
    //
    // 所以这项不依赖任何检测：几何（两枚镜片椭圆）+ 颜色（很亮且几乎无彩）
    // 就够。用户看到的也确实是「戴眼镜拍照才有」的一个滑杆，没戴眼镜时
    // 拖它零变化——这比「检测不到眼镜就置灰」诚实，因为眼镜检测本身没有。
    AdjustParam('glassGlare', '眼镜反光', 0, 100, 0,
        group: AdjustGroup.beauty,
        hint: '压掉镜片那片打爆的白，镜片下的眼睛不再看不见'),
  ];

  static final Map<String, AdjustParam> byKey = {
    for (final p in params) p.key: p,
  };

  static List<AdjustParam> of(AdjustGroup group) =>
      params.where((p) => p.group == group).toList();

  /// 前 51 个参数占的槽位数量。后面新增的参数一律走尾段，不参与这个计数。
  static const int legacyParamCount = 51;

  /// 新增参数的起始槽位：紧接在最后一个既有 uniform（uMask3Clarity = 141）之后。
  /// 这样 53..141 的 LUT / 蒙版 / 亮度范围槽位一个都不用动。
  static const int tailBase = 142;

  /// 尾段第一批参数的个数（142..158）。第二批从 [lateParamBase] 起。
  static const int tailParamCount = 17;

  /// 第二批新增参数的起始槽位。
  ///
  /// 尾段 142..158（17 个）之后紧跟着的是颜色范围蒙版（159..174）和蒙版
  /// 叠加预览（175..178），都已经分配掉了。所以第三批参数从这里起，
  /// 绝不能再往 159 上撞——撞上去的表现是「调镜头畸变把颜色蒙版改了」，
  /// 而且两边都不报错。
  static const int lateParamBase = 179;

  /// 人脸锚点的起始槽位：紧跟在**最后一个参数**之后，所以再加参数也不会
  /// 撞到它。顺序固定为 x / y / 眼睛间距 / 是否有效。
  ///
  /// 这四项不是用户可调的参数（不该出现在面板里、也不该进 XMP），所以
  /// 走独立常量而不是塞进 [params]——塞进去会被当成「第 N 个滑杆」。
  static int get faceBase =>
      lateParamBase + (params.length - legacyParamCount - tailParamCount);

  /// faceBase + 0：人脸中心 x（画面归一化 0..1）
  static const int faceXAt = 0;

  /// faceBase + 1：人脸中心 y（画面归一化 0..1）
  static const int faceYAt = 1;

  /// faceBase + 2：两眼间距（**短边**归一化，圆形区域不受画幅比例影响）
  static const int faceEyeAt = 2;

  /// faceBase + 3：1 = 有人脸锚点，0 = 没有（整组五官效果关闭）
  static const int faceOnAt = 3;

  /// 身形锚点的起始槽位：紧跟人脸锚点那 4 个之后（现在 = 214）。
  ///
  /// 一共 14 个 float，全是**画面归一化**的 y 值与半宽，着色器直接和 uv
  /// 比较，不用再乘任何东西。没有身形锚点时 `bodyCoverageAt` = 0，
  /// 整组身形效果关闭。
  static int get bodyBase => faceBase + 4;

  /// bodyBase + 0：身体中轴 x（各有效行中心的中位数）
  static const int bodyCxAt = 0;

  /// bodyBase + 1：头顶
  static const int bodyTopAt = 1;

  /// bodyBase + 2：下巴 / 颈根
  static const int bodyChinAt = 2;

  /// bodyBase + 3：肩线
  static const int bodyShoulderAt = 3;

  /// bodyBase + 4：腰线
  static const int bodyWaistAt = 4;

  /// bodyBase + 5：臀线（半身照是 -1）
  static const int bodyHipAt = 5;

  /// bodyBase + 6：裆线（找不到是 -1）
  static const int bodyCrotchAt = 6;

  /// bodyBase + 7：膝线（按裆线到画面底部 45% 估的）
  static const int bodyKneeAt = 7;

  /// bodyBase + 8：画面里人体的下沿
  static const int bodyBottomAt = 8;

  /// bodyBase + 9：头高（小头按它定尺度）
  static const int bodyHeadAt = 9;

  /// bodyBase + 10..12：肩 / 腰 / 臀的半宽
  static const int bodyShoulderHalfAt = 10;
  static const int bodyWaistHalfAt = 11;
  static const int bodyHipHalfAt = 12;

  /// bodyBase + 13：1 = 全身、0.5 = 半身、0 = 没检测到（整组关闭）
  static const int bodyCoverageAt = 13;

  /// 面部位移场的槽位：紧跟身形锚点那 14 个之后。
  ///
  /// 位移场覆盖的矩形是**相对画面**的 uv 矩形，着色器拿它把画面坐标映射
  /// 到纹理坐标；`on` 为 0 时整段跳过并退回解析式几何。
  ///
  /// 这里刻意用 4 个独立 float 而不是两个 `vec2`：vec2/vec3/vec4 在 uniform
  /// 布局里会按 4 对齐，紧跟其后的标量会被顶偏一位——表现是「滑杆在动、
  /// 画面不动」，而且两边都不报错，极难查。
  static int get faceWarpBase => bodyBase + 14;

  static const int faceWarpOnAt = 0;
  static const int faceWarpLAt = 1;
  static const int faceWarpTAt = 2;
  static const int faceWarpRAt = 3;
  static const int faceWarpBAt = 4;

  /// 分割掩码开关（shader 里是 `uSegOn`）：紧跟面部位移场那 5 个之后。
  ///
  /// 只占 1 个 float 而不是把「有没有掩码」拆成每块区域一个开关：
  /// 掩码纹理是一次分割出来的整体，要么四块都有、要么都没有，拆开只会
  /// 让状态多出三种不可能的组合。
  ///
  /// 掩码本身走 sampler 7（RGBA = 皮肤 / 头发 / 衣服 / 背景）。
  ///
  /// v1.3.23 起它**不再是最后一格**：眉毛三点几何排在它后面，见 [browBase]。
  static int get segFloat => faceWarpBase + faceWarpBAt + 1;

  /// 眉妆几何：两条眉毛各三个点（眉头 / 眉峰 / 眉尾）+ 一个开关，13 个 float。
  ///
  /// 点全部是**画面归一化 uv**，与 [faceBase] 的人脸中心同一套坐标——着色器
  /// 里用 `faceSpace()` 把它们和像素一起换算到「短边归一化」的面部坐标系，
  /// 这样横构图不会把眉毛拉扁。
  ///
  /// 为什么不烘进位移场纹理：位移场是「把像素搬到别处」，而眉妆是「在某个
  /// 位置加颜色」，两者在着色器里的用法完全不同。硬塞进 RG 通道会让
  /// `uFaceWarpOn` 变成两件事的开关（只想画眉的人得先让位移场非空）。
  ///
  /// 顺序固定：on / 左眉头 / 左眉峰 / 左眉尾 / 右眉头 / 右眉峰 / 右眉尾，
  /// 每个点是 x、y 两个独立 float——**不用 vec2**，vec 类型按 4 对齐会把
  /// 后面全部顶偏一格。
  static int get browBase => segFloat + 1;

  /// browBase + 0：1 = 三点可信，0 = 没有地标（整段眉妆跳过）
  static const int browOnAt = 0;

  /// browBase + 1..2：左眉（画面左侧那只）的眉头 x / y
  static const int browLHAt = 1;

  /// browBase + 3..4：左眉眉峰
  static const int browLAAt = 3;

  /// browBase + 5..6：左眉眉尾
  static const int browLTAt = 5;

  /// browBase + 7..8：右眉眉头
  static const int browRHAt = 7;

  /// browBase + 9..10：右眉眉峰
  static const int browRAAt = 9;

  /// browBase + 11..12：右眉眉尾
  static const int browRTAt = 11;

  /// 这段一共占多少个 float（开关 1 + 六个点 × 2）。
  static const int browFloatCount = 13;

  /// 瑕疵图开关（着色器里是 `uBlemishOn`）：紧跟眉妆几何之后。
  ///
  /// 只占 1 个 float。三类瑕疵的强度各是一个普通参数（`blemish` /
  /// `blemishSpot` / `blemishShine`），纹理的 R/G/B 分别对应这三类——
  /// 所以不需要三个开关，一个「有没有图」就够。
  ///
  /// 图本身走 sampler 8。没有检测结果时写 0，着色器整段跳过，三项滑杆
  /// 也就不会在一个干净的皮肤上「拖了没反应」。
  static int get blemishFloat => browBase + browFloatCount;

  /// 牙齿掩码开关（着色器里是 `uToothOn`）：紧跟瑕疵图开关之后。
  ///
  /// 只占 1 个 float。「牙齿」的强度是普通参数（`teethWhite`），这里只说
  /// 「有没有掩码」。没有时写 0，着色器退回「嘴部椭圆 + 颜色判据」的老路
  /// ——闭嘴的照片、侧脸、检测失败都走这条，效果弱一点但不会画错地方。
  ///
  /// 掩码本身走 sampler 9。
  static int get toothFloat => blemishFloat + 1;

  /// 妆区图开关（着色器里是 `uMakeupOn`）：紧跟牙齿掩码开关之后。
  ///
  /// 只占 1 个 float。妆区图（sampler 10）是**纯几何**光栅化出来的：
  /// 有人脸特征就有图，没有就写 0、妆容与祛妆整段跳过。它不像牙齿
  /// 那样需要「检测到才算」，所以没有退回路径——画不出眼睑就没有眼影。
  static int get makeupFloat => toothFloat + 1;

  /// 纹路图开关（着色器里是 `uWrinkleOn`）：紧跟妆区图开关之后。
  ///
  /// 纹路图（sampler 11）要跑一次 DoG 检测，比妆区图贵得多，所以独立
  /// 一个开关：没跑过检测（或图上确实没纹）时写 0，九项祛纹整段跳过，
  /// 而不是拿一张全 0 图白白采样九次。
  static int get wrinkleFloat => makeupFloat + 1;

  /// 眼部几何（着色器里是 `uEyeGeomOn` 起的 9 个 float）：紧跟纹路图开关。
  ///
  /// 为什么单开一段而不是塞进妆区图：妆区图只有四个通道，已经装满
  /// （眼影 / 睫毛线 / 唇 / 颊）；而虹膜是个**圆**，用几何算比再烘一张
  /// 纹理便宜，也不用为「换一张脸」重传一张图。
  ///
  /// 布局：on / 左眼 cx,cy,hw,hh / 右眼 cx,cy,hw,hh。
  static int get eyeGeomFloat => wrinkleFloat + 1;

  static const int eyeGeomOnAt = 0;
  static const int eyeLCxAt = 1;
  static const int eyeLCyAt = 2;
  static const int eyeLHwAt = 3;
  static const int eyeLHhAt = 4;
  static const int eyeRCxAt = 5;
  static const int eyeRCyAt = 6;
  static const int eyeRHwAt = 7;
  static const int eyeRHhAt = 8;

  /// 肩颈四项的**右侧值**：紧跟眼部几何之后（现为 379..382）。
  ///
  /// 这四项在着色器里本来就是对称算子，没有对应的独立滑杆，所以不占
  /// 参数表、不进 XMP。左侧值仍写回各自的原槽位（`uSlimNeck` 等），
  /// 右侧值写这里；着色器按身体中轴平滑混合，两侧可以不同。
  ///
  /// v1.3.48 追加。放在所有已有段之后，前面 379 个槽位一格都不动。
  static int get bodySideBase => eyeGeomFloat + eyeRHhAt + 1;
  static const int bodySideSlimNeckAt = 0;
  static const int bodySideNeckLengthAt = 1;
  static const int bodySideSwanNeckAt = 2;
  static const int bodySideRightShoulderAt = 3;
  static const int bodySideCount = 4;

  /// shader 中该参数对应的 setFloat 索引。
  ///
  /// 分三段：0..50 → 2..52（历史槽位）；51..67 → 142..158（尾段）；
  /// 68 往后 → 179..（第二批尾段）。
  static int floatIndexOf(String key) {
    final i = params.indexWhere((p) => p.key == key);
    if (i < 0) return -1;
    if (i < legacyParamCount) return headerFloats + i;
    final tail = i - legacyParamCount;
    return tail < tailParamCount
        ? tailBase + tail
        : lateParamBase + (tail - tailParamCount);
  }

  /// 固定段的 float 槽位数：3D LUT 配置（53..55）从这里开始排。
  /// 尾段参数不占这里，否则 `extra` 会把 LUT 配置和蒙版整体顶偏。
  static int get floatCount => headerFloats + legacyParamCount;

  /// 「输入图是否需要按离屏纹理翻 y」的 uniform 槽位（shader 里是 uFlipY）。
  /// 51 个参数 + 曲线/LUT 配置 + 蒙版 0 之后第一个空槽。
  static const int flipYFloat = 72;

  /// 每组蒙版占用的 float 槽位数量。
  ///
  /// 字段顺序固定为：mode / invert / strength / center.x / center.y / angle /
  /// size / feather / aspect / exposure / contrast / highlights / shadows /
  /// saturation / temperature / tint。蒙版 0 是历史槽位（56 起），
  /// 蒙版 1–3 依次排在 [flipYFloat] 之后。
  ///
  /// mode：0 = 关闭，1 = 线性，2 = 径向，3 = 画笔（权重来自权重纹理）。
  static const int maskStride = 16;

  /// 第 [index] 个蒙版的起始槽位。
  static int maskBase(int index) => index == 0 ? 56 : flipYFloat + 1 + (index - 1) * maskStride;

  /// 画笔权重纹理的采样朝向（shader 里是 uBrushFlipY）。
  /// 紧接在最后一组蒙版（120）之后。
  static const int brushFlipYFloat = 121;

  /// 4 个蒙版的组合方式（shader 里是 uMask0Combine..uMask3Combine），
  /// 122..125。0 = 相加（另起一组），1 = 相减，2 = 相交。
  /// 单独占槽位而不是塞进 mode 里编码，是为了让槽位含义一眼可读，
  /// 也免得以后再加布尔运算时把编码挤爆。
  static const int combineBase = 122;
  static int combineFloat(int index) => combineBase + index;

  /// 亮度范围的三个量（下限 / 上限 / 过渡带），每个蒙版 3 个槽位。
  /// 排在组合方式之后（126 起），不动前面任何已有槽位——老 sidecar 只是少了
  /// 这三项，读回来是「0..1 全通过」，等价于「没有亮度限制」。
  static const int lumBase = 126;
  static int lumFloat(int index) => lumBase + index * 3;

  /// 局部清晰度，每个蒙版 1 个槽位（138 起）。
  static const int maskClarityBase = 138;
  static int maskClarityFloat(int index) => maskClarityBase + index;

  /// 颜色范围蒙版：色相下限 / 上限 / 过渡带 / 最低饱和度，每个蒙版 4 个槽位。
  ///
  /// 排在尾段参数（142..158）之后，159 起。同样是「只追加」——前面
  /// 53..141 的 LUT / 蒙版槽位、142..158 的新面板参数都保持不动。
  /// 没有颜色蒙版时这 16 个槽位写「全色相 / 无饱和度门」，等价于恒通过。
  static const int colorBase = 159;
  static int colorFloat(int index) => colorBase + index * 4;

  /// 蒙版叠加预览开关（shader 里是 uMaskPeek），175。
  ///
  /// 0 = 不显示；1..4 = 显示第 1..4 个蒙版的覆盖范围。用它而不是加一个
  /// 布尔数组，是因为同一时刻只会看一个蒙版的选区。
  static const int peekFloat = 175;

  /// 叠加染色的起始槽位，176..178（R / G / B 三个独立 float）。
  ///
  /// 刻意不用 `vec3`：vec3 在 uniform 布局里常按 vec4 对齐，紧跟其后的
  /// uniform 会被顶偏一位，表现为「滑杆在动、画面不变」这种极难查的静默错。
  static const int peekColorBase = 176;

  static String groupTitle(AdjustGroup g) => switch (g) {
        AdjustGroup.light => '光线',
        AdjustGroup.color => '颜色',
        AdjustGroup.mix => '混色',
        AdjustGroup.effects => '效果',
        AdjustGroup.detail => '细节',
        AdjustGroup.optics => '光学',
        AdjustGroup.calibration => '校准',
        AdjustGroup.beauty => '美颜',
        AdjustGroup.body => '身形',
      };
}
