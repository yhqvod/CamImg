import 'package:camimg/services/haptics.dart';
import 'package:camimg/widgets/lr_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 滑杆的占位与行程。
///
/// 用户反馈「两端空白太大，滑杆要尽量长」：这里钉死两件事——
/// 标签列按字数自适应（短标签不吃长标签的宽度），以及轨道两端内缩变小。
void main() {
  Future<Size> pumpAndMeasure(WidgetTester tester, String label) async {
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Center(
          child: SizedBox(
            width: 400,
            child: LrSlider(
              label: label,
              value: 0,
              min: -100,
              max: 100,
              onChanged: (_) {},
              onFeedback: (_) {},
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    // 轨道是 LrSlider 里唯一的 CustomPaint。
    return tester.getSize(find.descendant(
      of: find.byType(LrSlider),
      matching: find.byType(CustomPaint),
    ));
  }

  testWidgets('短标签的轨道比长标签更长（标签列按字数收缩）', (tester) async {
    final short = await pumpAndMeasure(tester, '色相');
    final long_ = await pumpAndMeasure(tester, '自然饱和度');
    expect(short.width, greaterThan(long_.width),
        reason: '「色相」只该占两个字宽的标签列');
    // 400 宽里，短标签的轨道至少要有 400 - 30(标签) - 6 - 34(数值) ≈ 330。
    expect(short.width, greaterThan(320));
  });

  testWidgets('标签列宽度随字数变化，且落在 26..66 之间', (tester) async {
    final two = await pumpAndMeasure(tester, '色相');
    final five = await pumpAndMeasure(tester, '自然饱和度');
    // 两者轨道宽度差 = 标签列宽度差；5 字封顶 66、2 字约 27。
    final delta = five.width - two.width;
    expect(delta, lessThan(0), reason: '字数多 → 轨道短');
    expect(two.width - five.width, closeTo(66 - 27, 8));
  });

  group('同一面板内各行必须左端对齐', () {
    test('sliderLabelWidth 对一组标签只返回一个宽度（按最长算）', () {
      final w = sliderLabelWidth(['曝光', '对比度', '白色色阶', '黑色色阶']);
      expect(w, sliderLabelWidth(['白色色阶']));
      expect(w, greaterThan(sliderLabelWidth(['曝光'])));
      expect(w, lessThanOrEqualTo(66));
    });

    testWidgets('共用 labelWidth 时，不同标签的轨道起点与长度完全一致', (tester) async {
      const width = 50.0;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final label in ['曝光', '白色色阶', '对比度'])
                    LrSlider(
                      label: label,
                      labelWidth: width,
                      value: 0,
                      min: -100,
                      max: 100,
                      onChanged: (_) {},
                      onFeedback: (_) {},
                    ),
                ],
              ),
            ),
          ),
        ),
      ));
      await tester.pump();

      final tracks = find.descendant(
        of: find.byType(LrSlider),
        matching: find.byType(CustomPaint),
      );
      expect(tracks, findsNWidgets(3));
      final rects = [
        for (var i = 0; i < 3; i++) tester.getRect(tracks.at(i)),
      ];
      // 左端、右端、宽度三者都要一致——这正是「值都是 0 拇指却歪」的根因。
      for (final r in rects) {
        expect(r.left, rects.first.left);
        expect(r.width, rects.first.width);
      }
    });
  });

  group('震动只在值真的变了时发生', () {
    TestWidgetsFlutterBinding.ensureInitialized();

    List<String> capture() {
      final calls = <String>[];
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
        if (call.method == 'HapticFeedback.vibrate') {
          calls.add('${call.arguments}');
        }
        return null;
      });
      return calls;
    }

    testWidgets('按住不动（同一取值反复上报）不会连续震动', (tester) async {
      Haptics.resetForTest();
      final calls = capture();
      // 0..4 只有 5 格，400 宽下每格约 95px：±4px 的小抖动不会换值。
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: LrSlider(
                label: '抖动',
                value: 0,
                min: 0,
                max: 4,
                onChanged: (_) {},
                onFeedback: (_) {},
              ),
            ),
          ),
        ),
      ));
      await tester.pump();

      final center = tester.getCenter(find.byType(LrSlider));
      final g = await tester.startGesture(center);
      await tester.pump();
      // 先越过 18px 触摸阈值真正开始拖动（30px 仍落在同一格：每格约 95px）。
      await g.moveBy(const Offset(30, 0));
      await tester.pump(const Duration(milliseconds: 20));
      // 之后手指在同一格里小幅抖动，取值一直是 0。
      for (var i = 0; i < 8; i++) {
        await g.moveBy(Offset(i.isEven ? 3 : -3, 0));
        await tester.pump(const Duration(milliseconds: 20));
      }
      await g.up();
      await tester.pump(const Duration(milliseconds: 120));

      expect(calls.length, 1,
          reason: '取值没变就不该再震（手指未松开时一直在同一格）');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });

    testWidgets('落到默认值用更重的反馈（mediumImpact）', (tester) async {
      Haptics.resetForTest();
      final calls = capture();
      double value = 60;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 400,
              child: StatefulBuilder(
                builder: (context, setState) => LrSlider(
                  label: '归位',
                  value: value,
                  min: -100,
                  max: 100,
                  onChanged: (v) => setState(() => value = v),
                  onFeedback: (_) {},
                ),
              ),
            ),
          ),
        ),
      ));
      await tester.pump();

      // 拖回中点（0 = 默认值）。
      final rect = tester.getRect(find.byType(LrSlider));
      final g = await tester.startGesture(
          Offset(rect.left + rect.width * 0.8, rect.center.dy));
      await tester.pump();
      await g.moveTo(Offset(rect.center.dx, rect.center.dy));
      await tester.pump(const Duration(milliseconds: 20));
      await g.up();
      await tester.pump(const Duration(milliseconds: 120));

      expect(value, 0);
      expect(calls.last, contains('mediumImpact'),
          reason: '回到默认值的震感要和普通调节区分');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
  });
}
