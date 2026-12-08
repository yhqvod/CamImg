import 'dart:io';

import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/widgets/lr_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 方案一「八台仪器」的落地契约。
///
/// 两套守卫缺一不可：
/// 1. 每种主题必须有自己的刻度签名，且八个签名两两不同——只换颜色不换刻度
///    就成了普通换肤，不是仪器；
/// 2. 8 套主题 × 2 明度的色值必须来自手调镜像表。旧版 HSL 自动翻转会把
///    暖调胶片的暖炭洗成冷灰、把蓝图线框的晒图蓝洗成统一灰白，光看「能切
///    明度」测不出来，必须钉住具体色值。
void main() {
  group('八台仪器：刻度拓扑', () {
    test('8 套布局映射到 8 个互不相同的刻度签名', () {
      final styles = <TickStyle>[];
      for (final t in AppThemes.all) {
        styles.add(tickStyleOf(t.layout));
      }
      expect(styles.toSet().length, 8,
          reason: '有两套主题共用刻度画法，仪器身份就没了');
    });

    test('_drawTicks 必须真的实现每一种签名（静态守卫）', () {
      final src = File('lib/widgets/lr_slider.dart').readAsStringSync();
      final bodyStart = src.indexOf('void _drawTicks(');
      expect(bodyStart, greaterThan(0), reason: '刻度绘制函数不存在');
      // 取到下一个 @override（shouldRepaint）为止，只看刻度分派这一层。
      final bodyEnd = src.indexOf('  @override', bodyStart);
      expect(bodyEnd, greaterThan(bodyStart));
      final body = src.substring(bodyStart, bodyEnd);
      for (final style in TickStyle.values) {
        expect(body.contains('case TickStyle.${style.name}:'), isTrue,
            reason: '${style.name} 只有枚举没有绘制分支，会落空');
      }
      // 明度切换会重建 painter，缓存键也要带上刻度类型，否则翻主题后刻度不刷。
      expect(src.contains('old.tickStyle != tickStyle'), isTrue,
          reason: 'shouldRepaint 没盯住 tickStyle，换主题刻度不会重画');
    });
  });

  group('八台仪器：白天/夜晚双明度', () {
    test('每套主题的另一明度都来自手调镜像，不是 HSL 自动翻转', () {
      // 只钉关键色：底色决定机箱色调，强调色决定仪器身份。
      // 这些值由 design-demos/tokens_direction1_dual.py 逐项验过 WCAG。
      const expected = <AppThemeId, ({Color darkBg, Color lightBg})>{
        AppThemeId.quietDarkroom: (darkBg: Color(0xFF0B0C0E), lightBg: Color(0xFFF2F1ED)),
        AppThemeId.liquidGlass: (darkBg: Color(0xFF15142B), lightBg: Color(0xFFF1EFFB)),
        AppThemeId.swissEditorial: (darkBg: Color(0xFF111111), lightBg: Color(0xFFF3F1EA)),
        AppThemeId.neonUtility: (darkBg: Color(0xFF0E110F), lightBg: Color(0xFFF1F5EE)),
        AppThemeId.neoAnalog: (darkBg: Color(0xFF1E1712), lightBg: Color(0xFFF3EADB)),
        AppThemeId.softLight: (darkBg: Color(0xFF14171C), lightBg: Color(0xFFFAFAF8)),
        AppThemeId.cinematic: (darkBg: Color(0xFF08090A), lightBg: Color(0xFFF5F2EC)),
        AppThemeId.blueprint: (darkBg: Color(0xFF0B1E33), lightBg: Color(0xFFEAF3F8)),
      };
      expect(expected.length, 8);
      for (final t in AppThemes.all) {
        final e = expected[t.id]!;
        expect(t.forBrightness(Brightness.dark).bg, e.darkBg,
            reason: '${t.name} 的深色底色被改掉了');
        expect(t.forBrightness(Brightness.light).bg, e.lightBg,
            reason: '${t.name} 的浅色底色被改掉了');
      }
    });

    test('暖调胶片翻深仍是暖炭，蓝图线框翻浅仍是晒图蓝', () {
      final warm = AppThemes.byId(AppThemeId.neoAnalog)
          .forBrightness(Brightness.dark);
      // 暖炭：R 必须明显高于 B（冷灰会是 R≈B）。
      final warmR = (warm.bg.r * 255).round();
      final warmB = (warm.bg.b * 255).round();
      expect(warmR, greaterThanOrEqualTo(warmB + 10),
          reason: '暖调胶片翻深后被洗成冷灰');
      final blue = AppThemes.byId(AppThemeId.blueprint)
          .forBrightness(Brightness.light);
      final blueB = (blue.bg.b * 255).round();
      final blueR = (blue.bg.r * 255).round();
      expect(blueB, greaterThan(blueR + 12),
          reason: '蓝图线框翻浅后丢了晒图蓝');
    });

    test('切换明度不改变仪器身份：布局、高光色块、刻度签名都不动', () {
      for (final t in AppThemes.all) {
        for (final target in Brightness.values) {
          final v = t.forBrightness(target);
          expect(v.layout, t.layout, reason: '${t.name} 切明度换了框架');
          expect(v.accentBlock, t.accentBlock, reason: '${t.name} 切明度换了色块');
          expect(tickStyleOf(v.layout), tickStyleOf(t.layout),
              reason: '${t.name} 切明度换了刻度');
        }
      }
    });
  });
}
