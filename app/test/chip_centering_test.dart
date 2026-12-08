import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_store.dart';
import 'package:camimg/theme/theme_widgets.dart';

/// 筛选片文字的垂直居中，必须对 8 套主题都成立。
///
/// 改之前用 `padding: vertical 8` 撑高度，文字行盒完全由字体自己的
/// ascent / descent 决定。等宽（IBM Plex Mono）和衬线（Noto Serif）的上下
/// 留白不对称，同一排 chip 在不同主题里文字就一高一低。现在固定行盒比例
/// + Alignment.center，这里用真实布局把每套主题都量一遍。
void main() {
  setUp(() {
    AppState.instance.storage = MemoryThemeStore();
    AppState.instance.resetForTest();
  });

  /// 照片库筛选栏给 chip 的高度是 38。
  const barHeight = 38.0;

  Future<double> offsetOf(WidgetTester tester, String label) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: appTheme.material,
        home: Scaffold(
          body: Center(
            child: SizedBox(
              height: barHeight,
              child: ThemedChip(
                label: label,
                selected: false,
                onTap: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final chip = tester.getRect(find.byType(ThemedChip));
    final text = tester.getRect(find.text(label));
    return text.center.dy - chip.center.dy;
  }

  testWidgets('8 套主题下文字都落在 chip 的几何中心（±0.5px）', (tester) async {
    for (final t in AppThemes.all) {
      await AppState.instance.selectTheme(t.id);
      for (final label in ['全部', 'RAW']) {
        final d = await offsetOf(tester, label);
        expect(
          d.abs(),
          lessThan(0.5),
          reason: '${t.name} 的「$label」偏离中心 $d px',
        );
      }
    }
  });

  testWidgets('chip 高度铺满 38 的筛选栏（不被字体 metrics 撑破）',
      (tester) async {
    for (final t in AppThemes.all) {
      await AppState.instance.selectTheme(t.id);
      await offsetOf(tester, '全部');
      final chip = tester.getRect(find.byType(ThemedChip));
      expect(chip.height, closeTo(barHeight, 0.01),
          reason: '${t.name} 的 chip 高度是 ${chip.height}');
    }
  });
}
