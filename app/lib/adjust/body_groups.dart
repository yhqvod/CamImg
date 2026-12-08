import 'package:flutter/material.dart' show IconData, Icons;

import 'adjust_schema.dart';

/// 身形工作区里的一个分类。
///
/// 和 [PortraitGroup] 一样是**数据**不是页面里的 switch：加一项身形参数
/// 只改这张表，滑杆列表、底部栏、单测三处自动跟上。整张表必须把所有
/// `AdjustGroup.body` 参数各覆盖一次（有测试盯着）。
class BodyGroup {
  /// 面板与底部栏上显示的名字。
  final String title;

  /// 这一组包含的参数键，**顺序即面板里的行顺序**。
  final List<String> keys;

  /// 二级胶囊上的图标。
  ///
  /// 放在数据里而不是页面里另起一个「第 i 个分类配第 i 个图标」的数组：
  /// 那种写法只要有人调换一次分组顺序，图标就全错位，而且不报错。
  final IconData icon;

  /// 这一组是不是必须有「裆线」才能算。
  ///
  /// 半身照、长裙、并腿站姿都拿不到裆线。这类组的滑杆会置灰并说明原因，
  /// 而不是拉了半天没反应——「拉不动」和「没这个功能」在用户眼里是一回事。
  final bool needsLegs;

  const BodyGroup(this.title, this.keys, this.icon, {this.needsLegs = false});
}

/// 四个分类：整体 / 肩颈 / 腰腿 / 比例。
///
/// 分法照「先整体、再局部」的修图顺序（像素蛋糕的教程也是这个顺序）：
/// - **整体**是整个人一起变（塑形、增高、小头）；
/// - **肩颈**解决斜方肌与肩线；
/// - **腰腿**是收窄类；
/// - **比例**只动长度。
///
/// 之前没有这一层：美颜只有「皮肤 / 五官 / 妆容」，身形根本没有入口。
const List<BodyGroup> bodyGroups = [
  BodyGroup('整体', [
    'bodyAuto',
    // 「瘦身」排在塑形之后：塑形按轮廓半宽衰减（保边），瘦身是一整段
    // 躯干往里收（更狠）。先给温和的那根，再给狠的。
    'slimBody',
    'heighten',
    'smallHead',
  ], Icons.accessibility_new),
  BodyGroup('肩颈', [
    'slimNeck',
    'neckLength',
    'swanNeck',
    'rightShoulder',
    'shoulderWidth',
  ], Icons.airline_seat_recline_normal),
  BodyGroup('胸臀', [
    'chestUp',
    'chestFull',
    'hipUp',
  ], Icons.favorite_outline),
  BodyGroup('腰腿', [
    'waistLength',
    'slimWaist',
    'slimArm',
    'slimThigh',
    'slimShank',
  ], Icons.straighten, needsLegs: true),
  BodyGroup('比例', [
    'lengthenLeg',
    'legThigh',
    'legShank',
  ], Icons.height, needsLegs: true),
];

/// 这一组里的参数对象，顺序与 [BodyGroup.keys] 一致。
List<AdjustParam> bodyParams(int index) => [
      for (final k in bodyGroups[index].keys) AdjustSchema.byKey[k]!,
    ];

/// 身形面板里「这滑杆现在能不能用」的唯一判据。
///
/// 分三种失败：
/// - 没有锚点（`coverage == none`）→ 整组都不能用；
/// - 半身照（拿不到裆线）→ 腿类不能用；
/// - 有锚点但参数本身可以在半身上算（塑形 / 瘦腰 / 肩颈）→ 照常可用。
bool bodyKeyEnabled(String key, {required bool hasAnchor, required bool hasLegs}) {
  if (!hasAnchor) return false;
  const legOnly = {
    'slimThigh',
    'slimShank',
    'lengthenLeg',
    'legThigh',
    'legShank',
  };
  if (legOnly.contains(key) && !hasLegs) return false;
  return true;
}
