/// 胶片页的布局守卫：对齐**真机上安装的那款 SpektraLens**（`app.spektrafilm`）。
///
/// 这些数字不是猜的，是在 1080×2354 / dpr 2.625 的真机截图上量出来的
/// （见 `refs/spektra-android-ui.md`）：
///   - 页面纯黑、面板 #16141A、药丸 #241F28、强调色 #E0B47A
///   - 面板是一张左右各留 14 dp、圆角 18 的浮卡
///   - 页签是另一条圆角长条（高 46、圆角 23），六（四）格等分，选中格是提亮的药丸
///   - 分类行五等分铺满，选中给圆角药丸
///   - 胶片卡 100×100、圆角 14、间距 12，名称在**卡片下方**并居中
///
/// 之前我按桌面版（macOS 侧栏，3 列网格 + 文字下划线）猜了一套，和手机版
/// 完全是两套界面——这几条就是防着再猜一次。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

final String _src = File('lib/pages/film_page.dart').readAsStringSync();

/// 截出某段源码：从 [anchor] 到 [stop]。
///
/// 这里不用 `expect` 做前置检查：它不在 `test()` 的 zone 里，测试还没开跑
/// 就会把整个文件判成加载失败（报错只有一句 "loading failed"，看不出原因）。
String _slice(String anchor, String stop) {
  final start = _src.indexOf(anchor);
  if (start < 0) throw StateError('找不到 $anchor');
  final end = _src.indexOf(stop, start);
  if (end < 0) throw StateError('$anchor 之后找不到 $stop');
  return _src.substring(start, end);
}

