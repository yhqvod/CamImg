import 'package:camimg/adjust/curve.dart';
import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/widgets/curve_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 曲线的可见性必须对 8 套主题都成立。
///
/// 这条线以前是「合成通道用固定的近白色 0xFFF2F2F5」：在浅色主题（纸白、
/// 柔光）上白线压在白底上，对比度只有 1.0x，曲线等于没画——用户反馈
/// 「某些主题的黑/白模式下和背景同色了」就是这个。现在走 [visibleOn]
/// 按底色校正，这里把 8 套主题 × 4 条通道全部钉住。
void main() {
  group('对比度工具', () {
    test('黑白极值是 21:1', () {
      expect(contrastRatio(Colors.white, Colors.black), closeTo(21, 0.01));
    });

    test('同色是 1:1', () {
      final c = const Color(0xFF3A3A3A);
      expect(contrastRatio(c, c), closeTo(1, 0.001));
    });

    test('与参数顺序无关', () {
      const a = Color(0xFFD8FF3E);
      const b = Color(0xFF111111);
      expect(contrastRatio(a, b), closeTo(contrastRatio(b, a), 1e-9));
    });
  });

  group('visibleOn', () {
    test('已经够清楚的颜色原样返回', () {
      const fg = Color(0xFF111111);
      const bg = Color(0xFFF3F1EA);
      expect(visibleOn(fg, bg, Colors.red), fg);
    });

    test('近白色曲线在纸白底上会被压暗到可读', () {
      const nearWhite = Color(0xFFF2F2F5);
      const paper = Color(0xFFF3F1EA);
      final out = visibleOn(nearWhite, paper, const Color(0xFFD8FF3E));
      expect(contrastRatio(out, paper), greaterThanOrEqualTo(4.0));
      // 压暗而不是直接换成别的色相：保留下来的仍是中性灰阶。
      final hsl = HSLColor.fromColor(out);
      expect(hsl.saturation, lessThan(0.2));
    });

    test('暗底上会把颜色提亮', () {
      const dark = Color(0xFF0B0B0D);
      final out = visibleOn(const Color(0xFF3A3A3A), dark, const Color(0xFFE8A33D));
      expect(contrastRatio(out, dark), greaterThanOrEqualTo(4.0));
      expect(out.computeLuminance(), greaterThan(0.15));
    });

    test('保色相：红色校正后仍是红', () {
      const red = Color(0xFFE85C55);
      final out = visibleOn(red, const Color(0xFFF3F1EA), const Color(0xFFD8FF3E));
      final a = HSLColor.fromColor(red).hue;
      final b = HSLColor.fromColor(out).hue;
      expect((a - b).abs(), lessThan(12));
    });
  });

  group('8 套主题下曲线都看得见', () {
    for (final t in AppThemes.all) {
      test('${t.name}：合成通道与三条单通道都达到 4:1', () {
        // CurveEditor 的画布底色取主题的 chip。
        final bg = t.chip;
        final colors = <String, Color>{
          '合成（主题书写色）': t.accent,
          '红': CurveSet.channelColors[1],
          '绿': CurveSet.channelColors[2],
          '蓝': CurveSet.channelColors[3],
        };
        colors.forEach((label, raw) {
          final out = visibleOn(raw, bg, t.highlight);
          expect(
            contrastRatio(out, bg),
            greaterThanOrEqualTo(4.0),
            reason: '${t.name} 的$label曲线在底 $bg 上对比不足',
          );
        });
      });
    }
  });
}
