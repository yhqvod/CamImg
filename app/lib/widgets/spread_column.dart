import 'package:flutter/material.dart';

/// 一行参数的默认高度：编辑页的滑杆就是 `LrSlider(height: 36)`，它是
/// 一个定高 `SizedBox`，量出来的高度和这里写的一致——估算准了，居中才准。
const double kParamRowHeight = 36;

/// 把一列参数按可用高度摊开、并整体垂直居中。
///
/// 编辑页的参数面板统一到 6/10 屏高以后，参数少的模块（细节两项、白平衡
/// 四项）如果紧贴顶部一行挨一行地排，底下会空出一大片，看起来像内容掉到
/// 了上半截。这里做两件事：
///
/// 1. 行距随可用高度增长（[minGap] ~ [maxGap]，再多就散架）；
/// 2. 行距吃到上限还有余量时，上下各分一半，整组参数居中。
///
/// 「行高 × 行数」只是一个估算值，因为实际子级可能是滑杆、也可能是别的高
/// 度接近的控件；用它算间距足够稳定，也避免了 `IntrinsicHeight` 在可滚动
/// 容器里的性能与报错问题。
class SpreadColumn extends StatelessWidget {
  const SpreadColumn({
    super.key,
    required this.children,
    this.rowHeight = kParamRowHeight,
    this.naturalHeight,
    this.minGap = 10,
    this.maxGap = 34,
  });

  final List<Widget> children;
  final double rowHeight;

  /// 子级们自身的实际总高度。给定时优先于 `rowHeight × 行数`——当这一列
  /// 里混着高度差别很大的控件（色带 42、说明行 26、滑杆 38）时，用平均
  /// 行高估算会让间距算偏，整组看起来仍然不在正中。
  final double? naturalHeight;
  final double minGap;
  final double maxGap;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final n = children.length;
        if (n == 0) return const SizedBox.shrink();
        final natural = naturalHeight ?? n * rowHeight;
        // 面板没给高度（例如被塞进滚动视图）时按最小间距排，别算成无穷大。
        final gap = c.maxHeight.isFinite
            ? ((c.maxHeight - natural) / (n + 1)).clamp(minGap, maxGap)
            : minGap;
        final content = natural + gap * (n + 1);
        final slack = c.maxHeight.isFinite && content < c.maxHeight
            ? (c.maxHeight - content) / 2
            : 0.0;
        return SingleChildScrollView(
          // 内容本来就放得下时不该能滚，拉伸手势留给画面。
          physics: slack > 0 ? const NeverScrollableScrollPhysics() : null,
          child: Padding(
            // 上下各补同样的余量，配合首尾各一个 gap，整组参数才是严格居中
            // 的（只补顶部会差一个行距，看起来仍然偏上）。
            padding: EdgeInsets.only(top: slack, bottom: slack),
            child: Column(
              children: [
                SizedBox(height: gap),
                for (final child in children) ...[
                  child,
                  SizedBox(height: gap),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
