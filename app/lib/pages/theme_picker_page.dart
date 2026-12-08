import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import '../theme/theme_widgets.dart';

/// 二级页：8 套界面主题。从「我的 → 界面主题」进入，点选即时生效。
class ThemePickerPage extends StatelessWidget {
  const ThemePickerPage({super.key});

  static const List<String> _layoutNotes = <String>[
    '细网格 · 悬浮胶囊底栏 · 文字筛选',
    '磨砂面板 · 光晕背景 · 圆角卡片',
    '粗黑线 · 大标题 · 编号网格 · 文字底栏',
    '硬边框 · 刻度状态 · 实心线框控件',
    '相纸白边 · 票根排版 · 衬线数字',
    '近白卡片 · 轻阴影 · 悬浮圆角底栏',
    '全屏看片 · 极简控件 · 文字底栏',
    '细网格底 · 线框控件 · 坐标标注',
  ];

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final t = appTheme;
        return Scaffold(
          appBar: AppBar(
            title: Text('界面主题', style: themedTitleStyle(t)),
          ),
          body: themedSurface(
            theme: t,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(14, 14, 14, 36),
              children: [
                for (var i = 0; i < AppThemes.all.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _themeTile(t, AppThemes.all[i], i),
                  ),
                const SizedBox(height: 6),
                Text(
                  _layoutNotes[t.layout.index],
                  style: TextStyle(
                    color: t.faint,
                    fontSize: 10,
                    letterSpacing: t.mono ? 0.4 : 0,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _themeTile(AppTheme current, AppTheme option, int index) {
    final selected = option.id == current.id;
    // 选中行铺的是实心高光，主题自己的 text/subtext 压上去会糊掉（浅底主题
    // 尤其明显）。选中态一律改用 selectedInk，四档都按对比度校正过。
    final ink = current.selectedInk;
    return Semantics(
      button: true,
      selected: selected,
      label: '选择主题 ${option.name}',
      child: GestureDetector(
        onTap: () => AppState.instance.selectTheme(option.id),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: themedCardDecoration(current, selected: selected).copyWith(
            color: selected ? current.selectedFill : current.surface,
          ),
          child: Row(
            children: [
              SizedBox(
                width: 54,
                height: 26,
                child: Row(children: [
                  for (final c in option.swatches)
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: c,
                          border: Border.all(
                              color: current.border.withValues(alpha: 0.5),
                              width: 0.5),
                        ),
                      ),
                    ),
                ]),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                        '${(index + 1).toString().padLeft(2, '0')}  ${option.name}',
                        style: TextStyle(
                            color: selected ? ink.text : current.text,
                            fontSize: 12.5,
                            fontWeight:
                                selected ? FontWeight.w700 : FontWeight.w500)),
                    const SizedBox(height: 2),
                    Text(option.summary,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: selected ? ink.subtext : current.subtext,
                            fontSize: 10)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(
                selected ? Icons.check_circle : Icons.radio_button_unchecked,
                size: 18,
                color: selected ? ink.text : current.faint,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
