import 'package:camimg/adjust/curve.dart';
import 'package:camimg/widgets/curve_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 曲线加点的契约。
///
/// 用户反馈「曲线不能自己加操作点」，而小屏上加点/拖点/删点全挤在同一块
/// 指头大小的区域里。这里钉住三件事：
///  1. 轻点空白处新增的点必须**落在曲线上**（y 取 eval(x)），而不是手指
///     的纵坐标——否则手指偏一点，曲线当场被掰弯。
///  2. 加完点可以直接拖着走，一次手势完成，不用「先点一下再按住」。
///  3. 双击中间点删除，端点固定不给删，空白双击恢复线性。
void main() {
  const size = Size(320, 260);

  /// 把 0..1 的曲线坐标换成屏幕坐标（控件放在屏幕中央）。
  Offset at(Rect box, double x, double y) {
    final f = curvePlotRect(size);
    return Offset(
      box.left + f.left + x * f.width,
      box.top + f.top + (1 - y) * f.height,
    );
  }

  Future<void> pumpEditor(
    WidgetTester tester, {
    required ToneCurve initial,
    required ValueChanged<ToneCurve> onChanged,
    VoidCallback? onCommit,
  }) async {
    // 用 StatefulBuilder 而不是把曲线塞进闭包：真实页面里 onChanged 会
    // setState，CurveEditor 的 widget.curve 必须跟着换，否则拖动时拿到的
    // 还是旧曲线，点会「拖不动」。
    var state = initial;
    await tester.pumpWidget(MaterialApp(
      home: Center(
        child: StatefulBuilder(
          builder: (context, setState) => SizedBox(
            width: size.width,
            height: size.height,
            child: CurveEditor(
              curve: state,
              color: const Color(0xFFF2F2F5),
              onChanged: (c) {
                setState(() => state = c);
                onChanged(c);
              },
              onCommit: onCommit ?? () {},
            ),
          ),
        ),
      ),
    ));
  }

  /// 双击识别器在按下后会挂一个 40ms 的计时器；不等它过去，测试结束时
  /// 会报「Timer is still pending」。所有单击都要收个尾。
  Future<void> settleTap(WidgetTester tester) =>
      tester.pump(const Duration(milliseconds: 400));

  group('ToneCurve.addPoint', () {
    test('插在正确的位置并返回下标', () {
      final r = ToneCurve.linear.addPoint(0.375, 0.375);
      expect(r, isNotNull);
      final (curve, at) = r!;
      expect(curve.points.length, 6);
      expect(at, 2);
      expect(curve.points[2].dx, closeTo(0.375, 1e-9));
      // 点数变多但相邻关系仍单调，eval 不会因为乱序而走出锯齿。
      for (var i = 1; i < curve.points.length; i++) {
        expect(curve.points[i].dx, greaterThan(curve.points[i - 1].dx));
      }
    });

    test('y 落在曲线上时曲线形状不变', () {
      // 这是本功能的核心手感：点下去只是多一个把手，画面不该跳。
      final base = ToneCurve([
        const Offset(0, 0),
        const Offset(0.3, 0.1),
        const Offset(0.7, 0.9),
        const Offset(1, 1),
      ]);
      final (curve, at) = base.addPoint(0.5, base.eval(0.5))!;
      expect(curve.points[at].dy, closeTo(base.eval(0.5), 1e-9));
      for (var i = 0; i <= 20; i++) {
        final x = i / 20;
        expect(curve.eval(x), closeTo(base.eval(x), 0.02),
            reason: 'x=$x 处曲线被改变了');
      }
    });

    test('离已有控制点太近就不再新建（避免两点叠成一点）', () {
      expect(ToneCurve.linear.addPoint(0.25, 0.25), isNull);
      expect(ToneCurve.linear.addPoint(0.25 + ToneCurve.minGap, 0.25), isNull);
      expect(ToneCurve.linear.addPoint(0.25 + ToneCurve.minGap * 3, 0.25),
          isNotNull);
    });

    test('贴着端点也不会挤出第二枚端点', () {
      // 端点横坐标不能动，所以极靠近 0 / 1 的点击必须被拒。
      expect(ToneCurve.linear.addPoint(0, 0), isNull);
      expect(ToneCurve.linear.addPoint(1, 1), isNull);
      final edge = ToneCurve.linear.addPoint(0.02, 0.02);
      expect(edge, isNull);
    });

    test('到上限后不再新增', () {
      var curve = ToneCurve.linear;
      // 从 0.05 起每 0.05 加一个，直到满 16 个。
      var guard = 0;
      while (curve.points.length < ToneCurve.maxPoints && guard++ < 40) {
        final x = 0.05 + guard * 0.05;
        final r = curve.addPoint(x, curve.eval(x));
        if (r == null) continue;
        curve = r.$1;
      }
      expect(curve.points.length, ToneCurve.maxPoints);
      expect(curve.addPoint(0.999, 1), isNull);
    });
  });

  group('ToneCurve.removePoint', () {
    test('两个端点删不得', () {
      expect(ToneCurve.linear.removePoint(0), isNull);
      expect(ToneCurve.linear.removePoint(4), isNull);
    });

    test('删中间点，相邻点接上', () {
      final r = ToneCurve.linear.removePoint(2);
      expect(r, isNotNull);
      expect(r!.points.length, 4);
      expect(r.points.map((p) => p.dx), [0.0, 0.25, 0.75, 1.0]);
    });
  });

  group('相邻点过密时的防御', () {
    test('点间距小于 0.04 拖动不抛异常', () {
      // 导入的 XMP 曲线完全可能是这种密度；旧实现 prev+0.02 > next-0.02
      // 会让 clamp 抛 ArgumentError，拖动直接崩。
      final dense = ToneCurve([
        const Offset(0, 0),
        const Offset(0.5, 0.5),
        const Offset(0.51, 0.6),
        const Offset(1, 1),
      ]);
      late ToneCurve moved;
      expect(() => moved = dense.movePoint(1, 0.6, 0.7), returnsNormally);
      expect(moved.points[1].dy, 0.7);
      // 横向被退回两邻居的中点，不会跑到 0.51 右边去。
      expect(moved.points[1].dx, lessThanOrEqualTo(0.51));
    });
  });

  group('isLinear', () {
    test('点多了但只要都在对角线上仍算线性', () {
      // 用户加点又拖回对角线时，「重置此通道」应当重新变灰。
      final more = ToneCurve([
        const Offset(0, 0),
        const Offset(0.1, 0.1),
        const Offset(0.5, 0.5),
        const Offset(1, 1),
      ]);
      expect(more.isLinear, isTrue);
      expect(more.addPoint(0.8, 0.8)?.$1.isLinear, isTrue);
      expect(more.movePoint(1, 0.1, 0.2).isLinear, isFalse);
    });
  });

  group('命中半径随画布缩放', () {
    test('小画布收窄，大画布封顶', () {
      expect(curveHitRadius(const Size(180, 140)), 14);
      expect(curveHitRadius(const Size(320, 260)), closeTo(20.8, 0.01));
      expect(curveHitRadius(const Size(600, 600)), 24);
    });
  });

  group('CurveEditor 手势', () {
    testWidgets('轻点空白：新增点落在曲线上，且立刻能拖', (tester) async {
      var curve = ToneCurve.linear;
      var commits = 0;
      await pumpEditor(
        tester,
        initial: curve,
        onChanged: (c) => curve = c,
        onCommit: () => commits++,
      );
      final box = tester.getRect(find.byType(CurveEditor));

      // 在 x=0.375、纵向特意压在曲线下方（y≈0.3 的位置），模拟手指落点偏差。
      final p = at(box, 0.375, 0.3);
      await tester.tapAt(p);
      await settleTap(tester);

      expect(curve.points.length, 6, reason: '轻点空白应当加一个点');
      final added = curve.points.firstWhere((q) => (q.dx - 0.375).abs() < 0.01);
      expect(added.dy, closeTo(0.375, 0.02),
          reason: 'y 必须取曲线值，不能跟着手指跑');
      // 轻点一下也要记历史，否则「加点」这一步撤销不回去。
      expect(commits, 1);
    });

    testWidgets('按下空白后直接拖：加到的是同一个点，曲线被拉高', (tester) async {
      var curve = ToneCurve.linear;
      await pumpEditor(tester, initial: curve, onChanged: (c) => curve = c);
      final box = tester.getRect(find.byType(CurveEditor));

      final g = await tester.startGesture(at(box, 0.4, 0.4));
      await tester.pump();
      // 必须分段移动：第一次越过 slop 的 move 只负责让 pan 被接受，
      // 不产生 onUpdate（同一次事件里不会既 accept 又 update）。
      for (var i = 0; i < 4; i++) {
        await g.moveBy(const Offset(0, -12));
        await tester.pump();
      }
      await g.up();
      await settleTap(tester);

      expect(curve.points.length, 6, reason: '一次手势只加一个点');
      final p = curve.points.firstWhere((q) => (q.dx - 0.4).abs() < 0.03);
      expect(p.dy, greaterThan(0.45), reason: '往上拖了 40px 应当明显提亮');
    });

    testWidgets('轻点已有控制点不会多出新点', (tester) async {
      var curve = ToneCurve.linear;
      await pumpEditor(tester, initial: curve, onChanged: (c) => curve = c);
      final box = tester.getRect(find.byType(CurveEditor));

      await tester.tapAt(at(box, 0.5, 0.5));
      await settleTap(tester);
      expect(curve.points.length, 5);
    });

    testWidgets('双击中间点删除，双击之后不再补点', (tester) async {
      var curve = ToneCurve.linear;
      await pumpEditor(tester, initial: curve, onChanged: (c) => curve = c);
      final box = tester.getRect(find.byType(CurveEditor));

      final p = at(box, 0.25, 0.25);
      await tester.tapAt(p);
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tapAt(p);
      await tester.pump(const Duration(milliseconds: 400));

      expect(curve.points.length, 4, reason: '双击应当删掉这个中间点');
    });

    testWidgets('双击端点不删除（端点横坐标固定）', (tester) async {
      var curve = ToneCurve.linear;
      await pumpEditor(tester, initial: curve, onChanged: (c) => curve = c);
      final box = tester.getRect(find.byType(CurveEditor));

      final p = at(box, 0, 0);
      await tester.tapAt(p);
      await tester.pump(const Duration(milliseconds: 40));
      await tester.tapAt(p);
      await tester.pump(const Duration(milliseconds: 400));

      expect(curve.points.length, 5);
      expect(curve.isLinear, isTrue);
    });

    testWidgets('把点拖出画布松手即删除（双击之外的第二个入口）', (tester) async {
      var curve = ToneCurve.linear;
      var commits = 0;
      await pumpEditor(
        tester,
        initial: curve,
        onChanged: (c) => curve = c,
        onCommit: () => commits++,
      );
      final box = tester.getRect(find.byType(CurveEditor));

      final g = await tester.startGesture(at(box, 0.25, 0.25));
      await tester.pump();
      // 一路甩到画布上方 36dp 之外。
      for (var i = 0; i < 12; i++) {
        await g.moveBy(const Offset(0, -20));
        await tester.pump();
      }
      await g.up();
      await settleTap(tester);

      expect(curve.points.length, 4, reason: '拖出画布松手应当删掉这个点');
      expect(commits, greaterThan(0), reason: '删除要能撤销');
    });
  });
}
