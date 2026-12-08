import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camimg/adjust/crop.dart';
import 'package:flutter_test/flutter_test.dart';

/// 横纵渐变：R 随 x、G 随 y，能直接读出采样点来自源图的哪个位置。
Future<ui.Image> _gradient(int w, int h) {
  final px = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = (y * w + x) * 4;
      px[i] = x * 255 ~/ (w - 1);
      px[i + 1] = y * 255 ~/ (h - 1);
      px[i + 2] = 128;
      px[i + 3] = 255;
    }
  }
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888, c.complete);
  return c.future;
}

class _Px {
  _Px(this.d, this.w, this.h);

  final Uint8List d;
  final int w, h;

  int at(double fx, double fy) {
    final x = (w * fx).clamp(0, w - 1).toInt();
    final y = (h * fy).clamp(0, h - 1).toInt();
    return d[(y * w + x) * 4];
  }
}

Future<_Px> _run(ui.Image src, CropSpec spec) async {
  final im = await CropRenderer.apply(src, spec, maxDim: 160);
  final bytes = (await im.toByteData(format: ui.ImageByteFormat.rawRgba))!
      .buffer
      .asUint8List();
  return _Px(bytes, im.width, im.height);
}

void main() {
  test('畸变写进 sidecar 的 d 字段，能完整往返', () {
    const spec = CropSpec(distortion: 42);
    final back = CropSpec.fromJson(spec.toJson());

    expect(back.distortion, 42);
    expect(back, spec);
    expect(spec.isIdentity, isFalse);
    expect(spec.hasGeometry, isTrue);
    expect(spec.toJson()['d'], 42);
  });

  test('没有畸变时不写 d 字段，identity 不变', () {
    expect(CropSpec.identity.toJson().containsKey('d'), isFalse);
    expect(CropSpec.identity.isIdentity, isTrue);
    expect(CropSpec.identity.hasGeometry, isFalse);
  });

  test('越界畸变会被钳制到 ±100', () {
    final high = CropSpec.fromJson(<String, dynamic>{
      'rect': [0, 0, 1, 1],
      'd': 250,
    });
    final low = CropSpec.fromJson(<String, dynamic>{
      'rect': [0, 0, 1, 1],
      'd': -250,
    });
    expect(high.distortion, 100);
    expect(low.distortion, -100);
  });

  test('copyWith 只改畸变，不影响透视与裁剪', () {
    const base = CropSpec(angle: 3, perspectiveV: 12, distortion: 0);
    final next = base.copyWith(distortion: -30);
    expect(next.distortion, -30);
    expect(next.angle, 3);
    expect(next.perspectiveV, 12);
    expect(base.distortion, 0, reason: '原对象不能被改');
    expect(next == base, isFalse);
  });

  test('正值把边缘采样点往外推，中心保持不变', () async {
    final src = await _gradient(160, 160);
    final plain = await _run(src, CropSpec.identity);
    final lens = await _run(src, const CropSpec(distortion: 60));

    // 中心 r=0，畸变不产生位移
    expect((lens.at(0.5, 0.5) - plain.at(0.5, 0.5)).abs(),
        lessThanOrEqualTo(2));

    // 左上角：采样点外移，R 变小（更靠左上）
    final edgePlain = plain.at(0.10, 0.10);
    final edgeLens = lens.at(0.10, 0.10);
    expect(edgeLens, lessThan(edgePlain));
    expect(edgePlain - edgeLens, greaterThan(5));
  });

  test('负值方向相反，边缘采样点往内收', () async {
    final src = await _gradient(160, 160);
    final plain = await _run(src, CropSpec.identity);
    final lens = await _run(src, const CropSpec(distortion: -60));

    final edgePlain = plain.at(0.10, 0.10);
    final edgeLens = lens.at(0.10, 0.10);
    expect(edgeLens, greaterThan(edgePlain));
    expect(edgeLens - edgePlain, greaterThan(5));
  });
}
