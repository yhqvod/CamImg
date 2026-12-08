import 'package:camimg/pages/theme_picker_page.dart';
import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 16 种「主题 × 明度」组合的可读性契约。
///
/// 起因是导入文件页那张选中的卡片：底是实心高光，标题换了反色，其余四行
/// 还是主题原来的灰紫，几乎看不见。问题不在某一个页面——**主题令牌本身
/// 没有「这个颜色压在什么底上」的概念**，浅底主题的墨色是按纸白挑的，
/// 压到饱和色块上必然糊。
///
/// 所以这里不测单个页面，而是把「令牌对上任何一块底」的下限钉住：
/// 以后新增主题、新增明度变体、或者谁又往实底上写灰字，先在这里红。
void main() {
  final combos = <(AppTheme, Brightness)>[
    for (final t in AppThemes.all)
      for (final b in Brightness.values) (t, b),
  ];

  test('16 种组合都算得出来（前置断言，避免下面空转）', () {
    expect(combos.length, 16);
    for (final (t, b) in combos) {
      final v = t.forBrightness(b);
      expect(v.brightness, b);
    }
  });

  test('正文与副标题：任何一个主题、任何一种明度都读得清', () {
    for (final (base, b) in combos) {
      final t = base.forBrightness(b);
      final tag = '${t.name}·${b.name}';
      // 正文 7:1（AA 是 4.5，但这个界面全是 10–13 号小字，按 AAA 更稳）
      expect(contrastRatio(t.text, t.bg), greaterThanOrEqualTo(7.0),
          reason: '$tag 的正文压在背景上');
      expect(contrastRatio(t.text, t.surface), greaterThanOrEqualTo(7.0),
          reason: '$tag 的正文压在卡片上');
      // 副标题 4.5:1。底部导航条不在这一组：它自成一色（编辑部网格是
      // 纯黑条压纸白页），同一个灰不可能两边都够，走下面的 barInk。
      for (final (label, bg) in [
        ('卡片', t.surface),
        ('胶囊', t.chip),
        ('页面底', t.bg),
      ]) {
        expect(contrastRatio(t.subtext, bg), greaterThanOrEqualTo(4.5),
            reason: '$tag 的副标题压在$label上');
        expect(contrastRatio(t.faint, bg), greaterThanOrEqualTo(3.2),
            reason: '$tag 的提示字压在$label上');
      }
    }
  });

  test('底栏 / 工具栏这类自成一块的底色，前景按它自己算', () {
    for (final (base, b) in combos) {
      final t = base.forBrightness(b);
      final tag = '${t.name}·${b.name}';
      final ink = t.barInk;
      expect(contrastRatio(ink.text, t.bar), greaterThanOrEqualTo(7.0),
          reason: '$tag 底栏图标（未选中）');
      expect(contrastRatio(ink.subtext, t.bar), greaterThanOrEqualTo(4.5),
          reason: '$tag 底栏标签（未选中）');
      expect(contrastRatio(ink.faint, t.bar), greaterThanOrEqualTo(3.2),
          reason: '$tag 底栏次要信息');
      expect(contrastRatio(readableOn(t.highlight, t.bar, min: 4.5), t.bar),
          greaterThanOrEqualTo(4.5),
          reason: '$tag 底栏选中项');
    }
  });

  test('强调色当文字用时不至于看不见', () {
    for (final (base, b) in combos) {
      final t = base.forBrightness(b);
      final tag = '${t.name}·${b.name}';
      for (final (label, bg) in [
        ('卡片', t.surface),
        ('胶囊', t.chip),
        ('页面底', t.bg),
      ]) {
        expect(contrastRatio(t.accent, bg), greaterThanOrEqualTo(3.0),
            reason: '$tag 的强调色压在$label上（「已存在」「3 个蒙版」这类标签都用它）');
      }
    }
  });

  test('语义色（星标 / 危险 / 成功）不会被底色吞掉', () {
    for (final (base, b) in combos) {
      final t = base.forBrightness(b);
      final tag = '${t.name}·${b.name}';
      expect(contrastRatio(t.star, t.surface), greaterThanOrEqualTo(3.2),
          reason: '$tag 的星标色');
      expect(contrastRatio(t.danger, t.surface), greaterThanOrEqualTo(3.5),
          reason: '$tag 的危险色');
      expect(contrastRatio(t.success, t.surface), greaterThanOrEqualTo(3.0),
          reason: '$tag 的成功色');
    }
  });

  test('实底按钮：字和底必须分开', () {
    for (final (base, b) in combos) {
      final t = base.forBrightness(b);
      final tag = '${t.name}·${b.name}';
      // accent 实底（查看页「编辑」、重复照片「全部清理」）
      expect(contrastRatio(t.onAccent, t.accent), greaterThanOrEqualTo(4.3),
          reason: '$tag 的 accent 实底按钮');
      // accentBlock 实底（导入页「导入选中」、我的页 App 图标）
      // 编辑部网格的 accentBlock 是柠檬绿，用 onAccent 会得到白字 1.02:1。
      expect(contrastRatio(t.onAccentBlock, t.accentBlock),
          greaterThanOrEqualTo(4.3),
          reason: '$tag 的 accentBlock 实底按钮');
      // highlight 实底（多选勾、星级徽标）
      expect(contrastRatio(t.onHighlight, t.highlight),
          greaterThanOrEqualTo(4.3),
          reason: '$tag 的高光实底');
    }
  });

  test('选中态：卡片上每一档文字都读得清', () {
    for (final (base, b) in combos) {
      final t = base.forBrightness(b);
      final tag = '${t.name}·${b.name}';
      final fill = t.selectedFill;
      final ink = t.selectedInk;
      expect(fill.a, 1.0,
          reason: '$tag 的选中底色必须是实色，否则对比度算不出来');
      // 选中卡片最多有：标题 / 说明 / 尺寸 / 格式标签 / 徽标 五档
      expect(contrastRatio(ink.text, fill), greaterThanOrEqualTo(4.5),
          reason: '$tag 选中卡片的标题');
      expect(contrastRatio(ink.subtext, fill), greaterThanOrEqualTo(4.5),
          reason: '$tag 选中卡片的说明文字');
      expect(contrastRatio(ink.faint, fill), greaterThanOrEqualTo(4.0),
          reason: '$tag 选中卡片上的尺寸/时间');
      expect(contrastRatio(ink.accent, fill), greaterThanOrEqualTo(4.5),
          reason: '$tag 选中卡片上的格式标签');
      expect(contrastRatio(ink.star, fill), greaterThanOrEqualTo(4.5),
          reason: '$tag 选中卡片上的「已存在」');
      expect(contrastRatio(ink.danger, fill), greaterThanOrEqualTo(4.5),
          reason: '$tag 选中卡片上的解析失败');
    }
  });

  test('选中态与未选态本身要分得开', () {
    for (final (base, b) in combos) {
      final t = base.forBrightness(b);
      final tag = '${t.name}·${b.name}';
      // 1.1 是「明度上至少能看出差别」的底线，不是视觉设计标准：
      // 编辑部网格的选中块是柠檬绿压在纸白上（明度差只有 1.15），它是
      // 「荧光笔划过」的色相标记，本来就不靠明度区分。
      expect(contrastRatio(t.selectedFill, t.surface), greaterThanOrEqualTo(1.1),
          reason: '$tag 的选中底色和卡片底色几乎同色，看不出选中');
      expect(contrastRatio(t.selectedColors.border, t.surface),
          greaterThanOrEqualTo(1.1),
          reason: '$tag 的选中描边和卡片底色几乎同色');
    }
  });

  /// 上面测的是令牌。这里再抽一个真实组件做端到端校验：主题选择页里
  /// 选中那一行是实心高光块，标题和简介都必须走 selectedInk。
  /// 只靠令牌测试挡不住「组件又用回 t.subtext」这种回退。
  testWidgets('主题选择页：选中行的文字压在实底上也读得清', (tester) async {
    AppState.instance.storage = MemoryThemeStore();
    AppState.instance.resetForTest(
      theme: AppThemeId.liquidGlass,
      appearance: AppAppearance.light,
      systemBrightness: Brightness.light,
    );
    final t = AppState.instance.theme;
    await tester.pumpWidget(MaterialApp(
      theme: t.material,
      home: const ThemePickerPage(),
    ));
    await tester.pumpAndSettle();

    final index = AppThemes.all.indexWhere((e) => e.id == t.id);
    final selected = AppThemes.all[index];
    final label = '${(index + 1).toString().padLeft(2, '0')}  ${selected.name}';
    final title = tester.widget<Text>(find.text(label));
    final summary = tester.widget<Text>(find.text(selected.summary));
    for (final (label, widget) in [('标题', title), ('简介', summary)]) {
      final color = widget.style?.color;
      expect(color, isNotNull, reason: '$label 没有显式颜色');
      expect(contrastRatio(color!, t.selectedFill), greaterThanOrEqualTo(4.5),
          reason: '选中行的$label在实底上看不清（${t.name}）');
    }
  });

  group('readableOn', () {
    test('已经够清楚的颜色原样返回', () {
      const fg = Color(0xFF111111);
      const bg = Color(0xFFF3F1EA);
      expect(readableOn(fg, bg), fg);
    });

    test('浅底上把亮色压暗到 4.5:1，且保留色相', () {
      const lemon = Color(0xFFD8FF3E);
      const paper = Color(0xFFF3F1EA);
      final out = readableOn(lemon, paper);
      expect(contrastRatio(out, paper), greaterThanOrEqualTo(4.5));
      expect((HSLColor.fromColor(out).hue - HSLColor.fromColor(lemon).hue).abs(),
          lessThan(12));
    });

    test('暗底上把暗色提亮', () {
      const ink = Color(0xFF2A2C30);
      const charcoal = Color(0xFF0B0C0E);
      final out = readableOn(ink, charcoal);
      expect(contrastRatio(out, charcoal), greaterThanOrEqualTo(4.5));
    });

    test('半透明前景先合成再判定（16% 的淡底不能当成实色）', () {
      const veil = Color(0x29E8A34A); // 16% 琥珀
      const charcoal = Color(0xFF0B0C0E);
      // 单看 RGB 会觉得「琥珀压黑底很清楚」，实际叠出来是暗棕。
      expect(contrastRatio(veil, charcoal), greaterThan(4.0));
      expect(contrastRatio(flattenOn(veil, charcoal), charcoal), lessThan(1.6));
    });
  });
}
