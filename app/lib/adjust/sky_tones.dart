import 'adjust_schema.dart';

/// 一档天色：三个数的组合，点一下把「上方那片天」换成某个时段。
///
/// **为什么是档位而不是贴图。** 换天空在商业修图里通常是「图库天空 +
/// 蒙版合成」，那要素材库、要版权、要按分辨率缩放。而用户真正想要的
/// 是「把灰天换成蓝天」这种粗粒度的选择——四档天色用渐变两端色加一个
/// 云量常数就能表达完整，还顺带解决了素材问题。
///
/// **每档都写满三个键**（色调 / 强度 / 浓度）。理由与肤色四档、眉形四档
/// 一样：档与档是互斥的观感，从「黄昏」切到「晴空」时如果强度没写回去，
/// 用户看到的是「点了没反应」。
///
/// `skyTone` 的取值必须是**整数**：滑杆是 0..100 的整数档，写成 33.3 会
/// 被四舍五入成 33，胶囊点完之后自己就不亮了（匹配容差只有 0.5）。
class SkyTone {
  /// 稳定标识，用于提示文案与测试；不进文档。
  final String id;

  /// 胶囊上的文字，两字为限。
  final String title;

  /// 提示里那句「这一档长什么样」。
  final String tip;

  /// 参数键 → 目标值（有效值空间），**三个键都要写满**。
  final Map<String, double> values;

  const SkyTone({
    required this.id,
    required this.title,
    required this.tip,
    required this.values,
  });
}

/// 四种天色，按「从亮到暗」排。
///
/// 浓度（`skyDepth`）刻意分档：晴空最高（天要蓝得起来，但留 4 点余量——
/// 拉满 100 时四档之间再没有可调的余地）、黄昏略低（紫调过饱和会发脏）、
/// 阴天最低（灰天本来就没什么色）、夜空居中（太浓会看不出云的层次）。
///
/// 强度统一 85 而不是 100：留一点原天的底色，边缘（树梢、屋檐、发丝）
/// 过渡才自然。100 的场合留给用户自己拖。
const List<SkyTone> skyTones = [
  SkyTone(
    id: 'clear',
    title: '晴空',
    tip: '正蓝到浅青，云是白的',
    values: {'skyTone': 0, 'skyAmt': 85, 'skyDepth': 96},
  ),
  SkyTone(
    id: 'dusk',
    title: '黄昏',
    tip: '顶上墨紫、地平线橙，云镶金边',
    values: {'skyTone': 33, 'skyAmt': 85, 'skyDepth': 80},
  ),
  SkyTone(
    id: 'overcast',
    title: '阴天',
    tip: '灰白一片，云最厚，适合低调片子',
    values: {'skyTone': 67, 'skyAmt': 80, 'skyDepth': 45},
  ),
  SkyTone(
    id: 'night',
    title: '夜空',
    tip: '深靛到藏青，不放云',
    values: {'skyTone': 100, 'skyAmt': 85, 'skyDepth': 70},
  ),
];

/// 四档涉及的全部参数键（并集）。
Set<String> get skyToneKeys => {
      for (final s in skyTones) ...s.values.keys,
    };

/// 按 id 找一档，找不到返回 null（不抛：旧存档里的 id 不该让页面崩）。
SkyTone? skyToneById(String id) {
  for (final s in skyTones) {
    if (s.id == id) return s;
  }
  return null;
}

/// 一档里越界的值夹回参数范围。
double skyToneValueFor(SkyTone tone, String key) {
  final p = AdjustSchema.byKey[key]!;
  return tone.values[key]!.clamp(p.min, p.max).toDouble();
}

/// 「当前参数正好是这一档」的容差。
///
/// 与肤色四档同一口径：滑杆是整数档，0.5 就是「同一个整数」。
const double skyToneMatchEpsilon = 0.5;

/// 当前参数是否**正好**等于这一档。判据是值相等而不是「上次点过谁」：
/// 用户自己推了强度之后这一档就不成立了，胶囊要自己灭掉。
bool skyToneMatches(SkyTone tone, double Function(String key) valueOf) {
  for (final key in tone.values.keys) {
    final target = skyToneValueFor(tone, key);
    if ((valueOf(key) - target).abs() > skyToneMatchEpsilon) return false;
  }
  return true;
}

/// 天色四档该不该画在**当前这一页**。
///
/// 与 `showsSkinToneRow` / `showsBrowShapeRow` 同一判据：这一页的参数里
/// 有没有四档要写的全部键。用数据判而不是「这一格是不是背景环境」——
/// 否则切到「头发」「衣物」页时，顶上照样挂着四个天空选项。
bool showsSkyToneRow(Iterable<String> pageKeys) {
  final have = pageKeys.toSet();
  return have.containsAll(skyToneKeys);
}
