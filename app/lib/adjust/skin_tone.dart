import 'adjust_schema.dart';

/// 一种肤色档：四个数的组合，点一下把「皮肤这一片」推到某个色感。
///
/// **为什么要有这个东西。** 皮肤美化那七项里，「美白」「色温」两根滑杆
/// 各自都好懂，但普通人不知道「美白 30 + 色温 -16」是什么肤色——那是
/// 「粉白皮」这个名字才说得清的事。四颗胶囊把常见的四种肤色直接给出来，
/// 用户点一个先看，再决定往哪边推。
///
/// **和 [BrowShape] 一样，每档都写满四个键，包括 0。** 一键风格只写非默认
/// 值（`values.length` 要当「改了几项」显示），但肤色档是**互斥的色感**：
/// 从「粉白」切到「自然」，如果 `skinWarm` 没写回一个小值，自然档会带着
/// 粉白的冷调——用户看到的是「点自然没反应」。
///
/// **档与档之间必须真的不一样。** 四档如果只是「美白」一个数的差别，它就
/// 退化成了一根滑杆（这条教训来自一键美颜那四档）。所以这里四个维度各占
/// 一头：
///
/// | 档 | 美白 | 色温 | 平整 | 光泽 | 读法 |
/// |---|---|---|---|---|---|
/// | 自然 | 20 | +4 | 26 | 18 | 只清理，不改色 |
/// | 粉白 | 34 | -16 | 30 | 30 | 提亮 + 压暖 = 偏冷 |
/// | 暖白 | 30 | +20 | 26 | 24 | 提亮 + 加暖 |
/// | 健康 | 6 | +34 | 18 | 22 | 几乎不提亮，只加暖 |
class SkinTone {
  /// 稳定标识，用于提示文案与测试；不进文档。
  final String id;

  /// 胶囊上的文字，两字为限。
  final String title;

  /// 提示里那句「这一档长什么样」。
  final String tip;

  /// 参数键 → 目标值（有效值空间），**四个键都要写满**。
  final Map<String, double> values;

  const SkinTone({
    required this.id,
    required this.title,
    required this.tip,
    required this.values,
  });
}

/// 四种肤色，按「改动从小到大」排。
///
/// 「自然」放第一档：多数人点进来只想要「干净」，不想变成另一种肤色。
/// 四档的**美白**跨度刻意从 6 到 34——上限不推到 60 以上，是因为再往上
/// 眼白与牙齿会跟着泛白（着色器的皮肤权重在五官边界有软过渡），整张脸
/// 变成一片奶白，反而假。
const List<SkinTone> skinTones = [
  SkinTone(
    id: 'natural',
    title: '自然',
    tip: '只把皮肤弄干净，不改色',
    values: {
      'skinWhiten': 20,
      'skinWarm': 4,
      'skinEven': 26,
      'skinGloss': 18,
    },
  ),
  SkinTone(
    id: 'porcelain',
    title: '粉白',
    tip: '提亮并压暖，皮肤偏冷偏透',
    values: {
      'skinWhiten': 34,
      'skinWarm': -16,
      'skinEven': 30,
      'skinGloss': 30,
    },
  ),
  SkinTone(
    id: 'warmWhite',
    title: '暖白',
    tip: '提亮并加一点暖，气色好',
    values: {
      'skinWhiten': 30,
      'skinWarm': 20,
      'skinEven': 26,
      'skinGloss': 24,
    },
  ),
  SkinTone(
    id: 'healthy',
    title: '健康',
    tip: '几乎不提亮，只加暖，像晒过太阳',
    values: {
      'skinWhiten': 6,
      'skinWarm': 34,
      'skinEven': 18,
      'skinGloss': 22,
    },
  ),
];

/// 四档涉及的全部参数键（并集）。
Set<String> get skinToneKeys => {
      for (final s in skinTones) ...s.values.keys,
    };

/// 按 id 找一档，找不到返回 null（不抛：旧存档里的 id 不该让页面崩）。
SkinTone? skinToneById(String id) {
  for (final s in skinTones) {
    if (s.id == id) return s;
  }
  return null;
}

/// 一档里越界的值夹回参数范围。
double skinToneValueFor(SkinTone tone, String key) {
  final p = AdjustSchema.byKey[key]!;
  return tone.values[key]!.clamp(p.min, p.max).toDouble();
}

/// 「当前参数正好是这一档」的容差。
///
/// 滑杆是整数档，0.5 就是「同一个整数」；写成 1e-6 会因为 `12.0000001`
/// 这种浮点尾巴让胶囊在点完之后自己不亮——那种 bug 最难解释。
const double skinToneMatchEpsilon = 0.5;

/// 当前参数是否**正好**等于这一档。
///
/// 判据是**值相等**而不是「上次点过谁」：用户推了一根滑杆之后色感就不成立
/// 了，胶囊要自己灭掉；否则它会一直宣称一个已经不成立的状态，比不亮更糟。
///
/// [valueOf] 取**有效值**（叠加预设之后那份），与面板滑杆显示的一致。
bool skinToneMatches(SkinTone tone, double Function(String key) valueOf) {
  for (final key in tone.values.keys) {
    final target = skinToneValueFor(tone, key);
    if ((valueOf(key) - target).abs() > skinToneMatchEpsilon) return false;
  }
  return true;
}
