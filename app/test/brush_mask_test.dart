import 'dart:ui' as ui;

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/brush_mask.dart';
import 'package:camimg/adjust/edit_doc.dart';
import 'package:camimg/adjust/mask.dart';
import 'package:flutter_test/flutter_test.dart';

BrushStroke _stroke({
  List<StrokePoint>? points,
  double radius = 0.06,
  double flow = 0.8,
  double hardness = 0.5,
  bool erase = false,
}) =>
    BrushStroke(
      points: points ?? const [StrokePoint(0.2, 0.2), StrokePoint(0.8, 0.8)],
      radius: radius,
      flow: flow,
      hardness: hardness,
      erase: erase,
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('笔触序列化', () {
    test('单笔往返不丢参数', () {
      final s = _stroke(erase: true, hardness: 0.25, flow: 0.6, radius: 0.11);
      final back = BrushStroke.fromJson(s.toJson());
      expect(back, s);
      expect(back.erase, isTrue);
      expect(back.points.length, 2);
    });

    test('点用扁平数组存，坐标精度 4 位（sidecar 体积）', () {
      final json = _stroke().toJson();
      expect(json['p'], isA<List>());
      expect((json['p'] as List).length, 4);
      expect(json['p'], [0.2, 0.2, 0.8, 0.8]);
    });

    test('擦除标记为 false 时不写字段', () {
      expect(_stroke().toJson().containsKey('e'), isFalse);
    });

    test('缺字段 / 奇数个坐标也能读，不抛异常', () {
      final back = BrushStroke.fromJson({
        'p': [0.1, 0.2, 0.3],
      });
      expect(back.points.length, 1);
      expect(back.radius, 0.06);
      expect(back.erase, isFalse);
    });
  });

  group('画笔蒙版', () {
    test('EditDoc 往返保留画笔类型与笔触', () {
      final doc = EditDoc(masks: [
        Mask.brush().copyWith(
          strokes: [_stroke(), _stroke(erase: true, points: const [StrokePoint(0.5, 0.5)])],
          adjust: const MaskAdjust(exposure: 1.5),
        ),
      ]);
      final back = EditDoc.fromJson(doc.toJson());
      expect(back.masks.length, 1);
      expect(back.masks.first.type, MaskType.brush);
      expect(back.masks.first.isBrush, isTrue);
      expect(back.masks.first.strokes.length, 2);
      expect(back.masks.first.strokes.last.erase, isTrue);
      expect(back.masks.first.adjust.exposure, 1.5);
      // 逐值相等，保证「存一次读回来画面不变」
      expect(back.masks.first, doc.masks.first);
    });

    test('没涂过的画笔不写 strokes 字段', () {
      final json = Mask.brush().toJson();
      expect(json.containsKey('strokes'), isFalse);
      expect(Mask.fromJson(json).strokes, isEmpty);
      expect(Mask.fromJson(json).hasInk, isFalse);
    });

    test('hasInk 只认「有落笔的实笔」，纯擦除不算涂过', () {
      final eraseOnly = Mask.brush().copyWith(
        strokes: [_stroke(erase: true)],
      );
      expect(eraseOnly.hasInk, isFalse);
      expect(Mask.brush().copyWith(strokes: [_stroke()]).hasInk, isTrue);
    });

    test('相等性按笔触内容和顺序', () {
      final a = Mask.brush().copyWith(strokes: [_stroke()]);
      final b = Mask.brush().copyWith(strokes: [_stroke()]);
      final c = Mask.brush().copyWith(
        strokes: [_stroke(), _stroke(erase: true)],
      );
      expect(a, b);
      expect(a == c, isFalse);
      expect(a.hashCode, b.hashCode);
    });

    test('点顺序不同即不相等（擦除按时序作用）', () {
      final a = Mask.brush().copyWith(
        strokes: [_stroke(points: const [StrokePoint(0.1, 0.1), StrokePoint(0.2, 0.2)])],
      );
      final b = Mask.brush().copyWith(
        strokes: [_stroke(points: const [StrokePoint(0.2, 0.2), StrokePoint(0.1, 0.1)])],
      );
      expect(a == b, isFalse);
    });
  });

  group('采样点抽稀', () {
    test('移动不足阈值不记点，超过才记', () {
      const last = StrokePoint(0.5, 0.5);
      expect(shouldAppendPoint(last, const StrokePoint(0.5005, 0.5), kBrushMinPointStep), isFalse);
      expect(shouldAppendPoint(last, const StrokePoint(0.51, 0.5), kBrushMinPointStep), isTrue);
    });

    test('阈值同时管纵横两个方向', () {
      const last = StrokePoint(0.5, 0.5);
      expect(shouldAppendPoint(last, const StrokePoint(0.5, 0.5005), kBrushMinPointStep), isFalse);
      expect(shouldAppendPoint(last, const StrokePoint(0.5, 0.51), kBrushMinPointStep), isTrue);
    });
  });

  group('权重纹理栅格化', () {
    test('画布尺寸按最长边限制且保持比例', () {
      final wide = BrushRaster.sizeFor(3 / 2, 300);
      expect(wide.width, 300);
      expect(wide.height, 200);
      final tall = BrushRaster.sizeFor(2 / 3, 300);
      expect(tall.height, 300);
      expect(tall.width, 200);
      // 非法比例不炸，退化成正方形
      final bad = BrushRaster.sizeFor(0, 64);
      expect(bad.width, 64);
      expect(bad.height, 64);
    });

    test('硬度越小模糊越大，且不超过半径的 0.35', () {
      expect(BrushRaster.sigmaFor(100, 1), lessThan(1));
      final soft = BrushRaster.sigmaFor(100, 0);
      expect(soft, greaterThan(BrushRaster.sigmaFor(100, 1)));
      expect(soft, lessThanOrEqualTo(100 * 0.35));
    });

    test('落点画在坐标对应位置，其他地方权重为 0', () async {
      // 单点在左上象限（0.25, 0.25），硬边、满流量
      final img = await BrushRaster.build(
        [
          _stroke(
            points: const [StrokePoint(0.25, 0.25)],
            radius: 0.1,
            flow: 1,
            hardness: 1,
          )
        ],
        aspect: 1,
        maxDim: 64,
      );
      expect(img.width, 64);
      expect(img.height, 64);
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      int weightAt(int x, int y) => data!.getUint8((y * 64 + x) * 4);

      expect(weightAt(16, 16), greaterThan(200)); // 圆点中心
      expect(weightAt(61, 61), 0); // 右下角没涂
      expect(weightAt(0, 0), 0);
      img.dispose();
    });

    test('擦除笔触把已涂区域清回 0', () async {
      final img = await BrushRaster.build(
        [
          _stroke(
            points: const [StrokePoint(0.5, 0.5)],
            radius: 0.2,
            flow: 1,
            hardness: 1,
          ),
          _stroke(
            points: const [StrokePoint(0.5, 0.5)],
            radius: 0.1,
            flow: 1,
            hardness: 1,
            erase: true,
          ),
        ],
        aspect: 1,
        maxDim: 64,
      );
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      int weightAt(int x, int y) => data!.getUint8((y * 64 + x) * 4);
      // 中心被擦掉；外圈仍然保留
      expect(weightAt(32, 32), 0);
      expect(weightAt(32 + 10, 32), greaterThan(100));
      img.dispose();
    });

    test('多点笔触沿线连续，不会断成一串孤立圆点', () async {
      final img = await BrushRaster.build(
        [
          _stroke(
            points: const [StrokePoint(0.15, 0.5), StrokePoint(0.85, 0.5)],
            radius: 0.06,
            flow: 1,
            hardness: 1,
          )
        ],
        aspect: 1,
        maxDim: 64,
      );
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      int weightAt(int x, int y) => data!.getUint8((y * 64 + x) * 4);
      for (final x in const [12, 20, 28, 32, 40, 48, 52]) {
        expect(weightAt(x, 32), greaterThan(150), reason: 'x=$x 处不该断');
      }
      img.dispose();
    });

    test('权重写在 R 通道且 alpha 恒不透明（着色器只采样 .r）', () async {
      // 回归：曾用 Picture.toImage + saveLayer 生成纹理，真机 Impeller 下
      // 烘出来是整张全透明；而且预乘后 R 会被 alpha 吃掉。现在改成
      // decodeImageFromPixels 的普通解码图：R=G=B=权重、A=255、行序确定。
      final img = await BrushRaster.build(
        [
          _stroke(
              points: const [StrokePoint(0.5, 0.5)], flow: 1, hardness: 1)
        ],
        aspect: 1,
        maxDim: 64,
      );
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      int byteAt(int x, int y, int ch) =>
          data!.getUint8((y * 64 + x) * 4 + ch);
      expect(byteAt(32, 32, 0), greaterThan(200));
      expect(byteAt(32, 32, 1), byteAt(32, 32, 0));
      expect(byteAt(32, 32, 2), byteAt(32, 32, 0));
      expect(byteAt(32, 32, 3), 255);
      expect(byteAt(0, 0, 3), 255); // 没涂的地方也是不透明黑，而非透明
      expect(byteAt(0, 0, 0), 0);
      img.dispose();
      expect(kBrushTextureFlipY, isFalse);
    });
  });

  group('着色器槽位', () {
    test('画笔朝向槽位接在最后一组蒙版之后，不与蒙版重叠', () {
      expect(AdjustSchema.brushFlipYFloat, 121);
      expect(
        AdjustSchema.maskBase(kMaxMasks - 1) + AdjustSchema.maskStride - 1,
        lessThan(AdjustSchema.brushFlipYFloat),
      );
    });
  });
}
