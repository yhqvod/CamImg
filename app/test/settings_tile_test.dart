import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:camimg/pages/profile_page.dart';
import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_store.dart';
import 'package:camimg/widgets/settings_tile.dart';

/// 「我的」页的设置行必须长得一样。
///
/// 之前这一页有三种骨架：接收照片 / 预设是卡片行，外观是一排裸按钮，
/// 界面主题是一条 54 高的裸行，震动是另一种内边距。用户一眼就看出「不统一」。
/// 这组测试把「一样」钉成可测的：行高相同、左右边缘相同、标题起始位置相同。
void main() {
  setUp(() {
    AppState.instance.storage = MemoryThemeStore();
    AppState.instance.resetForTest();
  });

  Future<void> pumpProfile(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      theme: AppState.instance.theme.material,
      home: const ProfilePage(),
    ));
    await tester.pumpAndSettle();
  }

  const titles = <String>[
    '接收照片',
    '预设与 LUT',
    '胶片显影（光谱引擎）',
    '相框成品',
    '外观',
    '界面主题',
    '开源许可',
  ];

  testWidgets('七项设置行同宽同高、标题左边缘对齐', (tester) async {
    await pumpProfile(tester);

    final tiles = find.byType(SettingsTile);
    expect(tiles.evaluate().length, titles.length, reason: '设置行数量不对');

    final rects = [for (var i = 0; i < titles.length; i++) tester.getRect(tiles.at(i))];
    final first = rects.first;
    for (var i = 1; i < rects.length; i++) {
      expect(rects[i].height, closeTo(first.height, 0.5),
          reason: '「${titles[i]}」行高与第一行不一致');
      expect(rects[i].left, closeTo(first.left, 0.5),
          reason: '「${titles[i]}」左边缘没对齐');
      expect(rects[i].width, closeTo(first.width, 0.5),
          reason: '「${titles[i]}」宽度与其他行不一致');
    }

    // 标题左边缘（= 图标块右边 + 12）必须一条竖线。
    final titleLefts = [for (final s in titles) tester.getRect(find.text(s)).left];
    for (var i = 1; i < titleLefts.length; i++) {
      expect(titleLefts[i], closeTo(titleLefts.first, 0.5),
          reason: '「${titles[i]}」标题没和第一行对齐');
    }
  });

  testWidgets('右侧那一格按语义换：入口是箭头，取值是「值 + 箭头」，开关是 Switch',
      (tester) async {
    await pumpProfile(tester);

    // 七个可进入的项，各有一个箭头（震动那项是开关，不算）。
    expect(find.byIcon(Icons.chevron_right), findsNWidgets(7),
        reason: '接收 / 预设 / 胶片 / 相框成品 / 外观 / 主题 / 开源许可 都应有箭头');
    // 震动开关在编辑区一节，行数变多后落到首屏外，先滚过去。
    await tester.scrollUntilVisible(find.byType(Switch), 160);
    expect(find.byType(Switch), findsOneWidget, reason: '只有震动反馈是开关');

    // 外观与主题把当前值写在箭头左边。
    expect(find.text('跟随系统'), findsOneWidget);
    expect(find.text('静默暗室'), findsWidgets);
  });

  testWidgets('点「外观」开弹层，选完立刻生效并收起', (tester) async {
    await pumpProfile(tester);
    expect(AppState.instance.appearance, AppAppearance.system);

    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();
    expect(find.text('浅色'), findsOneWidget);

    await tester.tap(find.text('深色'));
    await tester.pumpAndSettle();

    expect(AppState.instance.appearance, AppAppearance.dark);
    expect(find.text('深色'), findsOneWidget,
        reason: '弹层应已关闭，此时「深色」是卡片上的当前值');
  });

  testWidgets('外观每一项都能选中且回写卡片', (tester) async {
    await pumpProfile(tester);

    for (final entry in <(AppAppearance, String)>[
      (AppAppearance.light, '浅色'),
      (AppAppearance.dark, '深色'),
      (AppAppearance.system, '跟随系统'),
    ]) {
      await tester.tap(find.text('外观'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(entry.$2).last);
      await tester.pumpAndSettle();
      expect(AppState.instance.appearance, entry.$1);
      expect(find.text(entry.$2), findsOneWidget);
    }
  });
}
