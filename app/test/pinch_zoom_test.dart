import 'package:camimg/adjust/crop.dart';
import 'package:camimg/widgets/crop_overlay.dart';
import 'package:camimg/widgets/pinch_zoom.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 预览的双指缩放 + 裁剪框拖动，用真实指针事件验一遍。
///
/// 这两件事共用同一块画布，所以最关键的一条是「双指不抢单指」：
/// 缩放用原始指针事件实现，绝不能把裁剪框的拖动吃掉。
void main() {
  Future<PinchZoomController> pumpZoom(WidgetTester tester) async {
    final c = PinchZoomController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              height: 400,
              child: PinchZoomView(
                controller: c,
                child: const ColoredBox(color: Colors.red),
              ),
            ),
          ),
        ),
      ),
    );
    return c;
  }

  testWidgets('双指张开：倍数按指距等比放大', (tester) async {
    final c = await pumpZoom(tester);
    final center = tester.getCenter(find.byType(PinchZoomView));
    final g1 = await tester.startGesture(center - const Offset(40, 0));
    final g2 = await tester.startGesture(center + const Offset(40, 0));
    // 80 → 160，正好 2 倍。
    await g1.moveBy(const Offset(-40, 0));
    await g2.moveBy(const Offset(40, 0));
    await tester.pump();
    expect(c.scale, closeTo(2.0, 0.02));
    expect(c.isZoomed, isTrue);
    await g1.up();
    await g2.up();
  });

  testWidgets('双指合拢不会缩到比原始还小', (tester) async {
    final c = await pumpZoom(tester);
    final center = tester.getCenter(find.byType(PinchZoomView));
    final g1 = await tester.startGesture(center - const Offset(80, 0));
    final g2 = await tester.startGesture(center + const Offset(80, 0));
    await g1.moveBy(const Offset(70, 0));
    await g2.moveBy(const Offset(-70, 0));
    await tester.pump();
    expect(c.scale, 1.0);
    expect(c.pan, Offset.zero);
    await g1.up();
    await g2.up();
  });

  testWidgets('单指拖动不改变缩放（让给裁剪框/画笔）', (tester) async {
    final c = await pumpZoom(tester);
    final center = tester.getCenter(find.byType(PinchZoomView));
    final g = await tester.startGesture(center);
    await g.moveBy(const Offset(60, 40));
    await tester.pump();
    expect(c.scale, 1.0);
    expect(c.pan, Offset.zero);
    await g.up();
  });

  testWidgets('放大后平移被夹住，画面不会拖出预览区', (tester) async {
    final c = await pumpZoom(tester);
    c.update(const Offset(0, 0), const Offset(400, 0)); // 无锚点时无效
    c.begin(const Offset(200, 200), const Offset(200, 200));
    c.begin(const Offset(100, 200), const Offset(300, 200)); // 200px 基准
    c.update(const Offset(-600, 200), const Offset(900, 200)); // 放大并大幅平移
    expect(c.scale, greaterThan(1));
    final maxX = 400 * (c.scale - 1) / 2;
    expect(c.pan.dx.abs(), lessThanOrEqualTo(maxX + 1e-9));
  });

  testWidgets('复位回到 1 倍且没有平移', (tester) async {
    final c = await pumpZoom(tester);
    c.begin(const Offset(100, 200), const Offset(300, 200));
    c.update(const Offset(50, 200), const Offset(350, 200));
    expect(c.scale, greaterThan(1));
    c.reset();
    expect(c.scale, 1.0);
    expect(c.pan, Offset.zero);
  });

  // 回归：真机编辑页曾经整块预览区空白。原因是预览外层 Stack 里混进了一个
  // 「未定位」的 0 尺寸子级（放大角标收起时的 SizedBox.shrink），Stack 就按
  // 它算自身尺寸——高度被 Column 的紧约束顶住没塌，宽度却变成 0。这里按
  // 编辑页的真实约束结构（竖向紧、横向松）把「铺满整行」钉住。
  group('铺满约束（编辑页预览区的真实布局）', () {
    Future<PinchZoomController> pumpColumn(WidgetTester tester,
        {required bool overlayIsPositioned}) async {
      final c = PinchZoomController();
      final stack = Stack(
        children: [
          Positioned.fill(
            child: PinchZoomView(
              controller: c,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: const ColoredBox(
                      key: Key('photo'),
                      color: Colors.red,
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (overlayIsPositioned)
            const Positioned(
              left: 10,
              bottom: 10,
              child: SizedBox.shrink(key: Key('badge')),
            )
          else
            const SizedBox.shrink(key: Key('badge')),
        ],
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(child: stack),
                const SizedBox(height: 100),
              ],
            ),
          ),
        ),
      );
      return c;
    }

    testWidgets('竖向紧约束 + 横向松约束下，画面仍铺满整行', (tester) async {
      await pumpColumn(tester, overlayIsPositioned: true);
      // 测试窗口 800x600，底部固定占 100 → 预览区 800x500。
      expect(tester.getSize(find.byType(PinchZoomView)), const Size(800, 500));
      expect(tester.getSize(find.byKey(const Key('photo'))),
          const Size(800, 500));
    });

    testWidgets('角标是未定位子级时宽度会塌成 0（所以它必须包 Positioned）',
        (tester) async {
      await pumpColumn(tester, overlayIsPositioned: false);
      // 这就是当初那块空白：宽度 0，高度被父级顶着还在。
      expect(tester.getSize(find.byType(PinchZoomView)).width, 0);
      expect(tester.getSize(find.byType(PinchZoomView)).height, 500);
    });
  });

  group('裁剪框拖动（真实手势）', () {
    Future<List<Rect>> pumpCrop(
      WidgetTester tester, {
      double? aspect,
    }) async {
      final changes = <Rect>[];
      var rect = const Rect.fromLTWH(0.25, 0.25, 0.5, 0.5);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 400,
                child: StatefulBuilder(
                  builder: (context, setState) => CropOverlay(
                    rect: rect,
                    imageAspect: 1,
                    aspect: aspect,
                    onChanged: (r) {
                      changes.add(r);
                      setState(() => rect = r);
                    },
                    onCommit: () {},
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      return changes;
    }

    testWidgets('框内拖动 → 取景框整体平移（就是「把照片拖到想要的位置」）', (tester) async {
      final changes = await pumpCrop(tester);
      // 控件在窗口里是居中的，拖动坐标要相对控件左上角算。
      final origin = tester.getTopLeft(find.byType(CropOverlay));
      // 框内中心是局部 (200,200)，向右下拖 40px = 归一化 0.1。
      // 用 startGesture 而不是 dragFrom：dragFrom 会先吃掉 20px 的抗抖
      // 位移，落点不准（这是测试工具的行为，不是被测代码的问题）。
      final g = await tester.startGesture(origin + const Offset(200, 200));
      await g.moveBy(const Offset(40, 40));
      await tester.pump();
      await g.up();
      await tester.pump();
      expect(changes, isNotEmpty);
      final r = changes.last;
      expect(r.left, closeTo(0.35, 0.01));
      expect(r.top, closeTo(0.35, 0.01));
      expect(r.width, closeTo(0.5, 0.01));
      expect(r.height, closeTo(0.5, 0.01));
    });

    testWidgets('拖右下角 → 只改右边和下边', (tester) async {
      final changes = await pumpCrop(tester);
      final origin = tester.getTopLeft(find.byType(CropOverlay));
      final g = await tester.startGesture(origin + const Offset(300, 300));
      await g.moveBy(const Offset(40, 40));
      await tester.pump();
      await g.up();
      await tester.pump();
      expect(changes, isNotEmpty);
      final r = changes.last;
      expect(r.left, closeTo(0.25, 0.01));
      expect(r.top, closeTo(0.25, 0.01));
      expect(r.right, closeTo(0.85, 0.01));
      expect(r.bottom, closeTo(0.85, 0.01));
    });

    testWidgets('锁 1:1 后拖角，出来的框仍然是方的', (tester) async {
      final changes = await pumpCrop(tester, aspect: 1);
      final origin = tester.getTopLeft(find.byType(CropOverlay));
      final g = await tester.startGesture(origin + const Offset(300, 300));
      await g.moveBy(const Offset(60, 10));
      await tester.pump();
      await g.up();
      await tester.pump();
      expect(changes, isNotEmpty);
      final r = changes.last;
      expect(r.width, closeTo(r.height, 0.005));
    });

    // 编辑页里的真实层级是：外层 GestureDetector（长按看原图 / 双击复位）
    // → Stack → PinchZoomView（双指缩放）→ 裁剪框。单独测 CropOverlay 不够，
    // 必须把这一整套套起来验一次，确认缩放层和长按手势都没有把单指拖动吃掉。
    testWidgets('套在缩放层与长按手势里，单指拖动仍然生效', (tester) async {
      final changes = <Rect>[];
      var rect = const Rect.fromLTWH(0.25, 0.25, 0.5, 0.5);
      final c = PinchZoomController();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Column(
              children: [
                Expanded(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onDoubleTap: () {},
                    onLongPressStart: (_) {},
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: PinchZoomView(
                            controller: c,
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: const ColoredBox(color: Colors.red),
                                ),
                                Positioned.fill(
                                  child: StatefulBuilder(
                                    builder: (context, setState) => CropOverlay(
                                      // 800x500 的预览区配 1.6 的宽高比，
                                      // 画面正好铺满控件，换算最简单。
                                      rect: rect,
                                      imageAspect: 1.6,
                                      aspect: null,
                                      onChanged: (r) {
                                        changes.add(r);
                                        setState(() => rect = r);
                                      },
                                      onCommit: () {},
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Positioned(
                          left: 10,
                          bottom: 10,
                          child: SizedBox.shrink(),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 100),
              ],
            ),
          ),
        ),
      );
      final origin = tester.getTopLeft(find.byType(CropOverlay));
      // 框内中心是局部 (400, 250)；分 8 步共拖 (80, 48) ≈ 归一化 (0.1, 0.1)。
      //
      // 必须分成多步：外层 GestureDetector 挂着双击复位与长按看原图，
      // 手指一次跳很远时第一段位移会被上层手势吃掉（真机上手指连续上报，
      // 不会被吃），分步才等价于真实手指轨迹。
      final g = await tester.startGesture(origin + const Offset(400, 250));
      for (var i = 0; i < 8; i++) {
        await g.moveBy(const Offset(10, 6));
        await tester.pump();
      }
      await g.up();
      await tester.pumpAndSettle();
      expect(changes, isNotEmpty);
      final r = changes.last;
      // 起手有约 20px 的触控抗抖会被吃掉，所以位移略小于 (0.1, 0.1)；
      // 容差给宽一点，只要求「确实跟着手指走了、而且尺寸没变」。
      expect(r.left, closeTo(0.325, 0.03));
      expect(r.top, closeTo(0.32, 0.03));
      expect(r.width, closeTo(0.5, 0.005));
      expect(c.scale, 1.0); // 单指不该被缩放层接管
    });
  });

  group('CropGeometry 与命中判定配合', () {
    test('拖到画面边缘时不会把框顶出去', () {
      final r = CropGeometry.move(
        const Rect.fromLTWH(0.1, 0.1, 0.4, 0.4),
        const Offset(-1, -1),
      );
      expect(r.left, 0);
      expect(r.top, 0);
      expect(r.width, 0.4);
    });
  });
}
