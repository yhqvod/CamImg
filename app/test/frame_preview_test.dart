import 'dart:io';
import 'dart:ui' as ui;

import 'package:camimg/frame/brand_marks.dart';
import 'package:camimg/frame/builtin_templates.dart';
import 'package:camimg/frame/frame_template.dart';
import 'package:camimg/pages/frame_preview_page.dart';
import 'package:camimg/widgets/pinch_tap_guard.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 水印相框预览区的两个手势：**双指缩放**与**单击全屏**。
///
/// 这两件事必须一起验，因为它们是同一块区域上的两个手势，任何一个单独成立
/// 都不算做完：
///
/// 1. 单击要能进全屏、全屏里单击要能退出（[FramePreviewPage]）；
/// 2. 捏合松手那一下**不能**被当成单击——两根手指不是同时离屏的，第二根抬起
///    之后剩下的那次「抬起」在手势层看起来就是一次干净的单击。大图页
///    （`viewer_page.dart`）为同一件事写过 `_pointers` / `_pageLocked`，
///    那边锁的是翻页，这边锁的是全屏。
///
/// 第 2 条只有单测抓得到：widget 测试里两根手指的 tap 本来就会被竞技场
/// 拒掉，摘掉修复也照样绿。
Future<ui.Image> solid(int w, int h) {
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
      .drawRect(
        Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()..color = const Color(0xFF335577),
      );
  return recorder.endRecording().toImage(w, h);
}

