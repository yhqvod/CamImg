import 'dart:ui' as ui;

import 'package:camimg/adjust/crop.dart';
import 'package:flutter_test/flutter_test.dart';

/// 裁剪框的直接操作。
///
/// 用户的原话是「裁剪的时候居然不能拖动裁剪后的图片到想要的位置」——
/// 这些用例把「拖得动、拖不出去、锁比例不跑偏」三件事钉死。
void main() {
  const full = ui.Rect.fromLTWH(0, 0, 1, 1);
  const box = ui.Rect.fromLTWH(0.25, 0.25, 0.5, 0.5);

  group('平移', () {
    test('框内拖动按增量平移，尺寸不变', () {
      final r = CropGeometry.move(box, const ui.Offset(0.1, -0.1));
      expect(r.left, closeTo(0.35, 1e-9));
      expect(r.top, closeTo(0.15, 1e-9));
      expect(r.width, closeTo(0.5, 1e-9));
      expect(r.height, closeTo(0.5, 1e-9));
    });

    test('拖出画面时被夹住，不会把框推出 0..1', () {
      final r = CropGeometry.move(box, const ui.Offset(5, 5));
      expect(r.right, closeTo(1.0, 1e-9));
      expect(r.bottom, closeTo(1.0, 1e-9));
      final l = CropGeometry.move(box, const ui.Offset(-5, -5));
      expect(l.left, closeTo(0.0, 1e-9));
      expect(l.top, closeTo(0.0, 1e-9));
    });

    test('满幅框无处可移（尺寸等于画面）', () {
      final r = CropGeometry.move(full, const ui.Offset(0.3, 0.3));
      expect(r, full);
    });
  });

  group('自由缩放', () {
    test('拖右下角只改右边和下边', () {
      final r = CropGeometry.resize(
        rect: box,
        handle: CropHandle.bottomRight,
        delta: const ui.Offset(0.1, 0.1),
      );
      expect(r.left, closeTo(box.left, 1e-9));
      expect(r.top, closeTo(box.top, 1e-9));
      expect(r.right, closeTo(box.right + 0.1, 1e-9));
      expect(r.bottom, closeTo(box.bottom + 0.1, 1e-9));
    });

    test('拖左上角固定右下角', () {
      final r = CropGeometry.resize(
        rect: box,
        handle: CropHandle.topLeft,
        delta: const ui.Offset(0.05, 0.05),
      );
      expect(r.right, closeTo(box.right, 1e-9));
      expect(r.bottom, closeTo(box.bottom, 1e-9));
      expect(r.left, closeTo(box.left + 0.05, 1e-9));
      expect(r.top, closeTo(box.top + 0.05, 1e-9));
    });

    test('不会缩到比最小边长还小', () {
      final r = CropGeometry.resize(
        rect: box,
        handle: CropHandle.bottomRight,
        delta: const ui.Offset(-10, -10),
      );
      expect(r.width, greaterThanOrEqualTo(CropGeometry.minSide - 1e-9));
      expect(r.height, greaterThanOrEqualTo(CropGeometry.minSide - 1e-9));
    });

    test('不会超出画面', () {
      final r = CropGeometry.resize(
        rect: box,
        handle: CropHandle.bottomRight,
        delta: const ui.Offset(10, 10),
      );
      expect(r.right, lessThanOrEqualTo(1.0 + 1e-9));
      expect(r.bottom, lessThanOrEqualTo(1.0 + 1e-9));
    });
  });

  group('锁比例缩放', () {
    // 3:2 的横图里选 1:1，归一化后 w/h = 1 / 1.5。
    const srcSize = ui.Size(3000, 2000);
    final aspect = CropRatios.normalizedAspect(
      label: '1:1',
      srcSize: srcSize,
      quarterTurns: 0,
    )!;

    test('归一化宽高比 = 目标比例 / 画面比例', () {
      expect(aspect, closeTo(1 / 1.5, 1e-9));
    });

    test('拖角之后仍然是 1:1（按像素算）', () {
      final r = CropGeometry.resize(
        rect: box,
        handle: CropHandle.bottomRight,
        delta: const ui.Offset(0.12, 0.01),
        aspect: aspect,
      );
      // 归一化框的像素宽高比 = (w/h) * 画面比例，必须回到 1。
      expect(r.width / r.height * 1.5, closeTo(1.0, 1e-9));
    });

    test('拖到画面边缘也保持比例（不会被单独夹扁）', () {
      final r = CropGeometry.resize(
        rect: const ui.Rect.fromLTWH(0.1, 0.1, 0.4, 0.4),
        handle: CropHandle.bottomRight,
        delta: const ui.Offset(10, 0.001),
        aspect: aspect,
      );
      expect(r.width / r.height * 1.5, closeTo(1.0, 1e-9));
      expect(r.right, lessThanOrEqualTo(1.0 + 1e-9));
      expect(r.bottom, lessThanOrEqualTo(1.0 + 1e-9));
    });

    test('边手柄锁比例时另一维按中心对称伸缩', () {
      final r = CropGeometry.resize(
        rect: const ui.Rect.fromLTWH(0.2, 0.2, 0.4, 0.4),
        handle: CropHandle.right,
        delta: const ui.Offset(0.1, 0),
        aspect: aspect,
      );
      expect(r.width / r.height * 1.5, closeTo(1.0, 1e-9));
      // 垂直中心不动。
      expect(r.center.dy, closeTo(0.4, 1e-9));
    });
  });

  group('比例换算', () {
    test('原图比例 = 归一化 1:1（框就是整幅画面）', () {
      expect(
        CropRatios.normalizedAspect(
            label: '原图', srcSize: const ui.Size(3000, 2000), quarterTurns: 0),
        1,
      );
    });

    test('自由 = 不锁', () {
      expect(
        CropRatios.normalizedAspect(
            label: '自由', srcSize: const ui.Size(3000, 2000), quarterTurns: 0),
        isNull,
      );
    });

    test('竖图旋转 90° 后 16:9 的归一化比例跟着翻', () {
      const portrait = ui.Size(2000, 3000);
      final plain = CropRatios.normalizedAspect(
          label: '16:9', srcSize: portrait, quarterTurns: 0)!;
      final turned = CropRatios.normalizedAspect(
          label: '16:9', srcSize: portrait, quarterTurns: 1)!;
      expect(plain, closeTo(16 / 9 / (2000 / 3000), 1e-9));
      expect(turned, closeTo(16 / 9 / (3000 / 2000), 1e-9));
    });

    test('认不出的标签按自由处理', () {
      expect(CropRatios.valueOf('不存在的比例'), -1);
    });
  });

  group('命中判定', () {
    const px = ui.Rect.fromLTWH(100, 100, 200, 200);

    test('四角优先于四边', () {
      expect(
        CropGeometry.hitTest(pixelRect: px, point: const ui.Offset(102, 102)),
        CropHandle.topLeft,
      );
      expect(
        CropGeometry.hitTest(pixelRect: px, point: const ui.Offset(298, 298)),
        CropHandle.bottomRight,
      );
    });

    test('边中点判成边手柄', () {
      expect(
        CropGeometry.hitTest(pixelRect: px, point: const ui.Offset(101, 200)),
        CropHandle.left,
      );
      expect(
        CropGeometry.hitTest(pixelRect: px, point: const ui.Offset(200, 299)),
        CropHandle.bottom,
      );
    });

    test('框内是平移，框外不接管', () {
      expect(
        CropGeometry.hitTest(pixelRect: px, point: const ui.Offset(200, 200)),
        CropHandle.move,
      );
      expect(
        CropGeometry.hitTest(pixelRect: px, point: const ui.Offset(500, 500)),
        CropHandle.none,
      );
    });
  });
}
