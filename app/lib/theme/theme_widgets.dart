import 'package:flutter/material.dart';

import 'app_theme.dart';

/// 主题化的公共控件：底栏、背景网格/光晕/纸纹、筛选片、卡片装饰、标题样式。
/// 页面通过它们体现「框架」差异，业务逻辑保持不动。

const List<IconData> kTabIcons = <IconData>[
  Icons.photo_library_outlined,
  Icons.person_outline,
];
const List<String> kTabLabels = <String>['照片库', '我的'];

TextStyle themedTitleStyle([AppTheme? theme]) {
  final t = theme ?? appTheme;
  return TextStyle(
    color: t.text,
    fontSize: t.bigTitle ? 26 : 16,
    fontWeight: t.bigTitle ? FontWeight.w800 : FontWeight.w600,
    letterSpacing: t.bigTitle ? -1.0 : (t.mono ? 0.6 : 0),
  );
}

/// 蓝图网格 / 玻璃光晕 / 胶片纸纹。放在 Stack 最底层。
Widget themedBackdrop([AppTheme? theme]) {
  final t = theme ?? appTheme;
  if (t.gridLines) {
    return CustomPaint(painter: _GridPainter(t.line), child: const SizedBox.expand());
  }
  if (t.glass) {
    return Stack(children: [
      const Positioned.fill(child: DecoratedBox(decoration: BoxDecoration())),
      Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.8, -0.7),
              radius: 0.9,
              colors: [t.accentBlock.withValues(alpha: 0.22), Colors.transparent],
            ),
          ),
        ),
      ),
      Positioned.fill(
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(0.9, 0.35),
              radius: 0.8,
              colors: [t.success.withValues(alpha: 0.14), Colors.transparent],
            ),
          ),
        ),
      ),
    ]);
  }
  if (t.paper) {
    return CustomPaint(painter: _PaperPainter(t.line), child: const SizedBox.expand());
  }
  return const SizedBox.shrink();
}

class _GridPainter extends CustomPainter {
  const _GridPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.30)
      ..strokeWidth = 0.6;
    const step = 18.0;
    for (double x = 0; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = 0; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_GridPainter oldDelegate) => oldDelegate.color != color;
}

class _PaperPainter extends CustomPainter {
  const _PaperPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withValues(alpha: 0.16)
      ..strokeWidth = 0.5;
    for (double y = 0; y <= size.height; y += 5) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(_PaperPainter oldDelegate) => oldDelegate.color != color;
}

/// 用主题背景包住页面内容。
Widget themedSurface({required Widget child, AppTheme? theme}) {
  final t = theme ?? appTheme;
  return Stack(children: [
    Positioned.fill(child: themedBackdrop(t)),
    Positioned.fill(child: child),
  ]);
}

BoxDecoration themedCardDecoration(AppTheme t, {bool selected = false}) {
  final borderColor = selected ? t.highlight : t.border;
  switch (t.layout) {
    case AppLayout.glass:
      return BoxDecoration(
        color: t.surface.withValues(alpha: 0.78),
        borderRadius: BorderRadius.circular(t.radius),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(color: t.highlight.withValues(alpha: 0.10), blurRadius: 18),
        ],
      );
    case AppLayout.analog:
      return BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(t.radius),
        border: Border.all(color: borderColor, width: selected ? 1.4 : 0.8),
        boxShadow: [
          BoxShadow(color: t.text.withValues(alpha: 0.08), blurRadius: 8),
        ],
      );
    case AppLayout.soft:
      return BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(t.radius),
        boxShadow: [
          BoxShadow(color: t.text.withValues(alpha: 0.09), blurRadius: 16),
        ],
      );
    case AppLayout.editorial:
    case AppLayout.utility:
    case AppLayout.blueprint:
    case AppLayout.cinematic:
      return BoxDecoration(
        color: selected ? t.highlightSoft : t.surface,
        borderRadius: BorderRadius.circular(t.radius),
        border: Border.all(color: borderColor, width: 1),
      );
    case AppLayout.minimal:
      return BoxDecoration(
        color: selected ? t.highlightSoft : t.surface,
        borderRadius: BorderRadius.circular(t.radius),
        border: selected ? Border.all(color: t.highlight) : null,
      );
  }
}

