import 'dart:ui' as ui;

import 'package:camimg/adjust/crop.dart';
import 'package:flutter_test/flutter_test.dart';

/// 桌面端 3:2 横图 / 竖图各一组，覆盖「旋转后比例计算」的分支。
const _landscape = ui.Size(3000, 2000);
const _portrait = ui.Size(2000, 3000);

double _pixelAspect(ui.Rect rect, ui.Size src, int turns) =>
    (rect.width / rect.height) * CropRatios.viewAspectOf(src, turns);

void main() {
  group('viewAspectOf：与渲染器 rotW/rotH 同源', () {
    test('不旋转时就是原图宽高比', () {
      expect(CropRatios.viewAspectOf(_landscape, 0), closeTo(1.5, 1e-9));
      expect(CropRatios.viewAspectOf(_portrait, 0), closeTo(2 / 3, 1e-9));
    });

    test('奇数次旋转后宽高互换，偶数次还原', () {
      expect(CropRatios.viewAspectOf(_landscape, 1), closeTo(2 / 3, 1e-9));
      expect(CropRatios.viewAspectOf(_landscape, 3), closeTo(2 / 3, 1e-9));
      expect(CropRatios.viewAspectOf(_landscape, 2), closeTo(1.5, 1e-9));
      expect(CropRatios.viewAspectOf(_landscape, 4), closeTo(1.5, 1e-9));
      expect(CropRatios.viewAspectOf(_portrait, 1), closeTo(1.5, 1e-9));
    });

    test('空尺寸不炸，退化成 1', () {
      expect(CropRatios.viewAspectOf(const ui.Size(0, 100), 0), 1);
    });
  });

  group('centeredFor：所选比例的像素宽高比必须等于标签', () {
    for (final ratio in [1.0, 4 / 3, 3 / 2, 16 / 9, 9 / 16]) {
      for (final src in [_landscape, _portrait]) {
        for (var turns = 0; turns < 4; turns++) {
          test('${ratio.toStringAsFixed(3)} · ${src.width.toInt()}x'
              '${src.height.toInt()} · turns=$turns', () {
            final rect = CropRatios.centeredFor(
              srcSize: src,
              quarterTurns: turns,
              ratio: ratio,
            );
            expect(_pixelAspect(rect, src, turns), closeTo(ratio, 1e-6));
            // 必须完整落在画面内，且不出界
            expect(rect.left, greaterThanOrEqualTo(-1e-9));
            expect(rect.top, greaterThanOrEqualTo(-1e-9));
            expect(rect.right, lessThanOrEqualTo(1 + 1e-9));
            expect(rect.bottom, lessThanOrEqualTo(1 + 1e-9));
          });
        }
      }
    }

    test('原图比例 = 整幅，且不受旋转影响', () {
      for (var turns = 0; turns < 4; turns++) {
        expect(
          CropRatios.centeredFor(
              srcSize: _landscape, quarterTurns: turns, ratio: null),
          const ui.Rect.fromLTWH(0, 0, 1, 1),
        );
      }
    });

    test('默认居中：中心点始终在 (0.5, 0.5)', () {
      final r = CropRatios.centeredFor(
          srcSize: _landscape, quarterTurns: 0, ratio: 1);
      expect(r.center.dx, closeTo(0.5, 1e-9));
      expect(r.center.dy, closeTo(0.5, 1e-9));
    });

    test('换比例时以旧框中心为锚点：横图换 16:9 纵向构图不被拉回正中', () {
      // 横图选横向比例时框总是占满宽度，只有纵向可以偏移。
      final r = CropRatios.centeredFor(
        srcSize: _landscape,
        quarterTurns: 0,
        ratio: 16 / 9,
        anchor: const ui.Offset(0.24, 0.55),
      );
      expect(r.center.dy, closeTo(0.55, 1e-9));
      expect(r.width, closeTo(1.0, 1e-9));
      expect(_pixelAspect(r, _landscape, 0), closeTo(16 / 9, 1e-6));
    });

    test('换比例时以旧框中心为锚点：竖图换 9:16 横向构图不被拉回正中', () {
      final r = CropRatios.centeredFor(
        srcSize: _portrait,
        quarterTurns: 0,
        ratio: 9 / 16,
        anchor: const ui.Offset(0.45, 0.2),
      );
      expect(r.center.dx, closeTo(0.45, 1e-9));
      expect(r.height, closeTo(1.0, 1e-9));
      expect(_pixelAspect(r, _portrait, 0), closeTo(9 / 16, 1e-6));
    });

    test('锚点靠边时只平移回画面内，不缩放（比例不能变）', () {
      final r = CropRatios.centeredFor(
        srcSize: _landscape,
        quarterTurns: 0,
        ratio: 9 / 16,
        anchor: const ui.Offset(0.98, 0.99),
      );
      expect(_pixelAspect(r, _landscape, 0), closeTo(9 / 16, 1e-6));
      expect(r.right, lessThanOrEqualTo(1 + 1e-9));
      expect(r.bottom, lessThanOrEqualTo(1 + 1e-9));
    });
  });

  group('比例表', () {
    test('「自由」用哨兵 -1 表示不约束，「原图」用 null', () {
      expect(CropRatios.all.first, ('原图', null));
      expect(CropRatios.all[1], ('自由', -1));
    });

    test('所有显式比例都大于 0，标签不重复', () {
      final labels = CropRatios.all.map((e) => e.$1).toList();
      expect(labels.toSet().length, labels.length);
      for (final (label, ratio) in CropRatios.all) {
        if (label == '原图' || label == '自由') continue;
        expect(ratio, isNotNull, reason: label);
        expect(ratio! > 0, isTrue, reason: label);
      }
    });
  });
}
