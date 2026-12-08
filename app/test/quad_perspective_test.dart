import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camimg/adjust/crop.dart';
import 'package:flutter_test/flutter_test.dart';

/// 横纵渐变：R 随 x、G 随 y，能直接读出「这个输出像素来自源图的哪个位置」。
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

/// 四象限四色：左上红 / 右上绿 / 左下蓝 / 右下品红。
Future<ui.Image> _colors() async {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.drawRect(const ui.Rect.fromLTWH(0, 0, 60, 40),
      ui.Paint()..color = const ui.Color(0xFFFF0000));
  c.drawRect(const ui.Rect.fromLTWH(60, 0, 60, 40),
      ui.Paint()..color = const ui.Color(0xFF00FF00));
  c.drawRect(const ui.Rect.fromLTWH(0, 40, 60, 40),
      ui.Paint()..color = const ui.Color(0xFF0000FF));
  c.drawRect(const ui.Rect.fromLTWH(60, 40, 60, 40),
      ui.Paint()..color = const ui.Color(0xFFFF00FF));
  return rec.endRecording().toImage(120, 80);
}

class _Px {
  _Px(this.d, this.w, this.h);
  final Uint8List d;
  final int w, h;

  List<int> at(double fx, double fy) {
    final x = (w * fx).clamp(0, w - 1).toInt();
    final y = (h * fy).clamp(0, h - 1).toInt();
    final i = (y * w + x) * 4;
    return [d[i], d[i + 1], d[i + 2]];
  }

  String colorAt(double fx, double fy) {
    final p = at(fx, fy);
    final r = p[0], g = p[1], b = p[2];
    if (r > 140 && b > 140 && g < 120) return '品';
    if (g > 140 && r < 120 && b < 120) return '绿';
    if (r > 120 && r > b) return '红';
    if (b > 120 && b > r) return '蓝';
    return '?';
  }
}

Future<_Px> _run(ui.Image src, CropSpec spec) async {
  final im = await CropRenderer.apply(src, spec, maxDim: 1600);
  final d = (await im.toByteData(format: ui.ImageByteFormat.rawRgba))!
      .buffer
      .asUint8List();
  return _Px(d, im.width, im.height);
}

/// 上边窄、下边满幅的梯形：仰拍建筑校正的典型形状。
final _taperedTop = <ui.Offset>[
  const ui.Offset(0.25, 0),
  const ui.Offset(0.75, 0),
  const ui.Offset(1, 1),
  const ui.Offset(0, 1),
];