/// 「已改动」标记点的配色（编辑页底栏模块图标右上角那个小圆）。
///
/// 这个点改过四轮：
/// 1. 直接取主题标记色 → 深色主题里它和选中态图标同色，糊成一个点；
/// 2. 拿标记色和**图标色**比对比度，不够就退成纯黑/纯白 → 灰色图标旁边
///    冒出一个黑点，用户说「颜色不够明显，也不像主题色」；
/// 3. 填充恒为主题色，可见性交给「极色描边」→ 浅底主题上变成「橙点套
///    一圈黑框」，用户说「这个黑框太丑了」；
/// 4. 现在：描边永远不取黑/白，而是**沿标记色自己的色相往暗（或往亮）
///    走**，走到刚好在底色上够看为止。柠檬绿压成深橄榄、朱红压成砖红，
///    描边读起来是「这个点的边」，而不是套在外面的一圈黑。
///
/// 这条规则对 8 套主题 × 浅/深两种外观都成立，测试遍历 16 种组合钉住：
/// 填充恒为主题色、描边与底色对比度 ≥ 3、描边色相与填充一致。
({Color fill, Color ring}) editedDotColors(AppTheme t) {
  final fill = t.highlight;
  // 标记色自己压得住底色：描边取底色，等于给圆点开一圈「透气缝」，
  // 视觉上只有圆点，没有框。
  if (contrastRatio(fill, t.bar) >= 3.0) {
    return (fill: fill, ring: t.bar);
  }
  return (fill: fill, ring: _edgeOn(fill, t.bar));
}

/// 沿 [base] 的色相往黑（底色偏亮时）或往白（底色偏暗时）走到对比度达标。
///
/// 线性插值只会等比缩放通道，色相基本不变——所以得到的永远是「同色更深
/// 或更浅的一档」，不会突然出现一圈与主题无关的黑边。
Color _edgeOn(Color base, Color bg) {
  final towardWhite = bg.computeLuminance() < 0.5;
  final anchor = towardWhite ? Colors.white : Colors.black;
  var edge = base;
  for (var i = 1; i <= 24; i++) {
    edge = Color.lerp(base, anchor, i / 24)!;
    if (contrastRatio(edge, bg) >= 3.0) break;
  }
  return edge;
}

/// 带「已改动」标记点的模块图标。
///
/// 标记点的位置经过两轮调整：早先是 10px、往图标方框里内缩 4px，结果点是
/// 压在图标笔画上的，放大看像糊了一坨；现在缩到 7px，并整体往右上挪到方框
/// **外面**——圆心已经离开图标区域，只在右上角切点上碰一下，读起来是「一
/// 个独立的小点挂在图标旁边」，不是粘在图标身上。
class EditedMarkIcon extends StatelessWidget {
  const EditedMarkIcon({
    super.key,
    required this.icon,
    required this.color,
    required this.edited,
    this.size = 21,
  });

  /// 标记点直径。10 → 7：底栏一格只有 62 宽，10 的点在 21 的图标旁边
  /// 已经和图标一个量级了。
  static const double dotSize = 7;

  /// 标记点相对图标方框右上角的偏移（负值 = 往外）。7px 的点放在
  /// -7 处，左边界正好贴齐图标右边界、下边界离开图标顶边 2px，再靠
  /// 圆形的弧线让出一个看得见的缝。
  static const Offset dotOffset = Offset(-7, -7);

