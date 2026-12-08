import 'package:camimg/frame/builtin_templates.dart';
import 'package:camimg/frame/frame_store.dart';
import 'package:camimg/frame/frame_template.dart';
import 'package:camimg/pages/frame_studio_page.dart';
import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 模板工作台的回归测试（第五十八轮：文字并入元素 + 步骤记录 + 移除边框）。
///
/// 这一轮把「样式 / 文字 / 元素」压成「样式 / 内容」。理由很直接：文字本来就
/// 是一个元素，分两段之后「改这一行字」要先去「文字」找、找不到再去「元素」
/// 找，两次都白找。测试盯四件事：
/// 1. 分段只有两个，且叫「样式 / 内容」；
/// 2. 内容段首屏是元素清单，全局文字卡默认收起（不抢位置）；
/// 3. 步骤记录真的能撤销 / 重做，而不是只有个「步骤」按钮；
/// 4. 320dp 宽 + 2 倍字号下两段都不溢出。
void main() {
  setUp(() {
    AppState.instance.storage = MemoryThemeStore();
    AppState.instance.resetForTest();
  });

  Future<void> openStudio(
    WidgetTester tester, {
    Size size = const Size(360, 720),
    double scale = 1.0,
    FrameTemplate? template,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      theme: appTheme.material,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: FrameStudioPage(template: template ?? BuiltinFrames.polaroid),
    ));
    await tester.pump();
  }

  dynamic studioOf(WidgetTester tester) =>
      tester.state(find.byType(FrameStudioPage));

  FrameTemplate tplOf(WidgetTester tester) =>
      studioOf(tester).debugTemplate as FrameTemplate;

  testWidgets('两个分段是人话，默认停在样式', (tester) async {
    await openStudio(tester);

    expect(find.text('样式'), findsOneWidget);
    expect(find.text('内容'), findsOneWidget);
    // 文字不再单开一段：它已经并进内容里了。
    expect(find.text('文字'), findsNothing);
    expect(find.text('元素'), findsNothing);
    // 更早的设计软件词汇一个都不许回来。
    expect(find.text('版式'), findsNothing);
    expect(find.text('图层'), findsNothing);
    expect(find.text('整体'), findsNothing);

    // 样式段：边距、底色、形状三块。
    expect(find.text('边距'), findsOneWidget);
    expect(find.text('底色'), findsOneWidget);
    expect(find.text('形状'), findsOneWidget);
    expect(find.text('照片'), findsNothing);
    expect(find.text('圆角'), findsOneWidget);
    expect(find.text('投影'), findsOneWidget);
    for (final label in ['无边', '稍窄', '标准', '宽']) {
      expect(find.text(label), findsOneWidget, reason: '缺快选 $label');
    }
    expect(find.text('微调'), findsOneWidget);
    expect(find.text('四边'), findsNothing);
  });

  testWidgets('边距快选真的改画布', (tester) async {
    await openStudio(tester, template: BuiltinFrames.minimalWhite);
    final before = BuiltinFrames.minimalWhite.canvas.top;

    await tester.tap(find.text('宽'));
    await tester.pumpAndSettle();

    final after = tplOf(tester).canvas.top;
    expect(after, greaterThan(before));
  });

  testWidgets('内容段首屏是元素清单，全局文字卡默认收起', (tester) async {
    await openStudio(tester);
    await tester.tap(find.text('内容'));
    await tester.pumpAndSettle();

    expect(find.text('图上的元素'), findsOneWidget);
    expect(find.text('全部文字'), findsOneWidget);
    // 行里显示解析后的样子，不是 `{custom}` 这种变量原文。
    expect(find.textContaining('深圳'), findsWidgets);

    // 收起状态：全局卡的三组控件都不在，首屏只留一行摘要。
    // 注意断言的是「全部字号」——元素属性里那个「字号」仍然在，两者不能混。
    expect(find.text('全部字号'), findsNothing);
    expect(find.text('全部字体'), findsNothing);
    expect(find.textContaining('字号 '), findsWidgets); // 摘要里有
  });

  testWidgets('展开全部文字后字号与字体可动，且真的写进图层', (tester) async {
    await openStudio(tester);
    await tester.tap(find.text('内容'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('全部文字'));
    await tester.pumpAndSettle();

    expect(find.text('全部字号'), findsOneWidget);
    expect(find.text('全部字体'), findsOneWidget);
    // 「黑体」此时有两处：全局卡的字体档 + 选中文字的字体档。两处都该在，
    // 一个是「统一成黑体」，一个是「这一行是黑体」。
    for (final label in ['黑体', '宋体', '等宽', '粗标']) {
      expect(find.text(label), findsWidgets, reason: '缺字体 $label');
    }

    // 换字体要真的写进图层——copyWith 曾漏掉 font，切了不生效。
    // 取 first：第一个是全局卡的「统一成等宽」。
    await tester.tap(find.text('等宽').first);
    await tester.pumpAndSettle();
    final t = tplOf(tester);
    expect(
        t.layers
            .whereType<FrameTextLayer>()
            .every((l) => l.font == FrameFont.mono),
        isTrue);
  });

  testWidgets('加色块后自动选中，属性换成色块那套', (tester) async {
    await openStudio(tester);
    await tester.tap(find.text('内容'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('加色块'));
    await tester.pumpAndSettle();

    expect(find.text('色块'), findsWidgets);
    expect(find.text('铺满画布（内缩）'), findsOneWidget);
    expect(find.text('字体'), findsNothing);
  });

  testWidgets('选中文字行后属性齐全', (tester) async {
    await openStudio(tester);
    await tester.tap(find.text('内容'));
    await tester.pumpAndSettle();

    expect(find.text('对齐'), findsOneWidget);
    expect(find.text('字距'), findsOneWidget);
    expect(find.text('行高'), findsOneWidget);
    expect(find.text('竖排'), findsOneWidget);
    expect(find.text('位置'), findsOneWidget);
  });

  testWidgets('删除按钮把元素删掉', (tester) async {
    await openStudio(tester);
    await tester.tap(find.text('内容'));
    await tester.pumpAndSettle();

    final before = tplOf(tester).layers.length;
    // 选中项右侧的 × 是删除（顶栏那个 × 在最左边，取 last 避开它）。
    // 倒数第一行在 360×720 的测试视口里刚好压到屏幕下沿之外，先滚进视野
    // 再点——不滚的话点击落在视口外，什么都不会发生（曾静默「删不掉」）。
    final del = find.byIcon(Icons.close).last;
    await tester.ensureVisible(del);
    await tester.pumpAndSettle();
    await tester.tap(del);
    await tester.pumpAndSettle();

    expect(tplOf(tester).layers.length, before - 1);
  });

  testWidgets('删除元素后的提示条会自己消失', (tester) async {
    await openStudio(tester);
    await tester.tap(find.text('内容'));
    await tester.pumpAndSettle();

    final del = find.byIcon(Icons.close).last;
    await tester.ensureVisible(del);
    await tester.pumpAndSettle();
    await tester.tap(del);
    await tester.pumpAndSettle();
    expect(find.textContaining('已删除'), findsOneWidget);

    // 第四十一轮那版用的是 floating SnackBar，实测「计时器没建起来就再不
    // 会关」，用户只能杀 App。现在这条提示由页面自己的 Timer 管，到点必走。
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('已删除'), findsNothing,
        reason: '提示条到点必须自己消失');
  });

  testWidgets('文字内容改成弹层编辑，面板里不常驻输入框', (tester) async {
    await openStudio(tester);
    await tester.tap(find.text('内容'));
    await tester.pumpAndSettle();

    // 面板里一个 TextField 都不许有：常驻输入框一旦被键盘顶出可视区，
    // 它的选择手柄会由 Overlay 单独绘制、留在预览图上（用户报的「光标
    // 穿透到整个页面」）。
    expect(find.byType(TextField), findsNothing);

    await tester.tap(find.byIcon(Icons.title).first);
    await tester.pumpAndSettle();
    // 属性区在面板下方，先滚进视野再点（否则点在屏幕外，命中不了）。
    final editRow = find.byIcon(Icons.edit_outlined).first;
    await tester.ensureVisible(editRow);
    await tester.pumpAndSettle();
    await tester.tap(editRow);
    await tester.pumpAndSettle();

    // 输入态只活在弹层里。
    expect(find.byType(TextField), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'HELLO');
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    expect(
      tplOf(tester)
          .layers
          .whereType<FrameTextLayer>()
          .any((l) => l.content == 'HELLO'),
      isTrue,
    );
    expect(find.byType(TextField), findsNothing, reason: '弹层关掉后不许留输入框');
  });

  testWidgets('弹层里点变量会插到光标处', (tester) async {
    await openStudio(tester);
    await tester.tap(find.text('内容'));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.title).first);
    await tester.pumpAndSettle();
    final editRow = find.byIcon(Icons.edit_outlined).first;
    await tester.ensureVisible(editRow);
    await tester.pumpAndSettle();
    await tester.tap(editRow);
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField), 'A');
    await tester.pump();
    await tester.tap(find.text('date').last);
    await tester.pump();
    await tester.tap(find.text('确定'));
    await tester.pumpAndSettle();

    final texts = tplOf(tester).layers.whereType<FrameTextLayer>();
    expect(texts.any((l) => l.content.contains('{date}')), isTrue);
  });

  testWidgets('步骤记录：改一步、撤销、重做', (tester) async {
    await openStudio(tester, template: BuiltinFrames.minimalWhite);
    final before = tplOf(tester).canvas.top;

    // 打开时就有一条「打开模板」。
    expect(find.text('步骤 1'), findsOneWidget);

    await tester.tap(find.text('宽'));
    await tester.pumpAndSettle();
    final wide = tplOf(tester).canvas.top;
    expect(wide, greaterThan(before));
    expect(find.text('步骤 2'), findsOneWidget);

    // 撤销回到打开时的留白。
    await tester.tap(find.byIcon(Icons.undo));
    await tester.pumpAndSettle();
    expect(tplOf(tester).canvas.top, closeTo(before, 1e-9));
    expect(find.text('步骤 1'), findsOneWidget);

    // 重做再回到 1.8 倍。
    await tester.tap(find.byIcon(Icons.redo));
    await tester.pumpAndSettle();
    expect(tplOf(tester).canvas.top, closeTo(wide, 1e-9));
    expect(find.text('步骤 2'), findsOneWidget);
  });

  testWidgets('同一个滑杆连续改动合并成一步', (tester) async {
    await openStudio(tester, template: BuiltinFrames.minimalWhite);
    final studio = studioOf(tester);

    // 模拟一次拖动：滑杆回调在同一次点击里连续触发。
    for (final k in [1.1, 1.2, 1.3]) {
      studio.debugApplyMatte(k);
    }
    await tester.pumpAndSettle();

    // 三次改动只该记一步——否则撤销要点三次才退得回去。
    expect(find.text('步骤 2'), findsOneWidget);
  });

  testWidgets('移除边框：留白归零、元素清空，且能撤销', (tester) async {
    await openStudio(tester, template: BuiltinFrames.polaroid);
    final before = tplOf(tester);

    await tester.tap(find.byIcon(Icons.more_vert));
    await tester.pumpAndSettle();
    await tester.tap(find.text('移除边框'));
    await tester.pumpAndSettle();

    final after = tplOf(tester);
    expect(after.layers, isEmpty);
    expect(after.canvas.top, 0);
    expect(after.canvas.bottom, 0);

    await tester.tap(find.byIcon(Icons.undo));
    await tester.pumpAndSettle();
    final back = tplOf(tester);
    expect(back.layers.length, before.layers.length);
    expect(back.canvas.bottom, before.canvas.bottom);
  });

  testWidgets('内置模板进编辑器先换成副本', (tester) async {
    final source = BuiltinFrames.polaroid;
    final copy = FrameStore.instance.draftCopy(source);
    expect(copy.id, isNot(source.id));
    expect(copy.builtIn, isFalse);
    expect(copy.name, contains(source.name));
    expect(copy.layers.length, source.layers.length);
    expect(copy.canvas.bottom, source.canvas.bottom);
  });

  testWidgets('色板永远一行（当前色不在色板里时也不许落单）', (tester) async {
    // 票根的底色 #F3EDE2 不在纸色色板里，会额外补一格；写死 28dp 时
    // 一格之差就会把最后一格挤到第二行，看着像布局坏了。
    await openStudio(tester, template: BuiltinFrames.ticketStub);

    final dots = find.byWidgetPredicate((w) =>
        w.key is ValueKey<String> &&
        (w.key as ValueKey<String>).value.startsWith('swatch-'));
    final n = dots.evaluate().length;
    expect(n, greaterThanOrEqualTo(7), reason: '纸色色板至少七格');
    expect(n, greaterThan(7), reason: '当前色应额外补一格');

    final tops = <double>{};
    for (var i = 0; i < n; i++) {
      tops.add(tester.getTopLeft(dots.at(i)).dy);
    }
    expect(tops.length, 1, reason: '色板换成了 $n 格两行，出现落单圆点');
  });

  testWidgets('窄屏 2 倍字号：两段都不溢出', (tester) async {
    await openStudio(tester, size: const Size(320, 640), scale: 2.0);

    for (final tab in ['样式', '内容']) {
      await tester.tap(find.text(tab));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: '$tab 段渲染异常');
    }
  });
}