void main() {
  group('四点四边形校验', () {
    test('正常矩形与梯形都合法', () {
      expect(CropSpec.isValidQuad(CropSpec.fullQuad), isTrue);
      expect(CropSpec.isValidQuad(_taperedTop), isTrue);
      // 逆时针顺序（左下、右下、右上、左上）同样合法
      expect(
        CropSpec.isValidQuad(const [
          ui.Offset(0, 1),
          ui.Offset(1, 1),
          ui.Offset(1, 0),
          ui.Offset(0, 0),
        ]),
        isTrue,
      );
    });

    test('凹四边形 / 自交 / 退化 / 越界 / 长度不对一律拒绝', () {
      expect(CropSpec.isValidQuad(null), isFalse);
      expect(CropSpec.isValidQuad([]), isFalse);
      expect(CropSpec.isValidQuad(CropSpec.fullQuad.take(3).toList()), isFalse);
      // 右上角凹进去（相邻两条边的叉积会变号）
      expect(
        CropSpec.isValidQuad(const [
          ui.Offset(0, 0),
          ui.Offset(0.6, 0.4),
          ui.Offset(1, 0),
          ui.Offset(0, 1),
        ]),
        isFalse,
      );
      // 三点共线：不凹，但单应矩阵会接近奇异
      expect(
        CropSpec.isValidQuad(const [
          ui.Offset(0, 0),
          ui.Offset(0.4, 0.4),
          ui.Offset(1, 1),
          ui.Offset(0, 1),
        ]),
        isFalse,
      );
      // 自交（右上与左下互换）
      expect(
        CropSpec.isValidQuad(const [
          ui.Offset(0, 0),
          ui.Offset(0, 1),
          ui.Offset(1, 0),
          ui.Offset(1, 1),
        ]),
        isFalse,
      );
      // 退化成一条线
      expect(
        CropSpec.isValidQuad(const [
          ui.Offset(0, 0.5),
          ui.Offset(1, 0.5),
          ui.Offset(1, 0.5),
          ui.Offset(0, 0.5),
        ]),
        isFalse,
      );
      // 面积过小
      expect(
        CropSpec.isValidQuad(const [
          ui.Offset(0.49, 0.49),
          ui.Offset(0.51, 0.49),
          ui.Offset(0.51, 0.51),
          ui.Offset(0.49, 0.51),
        ]),
        isFalse,
      );
      // 越界与非有限数
      expect(
        CropSpec.isValidQuad(const [
          ui.Offset(-0.2, 0),
          ui.Offset(1, 0),
          ui.Offset(1, 1),
          ui.Offset(0, 1),
        ]),
        isFalse,
      );
      expect(
        CropSpec.isValidQuad(const [
          ui.Offset(double.nan, 0),
          ui.Offset(1, 0),
          ui.Offset(1, 1),
          ui.Offset(0, 1),
        ]),
        isFalse,
      );
    });
  });

  group('CropSpec 序列化与状态', () {
    test('四点坐标扁平数组往返', () {
      final spec = CropSpec(corners: _taperedTop, angle: 3.5);
      final back = CropSpec.fromJson(spec.toJson());
      expect(back.corners, _taperedTop);
      expect(back.angle, 3.5);
      expect(back.hasQuad, isTrue);
      expect(back.hasGeometry, isTrue);
      expect(back.isIdentity, isFalse);
      expect(back, spec);
      expect(back.hashCode, spec.hashCode);
    });

    test('旧 sidecar 没有 q 时退回滑块模式，identity 不变', () {
      final back = CropSpec.fromJson(const CropSpec().toJson());
      expect(back.corners, isNull);
      expect(back.isIdentity, isTrue);
      expect(CropSpec.identity.toJson().containsKey('q'), isFalse);
    });

    test('损坏的 q 被忽略而不是让渲染塌陷', () {
      final json = CropSpec(corners: _taperedTop).toJson();
      json['q'] = [0, 0, 0.6, 0.4, 1, 0, 0, 1]; // 凹四边形
      expect(CropSpec.fromJson(json).corners, isNull);
      json['q'] = [0, 0, 1, 0, 1, 1]; // 长度不对
      expect(CropSpec.fromJson(json).corners, isNull);
      json['q'] = ['x', 0, 1, 0, 1, 1, 0, 1];
      expect(CropSpec.fromJson(json).corners, isNull);
    });

    test('clearCorners 能显式清空，copyWith 不传则保留', () {
      final spec = CropSpec(corners: _taperedTop, perspectiveV: 20);
      expect(spec.copyWith(angle: 1).corners, _taperedTop);
      expect(spec.copyWith(clearCorners: true).corners, isNull);
      expect(spec.copyWith(clearCorners: true).hasQuad, isFalse);
      expect(CropSpec(corners: CropSpec.fullQuad).hasQuad, isTrue);
    });

    test('相等性按四角内容逐点比较', () {
      final a = CropSpec(corners: _taperedTop);
      final b = CropSpec(corners: List<ui.Offset>.of(_taperedTop));
      final c = CropSpec(corners: [
        ..._taperedTop.take(3),
        const ui.Offset(0.01, 1),
      ]);
      expect(a, b);
      expect(a, isNot(c));
    });
  });

  group('四点渲染', () {
    test('全幅四边形 = 原图（矩阵方向没搞反、没有偏移）', () async {
      final src = await _gradient(200, 140);
      final plain = await _run(src, const CropSpec());
      final quad = await _run(
          src, const CropSpec(corners: CropSpec.fullQuad));
      expect(quad.w, plain.w);
      expect(quad.h, plain.h);
      for (final p in [
        [0.05, 0.05],
        [0.5, 0.5],
        [0.95, 0.95],
        [0.2, 0.8],
      ]) {
        final a = plain.at(p[0], p[1]);
        final b = quad.at(p[0], p[1]);
        for (var k = 0; k < 3; k++) {
          expect((a[k] - b[k]).abs(), lessThan(6),
              reason: '取样点 $p 通道 $k 应一致');
        }
      }
    });

    test('上窄梯形被拉正：输出顶行采样范围收窄到 0.25..0.75', () async {
      final src = await _gradient(400, 280);
      final p = await _run(src, CropSpec(corners: _taperedTop));
      // 输出左上角来自源图 x=0.25（R≈64），右上角来自 x=0.75（R≈191）；
      // 左右都远离原始边缘的 0 / 255，说明确实是把梯形「拉」成矩形。
      final topLeft = p.at(0.02, 0.03)[0];
      final topRight = p.at(0.98, 0.03)[0];
      final bottomLeft = p.at(0.02, 0.97)[0];
      final bottomRight = p.at(0.98, 0.97)[0];
      expect(topLeft, greaterThan(45));
      expect(topLeft, lessThan(90));
      expect(topRight, greaterThan(165));
      expect(topRight, lessThan(215));
      expect(bottomLeft, lessThan(25));
      expect(bottomRight, greaterThan(230));
      // 上下方向不能翻：G 随源图 y 递增，输出顶部应是暗绿、底部是亮绿
      expect(p.at(0.5, 0.03)[1], lessThan(p.at(0.5, 0.97)[1]));
    });

    test('框选下半幅：只出蓝/品，且没有被上下翻转', () async {
      final src = await _colors();
      final p = await _run(
        src,
        const CropSpec(corners: [
          ui.Offset(0, 0.5),
          ui.Offset(1, 0.5),
          ui.Offset(1, 1),
          ui.Offset(0, 1),
        ]),
      );
      expect(p.colorAt(0.25, 0.25), '蓝');
      expect(p.colorAt(0.75, 0.25), '品');
      expect(p.colorAt(0.25, 0.75), '蓝');
      expect(p.colorAt(0.75, 0.75), '品');
    });

    test('四点 + 裁剪矩形：拉正后再裁，仍是同一块内容', () async {
      final src = await _colors();
      final p = await _run(
        src,
        CropSpec(
          corners: _taperedTop,
          rect: const ui.Rect.fromLTWH(0.5, 0, 0.5, 1),
        ),
      );
      // 拉正后右半幅应全部来自源图右半（绿在上、品在下）
      expect(p.colorAt(0.25, 0.25), '绿');
      expect(p.colorAt(0.75, 0.25), '绿');
      expect(p.colorAt(0.25, 0.75), '品');
      expect(p.colorAt(0.75, 0.75), '品');
    });

    test('四点 + 90° 旋转：四边形坐标相对旋转后的画面', () async {
      final src = await _colors();
      final p = await _run(
        src,
        const CropSpec(
          quarterTurns: 1,
          corners: [
            ui.Offset(0, 0.5),
            ui.Offset(1, 0.5),
            ui.Offset(1, 1),
            ui.Offset(0, 1),
          ],
        ),
      );
      // 原图「红绿 / 蓝品」顺时针转 90° 后是「蓝红 / 品绿」；
      // 框选旋转画面的下半幅并拉正 → 左半品红、右半绿，上下一致。
      expect(p.colorAt(0.25, 0.25), '品');
      expect(p.colorAt(0.75, 0.25), '绿');
      expect(p.colorAt(0.25, 0.75), '品');
      expect(p.colorAt(0.75, 0.75), '绿');
    });

    test('非法四边形不会让渲染塌陷（自动退回仿射路径）', () async {
      final src = await _colors();
      final spec = CropSpec(
        // 直接构造绕过 isValidQuad：模拟外部写坏的数据
        corners: const [
          ui.Offset(0, 0),
          ui.Offset(1, 1),
          ui.Offset(0, 1),
          ui.Offset(1, 0),
        ],
      );
      expect(spec.hasQuad, isFalse);
      final p = await _run(src, spec);
      expect(p.colorAt(0.25, 0.25), '红');
      expect(p.colorAt(0.75, 0.75), '品');
    });
  });
}
