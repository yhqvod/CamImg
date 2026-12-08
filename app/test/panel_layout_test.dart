import 'package:camimg/adjust/adjustments.dart';
import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_store.dart';
import 'package:camimg/widgets/color_panels.dart';
import 'package:camimg/widgets/lr_slider.dart';
import 'package:camimg/widgets/spread_column.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 参数面板的「摊开 + 居中」布局。
///
/// 面板统一到 6/10 屏高之后，参数少的模块（白平衡 4 项、混色 3 项、分级
/// 3 项）如果还按最小间距贴着顶部排，底下会空出一大片——用户的原话是
/// 「明明空间很大，但是控件还是挤在一起」。这里把规则本身量一遍。
void main() {
  setUp(() {
    AppState.instance.storage = MemoryThemeStore();
    AppState.instance.resetForTest();
  });

  Widget host(Widget child, {double width = 400, double height = 400}) {
    return MaterialApp(
      theme: appTheme.material,
      home: Scaffold(
        body: SizedBox(width: width, height: height, child: child),
      ),
    );
  }

  List<Widget> rows(int n) => [
        for (var i = 0; i < n; i++)
          SizedBox(key: ValueKey('row$i'), height: 36, child: const SizedBox()),
      ];

  double gapBetween(WidgetTester tester, String a, String b) =>
      tester.getRect(find.byKey(ValueKey(b))).top -
      tester.getRect(find.byKey(ValueKey(a))).bottom;

  group('SpreadColumn', () {
    testWidgets('高度富余时行距撑到上限，并且上下留白相等', (tester) async {
      // 4 行 × 36 = 144；400 - 144 = 256，摊到 5 个缝里是 51.2，超过上限
      // 34 就取 34，剩下的 (400 - 314) / 2 = 43 上下各分一半。
      await tester.pumpWidget(host(SpreadColumn(children: rows(4))));
      final first = tester.getRect(find.byKey(const ValueKey('row0')));
      final last = tester.getRect(find.byKey(const ValueKey('row3')));
      final gap = gapBetween(tester, 'row0', 'row1');
      expect(gap, closeTo(34, 0.5));
      expect(first.top, closeTo(400 - last.bottom, 0.5)); // 上下对称
      expect(first.top - gap, greaterThan(10)); // 余量确实分给了两端
    });

    testWidgets('高度不足时退回最小间距，并且可以滚动', (tester) async {
      await tester.pumpWidget(host(SpreadColumn(children: rows(4)), height: 120));
      expect(gapBetween(tester, 'row0', 'row1'), closeTo(10, 0.5));
      final first = tester.getRect(find.byKey(const ValueKey('row0')));
      expect(first.top, closeTo(10, 0.5)); // 没有余量就不补顶部留白
      expect(tester.takeException(), isNull); // 溢出不该抛异常
    });

    testWidgets('空列表什么都不画', (tester) async {
      await tester.pumpWidget(host(const SpreadColumn(children: [])));
      expect(tester.takeException(), isNull);
    });

    testWidgets('naturalHeight 覆盖「行高 × 行数」的估算', (tester) async {
      // 子级混着三种高度（40 / 26 / 36），平均行高会算偏；给定实际总高
      // 之后，缝宽 = (400 - 174) / 6 ≈ 37.7，被 34 的上限截住；余量
      // (400 - 174 - 34 × 6) / 2 = 11 分给上下两端。
      await tester.pumpWidget(host(SpreadColumn(
        naturalHeight: 174,
        children: [
          SizedBox(key: const ValueKey('a'), height: 40),
          SizedBox(key: const ValueKey('b'), height: 26),
          SizedBox(key: const ValueKey('c'), height: 36),
          ...rows(2),
        ],
      )));
      expect(gapBetween(tester, 'b', 'c'), closeTo(34, 0.5));
      final first = tester.getRect(find.byKey(const ValueKey('a')));
      final last = tester.getRect(find.byKey(const ValueKey('row1')));
      expect(first.top, closeTo(400 - last.bottom, 0.5));
    });
  });

  group('混色面板', () {
    testWidgets('色带、说明行、三个滑杆作为一整组摊开并居中', (tester) async {
      await tester.pumpWidget(host(
        HslPanel(
          adjustments: Adjustments.zero,
          onChanged: (_) {},
          onFeedback: (_) {},
          onCommit: () {},
          onResetBand: (_) {},
        ),
        height: 420,
      ));
      final sliders = find.byType(LrSlider);
      expect(sliders, findsNWidgets(3));
      final r0 = tester.getRect(sliders.at(0));
      final r1 = tester.getRect(sliders.at(1));
      final r2 = tester.getRect(sliders.at(2));
      // 以前是紧挨着的 0 间距。
      expect(r1.top - r0.bottom, greaterThan(25));
      expect(r2.top - r1.bottom, closeTo(r1.top - r0.bottom, 0.5));

      // 色带以前是贴顶的（top == 0），整组看着全挤在上半截。
      final swatch = tester.getRect(find.byType(ListView));
      expect(swatch.top, greaterThan(30));
      // 整组居中：色带上方留白 == 最后一条滑杆下方留白。
      expect(swatch.top, closeTo(420 - r2.bottom, 1.0));
    });
  });

  group('颜色分级面板', () {
    testWidgets('色轮居中、三个滑杆摊开', (tester) async {
      await tester.pumpWidget(host(
        GradePanel(
          adjustments: Adjustments.zero,
          onChanged: (_) {},
          onFeedback: (_) {},
          onCommit: () {},
        ),
        height: 460,
      ));
      final sliders = find.byType(LrSlider);
      expect(sliders, findsNWidgets(3));
      final r0 = tester.getRect(sliders.at(0));
      final r1 = tester.getRect(sliders.at(1));
      final r2 = tester.getRect(sliders.at(2));
      expect(r1.top - r0.bottom, greaterThan(25));
      expect(r2.top - r1.bottom, closeTo(r1.top - r0.bottom, 0.5));
    });
  });
}
