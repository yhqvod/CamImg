import 'package:camimg/adjust/curve.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('端点可拖：只改纵轴，横轴钉在 0 和 1', () {
    test('拖首点只影响输出黑场，横坐标保持不变', () {
      final c = ToneCurve.linear.movePoint(0, 0.4, 0.12);
      expect(c.points.first.dx, 0);
      expect(c.points.first.dy, closeTo(0.12, 1e-9));
      // 黑场抬高后，纯黑不再映射到纯黑（这就是「提亮阴影」）
      expect(c.eval(0), greaterThan(0.05));
    });

    test('拖尾点只影响输出白场，横坐标保持不变', () {
      final c = ToneCurve.linear.movePoint(4, 0.3, 0.88);
      expect(c.points.last.dx, 1);
      expect(c.points.last.dy, closeTo(0.88, 1e-9));
      expect(c.eval(1), lessThan(0.95));
    });

    test('首点不能越过第二个点，避免曲线回折', () {
      final c = ToneCurve.linear.movePoint(0, 0, 0.9);
      expect(c.points.first.dy, lessThanOrEqualTo(c.points[1].dy));
    });

    test('尾点不能低于前一个点', () {
      final c = ToneCurve.linear.movePoint(4, 1, 0.1);
      expect(c.points.last.dy, greaterThanOrEqualTo(c.points[3].dy));
    });

    test('纵坐标越界会被夹到 0..1', () {
      expect(ToneCurve.linear.movePoint(0, 0, -3).points.first.dy, 0);
      expect(ToneCurve.linear.movePoint(4, 1, 7).points.last.dy, 1);
    });

    test('非法下标不改变曲线（返回自身）', () {
      const c = ToneCurve.linear;
      expect(identical(c.movePoint(-1, 0, 0.5), c), isTrue);
      expect(identical(c.movePoint(99, 0, 0.5), c), isTrue);
    });

    test('拖首点后 isLinear 为假 —— 「重置此通道」按钮才会亮起', () {
      expect(ToneCurve.linear.isLinear, isTrue);
      expect(ToneCurve.linear.movePoint(0, 0, 0.1).isLinear, isFalse);
    });
  });
}