void main() {
  group('尺寸（真机量出来的）', () {
    test('卡片 100 见方、圆角 14、间距 12', () {
      expect(_src.contains('_filmCardWidth = 100'), isTrue);
      expect(_src.contains('_filmCardImageHeight = 100'), isTrue);
      expect(_src.contains('_filmCardRadius = 14'), isTrue);
      expect(_src.contains('_filmCardGap = 12'), isTrue);
    });
  });

  group('面板', () {
    late String body;
    setUpAll(() => body = _slice('Widget build(', '// 画布'));

    test('是一张浮起来的圆角卡，不是通铺到底', () {
      expect(
        body.contains('EdgeInsets.fromLTRB(14, 0, 14, 0)'),
        isTrue,
        reason: '真机上左右各留 14 dp，卡片把「工具」和照片分开',
      );
      expect(
        body.contains('BorderRadius.circular(18)'),
        isTrue,
        reason: '面板圆角 18（真机量得）',
      );
    });

    test('页签在面板之下（屏幕最底）', () {
      final panel = body.indexOf('_panelBody');
      final tabs = body.indexOf('_panelTabs');
      expect(panel, greaterThan(0));
      expect(tabs, greaterThan(panel));
    });
  });

  group('页签', () {
    late String tabs;
    setUpAll(() => tabs = _slice('Widget _panelTabs(', 'Widget _panelBody('));

    test('是一条圆角长条里的分段控件，选中格是提亮的药丸', () {
      expect(
        tabs.contains('BorderRadius.circular(23)'),
        isTrue,
        reason: '外槽圆角 23（高 46 全圆）',
      );
      expect(
        tabs.contains('AnimatedContainer'),
        isTrue,
        reason: '选中格自带药丸底，切换时淡入',
      );
      expect(
        tabs.contains('t.chip'),
        isTrue,
        reason: '药丸比槽亮一档（真机 #241F28 vs #16141A）',
      );
      expect(
        tabs.contains('Expanded'),
        isTrue,
        reason: '等分，不是横滑',
      );
    });
  });

  group('分类行', () {
    late String bar;
    setUpAll(() => bar = _slice('Widget _categoryBar(', '/// 相纸放在「打印」栏'));

    test('五等分铺满，选中给圆角药丸', () {
      expect(bar.contains('Expanded'), isTrue, reason: '真机上是均分到两端的');
      expect(bar.contains('t.chip'), isTrue, reason: '选中项有药丸底');
      expect(
        bar.contains('TextDecoration.underline'),
        isFalse,
        reason: '下划线是桌面版的语言，手机版用底块',
      );
    });
  });

  group('胶片卡', () {
    late String card;
    setUpAll(() => card = _slice('Widget _stockCard(', 'static Color _parseHex('));

    test('圆角 14，选中套强调色描边', () {
      expect(
        card.contains('_filmCardRadius'),
        isTrue,
        reason: '圆角走常量，别各处写死',
      );
      expect(card.contains('Border.all'), isTrue);
    });

    test('名称在卡片下方（不是卡片内部）', () {
      final imageBox = card.indexOf('height: imageHeight');
      final name = card.indexOf('stock.shortName');
      expect(imageBox, greaterThan(0));
      expect(
        name,
        greaterThan(imageBox),
        reason: '名称排在图之后，且中间有 6 dp 的间距——真机就是这样',
      );
      expect(
        card.contains('textAlign: TextAlign.center'),
        isTrue,
        reason: '名称居中对齐卡片',
      );
    });
  });

  group('选项', () {
    late String chip;
    setUpAll(() => chip = _slice('Widget _choiceChip(', 'Widget _textRow('));

    test('进 Wrap/Row 的盒子自己收缩（widthFactor: 1）', () {
      expect(
        chip.contains('widthFactor: 1'),
        isTrue,
        reason: '`Container` 带上 `alignment` 会按 Align 撑满整行，第一个'
            '选项独占一行、其余被挤到看不见的下一行',
      );
    });
  });

  group('面板收起（点当前页签 → 满屏预览）', () {
    late String body;
    late String tabs;
    late String tap;
    late String canvas;
    setUpAll(() {
      body = _slice('Widget build(', '// 画布');
      tabs = _slice('Widget _panelTabs(', 'Widget _panelBody(');
      tap = _slice('void _tapPanel(', 'Widget _panelTabs(');
      canvas = _slice('Widget _canvas(', 'Widget _tag(');
    });

    test('页签点击走 _tapPanel，不再直接赋 _panel', () {
      expect(tabs.contains('_tapPanel(panel)'), isTrue);
      expect(
        tabs.contains('setState(() => _panel = panel)'),
        isFalse,
        reason: '直接赋值就永远收不起来，点当前栏等于原地重绘一次',
      );
    });

    test('点当前栏收起、点别的栏展开', () {
      expect(
        tap.contains('_panelVisible && panel == _panel'),
        isTrue,
        reason: '判据必须带「面板正开着」，否则收起状态下点当前栏什么都不发生',
      );
      expect(tap.contains('_panelOpen = false'), isTrue);
      expect(
        tap.contains('_panelOpen = true'),
        isTrue,
        reason: '换栏要展开，否则收起后点别的栏像坏了',
      );
    });

    test('收起时面板高度真的归零（不是隐藏内容留一张空卡）', () {
      expect(
        body.contains('!_panelVisible'),
        isTrue,
        reason: '面板高度要跟着收起状态走',
      );
      expect(
        body.contains('AnimatedSize'),
        isTrue,
        reason: '高度突变会让画面闪一帧，收起要有 190 ms 的收放',
      );
      expect(
        body.contains('height: 0'),
        isTrue,
        reason: '收起的兄弟分支必须是 0 高，不能是 322 的空卡',
      );
    });

    test('收起后页签不高亮任何一格', () {
      expect(
        tabs.contains('open && panel == _panel'),
        isTrue,
        reason: '没有药丸才读得出「面板关着」；仍高亮会和展开时一模一样',
      );
      expect(tabs.contains('final open = _panelVisible;'), isTrue);
    });

    test('收起后画布内边距一起撤掉', () {
      expect(
        canvas.contains('EdgeInsets.all(_panelVisible ? 10 : 0)'),
        isTrue,
        reason: '照片多是宽度受限的，空出高度不会变大，这 10 dp 才是真能多出来的',
      );
    });

    test('收起后名字压在画面角上，状态行一起收走', () {
      expect(
        canvas.contains('!_panelVisible && _stockLabel.isNotEmpty'),
        isTrue,
        reason: '铺满屏幕是为了看细节，但「在看哪一支」不能丢',
      );
      expect(body.contains('_statusLine(t)'), isTrue);
      expect(
        body.indexOf('_statusLine(t)'),
        greaterThan(body.indexOf('!_panelVisible')),
        reason: '状态行要在收起分支里，和面板一起消失',
      );
    });
  });
}