  final IconData icon;
  final Color color;
  final bool edited;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = editedDotColors(appTheme);
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(child: Icon(icon, size: size, color: color)),
          if (edited)
            Positioned(
              right: dotOffset.dx,
              top: dotOffset.dy,
              child: Container(
                key: const ValueKey('edited-dot'),
                width: dotSize,
                height: dotSize,
                decoration: BoxDecoration(
                  color: c.fill,
                  shape: BoxShape.circle,
                  border: Border.all(color: c.ring, width: 1),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 筛选片的垂直留白与行盒倍数，两种形态共用。
///
/// 以前只用 `padding: vertical 8` 撑高度，文字行盒完全由字体自身的
/// ascent / descent 决定——等宽（IBM Plex Mono）和衬线（Noto Serif）
/// 的上下留白天生不对称，于是同一排 chip 在不同主题里文字一高一低。
/// 现在改成「固定行盒比例 + [Alignment.center]」，文字始终落在几何中心。
const double _chipMinHeight = 26;
const double _chipPadV = 4;
const double _chipTextHeight = 1.25;

/// 筛选片：文字下划线 / 胶囊 / 线框方块 / 纸片，随主题切换。
class ThemedChip extends StatelessWidget {
  const ThemedChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });


  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    // 静默暗室 / 影院沉浸 / 暖调胶片用「纯文字 + 下划线」，
    // 其余主题用带框的筛选片（设计稿里它们都是描边方块或胶囊）。
    final bool plainText = t.layout == AppLayout.minimal ||
        t.layout == AppLayout.cinematic ||
        t.layout == AppLayout.analog;

    if (plainText) {
      return GestureDetector(
        onTap: onTap,
        child: Container(
          alignment: Alignment.center,
          constraints: const BoxConstraints(minHeight: _chipMinHeight),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: _chipPadV),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected ? t.highlight : Colors.transparent,
                width: selected ? 2 : 0,
              ),
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? t.text : t.subtext,
              fontSize: 11.5,
              // 行盒按 fontSize 等比算，不跟字体的 ascent/descent 走。
              // 等宽 / 衬线主题的字形上下留白天生不对称，不写 height 时
              // 文字会肉眼可见地偏上或偏下。
              height: _chipTextHeight,
              fontWeight: selected ? FontWeight.w700 : FontWeight.normal,
              letterSpacing: t.mono ? 0.4 : 0,
            ),
          ),
        ),
      );
    }

    // 直角主题用主题自己的小圆角（蓝图 0、霓虹 2、编辑部 2），
    // 柔和主题用大圆角（玻璃 22、柔光 18）。
    final bool strongBorder = t.layout == AppLayout.utility ||
        t.layout == AppLayout.blueprint ||
        t.layout == AppLayout.editorial;
    final sel = t.selectedColors;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        alignment: Alignment.center,
        constraints: const BoxConstraints(minHeight: _chipMinHeight),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: _chipPadV),
        decoration: BoxDecoration(
          color: selected ? sel.fill : (t.layout == AppLayout.glass
              ? t.chip.withValues(alpha: 0.6)
              : t.chip),
          borderRadius: BorderRadius.circular(t.radius),
          border: Border.all(
            color: selected ? sel.border : (strongBorder ? t.border : t.line),
            width: strongBorder ? 1 : 0.7,
          ),
          boxShadow: t.layout == AppLayout.soft && selected
              ? [BoxShadow(color: t.highlight.withValues(alpha: 0.18), blurRadius: 10)]
              : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? sel.text : t.subtext,
            fontSize: 11,
            // 同上：固定行盒比例，避免字体 metrics 把文字顶偏。
            height: _chipTextHeight,
            fontWeight: selected ? FontWeight.w700 : FontWeight.normal,
          ),
        ),
      ),
    );
  }
}

/// 小节标题：一条细线 + 标题字，右侧可挂动作。
///
/// 主题里的「小节」靠排版而不是卡片堆叠来划分，所以这条线要跟着主题的
/// line 走，硬边主题用实线，柔和主题用更浅的一条。
class ThemedSectionHeader extends StatelessWidget {
  const ThemedSectionHeader({
    super.key,
    required this.title,
    this.trailing,
    this.padding = const EdgeInsets.only(top: 2, bottom: 6),
  });

