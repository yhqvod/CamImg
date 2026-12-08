import 'dart:math' as math;

import 'brush_mask.dart';

/// 蒙版形状：线性渐变 / 径向（椭圆）/ 画笔涂抹 / 亮度范围 / 颜色范围。
///
/// 五种形状共用同一套「局部调整参数 + 强度 + 反转 + 叠加顺序」的语义，
/// 区别只在权重怎么算：前两种走着色器的解析几何，画笔走一张权重纹理，
/// 亮度范围按**像素自身亮度**落在区间里取权重，颜色范围按**像素自身色相**
/// 落在环形区间里取权重（再叠饱和度门与亮度门）。后两种与位置无关，
/// 整幅画面都可能被选中。
enum MaskType { linear, radial, brush, luminance, color }

/// 蒙版与前一个蒙版如何组合。
///
/// [add] 是默认行为：自己单独调色，和现有「按顺序依次叠加」完全一致。
/// [subtract] 从紧邻前面的那**一组**蒙版里挖掉自己覆盖的区域，
/// [intersect] 只保留两组的重叠部分，
/// [union] 把同组多个选区并起来（Lightroom 一个局部调整里挂多个蒙版组件
/// 的默认语义）。后三种自己都不单独调色，它们的局部参数不生效（UI 会隐藏滑块）。
///
/// 「组」的定义：从一个 [add] 蒙版开始，后面连续的 [subtract] /
/// [intersect] / [union] 都只修正这一组的权重，直到下一个 [add] 开启新组。
/// 这样「径向提亮主体 → 画笔擦掉脸部 → 线性压天空」能各自独立。
///
/// XMP 导入时用 `crs:MaskBlendMode` 选：0/缺省 → union，1 → subtract，
/// 2 → intersect。没有并集之前只能「同组只取第一个几何」，多组件预设会丢范围。
enum MaskCombine { add, subtract, intersect, union }

/// 同一张照片最多叠几个蒙版。
///
/// 上限来自着色器的 uniform 预算：每多一个蒙版就要多 16 个 float 槽位，
/// 而「压天空 + 提地面 + 点亮主体 + 加暗角」这类常见分层修图四个足够。
const int kMaxMasks = 4;

/// 画笔蒙版最多几个。
///
/// 笔触要栅格化成纹理才有权重，而权重纹理只占一个 sampler 槽位
/// （sampler 0 原图 / 1 曲线 LUT / 2 三维 LUT / 3 画笔），所以目前只支持
/// 一个画笔蒙版。真要多支画笔，得把多张权重图打进 RGBA 四个通道复用同一个
/// sampler，那是另一轮的事。**一个画笔 + 三个几何** 已经能覆盖绝大多数场景。
const int kMaxBrushMasks = 1;

/// 蒙版内的局部调整参数。
///
/// 刻意只保留最常用的 7 项 —— 局部调整的价值在「精准补一点」，
/// 而不是复制整套 51 参数；参数少也让着色器保持单 pass。
class MaskAdjust {
  final double exposure; // -5..5（档）
  final double contrast; // -100..100
  final double highlights; // -100..100
  final double shadows; // -100..100
  final double saturation; // -100..100
  final double temperature; // -100..100
  final double tint; // -100..100

  /// 局部清晰度，-100..100。
  ///
  /// 这一项是为了 XMP 才补的：Lightroom 的「亮度范围」蒙版最常用来做的正是
  /// 「局部清晰度」——比如整片压一层负清晰度当柔光。没有它，导进来的蒙版
  /// 常常「参数全是 0」，看起来就是「蒙版没起作用」。
  final double clarity;

  const MaskAdjust({
    this.exposure = 0,
    this.contrast = 0,
    this.highlights = 0,
    this.shadows = 0,
    this.saturation = 0,
    this.temperature = 0,
    this.tint = 0,
    this.clarity = 0,
  });

  static const zero = MaskAdjust();

  static const List<String> keys = [
    'exposure',
    'contrast',
    'highlights',
    'shadows',
    'saturation',
    'temperature',
    'tint',
    'clarity',
  ];

  static const Map<String, String> labels = {
    'exposure': '曝光',
    'contrast': '对比度',
    'highlights': '高光',
    'shadows': '阴影',
    'saturation': '饱和度',
    'temperature': '色温',
    'tint': '色调',
    'clarity': '清晰度',
  };

