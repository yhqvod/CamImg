import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 「已改动」标记点在 8 套主题 × 浅/深两种外观下都必须看得清，
/// 而且**不能出现一圈与主题无关的黑框**。
///
/// 历史：深色主题里和选中图标同色糊成一团 → 改成极色描边（浅底上成了
/// 橙点套黑框，被用户否掉）→ 现在描边沿标记色自己的色相往深/往浅走。
void main() {
  final combos = <String, AppTheme>{};
  for (final base in AppThemes.all) {
    for (final b in Brightness.values) {
      combos['${base.name}/${b.name}'] = base.forBrightness(b);
    }
  }

  test('覆盖 8 套主题 × 2 种外观', () {
    expect(combos.length, 16);
  });

  group('填充是主题色', () {
    for (final entry in combos.entries) {
      test(entry.key, () {
        final t = entry.value;
        expect(editedDotColors(t).fill, t.highlight);
      });
    }
  });

  group('可见性', () {
    for (final entry in combos.entries) {
      test(entry.key, () {
        final t = entry.value;
        final c = editedDotColors(t);
        final onBar = contrastRatio(c.fill, t.bar);
        if (onBar >= 3.0) {
          // 标记色自己够清楚：描边只是底色，给圆点留一口气。
          expect(c.ring, t.bar, reason: entry.key);
        } else {
          // 不够清楚：描边是同一色相压深/提亮的一档，且要在底色上看得见。
          expect(contrastRatio(c.ring, t.bar), greaterThanOrEqualTo(3.0),
              reason: '${entry.key}: ring=${c.ring} bar=${t.bar}');
        }
      });
    }
  });

  test('描边永远不是填充本身（否则等于没描边）', () {
    for (final entry in combos.entries) {
      final c = editedDotColors(entry.value);
      expect(c.ring, isNot(equals(c.fill)), reason: entry.key);
    }
  });

  test('标记色不够亮时，描边沿它自己的色相加深，而不是套一圈黑', () {
    for (final entry in combos.entries) {
      final t = entry.value;
      final c = editedDotColors(t);
      // 标记色压得住底色时，描边就是底色本身（透气缝），不参与这条判断。
      if (contrastRatio(c.fill, t.bar) >= 3.0) continue;
      expect(c.ring, isNot(equals(const Color(0xFF000000))), reason: entry.key);
      expect(c.ring, isNot(equals(const Color(0xFFFFFFFF))), reason: entry.key);
      final base = HSVColor.fromColor(c.fill);
      final rim = HSVColor.fromColor(c.ring);
      var dh = (base.hue - rim.hue).abs();
      if (dh > 180) dh = 360 - dh;
      expect(dh, lessThan(12.0),
          reason: '${entry.key}: fill=${c.fill} ring=${c.ring} 色相差=$dh');
    }
  });

  group('标记点的大小与位置', () {
    Widget host({required bool edited}) => MaterialApp(
          theme: AppThemes.all.first.material,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                key: const ValueKey('icon-box'),
                width: EditedMarkIcon.dotSize * 3,
                child: EditedMarkIcon(
                  icon: Icons.tune,
                  color: const Color(0xFF888888),
                  edited: edited,
                  size: 21,
                ),
              ),
            ),
          ),
        );

    testWidgets('没改动时不画点', (tester) async {
      await tester.pumpWidget(host(edited: false));
      expect(find.byKey(const ValueKey('edited-dot')), findsNothing);
    });

    testWidgets('点缩到 7px：不再和 21px 的图标一个量级', (tester) async {
      await tester.pumpWidget(host(edited: true));
      final dot = tester.getRect(find.byKey(const ValueKey('edited-dot')));
      expect(dot.width, 7);
      expect(dot.height, 7);
      // 直径不到图标的三分之一。
      expect(dot.width / 21, lessThan(0.34));
    });

    testWidgets('点在图标方框外面：包围盒不与图标区域重叠', (tester) async {
      await tester.pumpWidget(host(edited: true));
      final icon = tester.getRect(find.byKey(const ValueKey('icon-box')));
      final dot = tester.getRect(find.byKey(const ValueKey('edited-dot')));
      // 右边界不越进图标，下边界不压进图标——两者只在左上角点这点上
      // 相切，视觉上是一颗挂在旁边的小点，而不是糊在图标笔画上。
      expect(dot.left, greaterThanOrEqualTo(icon.right - 0.01));
      expect(dot.bottom, lessThanOrEqualTo(icon.top + 0.01));
      // 再确认它真的挪到了图标右上（不是跑到左下去了）。
      expect(dot.left, greaterThan(icon.left));
    });
  });
}
