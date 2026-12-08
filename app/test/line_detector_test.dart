import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camimg/services/line_detector.dart';
import 'package:flutter_test/flutter_test.dart';

/// 造一张带单条斜线的测试图。
///
/// [angleDeg]：水平线时表示「往右下斜几度」；竖直线时表示
/// 「底部相对顶部往右偏几度」。
///
/// [soft] 模拟真实照片：镜头 + 插值会让边缘有一小段过渡带，
/// 而不是理想的硬边。两种都要能测准。
Uint8List _imageWithLine(
  int w,
  int h, {
  required double angleDeg,
  bool vertical = false,
  double thickness = 5,
  double soft = 0,
}) {
  final data = Uint8List(w * h * 4);
  // 背景：连续缓坡（不是台阶），梯度远低于检测阈值，
  // 否则背景里的水平/竖直边界会盖过测试线，测出来的永远是 0°。
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final o = (y * w + x) * 4;
      final v = (150 + x * 0.05 + y * 0.03).round().clamp(0, 255);
      data[o] = v;
      data[o + 1] = v;
      data[o + 2] = v;
      data[o + 3] = 255;
    }
  }
  final rad = angleDeg * math.pi / 180;
  final dx = vertical ? math.sin(rad) : math.cos(rad);
  final dy = vertical ? math.cos(rad) : math.sin(rad);
  final cx = w / 2.0;
  final cy = h / 2.0;
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final px = x - cx;
      final py = y - cy;
      // 到中心线的垂距
      final dist = (px * (-dy) + py * dx).abs();
      final o = (y * w + x) * 4;
      if (soft <= 0) {
        if (dist <= thickness) {
          data[o] = 20;
          data[o + 1] = 20;
          data[o + 2] = 20;
        }
      } else {
        // 软边：离边缘越近越暗。
        final t = ((thickness + soft - dist) / (2 * soft)).clamp(0.0, 1.0);
        final v = (20 + (1 - t) * (data[o] - 20)).round().clamp(0, 255);
        data[o] = v;
        data[o + 1] = v;
        data[o + 2] = v;
      }
    }
  }
  return data;
}

void main() {
  group('水平线检测', () {
    test('往右下斜 6° → 需要逆时针转 6°', () {
      final result = LineDetector.detectLevel(
        rgba: _imageWithLine(300, 200, angleDeg: 6),
        width: 300,
        height: 200,
      );
      expect(result.isReliable, isTrue);
      expect(result.correction, closeTo(-6, 0.5));
      expect(result.line!.isVertical, isFalse);
    });

    test('往左上斜 4° → 需要顺时针转 4°', () {
      final result = LineDetector.detectLevel(
        rgba: _imageWithLine(300, 200, angleDeg: -4),
        width: 300,
        height: 200,
      );
      expect(result.isReliable, isTrue);
      expect(result.correction, closeTo(4, 0.5));
    });

    test('本来就是平的 → 修正量接近 0', () {
      final result = LineDetector.detectLevel(
        rgba: _imageWithLine(300, 200, angleDeg: 0),
        width: 300,
        height: 200,
      );
      expect(result.isReliable, isTrue);
      expect(result.correction.abs(), lessThan(0.3));
    });

    test('软边（真实照片的过渡带）也能测准', () {
      final result = LineDetector.detectLevel(
        rgba: _imageWithLine(300, 200, angleDeg: 7, soft: 1.2),
        width: 300,
        height: 200,
      );
      expect(result.isReliable, isTrue);
      expect(result.correction, closeTo(-7, 0.6));
    });

    test('画面里没有线 → 不可信', () {
      final flat = Uint8List(300 * 200 * 4);
      for (var i = 0; i < flat.length; i += 4) {
        flat[i] = 128;
        flat[i + 1] = 128;
        flat[i + 2] = 128;
        flat[i + 3] = 255;
      }
      final result = LineDetector.detectLevel(
        rgba: flat,
        width: 300,
        height: 200,
      );
      expect(result.isReliable, isFalse);
    });
  });

  group('竖直线检测', () {
    test('底部往右偏 5° → 角度记作 +5°', () {
      final lines = LineDetector.detectVerticals(
        rgba: _imageWithLine(200, 300, angleDeg: 5, vertical: true),
        width: 200,
        height: 300,
      );
      expect(lines, isNotEmpty);
      expect(lines.first.isVertical, isTrue);
      expect(lines.first.angle, closeTo(5, 0.5));
      expect(lines.first.strength,
          greaterThanOrEqualTo(StraightenResult.kMinConfidence));
    });

    test('底部往左偏 3° → 角度记作 −3°', () {
      final lines = LineDetector.detectVerticals(
        rgba: _imageWithLine(200, 300, angleDeg: -3, vertical: true),
        width: 200,
        height: 300,
      );
      expect(lines, isNotEmpty);
      expect(lines.first.angle, closeTo(-3, 0.5));
    });
  });

  test('大图会先降采样再检测，角度结果不变', () {
    final small = _imageWithLine(300, 200, angleDeg: 5);
    final big = _imageWithLine(1200, 800, angleDeg: 5);
    final a = LineDetector.detectLevel(rgba: small, width: 300, height: 200);
    final b = LineDetector.detectLevel(rgba: big, width: 1200, height: 800);
    expect(b.correction, closeTo(a.correction, 0.5));
    expect(b.correction, closeTo(-5, 0.5));
  });
}