  double get(String key) => switch (key) {
        'exposure' => exposure,
        'contrast' => contrast,
        'highlights' => highlights,
        'shadows' => shadows,
        'saturation' => saturation,
        'temperature' => temperature,
        'tint' => tint,
        'clarity' => clarity,
        _ => 0,
      };

  MaskAdjust withValue(String key, double value) => switch (key) {
        'exposure' => copyWith(exposure: value),
        'contrast' => copyWith(contrast: value),
        'highlights' => copyWith(highlights: value),
        'shadows' => copyWith(shadows: value),
        'saturation' => copyWith(saturation: value),
        'temperature' => copyWith(temperature: value),
        'tint' => copyWith(tint: value),
        'clarity' => copyWith(clarity: value),
        _ => this,
      };

  bool get isDefault => keys.every((k) => get(k).abs() < 0.0001);

  MaskAdjust copyWith({
    double? exposure,
    double? contrast,
    double? highlights,
    double? shadows,
    double? saturation,
    double? temperature,
    double? tint,
    double? clarity,
  }) =>
      MaskAdjust(
        exposure: exposure ?? this.exposure,
        contrast: contrast ?? this.contrast,
        highlights: highlights ?? this.highlights,
        shadows: shadows ?? this.shadows,
        saturation: saturation ?? this.saturation,
        temperature: temperature ?? this.temperature,
        tint: tint ?? this.tint,
        clarity: clarity ?? this.clarity,
      );

  Map<String, dynamic> toJson() => {
        'exposure': exposure,
        'contrast': contrast,
        'highlights': highlights,
        'shadows': shadows,
        'saturation': saturation,
        'temperature': temperature,
        'tint': tint,
        'clarity': clarity,
      };