  final String title;
  final Widget? trailing;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    return Padding(
      padding: padding,
      child: Row(
        children: [
          Text(
            title,
            style: TextStyle(
              color: t.subtext,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
              letterSpacing: t.mono ? 0.8 : 0.4,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: t.hardEdges ? 1 : 0.6,
              color: t.line,
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 8),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// 描边小按钮：次级操作用。
///
/// 选中态走 [AppTheme.highlight] 而不是 accent——编辑部网格的 accent 是
/// 墨黑，用它画边框等于没有边框。
class ThemedOutlineButton extends StatelessWidget {
  const ThemedOutlineButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.selected = false,
    this.dense = false,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;

  /// 实底高亮（主操作）还是描边（次级操作）。
  final bool selected;

  /// 紧凑模式：更小的内边距，用于一行放多个的场合。
  final bool dense;

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    final enabled = onTap != null;
    final sel = t.selectedColors;
    final bg = selected
        ? sel.fill
        : (t.layout == AppLayout.glass
            ? t.chip.withValues(alpha: 0.55)
            : t.chip);
    final fg = selected ? sel.text : (enabled ? t.text : t.faint);
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: dense ? 9 : 12,
            vertical: dense ? 5 : 7,
          ),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 8),
            border: Border.all(
              color: selected ? sel.border : t.border,
              width: selected ? 1.2 : 0.8,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 13, color: fg),
                const SizedBox(width: 4),
              ],
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: dense ? 10.5 : 11.5,
                  fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                  letterSpacing: t.mono ? 0.3 : 0,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 分段控件：几个互斥模式只选一个。
///
/// 用整块的底色分节，选中段铺 [AppTheme.highlight] 实底——比两个独立
/// chip 更能表达「二选一」。
class ThemedSegmented extends StatelessWidget {
  const ThemedSegmented({
    super.key,
    required this.labels,
    required this.index,
    required this.onChanged,
    this.icons,
  });

  final List<String> labels;
  final List<IconData>? icons;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    final sel = t.selectedColors;
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.layout == AppLayout.glass
            ? t.chip.withValues(alpha: 0.55)
            : t.chip,
        borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 10),
        border: Border.all(color: t.border, width: 0.8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(i),
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: i == index ? sel.fill : Colors.transparent,
                    borderRadius:
                        BorderRadius.circular(t.hardEdges ? 1 : 8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      if (icons != null && i < icons!.length) ...[
                        Icon(
                          icons![i],
                          size: 13,
                          color: i == index ? sel.text : t.subtext,
                        ),
                        const SizedBox(width: 4),
                      ],
                      Text(
                        labels[i],
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: i == index ? sel.text : t.subtext,
                          fontSize: 11,
                          fontWeight:
                              i == index ? FontWeight.w600 : FontWeight.normal,
                          letterSpacing: t.mono ? 0.3 : 0,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 图标动作：图标在上、文字在下的一格。
///
/// 文字单行不折行是硬要求——之前用 spaceEvenly 排五个动作时，
/// 「水平翻转」被挤成两行，整个面板看起来像散架。
class ThemedIconAction extends StatelessWidget {
  const ThemedIconAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    final enabled = onTap != null;
    final fg = selected
        ? t.text
        : (enabled ? t.text : t.faint);
    return Expanded(
      child: Semantics(
        button: true,
        selected: selected,
        label: label,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 5),
            decoration: BoxDecoration(
              color: selected ? t.highlightSoft : Colors.transparent,
              borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 8),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 18, color: fg),
                const SizedBox(height: 3),
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: selected ? t.text : t.subtext,
                    fontSize: 9.5,
                    letterSpacing: t.mono ? 0.2 : 0,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 底部导航：每种框架一种形态。
class ThemedBottomBar extends StatelessWidget {
  const ThemedBottomBar({
    super.key,
    required this.index,
    required this.onTap,
  });

  final int index;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    switch (t.layout) {
      case AppLayout.glass:
        return _OuterPadding(
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: _BarBox(
                color: t.surface.withValues(alpha: 0.82),
                radius: 22,
                border: t.border,
                child: _icons(t, bg: t.surface, showLabels: true),
              ),
            ),
          ),
        );
      case AppLayout.minimal:
      case AppLayout.analog:
        return _OuterPadding(
          // heightFactor: 1 必须保留：Scaffold 给底栏的高度约束是「最多整屏」，
          // 不收口的话 Center 会把底栏撑满全屏，body 会被压成 0 高。
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380, minWidth: 300),
              child: _BarBox(
                color: t.surface,
                radius: 999,
                border: t.border,
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                child: _icons(t, bg: t.surface, showLabels: true),
              ),
            ),
          ),
        );
      case AppLayout.editorial:
        return _SolidBar(color: t.bar, child: _labels(t, bg: t.bar));
      case AppLayout.cinematic:
        return _SolidBar(color: t.bg, child: _labels(t, bg: t.bg));
      case AppLayout.utility:
      case AppLayout.blueprint:
        return _SolidBar(
            color: t.bar,
            border: t.border,
            child: _icons(t, bg: t.bar, showLabels: true));
      case AppLayout.soft:
        return _OuterPadding(
          child: Center(
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: _BarBox(
                color: t.surface,
                radius: 20,
                border: t.line,
                shadow: true,
                child: _icons(t, bg: t.surface, showLabels: true),
              ),
            ),
          ),
        );
    }
  }

