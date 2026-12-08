import 'adjust_schema.dart';

/// 一种眉形：四个数的组合，点一下把「画在眉毛上的那一道」改成某个走势。
///
/// **为什么要有这个东西。** 眉妆的四根滑杆（眉影 / 眉峰 / 眉粗细 / 眉色）
/// 各自都很好懂，问题是普通人不知道「眉峰 -30 和 +30 分别长什么样」。四颗
/// 胶囊把常见走势直接给出来，用户点一个先看效果，再决定往哪边推。
///
/// **和 `beauty_style.dart` 里那四档风格的一个关键差别：这里每档都写满四个
/// 键，包括 0。**
/// 一键风格只写非默认值（`values.length` 要当「改了几项」显示），但眉形是
/// **互斥的形状**：从「柳叶」切到「原眉」，如果 `browTone` 没被写回 0，
/// 原眉会带着柳叶的冷灰眉色——用户看到的是「点原眉没反应」。
///
/// **档与档之间必须真的不一样。** 四档如果只是浓度不同，它就退化成一根
/// 滑杆（这条教训来自一键美颜那四档）。所以这里的差别落在**走势**上：
/// 眉峰的高低、线宽、冷暖各占一头，`test/brow_shape_test.dart` 里逐条钉住。
class BrowShape {
  /// 稳定标识，用于提示文案与测试；不进文档。
  final String id;

  /// 胶囊上的文字，两字为限。
  final String title;

  /// 提示里那句「这一档长什么样」。
  final String tip;

  /// 参数键 → 目标值（有效值空间），**四个键都要写满**。
  final Map<String, double> values;

  const BrowShape({
    required this.id,
    required this.title,
    required this.tip,
    required this.values,
  });
}

/// 四种眉形，按「改动从小到大」排。
///
/// **眉影（浓度）的分配是有讲究的：原眉 55，另外三档 70~62。** 原眉只承诺
/// 「补浓」，轻一点更像自己的眉；另外三档承诺的是**走势**，而走势要看得见
/// 就得先有足够浓度的色带——真机上 62 的眉影把「平眉 / 挑眉」的峰值差
/// （约 15px）压得几乎读不出来，70 才在整脸尺度上分得开。上限仍是 100 以内：
/// 推到 100 时眉间的皮肤会被压成一片深色，那已经不是「补」了。
///
/// 没有图标是刻意的：一条胶囊里图标加字在 360dp 上就只剩几 dp 余量，
/// 而眉形这四个词本身已经够短、够具体——图标只会把它们挤到换行。
const List<BrowShape> browShapes = [
  // ——— 原眉：不动走势，只补浓 ———
  //
  // 这一档存在的意义是「先试试颜料是什么样」。很多人眉毛并不缺形状，
  // 只是拍出来稀，需要的就是这一档。
  BrowShape(
    id: 'native',
    title: '原眉',
    tip: '顺着自己长的眉，只补浓',
    values: {
      'browTint': 55,
      'browArch': 0,
      'browWeight': 0,
      'browTone': 0,
    },
  ),

  // ——— 平眉：眉峰压低，整条近乎直线 ———
  //
  // 眉峰压到 -85（约 0.085 倍眉长，≈10px）。**不能更大：** 颜料只能把已有
  // 的毛压暗，压不出新的毛；压得太狠，色带整条滑到毛下方，眉下多出一条
  // 灰影。真要改眉形是「眉毛」那五根几何滑杆的事。
  // 线宽 +12 是补偿：压平之后眉毛的可见面积变小，不加宽会显得更稀。
  BrowShape(
    id: 'flat',
    title: '平眉',
    tip: '眉峰压平、眉尾补实，走势更直线',
    values: {
      'browTint': 70,
      'browArch': -85,
      'browWeight': 14,
      'browTone': 8,
    },
  ),

  // ——— 挑眉：眉峰抬起，眉尾上扬 ———
  //
  // +85 是把浓淡的峰值推到毛的上缘——再高就出了毛，成了额头上的一片灰。
  // 线宽略收（-8），否则抬起来的中段会显得特别粗。
  BrowShape(
    id: 'arch',
    title: '挑眉',
    tip: '浓淡的峰值往眉峰上缘推',
    values: {
      'browTint': 70,
      'browArch': 85,
      'browWeight': -8,
      'browTone': 0,
    },
  ),

  // ——— 柳叶：细而弯，眉尾收尖 ———
  //
  // 线宽 -45 收到 0.048 倍眉长，只覆盖毛的中间一条：出来的效果是「眉毛
  // 变细了」——上下两层浅色的绒毛留着，反而更像自己的眉。
  // 眉峰只抬 35：柳叶的弯是**弧度**不是**折角**，抬到挑眉那个量级就变味。
  // 眉色偏冷（-12）：细眉配暖棕会显得像画的，冷一点更像自己的毛。
  BrowShape(
    id: 'willow',
    title: '柳叶',
    tip: '只补中间一条，眉看起来更细',
    values: {
      'browTint': 62,
      'browArch': 35,
      'browWeight': -45,
      'browTone': -12,
    },
  ),
];

/// 四档涉及的全部参数键（并集）。
Set<String> get browShapeKeys => {
      for (final s in browShapes) ...s.values.keys,
    };

/// 按 id 找一档，找不到返回 null（不抛：旧存档里的 id 不该让页面崩）。
BrowShape? browShapeById(String id) {
  for (final s in browShapes) {
    if (s.id == id) return s;
  }
  return null;
}

/// 一档里越界的值夹回参数范围。
///
/// 正常用不到（表里是手写的），但参数范围以后可能收窄——收窄之后这四档
/// 应该继续能用，而不是写进一个着色器要钳住的值。
double browShapeValueFor(BrowShape shape, String key) {
  final p = AdjustSchema.byKey[key]!;
  return shape.values[key]!.clamp(p.min, p.max).toDouble();
}

/// 「当前参数正好是这一档」的容差。
///
/// 滑杆是整数档，0.5 就是「同一个整数」；写成 1e-6 会因为 `12.0000001`
/// 这种浮点尾巴让胶囊在点完之后自己不亮——那种 bug 最难解释。
const double browShapeMatchEpsilon = 0.5;

/// 当前参数是否**正好**等于这一档的形状。
///
/// 用途只有一个：让胶囊亮起「现在就是它」。所以判据必须是**值相等**，
/// 而不是「上次点过谁」——用户推了一根滑杆之后，胶囊要自己灭掉；否则
/// 它会一直宣称一个已经不成立的形状，比不亮更糟。
///
/// [valueOf] 取的是**有效值**（叠加了预设之后的那份），不是文档里的手调值：
/// 面板上滑杆显示什么、这里就比什么，用户看到的和胶囊亮的一致。
///
/// 四档里「原眉」的眉影是 55，而复位后是 0，所以**复位不会误亮任何一档**。
bool browShapeMatches(BrowShape shape, double Function(String key) valueOf) {
  for (final key in shape.values.keys) {
    final target = browShapeValueFor(shape, key);
    if ((valueOf(key) - target).abs() > browShapeMatchEpsilon) return false;
  }
  return true;
}