  factory MaskAdjust.fromJson(Map<dynamic, dynamic>? json) {
    if (json == null) return zero;
    double d(String k) => (json[k] as num?)?.toDouble() ?? 0;
    return MaskAdjust(
      exposure: d('exposure'),
      contrast: d('contrast'),
      highlights: d('highlights'),
      shadows: d('shadows'),
      saturation: d('saturation'),
      temperature: d('temperature'),
      tint: d('tint'),
      clarity: d('clarity'),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MaskAdjust &&
      other.exposure == exposure &&
      other.contrast == contrast &&
      other.highlights == highlights &&
      other.shadows == shadows &&
      other.saturation == saturation &&
      other.temperature == temperature &&
      other.tint == tint &&
      other.clarity == clarity;

  @override
  int get hashCode => Object.hash(exposure, contrast, highlights, shadows,
      saturation, temperature, tint, clarity);
}

/// 局部调整蒙版。
///
/// 几何量都用「相对图像」的归一化坐标，这样同一份 sidecar 在缩略图、
/// 预览、全尺寸导出上位置完全一致。
class Mask {
  final MaskType type;
  final bool enabled;
  final bool inverted;

  /// 中心点，0..1（左上为原点）。
  final double cx;
  final double cy;

  /// 线性：渐变方向角（度）；径向：椭圆旋转角（度）。
  final double angle;

  /// 线性：过渡带半宽（相对图像短边）；径向：半径（相对图像短边）。
  final double size;

  /// 径向羽化，0..100。
  final double feather;

  /// 径向长短轴比，0.2..1（1 为正圆）。
  final double aspect;

  /// 蒙版整体强度，0..100。
  final double strength;

  /// 亮度范围蒙版：区间下限 / 上限（0..1，按像素自身的感知亮度）。
  ///
  /// 区间内权重为 1，区间外为 0，两侧各 [lumFeather] 的过渡带。
  /// 其它类型的蒙版不用这两个值（形状由几何决定），保持默认 0..1 即恒通过。
  /// 颜色范围蒙版也复用这三个量作**附加亮度门**，不写就是全通过。
  final double lumMin;
  final double lumMax;

  /// 亮度区间的过渡带宽度（0..0.5）。0 = 硬边，0.5 = 几乎全渐变。
  final double lumFeather;

  /// 颜色范围蒙版：色相环上的区间起止（0..1，可跨 0，如 0.9→0.1 表示红）。
  /// 与 [lumMin] / [lumMax] 一样按**原图像素**判定，不受前面的调色影响。
  final double hueLo;
  final double hueHi;

  /// 色相区间的过渡带宽度（0..0.25）。
  final double hueFeather;

  /// 最低饱和度门（0..1）。低于它的灰/近灰像素即使色相匹配也不选中，
  /// 否则灰色像素的色相数值不稳定，会把整片中性色误判成「红色」。
  final double satMin;

  final MaskAdjust adjust;

  /// 与前一组的组合方式。第一个蒙版恒按 [MaskCombine.add] 处理。
  final MaskCombine combine;

  /// 画笔蒙版的笔触序列。几何蒙版恒为空。
  ///
  /// 顺序有意义（后画的盖前面的，擦除也是按时序作用的），所以相等性判断
  /// 必须逐项按顺序比。
  final List<BrushStroke> strokes;

  const Mask({
    required this.type,
    this.enabled = true,
    this.inverted = false,
    this.cx = 0.5,
    this.cy = 0.5,
    this.angle = 90,
    this.size = 0.28,
    this.feather = 50,
    this.aspect = 1,
    this.strength = 100,
    this.lumMin = 0,
    this.lumMax = 1,
    this.lumFeather = 0,
    this.hueLo = 0,
    this.hueHi = 1,
    this.hueFeather = 0.04,
    this.satMin = 0.12,
    this.adjust = MaskAdjust.zero,
    this.combine = MaskCombine.add,
    this.strokes = const [],
  });

  /// 新建线性渐变：从画面上三分之一处开始过渡。
  factory Mask.linear() => const Mask(
        type: MaskType.linear,
        cy: 0.35,
        angle: 90,
        size: 0.22,
      );

  /// 新建径向：画面正中一个圆。
  factory Mask.radial() => const Mask(
        type: MaskType.radial,
        size: 0.30,
        feather: 55,
      );

  /// 新建画笔：一开始没有任何笔触，用户涂哪里算哪里。
  factory Mask.brush() => const Mask(type: MaskType.brush);

  /// 新建亮度范围：默认落在中间调偏暗一段，和 Lightroom 的初始值接近。
  factory Mask.luminance() => const Mask(
        type: MaskType.luminance,
        lumMin: 0.25,
        lumMax: 0.75,
        lumFeather: 0.15,
      );

  /// 新建颜色范围：默认圈住橙红一带，和 Lightroom「颜色范围」取肤色接近。
  factory Mask.color() => const Mask(
        type: MaskType.color,
        hueLo: 0.02,
        hueHi: 0.12,
        hueFeather: 0.03,
        satMin: 0.15,
      );

  /// 在列表里给人看的短名：`线性 1` / `径向 2` / `画笔 3` / `亮度 4`。
  String labelAt(int index) => switch (type) {
        MaskType.radial => '径向${index + 1}',
        MaskType.brush => '画笔${index + 1}',
        MaskType.luminance => '亮度${index + 1}',
        MaskType.color => '颜色${index + 1}',
        MaskType.linear => '线性${index + 1}',
      };

  bool get isRadial => type == MaskType.radial;
  bool get isBrush => type == MaskType.brush;
  bool get isLuminance => type == MaskType.luminance;
  bool get isColor => type == MaskType.color;

  /// 亮度区间的说明文字，面板和导入提示共用：`亮度 25%–75%`。
  String get lumLabel =>
      '亮度 ${(lumMin * 100).round()}%–${(lumMax * 100).round()}%';

  /// 颜色范围的说明文字：`色相 2%–12%`。
  String get hueLabel =>
      '色相 ${(hueLo * 100).round()}%–${(hueHi * 100).round()}%';

  /// 画笔没涂过任何东西时，这个蒙版等于不存在——UI 用它提示「在画面上涂抹」。
  bool get hasInk => strokes.any((s) => !s.erase && s.points.isNotEmpty);

  /// 自己不调色，只修正前一组的权重。
  bool get isModifier => combine != MaskCombine.add;

  /// 组合方式的中文短名，面板按钮和提示文字共用。
  String get combineLabel => switch (combine) {
        MaskCombine.add => '相加',
        MaskCombine.subtract => '相减',
        MaskCombine.intersect => '相交',
        MaskCombine.union => '并集',
      };

  Mask copyWith({
    MaskType? type,
    bool? enabled,
    bool? inverted,
    double? cx,
    double? cy,
    double? angle,
    double? size,
    double? feather,
    double? aspect,
    double? strength,
    double? lumMin,
    double? lumMax,
    double? lumFeather,
    double? hueLo,
    double? hueHi,
    double? hueFeather,
    double? satMin,
    MaskAdjust? adjust,
    MaskCombine? combine,
    List<BrushStroke>? strokes,
  }) =>
      Mask(
        type: type ?? this.type,
        enabled: enabled ?? this.enabled,
        inverted: inverted ?? this.inverted,
        cx: cx ?? this.cx,
        cy: cy ?? this.cy,
        angle: angle ?? this.angle,
        size: size ?? this.size,
        feather: feather ?? this.feather,
        aspect: aspect ?? this.aspect,
        strength: strength ?? this.strength,
        lumMin: lumMin ?? this.lumMin,
        lumMax: lumMax ?? this.lumMax,
        lumFeather: lumFeather ?? this.lumFeather,
        hueLo: hueLo ?? this.hueLo,
        hueHi: hueHi ?? this.hueHi,
        hueFeather: hueFeather ?? this.hueFeather,
        satMin: satMin ?? this.satMin,
        adjust: adjust ?? this.adjust,
        combine: combine ?? this.combine,
        strokes: strokes ?? this.strokes,
      );

  /// 线性渐变的单位方向向量（角度按数学惯例：0° = 向右，90° = 向下）。
  double get dirX => math.cos(angle * math.pi / 180);
  double get dirY => math.sin(angle * math.pi / 180);

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'enabled': enabled,
        'inverted': inverted,
        'cx': cx,
        'cy': cy,
        'angle': angle,
        'size': size,
        'feather': feather,
        'aspect': aspect,
        'strength': strength,
        // 亮度门只在两种「按像素取值」的蒙版下有意义，其余形状由几何决定。
        if (type == MaskType.luminance || type == MaskType.color) ...{
          'lumMin': lumMin,
          'lumMax': lumMax,
          'lumFeather': lumFeather,
        },
        if (type == MaskType.color) ...{
          'hueLo': hueLo,
          'hueHi': hueHi,
          'hueFeather': hueFeather,
          'satMin': satMin,
        },
        'adjust': adjust.toJson(),
        // 默认值不落盘：老 sidecar 没有这个字段，读回来仍是「相加」。
        if (combine != MaskCombine.add) 'combine': combine.name,
        // 几何蒙版不带这个字段，sidecar 不容易无谓变大。
        if (strokes.isNotEmpty)
          'strokes': [for (final s in strokes) s.toJson()],
      };

  factory Mask.fromJson(Map<dynamic, dynamic> json) {
    double d(String k, double def) => (json[k] as num?)?.toDouble() ?? def;
    final rawStrokes = json['strokes'];
    final strokes = <BrushStroke>[];
    if (rawStrokes is List) {
      for (final s in rawStrokes) {
        if (s is Map) strokes.add(BrushStroke.fromJson(s));
      }
    }
    return Mask(
      type: switch (json['type'] as String?) {
        'radial' => MaskType.radial,
        'brush' => MaskType.brush,
        'luminance' => MaskType.luminance,
        'color' => MaskType.color,
        _ => MaskType.linear,
      },
      enabled: (json['enabled'] as bool?) ?? true,
      inverted: (json['inverted'] as bool?) ?? false,
      cx: d('cx', 0.5),
      cy: d('cy', 0.5),
      angle: d('angle', 90),
      size: d('size', 0.28),
      feather: d('feather', 50),
      aspect: d('aspect', 1),
      strength: d('strength', 100),
      lumMin: d('lumMin', 0),
      lumMax: d('lumMax', 1),
      lumFeather: d('lumFeather', 0),
      hueLo: d('hueLo', 0),
      hueHi: d('hueHi', 1),
      hueFeather: d('hueFeather', 0.04),
      satMin: d('satMin', 0.12),
      adjust: MaskAdjust.fromJson(json['adjust'] as Map?),
      combine: switch (json['combine'] as String?) {
        'subtract' => MaskCombine.subtract,
        'intersect' => MaskCombine.intersect,
        'union' => MaskCombine.union,
        _ => MaskCombine.add,
      },
      strokes: List<BrushStroke>.unmodifiable(strokes),
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Mask &&
      other.type == type &&
      other.enabled == enabled &&
      other.inverted == inverted &&
      other.cx == cx &&
      other.cy == cy &&
      other.angle == angle &&
      other.size == size &&
      other.feather == feather &&
      other.aspect == aspect &&
      other.strength == strength &&
      other.lumMin == lumMin &&
      other.lumMax == lumMax &&
      other.lumFeather == lumFeather &&
      other.hueLo == hueLo &&
      other.hueHi == hueHi &&
      other.hueFeather == hueFeather &&
      other.satMin == satMin &&
      other.adjust == adjust &&
      other.combine == combine &&
      _sameStrokes(other.strokes, strokes);

  @override
  int get hashCode => Object.hash(
      type,
      enabled,
      inverted,
      cx,
      cy,
      angle,
      size,
      feather,
      aspect,
      strength,
      lumMin,
      lumMax,
      lumFeather,
      hueLo,
      hueHi,
      hueFeather,
      satMin,
      adjust,
      combine,
      Object.hashAll(strokes));

  static bool _sameStrokes(List<BrushStroke> a, List<BrushStroke> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}

// ————————————————————————— 组合语义（着色器的规格） —————————————————————————

/// 传给着色器前的紧凑有效序列。
///
/// 停用、没涂过的画笔、以及没有权重纹理时的画笔都不占槽位。紧凑化很关键：
/// 「相减 / 相交 / 并集」作用于**紧邻前面的那一组**，如果中间夹一个停用蒙版，
/// 不紧凑就会扣到一个权重恒为 0 的空组上，效果凭空消失。
///
/// [hasBrush] 表示这次渲染是否真的生成了画笔权重纹理。
List<Mask> effectiveMasks(List<Mask> masks, {required bool hasBrush}) {
  final out = <Mask>[];
  for (final m in masks) {
    if (!m.enabled) continue;
    if (m.isBrush && (!hasBrush || !m.hasInk)) continue;
    out.add(m);
    if (out.length >= kMaxMasks) break;
  }
  return out;
}

/// 按「组」模型把逐像素的原始权重归组。
///
/// 这是 `adjust.frag` 里 `combineMaskWeights()` 的 Dart 镜像，用来：
/// ① 单元测试把组合语义钉死；② 真机验收时对照 GPU 结果。
/// **两边必须同步修改**，注释里也写了同一条规则。
///
/// 规则：从第 0 个开始（它的 combine 恒按 add 处理）；往后遇 add 就开启新组，
/// 遇 subtract / intersect / union 就修正当前组的权重并把自己清零。
/// 并集取 `max(a, b)`（集合意义上的并，边缘不会因叠加而变亮）。
List<double> combineMaskWeights(
  List<double> weights,
  List<MaskCombine> combines,
) {
  assert(weights.length == combines.length);
  final w = [...weights];
  var group = 0;
  for (var i = 1; i < w.length; i++) {
    final op = combines[i];
    if (op == MaskCombine.add) {
      group = i;
    } else if (op == MaskCombine.subtract) {
      w[group] = math.max(0.0, w[group] - w[i]);
      w[i] = 0.0;
    } else if (op == MaskCombine.union) {
      w[group] = math.max(w[group], w[i]);
      w[i] = 0.0;
    } else {
      w[group] *= w[i];
      w[i] = 0.0;
    }
  }
  return w;
}

/// [index] 这个修正型蒙版作用于有效序列里的哪一组；返回 -1 表示它自己开新组。
int maskGroupTarget(List<Mask> effective, int index) {
  if (index <= 0 || index >= effective.length) return -1;
  if (effective[index].combine == MaskCombine.add) return -1;
  for (var i = index - 1; i >= 1; i--) {
    if (effective[i].combine == MaskCombine.add) return i;
  }
  // 第 0 个恒作为组（即使 sidecar 被手改成 subtract）。
  return 0;
}