  /// 底栏上的文字颜色。
  ///
  /// 底栏背景在不同主题里差别很大：编辑部网格是纯黑底、影院沉浸是近黑、
  /// 液态玻璃是深紫。用主题的 subtext 一刀切，在黑底上就几乎看不见了。
  /// 所以这里按底色重新算前景：底深就用浅字，底浅就用深字。
  static (Color idle, Color active) _onBar(AppTheme t, Color bg) {
    // 以前 idle 那行写的是 `dark ? t.subtext : t.subtext`——两支一样，
    // 等于没做适配：编辑部网格的纯黑底栏上，灰色标签只剩 3.1:1。
    // 现在直接按底栏底色现算，选中项的高光色也一样过一遍对比度。
    final ink = t.inkOn(bg);
    return (ink.subtext, readableOn(t.highlight, bg, min: 4.5));
  }

  Widget _icons(AppTheme t, {required Color bg, bool showLabels = true, bool compact = false}) {
    // 每个入口均分宽度，并用 minHeight 48 兜住触摸目标，避免挤在一起误触。
    final (idle, active) = _onBar(t, bg);
    return Row(
      children: [
        for (var i = 0; i < kTabLabels.length; i++)
          Expanded(
            child: Semantics(
              button: true,
              selected: i == index,
              label: kTabLabels[i],
              child: GestureDetector(
                key: ValueKey('tab_$i'),
                onTap: () => onTap(i),
                behavior: HitTestBehavior.opaque,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 48),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(kTabIcons[i],
                          size: compact ? 20 : 22,
                          color: i == index ? active : idle),
                      if (showLabels) ...[
                        const SizedBox(height: 3),
                        Text(kTabLabels[i],
                            maxLines: 1,
                            style: TextStyle(
                                fontSize: 10,
                                fontWeight: i == index
                                    ? FontWeight.w600
                                    : FontWeight.normal,
                                color: i == index ? active : idle)),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _labels(AppTheme t, {required Color bg}) {
    final (idle, active) = _onBar(t, bg);
    return Row(
      children: [
        for (var i = 0; i < kTabLabels.length; i++)
          Expanded(
            child: GestureDetector(
              key: ValueKey('tab_$i'),
              onTap: () => onTap(i),
              behavior: HitTestBehavior.opaque,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Center(
                  child: Text(
                    i == index ? '● ${kTabLabels[i]}' : kTabLabels[i],
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight:
                          i == index ? FontWeight.w700 : FontWeight.normal,
                      color: i == index ? active : idle,
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _OuterPadding extends StatelessWidget {
  const _OuterPadding({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
          child: child,
        ),
      );
}

class _BarBox extends StatelessWidget {
  const _BarBox({
    required this.color,
    required this.radius,
    required this.border,
    required this.child,
    this.padding = const EdgeInsets.symmetric(vertical: 8),
    this.shadow = false,
  });

  final Color color;
  final double radius;
  final Color border;
  final Widget child;
  final EdgeInsets padding;
  final bool shadow;

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(color: border.withValues(alpha: 0.55)),
          boxShadow: shadow
              ? [BoxShadow(color: Colors.black.withValues(alpha: 0.08), blurRadius: 16)]
              : null,
        ),
        child: child,
      );
}

class _SolidBar extends StatelessWidget {
  const _SolidBar({required this.color, required this.child, this.border});

  final Color color;
  final Widget child;
  final Color? border;

  @override
  Widget build(BuildContext context) => SafeArea(
        top: false,
        child: Container(
          height: 56,
          decoration: BoxDecoration(
            color: color,
            border: border == null
                ? null
                : Border(top: BorderSide(color: border!, width: 0.8)),
          ),
          child: child,
        ),
      );
}
