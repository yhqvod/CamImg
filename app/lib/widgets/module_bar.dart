import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../adjust/module_preview.dart';
import '../theme/app_theme.dart';
import '../theme/theme_widgets.dart';

/// 编辑页底部那条模块栏（预设 / 光线 / 颜色 / … / 历史记录）。
///
/// 单独拎出来是为了**能被单测直接 pump**：它原来是页面里的一个私有方法，
/// 「面板收起后横向滚动位置归零」这类问题只能靠真机上滑到「蒙版」再点一下
/// 才看得见，改起来没有护栏（见 `test/module_bar_scroll_test.dart`）。
///
/// ## 为什么列表上挂着 [PageStorageKey]
///
/// 页面结构是 `Column[顶栏, 预览(Expanded), 面板?, 模块栏]`。面板收起时
/// 这个 Column 的 children 从 4 个变成 3 个，而面板和模块栏**都是
/// `Container`**——Flutter 的多子节点更新按「下标 + 类型」配对，于是下标 2
/// 上那个面板元素被**就地复用**成模块栏，模块栏真正的元素被丢弃，里面的
/// `ListView` 连元素一起重建。
///
/// 重建的后果不是画错，而是**滚动位置回到 0**：用户滑到靠后的「蒙版」
/// 点一下看效果，整条栏「唰」地退回最左边，蒙版自己跑出屏幕。报上来的
/// 说法就是「底部的功能块会移动」。
///
/// 两道保险，谁少一道都不够：
/// 1. 调用方给模块栏和面板各挂一个 [ValueKey]（页面里做了），元素不再被
///    互相顶替，滚动状态原地活着；
/// 2. 列表自己挂 [PageStorageKey]——进出人像工作区时整条栏会换成另一套
///    控件（类型不同，元素必然重建），只有存储桶里的位置能把用户放回原处。
class ModuleBar extends StatelessWidget {
  const ModuleBar({
    super.key,
    required this.items,
    required this.height,
    required this.selected,
    required this.expanded,
    required this.titleOf,
    required this.iconOf,
    required this.editedOf,
    required this.onTap,
  });

  final List<EditModule> items;
  final double height;

  /// 当前选中的模块。面板收起时它仍然是「当前模块」，但**不画选中态**
  /// （见 [expanded]）。
  final EditModule selected;

  /// 面板是否展开。收起状态下栏里没有任何一项高亮——这就是「面板关着」
  /// 在界面上的表达。
  final bool expanded;

  final String Function(EditModule) titleOf;
  final IconData Function(EditModule) iconOf;
  final bool Function(EditModule) editedOf;
  final void Function(EditModule) onTap;

  /// 列表的存储桶名字。同一时刻屏幕上只该有一条模块栏，用常量即可。
  static const PageStorageKey<String> scrollKey =
      PageStorageKey<String>('camimg.moduleBar');

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    // 工具栏是一块独立底色（编辑部网格 / 霓虹工作台是深色条），前景按
    // 它自己的底色算，不能拿整页的 text/subtext。
    final bg = t.glass ? t.surface.withValues(alpha: 0.78) : t.bar;
    final barInk = t.inkOn(bg);
    return Container(
      height: height,
      decoration: BoxDecoration(
        color: bg,
        border: t.hardEdges
            ? Border.all(color: t.border, width: 0.8)
            : Border(top: BorderSide(color: t.line, width: 0.6)),
        borderRadius: t.radius > 8
            ? BorderRadius.vertical(top: Radius.circular(t.radius))
            : null,
        boxShadow: t.layout == AppLayout.soft
            ? [BoxShadow(color: t.text.withValues(alpha: 0.08), blurRadius: 14)]
            : null,
      ),
      child: ListView.builder(
        key: scrollKey,
        scrollDirection: Axis.horizontal,
        itemCount: items.length,
        itemBuilder: (context, i) => _button(context, items[i], bg, barInk),
      ),
    );
  }

  Widget _button(
    BuildContext context,
    EditModule m,
    Color bg,
    ({Color text, Color subtext, Color faint, Color accent}) barInk,
  ) {
    final on = selected == m && expanded;
    // 选中态不能用 selectedColors.text：那套颜色是给「浅底 + 实心色块」配的，
    // 套到工具栏上会出事——编辑部网格是浅色主题，选中色是深墨，而工具栏
    // 底色是纯黑，于是选中模块的图标整块消失。
    final color = on
        ? readableOn(appTheme.highlight, bg, min: 4.5)
        : barInk.subtext;
    // 宽度按字号放大：2.0 倍字号下「历史记录」四个字要 80dp，还按 62 排
    // 就会被折成两行、下半截被栏高切掉。
    //
    // 宽度必须**只跟字号和标题长度有关**：任何随状态（选中、已改动）变化
    // 的宽度都会让它右边的模块整体横移，点一下栏里的东西就「跳一下」。
    final scale = MediaQuery.textScalerOf(context).scale(1.0);
    final width = math.max(62.0, 20 + 10 * scale * titleOf(m).length);
    return SizedBox(
      width: width,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onTap(m),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            EditedMarkIcon(
              icon: iconOf(m),
              color: color,
              edited: editedOf(m),
            ),
            const SizedBox(height: 4),
            Text(
              titleOf(m),
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                fontSize: 10,
                color: color,
                fontWeight: on ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
