import 'package:camimg/widgets/hint_line.dart';
import 'package:camimg/widgets/lr_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 数值列与「图标 + 说明文字」行的几何契约。
///
/// 这两处都是「看起来只是差一点」的排版问题，但用户一眼就能看出来：
/// - 数值列宽死 30，遇到「+0.82」这种五位数字就折行，行高固定后被切掉半截；
/// - 图标与带行高的文字用 start 对齐，文字整体下坠一截。
/// 都用行为断言钉死，不靠目测。
void main() {
  group('sliderValueWidth', () {
    // 注意：宽度是按真实字体实测的，测试环境用的是方块等宽字体（每字 ≈ 字号），
    // 所以这里**不能**断言绝对像素值，只断言区间契约与单调性。
    test('任意区间都落在 [30, 46]：不窄于现状，也不把轨道压没', () {
      const cases = [
        (min: 0.0, max: 1.0, decimals: 4),
        (min: -5.0, max: 5.0, decimals: 2),
        (min: -100.0, max: 100.0, decimals: 0),
        (min: -1000.0, max: 1000.0, decimals: 3),
      ];
      for (final c in cases) {
        final w = sliderValueWidth([c]);
        expect(w, inInclusiveRange(30, 46), reason: '区间 $c 实测 $w');
      }
    });

    test('±100 仍然落在旧的 30（轨道长度不变，0 点不漂）', () {
      expect(
        sliderValueWidth(const [(min: -100.0, max: 100.0, decimals: 0)]),
        30,
      );
      expect(
        sliderValueWidth(const [(min: -180.0, max: 180.0, decimals: 0)]),
        30,
      );
    });

    test('两位小数确实需要比 30 宽', () {
      final w = sliderValueWidth(const [(min: -5.0, max: 5.0, decimals: 2)]);
      expect(w, greaterThan(30));
      expect(w, lessThanOrEqualTo(46));
    });

    test('内容越长越宽（不会因为区间变长反而变窄）', () {
      final short = sliderValueWidth(const [(min: 0.0, max: 9.0, decimals: 0)]);
      final long = sliderValueWidth(const [(min: -5.0, max: 5.0, decimals: 2)]);
      expect(long, greaterThanOrEqualTo(short));
    });

    test('面板级宽度取最宽的那条', () {
      final onlyInt =
          sliderValueWidth(const [(min: -100.0, max: 100.0, decimals: 0)]);
      final mixed = sliderValueWidth(const [
        (min: -100.0, max: 100.0, decimals: 0),
        (min: -5.0, max: 5.0, decimals: 2),
      ]);
      expect(mixed, greaterThanOrEqualTo(onlyInt));
    });

    test('格式化规则：只有存在负半轴时正数才带 +', () {
      expect(formatSliderValue(0.82, min: -5, decimals: 2), '+0.82');
      expect(formatSliderValue(-0.82, min: -5, decimals: 2), '-0.82');
      expect(formatSliderValue(45, min: 0, decimals: 0), '45');
      expect(formatSliderValue(0, min: -5, decimals: 2), '0.00');
    });
  });

  testWidgets('曝光「+0.82」在数值列里不折行', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 380,
          child: LrSlider(
            label: '曝光',
            value: 0.82,
            min: -5,
            max: 5,
            center: 0,
            resetValue: 0,
            decimals: 2,
            onChanged: (_) {},
            onFeedback: (_) {},
          ),
        ),
      ),
    ));

    final text = tester.widget<Text>(find.text('+0.82'));
    expect(text.maxLines, 1);
    expect(text.softWrap, isFalse);

    // 折行时高度会变成两行（约 27），单行约 13.5。
    final size = tester.getSize(find.text('+0.82'));
    expect(size.height, lessThan(20));
  });

  testWidgets('HintLine 的图标与第一行文字中线对齐', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 360,
          child: HintLine(
            icon: Icons.visibility_outlined,
            text: '点蒙版卡片，可在画面上看清它的覆盖范围',
            color: Colors.grey,
          ),
        ),
      ),
    ));

    final iconRect = tester.getRect(find.byType(Icon));
    final textRect = tester.getRect(find.byType(Text));
    // 只有一行：文字盒中心就是行盒中心。
    final lineCenter = textRect.center.dy;
    final offset = iconRect.center.dy - lineCenter;
    // 中文字形墨迹在 em 框里偏低，图标要跟着偏下一点点；但不能高于中线
    // （高于中线就是「文字整体下移」那个原始 bug），也不能偏到下一行去。
    expect(offset, greaterThan(-0.5),
        reason: '图标比行盒中线还高，文字看起来就会下坠');
    expect(offset, lessThan(2.5), reason: '图标压得太低，会离下一行太近');
  });

  testWidgets('HintLine 文字折成两行时图标仍只跟第一行', (tester) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SizedBox(
          width: 120,
          child: HintLine(
            icon: Icons.visibility_outlined,
            text: '画面上的这一层颜色就是这个蒙版实际作用的区域，再点一次卡片收起',
            color: Colors.grey,
          ),
        ),
      ),
    ));

    final iconRect = tester.getRect(find.byType(Icon));
    final textRect = tester.getRect(find.byType(Text));
    expect(textRect.height, greaterThan(20), reason: '这条应当在窄宽下折行');
    // 图标中线应落在第一行（约 14 高的行盒）里，而不是整块文字的中部。
    final firstLineCenter = textRect.top + 10.5 * 1.35 / 2;
    final offset = iconRect.center.dy - firstLineCenter;
    expect(offset, greaterThan(-0.5));
    expect(offset, lessThan(2.5));
  });
}
