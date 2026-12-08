import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:camimg/pages/profile_page.dart';
import 'package:camimg/pages/theme_picker_page.dart';
import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_store.dart';
import 'package:camimg/theme/theme_widgets.dart';

double _luminance(Color c) {
  // 简化亮度，够用来判断强调色在底色上是否可读
  return (0.299 * c.r + 0.587 * c.g + 0.114 * c.b);
}

/// WCAG 对比度，和主题里那套算法保持一致。
double _contrast(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = la > lb ? la : lb;
  final lo = la > lb ? lb : la;
  return (hi + 0.05) / (lo + 0.05);
}

/// 半透明色叠到底色上，得到眼睛真正看到的那一层。
Color _flatten(Color fg, Color bg, double alpha) =>
    Color.alphaBlend(fg.withValues(alpha: alpha), bg);

void main() {
  setUp(() {
    AppState.instance.storage = MemoryThemeStore();
    AppState.instance.resetForTest();
  });

  test('8 套主题定义完整、id 唯一、都带色卡', () {
    expect(AppThemes.all.length, 8);
    expect(AppThemes.all.map((t) => t.id).toSet().length, 8);
    for (final t in AppThemes.all) {
      expect(t.name.isNotEmpty, isTrue, reason: '${t.id} 缺名字');
      expect(t.summary.isNotEmpty, isTrue, reason: '${t.id} 缺说明');
      expect(t.swatches.length, 4, reason: '${t.id} 色卡不是 4 色');
      expect(AppThemes.byId(t.id), same(t));
    }
  });

  test('主题名可往返解析，未知名字安全回退', () {
    for (final t in AppThemes.all) {
      expect(AppThemes.idFromName(t.id.name), t.id);
    }
    expect(AppThemes.idFromName(null), isNull);
    expect(AppThemes.idFromName('不存在的主题'), isNull);
    expect(AppThemes.byId(AppThemeId.quietDarkroom).name, '静默暗室');
  });

  test('每套主题都能生成 Material 主题，强调色在底色上可读', () {
    for (final t in AppThemes.all) {
      final theme = t.material;
      expect(theme.brightness, t.brightness);
      expect(theme.scaffoldBackgroundColor, t.bg);
      expect(theme.colorScheme.primary, t.accent);
      expect(theme.appBarTheme.backgroundColor, t.bg);
      final diff = (_luminance(t.accent) - _luminance(t.bg)).abs();
      expect(diff, greaterThan(0.18),
          reason: '${t.name} 的强调色和背景太接近（差 $diff）');
      final onDiff = (_luminance(t.onAccent) - _luminance(t.accent)).abs();
      expect(onDiff, greaterThan(0.25),
          reason: '${t.name} 的「强调色上的文字」和强调色太接近（差 $onDiff）');
    }
  });

  test('8 套主题都能翻出浅色/深色变体，且对比度仍然达标', () {
    for (final t in AppThemes.all) {
      // 同明度不换底色，也不该换出一套不同的令牌。注意不能再要求
      // 「同一个实例」：出口会把够不着可读下限的令牌就地推一档
      // （例：静默暗室深色版 faint 3.46 → 3.60），这是有意的修正。
      final native = t.forBrightness(t.brightness);
      expect(native.id, t.id);
      expect(native.brightness, t.brightness);
      expect(native.bg, t.bg, reason: '${t.name} 同明度不该改底色');
      expect(t.forBrightness(t.brightness).faint, native.faint,
          reason: '${t.name} 同明度重算应该稳定');

      for (final target in [Brightness.light, Brightness.dark]) {
        final v = t.forBrightness(target);
        expect(v.brightness, target, reason: '${t.name} 没切到 $target');
        expect(v.layout, t.layout, reason: '${t.name} 的框架形态被明度改掉了');
        expect(v.accentBlock, t.accentBlock, reason: '${t.name} 的高光色应保留');

        final bgDiff = (_luminance(v.accent) - _luminance(v.bg)).abs();
        expect(bgDiff, greaterThan(0.18),
            reason: '${t.name} 切 $target 后强调色与背景太接近（差 $bgDiff）');
        final onDiff = (_luminance(v.onAccent) - _luminance(v.accent)).abs();
        expect(onDiff, greaterThan(0.25),
            reason: '${t.name} 切 $target 后强调色上的文字看不清（差 $onDiff）');
        // 正文与背景也要能读：至少差 0.35
        final textDiff = (_luminance(v.text) - _luminance(v.bg)).abs();
        expect(textDiff, greaterThan(0.35),
            reason: '${t.name} 切 $target 后正文与背景太接近（差 $textDiff）');
      }
    }
  });

  test('每套主题都有独立的高光色，选中态的边框一定是它', () {
    for (final t in AppThemes.all) {
      expect(t.highlight, isNot(t.surface),
          reason: '${t.name} 的高光色和表面色撞了，等于没高光');
      expect(t.highlight, isNot(t.bg),
          reason: '${t.name} 的高光色和背景撞了，等于没高光');
      expect(t.selectedColors.border, t.highlight,
          reason: '${t.name} 的选中态边框没用高光色');
      // 高光色必须真的铺到界面上，不能只挂个名字
      final sel = t.selectedColors;
      expect(sel.fill == t.highlight || sel.fill == t.highlightSoft, isTrue,
          reason: '${t.name} 的选中态底色既不是高光色也不是它的淡色');
    }
  });

  test('选中态的底色和文字必须分得清，八套主题 × 两种明度都成立', () {
    for (final t in AppThemes.all) {
      for (final v in [
        t,
        t.forBrightness(Brightness.light),
        t.forBrightness(Brightness.dark),
      ]) {
        final sel = v.selectedColors;
        // 浅底主题铺实心高光，深底主题铺高光的淡色
        final fill = sel.fill == v.highlight
            ? v.highlight
            : _flatten(v.highlight, v.surface, 0.16);
        final ratio = _contrast(sel.text, fill);
        expect(ratio, greaterThan(2.5),
            reason: '${v.name} 选中态文字看不清（对比 $ratio）');
      }
    }
  });

  test('强调色当「墨色」用时必须能在表面色上读出来', () {
    for (final t in AppThemes.all) {
      expect(_contrast(t.accent, t.surface), greaterThan(3.0),
          reason: '${t.name} 的墨色在表面上读不出来');
    }
  });

  test('编辑部网格：柠檬绿只做色块，墨色只写字', () {
    final t = AppThemes.byId(AppThemeId.swissEditorial);
    expect(t.accent, const Color(0xFF111111), reason: '墨色应该还是墨黑');
    expect(t.highlight, const Color(0xFFD8FF3E), reason: '柠檬绿是唯一的高光');

    // 浅底 → 选中态铺实心柠檬绿 + 反色字，正是设计稿里的「粗黑线 + 一块柠檬绿」
    expect(t.selectedColors.fill, t.highlight);
    expect(t.selectedColors.text, t.onHighlight);
    expect(_contrast(t.selectedColors.text, t.selectedColors.fill),
        greaterThan(4.5));

    // 但柠檬绿本身绝不能拿去当文字色写——它在纸白上只有 1.4:1
    expect(t.accentAsText, isTrue, reason: '墨色当然能写字');
    expect(_contrast(t.highlight, t.surface), lessThan(3.0),
        reason: '柠檬绿要是能直接写字，这条设计就白设了');
  });

  test('外观模式解析明度：浅色/深色强制，自动跟随系统', () {

    final s = AppState.instance;
    s.resetForTest(
        appearance: AppAppearance.light, systemBrightness: Brightness.dark);
    expect(s.effectiveBrightness, Brightness.light);

    s.resetForTest(
        appearance: AppAppearance.dark, systemBrightness: Brightness.light);
    expect(s.effectiveBrightness, Brightness.dark);

    s.resetForTest(
        appearance: AppAppearance.system, systemBrightness: Brightness.light);
    expect(s.effectiveBrightness, Brightness.light);

    s.updateSystemBrightness(Brightness.dark);
    expect(s.effectiveBrightness, Brightness.dark);

    // 解析后的主题明度跟着走
    expect(s.theme.brightness, Brightness.dark);
  });

  test('系统明度变化只在外观=自动时触发重建', () {
    final s = AppState.instance;
    var notifications = 0;
    s.addListener(() => notifications++);

    s.resetForTest(appearance: AppAppearance.light);
    notifications = 0;
    s.updateSystemBrightness(Brightness.dark);
    expect(notifications, 0, reason: '固定浅色时不该跟随系统重绘');

    s.selectAppearance(AppAppearance.system);
    notifications = 0;
    s.updateSystemBrightness(Brightness.light);
    expect(notifications, 1, reason: '自动模式应跟随系统通知一次');
  });

  test('内存持久化可往返，主题与外观一起存', () async {
    final store = MemoryThemeStore();
    expect(await store.load(), isNull);

    await store.save(const ThemePrefs(
        theme: 'blueprint', appearance: 'dark'));
    final back = await store.load();
    expect(back?.theme, 'blueprint');
    expect(back?.appearance, 'dark');
    expect(store.writes, 1);
  });

  test('旧版本只存了 theme 的文件仍能读，外观回默认自动', () async {
    final old = ThemePrefs.fromJson(<String, dynamic>{'theme': 'neonUtility'});
    expect(old?.theme, 'neonUtility');
    expect(old?.appearance, isNull);
    expect(ThemePrefs.fromJson('坏数据'), isNull);
    expect(ThemePrefs.fromJson(<String, dynamic>{}), isNull);
  });

  test('AppState 切换主题会通知、写入存储，并保持当前标签', () async {
    final store = MemoryThemeStore();
    AppState.instance.storage = store;
    AppState.instance.resetForTest(tab: 1);

    var notifications = 0;
    AppState.instance.addListener(() => notifications++);

    await AppState.instance.selectTheme(AppThemeId.neoAnalog);

    expect(AppState.instance.themeId, AppThemeId.neoAnalog);
    expect(appTheme.name, '暖调胶片');
    expect(AppState.instance.tabIndex, 1, reason: '切主题不能把用户踢回第一个标签');
    expect((await store.load())?.theme, AppThemeId.neoAnalog.name);
    expect(notifications, 1);

    // 重复选同一个主题不重复写盘、不重复通知
    await AppState.instance.selectTheme(AppThemeId.neoAnalog);
    expect(store.writes, 1);
    expect(notifications, 1);
  });

  test('AppState.load 能同时恢复主题与外观', () async {
    final store = MemoryThemeStore()
      ..value = const ThemePrefs(theme: 'cinematic', appearance: 'light');
    AppState.instance.storage = store;
    AppState.instance.resetForTest();

    await AppState.instance.load();

    expect(AppState.instance.themeId, AppThemeId.cinematic);
    expect(AppState.instance.appearance, AppAppearance.light);
    expect(AppState.instance.effectiveBrightness, Brightness.light);
    expect(AppState.instance.loaded, isTrue);
    expect(AppState.instance.theme.material.scaffoldBackgroundColor,
        AppThemes.byId(AppThemeId.cinematic)
            .forBrightness(Brightness.light)
            .bg);
  });

  testWidgets('「我的」页有接收入口、外观三选和 8 套主题', (tester) async {
    final store = MemoryThemeStore();
    AppState.instance.storage = store;
    AppState.instance.resetForTest();

    await tester.pumpWidget(MaterialApp(
      theme: AppState.instance.theme.material,
      home: const ProfilePage(),
    ));

    expect(find.text('我的'), findsOneWidget);
    expect(find.text('接收照片'), findsOneWidget);
    // 每一项都走同一个 SettingsTile 骨架：卡片行显示标题 + 副标题。
    for (final title in [
      '预设与 LUT',
      '胶片显影（光谱引擎）',
      '开源许可',
      '外观',
      '界面主题',
    ]) {
      expect(find.text(title), findsOneWidget, reason: '缺少设置项 $title');
    }
    // 外观的三个选项收在弹层里，卡片上只写当前值。
    expect(find.text('浅色'), findsNothing, reason: '外观选项不该再摊在列表里');
    expect(find.text('跟随系统'), findsOneWidget, reason: '应显示当前外观值');
    expect(find.text('界面主题'), findsOneWidget, reason: '缺少主题入口');
    // 震动开关在编辑器一节里，新增行把它推到了首屏之外，先滚过去。
    await tester.scrollUntilVisible(find.text('调整时震动'), 160);
    expect(find.text('调整时震动'), findsOneWidget);

    // 关于信息应该在首页，且写明非破坏性（行数变多后要滚到最底）
    await tester.scrollUntilVisible(find.textContaining('非破坏性'), 200);
    expect(find.textContaining('非破坏性'), findsWidgets);
    // 滚回上面，后面要点「外观」。
    await tester.scrollUntilVisible(find.text('外观'), -200);

    // 点「外观」开弹层，选「浅色」应立刻记录并持久化
    await tester.tap(find.text('外观'));
    await tester.pumpAndSettle();
    expect(find.text('浅色'), findsOneWidget, reason: '弹层里应有三个选项');
    expect(find.text('深色'), findsOneWidget);
    await tester.tap(find.text('浅色'));
    await tester.pumpAndSettle();
    expect(AppState.instance.appearance, AppAppearance.light);
    expect((await store.load())?.appearance, 'light');
    expect(find.text('浅色'), findsOneWidget, reason: '选完弹层应关闭，此时「浅色」是卡片上的当前值');

    // 主题选择在二级页
    await tester.tap(find.text('界面主题'));
    await tester.pumpAndSettle();
    expect(find.textContaining('静默暗室'), findsWidgets, reason: '二级页没有主题列表');

    await tester.scrollUntilVisible(
      find.textContaining('蓝图线框'),
      150,
      scrollable: find.byType(Scrollable).first,
    );
    // scrollUntilVisible 可能把它停在屏幕边缘外，再 ensureVisible 收进视口。
    await tester.ensureVisible(find.textContaining('蓝图线框').first);
    await tester.pumpAndSettle();
    await tester.tap(find.textContaining('蓝图线框').first);
    await tester.pumpAndSettle();

    expect(AppState.instance.themeId, AppThemeId.blueprint);
    final saved = await store.load();
    expect(saved?.theme, AppThemeId.blueprint.name);
    expect(saved?.appearance, 'light', reason: '换主题不能把外观设置冲掉');
  });

  testWidgets('8 套主题的底栏都能构建，且每个入口不小于 48×48', (tester) async {
    for (final t in AppThemes.all) {
      AppState.instance.resetForTest(theme: t.id);
      await tester.pumpWidget(MaterialApp(
        theme: t.material,
        home: Scaffold(
          bottomNavigationBar: ThemedBottomBar(index: 1, onTap: (_) {}),
        ),
      ));

      for (var i = 0; i < kTabLabels.length; i++) {
        final size = tester.getSize(find.byKey(ValueKey('tab_$i')));
        expect(size.width, greaterThanOrEqualTo(48),
            reason: '${t.name} 第 $i 个入口太窄：${size.width}');
        expect(size.height, greaterThanOrEqualTo(48),
            reason: '${t.name} 第 $i 个入口太矮：${size.height}');
      }
      expect(tester.takeException(), isNull, reason: '${t.name} 的底栏构建抛错');
    }
  });

  testWidgets('悬浮胶囊底栏不会占满整屏（曾把页面主体压成 0 高）', (tester) async {
    AppState.instance.resetForTest(theme: AppThemeId.quietDarkroom);
    await tester.pumpWidget(MaterialApp(
      theme: AppState.instance.theme.material,
      home: Scaffold(
        body: const SizedBox.expand(key: ValueKey('page-body')),
        bottomNavigationBar: ThemedBottomBar(index: 0, onTap: (_) {}),
      ),
    ));

    final bar = tester.getSize(find.byType(ThemedBottomBar));
    final body = tester.getSize(find.byKey(const ValueKey('page-body')));
    expect(bar.height, lessThan(180), reason: '底栏高度异常：${bar.height}');
    expect(body.height, greaterThan(300), reason: '页面主体被底栏挤没了：${body.height}');
  });

  testWidgets('选完主题仍停在二级页，不会被弹回上级', (tester) async {
    AppState.instance.storage = MemoryThemeStore();
    AppState.instance.resetForTest();

    // 复刻 main.dart 的结构：MaterialApp 不带 key，由 AnimatedBuilder 刷新主题。
    await tester.pumpWidget(AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) => MaterialApp(
        theme: AppState.instance.theme.material,
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const ThemePickerPage()),
                ),
                child: const Text('去主题页'),
              ),
            ),
          ),
        ),
      ),
    ));

    await tester.tap(find.text('去主题页'));
    await tester.pumpAndSettle();
    expect(find.text('界面主题'), findsWidgets);

    await tester.tap(find.textContaining('液态玻璃').first);
    await tester.pumpAndSettle();

    // 关键：主题已切换，但二级页还在栈顶，上级页面的按钮不该出现。
    expect(AppState.instance.themeId, AppThemeId.liquidGlass);
    expect(find.text('界面主题'), findsWidgets, reason: '二级页被弹回去了');
    expect(find.text('去主题页'), findsNothing, reason: 'Navigator 栈被重建了');
  });
}
