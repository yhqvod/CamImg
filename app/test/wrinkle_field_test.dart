import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camimg/adjust/wrinkle_field.dart';
import 'package:flutter_test/flutter_test.dart';

import 'face_fixture.dart';

/// 纹路图的契约测试。
///
/// 判据要能回答两个问题，缺一个都不算测到：
/// 1. **有纹要能选中**（不灵敏 = 九根滑杆全是摆设）；
/// 2. **没纹要返回 null**（过于灵敏 = 把毛孔、鼻影、眉毛当纹提亮，
///    出来一脸塑料光）。
///
/// 第 2 条比第 1 条重要：灵敏度过高的失败是「越用越丑」，而用户只会
/// 觉得「这软件把人修坏了」。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 造一张纯色皮肤 + 若干条横向暗线的图（模拟额头的抬头纹）。
  Future<ui.Image> skinWithLines({
    required List<double> lineYs,
    int size = 384,
  }) async {
    final px = Uint8List(size * size * 4);
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        final i = (y * size + x) * 4;
        px[i] = 208;
        px[i + 1] = 176;
        px[i + 2] = 158;
        px[i + 3] = 255;
      }
    }
    // 线：宽 3px、横跨脸中段。颜色比皮肤暗约 18%，接近真实纹路的对比度。
    for (final ly in lineYs) {
      final cy = (ly * size).round();
      for (var dy = -1; dy <= 1; dy++) {
        final y = cy + dy;
        if (y < 0 || y >= size) continue;
        for (var x = (size * 0.42).round(); x < (size * 0.58).round(); x++) {
          final i = (y * size + x) * 4;
          px[i] = 168;
          px[i + 1] = 138;
          px[i + 2] = 122;
        }
      }
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(px, size, size, ui.PixelFormat.rgba8888,
        completer.complete);
    return completer.future;
  }

  Future<List<int>> at(ui.Image img, double u, double v) async {
    final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    final b = data!.buffer.asUint8List();
    final x = (u * img.width).floor().clamp(0, img.width - 1);
    final y = (v * img.height).floor().clamp(0, img.height - 1);
    final i = (y * img.width + x) * 4;
    return [b[i], b[i + 1], b[i + 2], b[i + 3]];
  }

  testWidgets('额头上的暗线被选中，且只写进额的通道', (tester) async {
    await tester.runAsync(() async {
      // 额部区间：眉线 0.36 往上 0.01..0.11（见 WrinkleField._channelOf）。
      final img = await skinWithLines(lineYs: [0.28, 0.31, 0.34]);
      final field =
          await WrinkleField.detect(image: img, face: syntheticFeatures());
      expect(field, isNotNull, reason: '三条暗线应该被认成纹');

      final tex = field!.texture;
      // 命中处：R 通道（额）应该明显非零。
      final hit = await at(tex, 0.50, 0.31);
      expect(hit[0], greaterThan(100), reason: '额部通道应该选中这条线');
      // 同一处的中脸通道（B）必须为零——四条通道不能串。
      expect(hit[2], lessThan(30), reason: '额头的纹不该写进中脸通道');
      // 颊侧（0.70, 0.45）没有线，也不在取纹区：四个通道全零。
      final outside = await at(tex, 0.70, 0.45);
      expect(outside.reduce((a, b) => a > b ? a : b), lessThan(20));
    });
  });

  testWidgets('光滑皮肤返回 null：不许把毛孔当纹', (tester) async {
    await tester.runAsync(() async {
      final img = await skinWithLines(lineYs: const []);
      final field =
          await WrinkleField.detect(image: img, face: syntheticFeatures());
      expect(field, isNull,
          reason: '一张纯色皮肤上「检测到纹」= 阈值写宽了，'
              '真机上会把毛孔与鼻影一起提亮');
    });
  });

  testWidgets('没有可用人脸时直接返回 null', (tester) async {
    await tester.runAsync(() async {
      final img = await skinWithLines(lineYs: [0.31]);
      expect(await WrinkleField.detect(image: img, face: null), isNull);
      expect(
          await WrinkleField.detect(
              image: img, face: syntheticFeatures(scale: 0)),
          isNull);
    });
  });
}
