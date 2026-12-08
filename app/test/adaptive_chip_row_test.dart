import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_store.dart';
import 'package:camimg/widgets/adaptive_chip_row.dart';
import 'package:camimg/widgets/lr_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 胶囊行在窄屏 / 大字号下不能裁切。
///
/// 起因：蒙版工具行是 `SizedBox(height: 30)` + `Row` + `Spacer`，八个胶囊
/// （线性/径向/亮度/颜色/反转/停用/重置/移除）在 411dp 的模拟器上刚好塞下、
/// 只剩 30dp 余量。用户 360dp 的手机上最后一个「移除」被画到屏幕外——那是
/// 删除蒙版的入口，看不见就等于没有。这里把「任何宽度、任何字号都不许越界」
/// 钉成断言。
void main() {
  setUp(() {
    AppState.instance.storage = MemoryThemeStore();
    AppState.instance.resetForTest();
  });

  /// 和 `_maskChip` 同一套度量：10.5 号字 + 左右 9 内边距 + 最小高度 30。
  Widget chip(String label, {bool selected = false, Color? fg}) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9),
      constraints: const BoxConstraints(minHeight: 30),
      decoration: BoxDecoration(
        color: selected ? appTheme.highlight : appTheme.chip,
        borderRadius: BorderRadius.circular(13),
        border: Border.all(color: appTheme.line, width: 0.6),
      ),
      // 和 _maskChip 一致：宽度贴合文字，高度吃满最小高度。
      child: Center(
        widthFactor: 1,
        heightFactor: 1,
        child: Text(label,
            style: TextStyle(
                color: fg ?? appTheme.subtext,
                fontSize: 10.5,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal)),
      ),
    );
  }

  List<Widget> typeChips() => [
        chip('线性'),
        chip('径向'),
        chip('亮度', selected: true),
        chip('颜色'),
        chip('反转'),
        chip('停用'),
      ];

  List<Widget> actionChips() => [
        chip('重置'),
        chip('移除', fg: appTheme.danger),
      ];

  Widget host(
    Widget child, {
    required double width,
    double scale = 1.0,
  }) {
    return MaterialApp(
      home: Builder(
        builder: (context) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
            textScaler: TextScaler.linear(scale),
          ),
          child: Scaffold(
            body: Align(
              alignment: Alignment.topLeft,
              child: SizedBox(width: width, child: child),
            ),
          ),
        ),
      ),
    );
  }

  /// 所有胶囊的右边缘都不能超过可用宽度。
  void expectInside(WidgetTester tester, double width) {
    for (final e in find.byType(Container).evaluate()) {
      final box = e.renderObject as RenderBox?;
      if (box == null || !box.hasSize) continue;
      final rect = box.localToGlobal(Offset.zero) & box.size;
      expect(rect.right, lessThanOrEqualTo(width + 0.5),
          reason: '胶囊右边缘 ${rect.right} 超出了 $width');
    }
  }

  /// 蒙版面板「组合」行的真实内容：一个「组合」标签 + 四个组合胶囊 + 两个动作。
  ///
  /// 这一行原先把动作组单独占一行，右侧空出一大片，用户的原话是「好丑」。
  /// 它比工具行少两个胶囊，按自己的内容（约 290dp）给 300 的阈值就够；
  /// 面板在 411dp 屏上可用宽 379，360dp 屏上是 328，两种都该排成一行。
  testWidgets('组合行：411dp 与 360dp 都排成一行，动作组在右侧同基线', (tester) async {
    Widget combineRow() => AdaptiveChipRow(
          chips: [
            Container(
              constraints: const BoxConstraints(minHeight: 30),
              child: const Center(
                widthFactor: 1,
                heightFactor: 1,
                child: Text('组合', style: TextStyle(fontSize: 10.5)),
              ),
            ),
            chip('相加', selected: true),
            chip('相减'),
            chip('相交'),
            chip('并集'),
          ],
          actions: actionChips(),
          twoRowWidth: 300,
        );

    for (final width in [379.0, 328.0]) {
      await tester.pumpWidget(host(combineRow(), width: width));
      expect(tester.takeException(), isNull, reason: '$width 宽不该溢出');
      expectInside(tester, width);

      final base = tester.getCenter(find.text('组合')).dy;
      for (final label in ['相加', '相减', '相交', '并集', '重置', '移除']) {
        expect(tester.getCenter(find.text(label)).dy, closeTo(base, 1.0),
            reason: '$width 宽下「$label」应与「组合」同在一行');
      }
      // 动作组仍然贴右，不是紧挨着「并集」。
      expect(tester.getRect(find.text('移除')).right,
          greaterThan(width - 50));
    }
  });

  testWidgets('宽屏：八个胶囊排一行，动作组贴右', (tester) async {
    await tester.pumpWidget(host(
      AdaptiveChipRow(chips: typeChips(), actions: actionChips()),
      width: 411,
    ));
    expect(tester.takeException(), isNull);

    final tops = [
      for (final label in ['线性', '径向', '亮度', '颜色', '反转', '停用'])
        tester.getTopLeft(find.text(label)).dy,
    ];
    // 一行：所有胶囊的纵向位置完全一致。
    for (final t in tops) {
      expect(t, closeTo(tops.first, 0.5));
    }

    // 「移除」是最后一个胶囊，必须完整落在可用宽度里，并且贴右。
    final remove = tester.getRect(find.text('移除'));
    final color = tester.getRect(find.text('颜色'));
    expect(remove.right, lessThanOrEqualTo(411));
    expect(remove.right, greaterThan(380)); // 贴右，不是紧跟在「停用」后面
    expect(remove.top, closeTo(color.top, 0.5));
  });

  testWidgets('手机宽度 360：动作组另起一行贴右，不裁切', (tester) async {
    await tester.pumpWidget(host(
      AdaptiveChipRow(chips: typeChips(), actions: actionChips()),
      width: 360,
    ));
    expect(tester.takeException(), isNull);
    expectInside(tester, 360);

    // 六个类型胶囊仍在一行。
    final first = tester.getTopLeft(find.text('线性')).dy;
    for (final label in ['径向', '亮度', '颜色', '反转', '停用']) {
      expect(tester.getTopLeft(find.text(label)).dy, closeTo(first, 0.5));
    }
    // 动作组整体掉到下一行，并且贴右——「移除」不能跟「停用」挨着，
    // 那是删除蒙版，误触代价太大。
    final remove = tester.getRect(find.text('移除'));
    expect(remove.top, greaterThan(first + 20));
    expect(remove.right, lessThanOrEqualTo(360));
    expect(remove.right, greaterThan(350));
  });

  testWidgets('更窄：类型组自己换行，动作组再占一行', (tester) async {
    // 六个两字胶囊约 259dp 宽，240 放不下，后两个换到第二行；动作组第三行。
    await tester.pumpWidget(host(
      AdaptiveChipRow(chips: typeChips(), actions: actionChips()),
      width: 240,
    ));
    expect(tester.takeException(), isNull);
    expectInside(tester, 240);

    final first = tester.getTopLeft(find.text('线性')).dy;
    final lastChip = tester.getTopLeft(find.text('停用')).dy;
    expect(lastChip, greaterThan(first + 20), reason: '第六个胶囊应该换到下一行');
    expect(tester.getTopLeft(find.text('移除')).dy,
        greaterThan(lastChip), reason: '动作组在最后一行');
  });

  testWidgets('极窄：整组换行也不越界', (tester) async {
    await tester.pumpWidget(host(
      AdaptiveChipRow(chips: typeChips(), actions: actionChips()),
      width: 200,
    ));
    expect(tester.takeException(), isNull);
    expectInside(tester, 200);
    // 换行后高度必须真的长高，而不是被父级压扁。
    expect(tester.getTopLeft(find.text('移除')).dy,
        greaterThan(tester.getTopLeft(find.text('线性')).dy + 20));
  });

  testWidgets('大字号：行高跟着长，文字不被切', (tester) async {
    await tester.pumpWidget(host(
      AdaptiveChipRow(chips: typeChips(), actions: actionChips()),
      width: 360,
      scale: 2.0,
    ));
    expect(tester.takeException(), isNull);
    expectInside(tester, 360);

    // 2 倍字号下 30 不够装，胶囊必须长高。
    final chipBox = tester.getRect(find.text('线性'));
    expect(chipBox.height, greaterThan(24));
  });

  testWidgets('各种宽度 × 各种字号，一律不抛溢出', (tester) async {
    for (final width in [200.0, 240.0, 280.0, 320.0, 360.0, 411.0, 600.0]) {
      for (final scale in [1.0, 1.15, 1.5, 2.0]) {
        await tester.pumpWidget(host(
          AdaptiveChipRow(chips: typeChips(), actions: actionChips()),
          width: width,
          scale: scale,
        ));
        expect(tester.takeException(), isNull,
            reason: '$width × $scale 抛了溢出');
        expectInside(tester, width);
      }
    }
  });

  testWidgets('没有动作组时退化成纯换行列表', (tester) async {
    await tester.pumpWidget(host(
      AdaptiveChipRow(chips: typeChips()),
      width: 240,
    ));
    expect(tester.takeException(), isNull);
    expectInside(tester, 240);
  });

  group('滑杆两侧占位跟着字号走', () {
    testWidgets('标签列比字号缩放而变宽，「亮度下限」不会被省略', (tester) async {
      // 标签列是包住标签文字的那个 SizedBox（轨道是 Expanded + LayoutBuilder）。
      double labelBoxWidth(WidgetTester t) {
        final box = t.getSize(find
            .ancestor(
              of: find.text('亮度下限'),
              matching: find.byType(SizedBox),
            )
            .first);
        return box.width;
      }

      await tester.pumpWidget(host(
        LrSlider(
          label: '亮度下限',
          labelWidth: 50,
          value: 10,
          min: 0,
          max: 100,
          decimals: 0,
          onChanged: (_) {},
          onFeedback: (_) {},
        ),
        width: 360,
      ));
      expect(labelBoxWidth(tester), closeTo(50, 0.01));

      await tester.pumpWidget(host(
        LrSlider(
          label: '亮度下限',
          labelWidth: 50,
          value: 10,
          min: 0,
          max: 100,
          decimals: 0,
          onChanged: (_) {},
          onFeedback: (_) {},
        ),
        width: 360,
        scale: 1.15,
      ));
      // 1.15 倍字号：50 → 57.5，才装得下 4 个字 × 10.5 × 1.15 = 48.3。
      expect(labelBoxWidth(tester), closeTo(57.5, 0.01));
    });
  });
}