void main() {
  group('捏合与单击的仲裁', () {
    test('单指按下再抬起：算单击', () {
      final g = PinchTapGuard();
      g.down(PointerDownEvent());
      g.up(PointerUpEvent());
      expect(g.tapAllowed(), isTrue);
      expect(g.pointers, 0);
    });

    test('从没碰过多点：算单击', () {
      expect(PinchTapGuard().tapAllowed(), isTrue);
    });

    test('双指按下后的抬起：不算单击', () {
      final g = PinchTapGuard();
      g.down(PointerDownEvent());
      g.down(PointerDownEvent(position: const Offset(20, 0)));
      g.up(PointerUpEvent());
      g.up(PointerUpEvent(position: const Offset(20, 0)));
      // 两根手指都起来了，计数回到 0，但时间窗口还没过。
      expect(g.pointers, 0);
      expect(g.tapAllowed(), isFalse);
    });

    test('窗口过后恢复：算单击', () {
      final g = PinchTapGuard();
      g.down(PointerDownEvent());
      g.down(PointerDownEvent());
      g.up(PointerUpEvent());
      g.up(PointerUpEvent());
      expect(
        g.tapAllowed(DateTime.now().add(PinchTapGuard.window)),
        isTrue,
      );
    });

    test('先抬起一根手指（2 → 1）也重新计时', () {
      final g = PinchTapGuard();
      g.down(PointerDownEvent());
      g.down(PointerDownEvent());
      // 只抬一根：计数 1，仍要挡住。
      g.up(PointerUpEvent());
      expect(g.tapAllowed(), isFalse);
      // 剩下的那根抬起，也要从这一刻重新计时。
      g.up(PointerUpEvent());
      expect(g.tapAllowed(), isFalse);
      expect(g.tapAllowed(DateTime.now().add(PinchTapGuard.window)), isTrue);
    });

    test('cancel 也会把计数落回 0', () {
      final g = PinchTapGuard();
      g.down(PointerDownEvent());
      g.cancel(PointerCancelEvent());
      expect(g.pointers, 0);
    });
  });

  group('全屏预览页', () {
    /// 三格都是「无相框」：没有合成产物，页面直接用底图，测试不依赖渲染链。
    /// 翻页、命名、回调这三件事与格子里是什么模板无关。
    List<FramePreviewItem> plainItems() => const [
          FramePreviewItem(id: 'none', label: '无相框'),
          FramePreviewItem(id: 'ticket', label: '票根'),
          FramePreviewItem(id: 'retro', label: '复古票根'),
        ];

    /// 推一个按钮页，点进去才是全屏页——直接 pump 一个 home 的话
    /// `Navigator.canPop` 是 false，单击退出的断言就永远绿或永远红。
    Future<void> open(
      WidgetTester tester, {
      required ui.Image source,
      List<FramePreviewItem>? items,
      int index = 0,
      ui.Image? initialImage,
      ValueChanged<int>? onSettle,
    }) async {
      final list = items ?? plainItems();
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (c) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => Navigator.push(
                  c,
                  MaterialPageRoute<void>(
                    builder: (_) => FramePreviewPage(
                      items: list,
                      initialIndex: index,
                      source: source,
                      vars: FrameVars.empty,
                      adjust: FrameAdjust.none,
                      initialImage: initialImage,
                      onSettle: onSettle,
                    ),
                  ),
                ),
                child: const Text('看点'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('看点'));
      await tester.pumpAndSettle();
    }

    testWidgets('铺满整屏、1~5 倍、显示当前套的名字', (tester) async {
      final img = await solid(60, 40);
      await open(tester, source: img);

      expect(find.byType(FramePreviewPage), findsOneWidget);
      expect(find.text('无相框'), findsWidgets);
      expect(find.textContaining('左右滑动换相框'), findsOneWidget);

      final iv =
          tester.widget<InteractiveViewer>(find.byType(InteractiveViewer));
      // 下限必须是 1：小于 1 就允许把成片缩成一小块，成片本身没有「缩小」语义。
      expect(iv.minScale, 1);
      expect(iv.maxScale, 5);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });

    testWidgets('当前套用传进来的成品，不从底图重画', (tester) async {
      final source = await solid(60, 40);
      final current = await solid(40, 60);
      await open(tester, source: source, initialImage: current);

      // 进全屏时相框页手上就有一张合成好的图，重画一次就是白等几十毫秒。
      final raw = tester.widget<RawImage>(find.byType(RawImage).first);
      expect(raw.image, same(current));

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });

    testWidgets('左右滑动翻页：名字跟着换、回调跟着报', (tester) async {
      final source = await solid(60, 40);
      final seen = <int>[];
      await open(tester, source: source, onSettle: seen.add);

      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await tester.pumpAndSettle();
      expect(find.text('票根'), findsWidgets, reason: '翻页后标题没跟着换');
      expect(seen, contains(1),
          reason: '停在哪套要回传给相框页，否则「滑到的就是实际用的」落空');

      await tester.drag(find.byType(PageView), const Offset(500, 0));
      await tester.pumpAndSettle();
      expect(seen.last, 0);
      expect(find.text('无相框'), findsWidgets);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });

    testWidgets('邻居在首帧后就合成好：滑过去不用等', (tester) async {
      // 松手翻页时才合成 = 每一页都要空等几十毫秒，连拨两下就是一顿一顿的。
      // 这条盯的是「进页就把左右邻居排进队列」，滑过去时图已经在手上。
      final source = await solid(60, 40);
      final a = BuiltinFrames.byId('minimal_white')!;
      final b = BuiltinFrames.all.firstWhere((t) => t.id != a.id);
      final current = await solid(40, 60);
      await open(
        tester,
        source: source,
        initialImage: current,
        items: [
          FramePreviewItem(id: a.id, label: '极简留白', template: a),
          FramePreviewItem(id: b.id, label: b.name, template: b),
        ],
      );

      // 首帧后才开始预合成，合成本身是异步的：多给几帧。
      for (var i = 0; i < 25; i++) {
        await tester.pump(const Duration(milliseconds: 20));
      }

      await tester.drag(find.byType(PageView), const Offset(-500, 0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));

      expect(find.byType(CircularProgressIndicator), findsNothing,
          reason: '滑到邻居还在转圈 = 没有预合成');

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });

    testWidgets('单击退出，底图与当前套都释放', (tester) async {
      final source = await solid(60, 40);
      final current = await solid(40, 60);
      await open(tester, source: source, initialImage: current);

      // 点在画面中央（不是提示条的位置）。
      await tester.tapAt(const Offset(200, 300));
      await tester.pumpAndSettle();

      expect(find.byType(FramePreviewPage), findsNothing);
      // 不释放就是每开一次全屏漏两张整图的显存。
      expect(source.debugDisposed, isTrue);
      expect(current.debugDisposed, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('双指捏合之后松手：不能顺手退出', (tester) async {
      final img = await solid(60, 40);
      await open(tester, source: img);

      const a = Offset(160, 300);
      const b = Offset(240, 300);
      final g1 = await tester.startGesture(a);
      final g2 = await tester.startGesture(b);
      await tester.pump();
      for (var i = 0; i < 6; i++) {
        await g1.moveBy(const Offset(-8, 0));
        await g2.moveBy(const Offset(8, 0));
        await tester.pump(const Duration(milliseconds: 16));
      }

      // 断言「真的放大了」，不是断言「没退出」。
      //
      // 这一条是**能变红**的那一半：把 `transformationController: _zoom`
      // 摘掉，IV 会自己造一个控制器，这里读到 null 直接红；把 maxScale 调回
      // 1 也红。而「有没有顺手退出」在 widget 层摘掉仲裁照样绿——两根手指
      // 落下后竞技场已经把 tap 拒了，`_pinch` 在测试环境里没有出手的机会。
      // 那个判据只能靠上面 [PinchTapGuard] 的单测守。
      final iv = tester
          .widget<InteractiveViewer>(find.byType(InteractiveViewer))
          .transformationController!;
      expect(iv.value.getMaxScaleOnAxis(), greaterThan(1.2));

      await g1.up();
      await g2.up();
      await tester.pumpAndSettle();

      expect(find.byType(FramePreviewPage), findsOneWidget);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  });

  group('相框页的接线（静态守卫）', () {
    // 静态守卫的意义：这两处接线掉一根都不会报错——预览照样显示，只是
    // 双指不动、或者点了没反应。只有真机上手才发现。
    final src = File('lib/pages/frame_page.dart').readAsStringSync();

    /// 去掉整行注释再断言：注释里引用了这些名字（比如解释为什么要 clone），
    /// 不剥掉就会把自己写的说明当成代码命中。
    String codeOnly(String s) => s
        .split('\n')
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');

    final code = codeOnly(src);

    test('预览区挂了缩放控制器与捏合计数', () {
      expect(code.contains('transformationController: _zoom'), isTrue,
          reason: '没有 TransformationController，双指捏合不会改变画面');
      expect(code.contains('onPointerDown: _onStageDown'), isTrue,
          reason: '不数手指数，捏合松手会被当成单击');
      expect(
          code.substring(code.indexOf('void _onStageDown('),
                  code.indexOf('void _onStageMove('))
              .contains('_pinch.down(e)'),
          isTrue,
          reason: '指针落下没进仲裁器，捏合与单击的判据就断了');
      expect(code.contains('onTap: _openFullPreview'), isTrue,
          reason: '预览区没有单击入口');
      expect(code.contains('_zoom.dispose()'), isTrue,
          reason: 'TransformationController 不释放会漏监听');
    });

    test('全屏页拿的是 clone，且把「停在哪套」带回相框页', () {
      // 相框页被路由压住后仍跑防抖合成，一合成就把旧 `_preview` dispose，
      // 全屏页会黑屏。这条断言盯的就是「有没有传 clone()」。
      final open = code.substring(
        code.indexOf('void _openFullPreview() {'),
        code.indexOf('void _resetZoom() {'),
      );
      expect(open.contains('source.clone()'), isTrue, reason: '底图没 clone');
      expect(open.contains('_preview?.clone()'), isTrue, reason: '当前套没 clone');
      expect(open.contains('onSettle: _applyIndex'), isTrue,
          reason: '不回传就变成「全屏翻了一套、相框页还是旧的」');
    });

    test('换模板 / 换照片时缩放归位', () {
      String methodBody(String signature) {
        final i = code.indexOf(signature);
        expect(i, greaterThan(0), reason: '找不到 $signature');
        final j = code.indexOf('_resetZoom();', i);
        expect(j, greaterThan(i), reason: '$signature 里没有 _resetZoom()');
        // 归位必须发生在换图之前，否则中间那几帧是在拿旧缩放看新图。
        return code.substring(i, j);
      }

      methodBody('void _applySelection(String id) {');
      methodBody('Future<void> _loadPhoto(int index) async {');
      // 拖滑杆那条路不许归位：正对着边缘比留白时跳回 1 倍没法比。
      final preview = code.substring(
        code.indexOf('Future<void> _composePreview('),
        code.indexOf('void _schedulePreview()'),
      );
      expect(preview.contains('_resetZoom'), isFalse);
    });
  });
}
