import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 调整面板标题后的「效果开关」（Lightroom 的眼睛按钮）。
///
/// - **点按**：持久切换本面板的效果，再点一次恢复。每个面板各自记住状态。
/// - **长按**：按住期间临时反转当前面板的开关，松手立刻恢复。这是用来
///   快速对比「有 / 没有这一组调整」的，不改变点按留下的状态。
///
/// 只负责发信号，实际把哪些参数从预览里抹掉由 [module_preview.dart] 决定。
class EyeToggleButton extends StatelessWidget {
  const EyeToggleButton({
    super.key,
    required this.hidden,
    required this.edited,
    required this.panelName,
    required this.onToggle,
    required this.onPeek,
    this.theme,
  });

  /// true = 本面板效果当前被隐藏（闭眼 + 高亮）。
  final bool hidden;

  /// 本面板有没有实际改动，只用来决定普通态图标是主色还是次要色。
  final bool edited;
  final String panelName;

  /// 点按后的目标状态。
  final ValueChanged<bool> onToggle;

  /// 长按开始 true / 结束或取消 false。
  final ValueChanged<bool> onPeek;

  /// 单测里可以注入固定主题，不用依赖全局 [appTheme]。
  final AppTheme? theme;

  @override
  Widget build(BuildContext context) {
    final t = theme ?? appTheme;
    final sel = t.selectedColors;
    final state = hidden ? '已隐藏' : '显示中';
    // 这里不能用 Tooltip：它自己挂了长按手势来弹提示，会在手势竞技场里
    // 把「按住临时对比」抢走（真机表现为长按只冒出一条提示、画面不变）。
    // 语义标签交给 Semantics，它不参与手势竞争。
    return Semantics(
      label: '$panelName 效果：$state，点按开关，长按临时对比',
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onToggle(!hidden),
        // 长按与点按在同一竞技场里互斥：长按胜出后 onTap 会被取消，
        // 所以「按住看一下」松手不会顺手把开关翻过去。
        onLongPressStart: (_) => onPeek(true),
        onLongPressEnd: (_) => onPeek(false),
        onLongPressCancel: () => onPeek(false),
        child: Container(
          width: 26,
          height: 26,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: hidden ? sel.fill : Colors.transparent,
            borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 6),
            border: hidden
                ? null
                : Border.all(color: t.line.withValues(alpha: 0.9), width: 0.7),
          ),
          child: Icon(
            hidden ? Icons.visibility_off_outlined : Icons.visibility_outlined,
            size: 15,
            color: hidden ? sel.text : (edited ? t.text : t.subtext),
          ),
        ),
      ),
    );
  }
}
