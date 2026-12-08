import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/theme_widgets.dart';

/// 「我的」页里一行设置卡片的统一骨架。
///
/// 之前这一页有三种长相：接收照片 / 预设是「38 图标块 + 标题 + 副标题 + 箭头」
/// 的卡片，外观是一排没有卡片的按钮，界面主题是一条 54 高的裸行，震动反馈
/// 又是另一种内边距。同一页里三种骨架，看上去就像三个不同年代做的模块。
///
/// 收成一个组件后，差别只剩右侧的那一格：
/// - 有下一页 → [SettingsTile.onTap] + 箭头（或 [SettingsTile.trailing] 换成别的）
/// - 只是一个取值 → [SettingsTile.value] 显示当前值 + 箭头
/// - 是个开关 → 传一个 [Switch] 当 trailing，不传 onTap
///
/// [iconBox] 固定 38，所有行的标题左边缘落在同一条竖线上。
class SettingsTile extends StatelessWidget {
  const SettingsTile({
    super.key,
    required this.title,
    required this.subtitle,
    this.icon,
    this.leading,
    this.value,
    this.trailing,
    this.onTap,
    this.semanticLabel,
  }) : assert(icon != null || leading != null, '必须给 icon 或 leading');

  final String title;
  final String subtitle;

  /// 左侧图标块里的图标；给了 [leading] 时忽略。
  final IconData? icon;

  /// 自定义左侧内容（例如主题色卡），放在同一个 38×38 的圆角块里。
  final Widget? leading;

  /// 箭头左侧的当前值，例如「跟随系统」「静默暗室」。
  final String? value;

  /// 右侧控件。传了就完全接管箭头的位置。
  final Widget? trailing;

  final VoidCallback? onTap;
  final String? semanticLabel;

  /// 图标块边长。所有行共用，保证标题起始位置一条竖线。
  static const double iconBox = 38;

  /// 行高。给的是下限，Switch 撑到 48 也不会把这一行顶高。
  ///
  /// 72 是 Material 两行列表的标准高度。不把开关缩小来迁就 64——缩过的
  /// Switch 命中区只有 40×34，比 48 的触控下限还小；宁可整页高 8dp。
  static const double rowHeight = 74;

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    final boxRadius = t.radius > 8 ? 11.0 : 2.0;

    final body = Container(
      constraints: const BoxConstraints(minHeight: rowHeight),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: themedCardDecoration(t),
      child: Row(
        children: [
          Container(
            width: iconBox,
            height: iconBox,
            alignment: Alignment.center,
            // 主题色卡要铺满这一格，圆角靠裁剪切出来。
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: t.highlightSoft,
              borderRadius: BorderRadius.circular(boxRadius),
            ),
            child: leading ?? Icon(icon, size: 20, color: t.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: t.text,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: t.subtext, fontSize: 10.5),
                ),
              ],
            ),
          ),
          if (value != null) ...[
            const SizedBox(width: 8),
            Text(
              value!,
              style: TextStyle(color: t.subtext, fontSize: 11.5),
            ),
          ],
          if (trailing != null) ...[
            const SizedBox(width: 6),
            trailing!,
          ] else if (onTap != null) ...[
            const SizedBox(width: 4),
            Icon(Icons.chevron_right, size: 20, color: t.faint),
          ],
        ],
      ),
    );

    if (onTap == null) {
      return Semantics(
        container: true,
        label: semanticLabel ?? title,
        child: body,
      );
    }
    return Semantics(
      button: true,
      label: semanticLabel ?? title,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: body,
      ),
    );
  }
}
