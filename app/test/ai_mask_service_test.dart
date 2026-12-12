import 'dart:typed_data';

import 'package:camimg/services/ai_inference_service.dart';
import 'package:camimg/services/ai_mask_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('主体蒙版选 IoU 最高的那一路，逐行输出笔触', () {
    final side = 4;
    final data = Float32List(2 * side * side);
    // 第 0 路全是背景 logit，第 1 路全是前景 logit。
    for (var i = 0; i < side * side; i++) {
      data[i] = -10;
      data[side * side + i] = 10;
    }
    final strokes = AiMaskService.toStrokes(
      AiTensor([1, 2, side, side], data),
      AiTensor([1, 2], Float32List.fromList([0.1, 0.9])),
      4,
    );
    expect(strokes.length, 4);
    for (final s in strokes) {
      expect(s.points.length, 4);
      expect(s.hardness, 0.85);
      expect(s.flow, 1);
    }
  });

  test('主体蒙版全背景时不输出笔触', () {
    final side = 4;
    final data = Float32List(side * side)..fillRange(0, side * side, -10);
    final strokes = AiMaskService.toStrokes(
      AiTensor([1, 1, side, side], data),
      AiTensor([1, 1], Float32List.fromList([0.9])),
      4,
    );
    expect(strokes, isEmpty);
  });

  test('像素转 NCHW 输出形状正确且值有限', () {
    // 2x2 RGBA：红、绿、蓝、白。
    final rgba = Uint8List.fromList([
      255, 0, 0, 255,
      0, 255, 0, 255,
      0, 0, 255, 255,
      255, 255, 255, 255,
    ]);
    final out = AiMaskService.toNchw(
      rgba: rgba,
      srcW: 2,
      srcH: 2,
      size: 8,
    );
    expect(out.length, 3 * 8 * 8);
    expect(out.every((v) => v.isFinite), isTrue);
    // 左上角应该是红色通道偏高、绿色偏低。
    expect(out[0], greaterThan(out[8 * 8]));
  });
}
