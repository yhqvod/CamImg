import 'package:flutter/material.dart';

/// 一行胶囊按钮：放得下就排一行、右侧那组贴右；放不下就自动换行，**绝不裁切**。
///
/// 为什么需要它：蒙版工具行原来是 `SizedBox(height: 30)` + `Row` + `Spacer`，
/// 八个胶囊（线性/径向/亮度/颜色/反转/停用/重置/移除）在 411dp 的模拟器上
/// 刚好塞得下、只剩 30dp 余量。换到 360dp 的手机、或者用户把系统字体调大
/// 一档，最后一个「移除」就被画出屏幕——它是**删除蒙版**的入口，看不见就
/// 等于没有这个功能。定高的行还有一个隐患：字号放大后文字比 30 还高，纵向
/// 一样会被切。
///
/// 规则：
/// - 够宽：左侧 [chips] 一行，右侧 [actions] 贴右，和原来的 `Spacer` 效果一致；
/// - 中等宽（< [twoRowWidth]）：胶囊一行、动作组另起一行贴右。不给「动作组
///   挤在第一行右边、其余胶囊掉到第二行」那种读起来顺序颠倒的样子；
/// - 极窄（< [minTwoGroupWidth]）：两组并排会把左侧压成一个都放不下，改成
///   一个整体 Wrap。
///
/// 高度不写死：胶囊自己用最小高度兜底，字号变大时整体长高。
class AdaptiveChipRow extends StatelessWidget {
  const AdaptiveChipRow({
    super.key,
    required this.chips,
    this.actions = const <Widget>[],
    this.spacing = 5,
    this.runSpacing = 6,
    this.crossAxisAlignment = CrossAxisAlignment.start,
    this.minTwoGroupWidth = 232,
    this.twoRowWidth = 380,
  });

  /// 左侧那组（类型 / 工具）。
  final List<Widget> chips;

  /// 右侧那组（重置 / 移除）。留空就是纯换行列表。
  final List<Widget> actions;

  final double spacing;
  final double runSpacing;
  final CrossAxisAlignment crossAxisAlignment;

  /// 小于这个宽度就不再分左右两组——两组并排会把左侧压得一个都放不下。
  final double minTwoGroupWidth;

  /// 小于这个宽度就让动作组另起一行。
  ///
  /// 380 是按「六个两字胶囊 + 两个动作胶囊」（约 347dp）加一点余量定的：
  /// 360dp 的手机上单行放不下，双行才读得顺。胶囊数量变了要跟着调，
  /// 但就算不调也只是「排得难看」，不会裁切——裁切由 Wrap 兜住。
  final double twoRowWidth;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        if (actions.isEmpty || width < minTwoGroupWidth) {
          return Wrap(
            spacing: spacing,
            runSpacing: runSpacing,
            children: [...chips, ...actions],
          );
        }
        if (width < twoRowWidth) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(spacing: spacing, runSpacing: runSpacing, children: chips),
              SizedBox(height: runSpacing),
              // 动作组单独一行、贴右：重置 / 移除是低频且破坏性的操作，
              // 固定贴右比跟着内容换行更好找，也不容易被误触。
              Align(
                alignment: Alignment.centerRight,
                child: Wrap(
                  spacing: spacing,
                  runSpacing: runSpacing,
                  children: actions,
                ),
              ),
            ],
          );
        }
        return Row(
          crossAxisAlignment: crossAxisAlignment,
          children: [
            // Expanded + Wrap：左侧拿到剩余宽度，不够就自己换行；
            // 右侧是固定内容（最多两个胶囊），不参与压缩。
            Expanded(
              child: Wrap(
                spacing: spacing,
                runSpacing: runSpacing,
                children: chips,
              ),
            ),
            SizedBox(width: spacing),
            Wrap(
              spacing: spacing,
              runSpacing: runSpacing,
              children: actions,
            ),
          ],
        );
      },
    );
  }
}
