import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/adjustments.dart';
import 'package:camimg/adjust/brush_mask.dart';
import 'package:camimg/adjust/edit_doc.dart';
import 'package:camimg/adjust/heal_warp.dart';
import 'package:camimg/adjust/module_preview.dart';
import 'package:camimg/services/line_detector.dart';
import 'package:camimg/raw/tiff_writer.dart';
import 'package:camimg/widgets/spot_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('美颜参数', () {
    test('美颜组起手四项都在，全部默认 0（不调时逐像素等于旧版）', () {
      final params = AdjustSchema.of(AdjustGroup.beauty);
      // 二期往这一组后面追加了 8 项（五官与气色），这里只钉住开头的
      // 四项——它们的顺序即槽位，动了就是「推亮眼改到磨皮」。
      expect(params.take(4).map((p) => p.key).toList(),
          ['beautyAuto', 'skinSmooth', 'skinEven', 'skinWhiten']);
      for (final p in params) {
        expect(p.def, 0, reason: '${p.key} 的默认值必须是恒等变换');
      }
      expect(AdjustSchema.groupTitle(AdjustGroup.beauty), '美颜');
    });

    test('槽位接在镜头畸变之后：180..183，不碰任何旧槽位', () {
      expect(AdjustSchema.floatIndexOf('lensDistort'), 179);
      expect(AdjustSchema.floatIndexOf('beautyAuto'), 180);
      expect(AdjustSchema.floatIndexOf('skinSmooth'), 181);
      expect(AdjustSchema.floatIndexOf('skinEven'), 182);
      expect(AdjustSchema.floatIndexOf('skinWhiten'), 183);
      // 最后一个参数的槽位 + 1 = 着色器里 float uniform 的总数，
      // 由 xmp_luminance_mask_test 的「按声明顺序累计」那条守住。
    });

    test('默认文档仍然算「没有编辑」（美颜默认值不算脏）', () {
      expect(Adjustments.zero.get('skinSmooth'), 0);
      expect(EditDoc.zero.isDefault, isTrue);
      final withBeauty = EditDoc.zero.copyWith(
        adjustments: Adjustments.zero.withValue('skinSmooth', 40),
      );
      expect(withBeauty.isDefault, isFalse);
    });

    test('眼睛关掉美颜：整组抹平，其它组不受影响', () {
      final doc = EditDoc.zero.copyWith(
        adjustments: Adjustments.zero
            .withValue('skinSmooth', 60)
            .withValue('exposure', 0.5),
      );
      final hidden = previewDocWithout(doc, {EditModule.beauty});
      expect(hidden.adjustments.get('skinSmooth'), 0);
      // 曝光是「光线」组的，不该被美颜的开关带走。
      expect(hidden.adjustments.get('exposure'), closeTo(0.5, 1e-9));
    });
  });

  group('修复画笔与液化的数据', () {
    test('点涂往返：坐标精度 4 位，不丢取样偏移与强度', () {
      const d = HealDab(
          x: 0.12345, y: 0.67891, radius: 0.0345, dx: 0.08, dy: -0.0612,
          strength: 0.876);
      final back = HealDab.fromJson(d.toJson());
      expect(back.x, closeTo(0.1235, 1e-9));
      expect(back.y, closeTo(0.6789, 1e-9));
      expect(back.dx, closeTo(0.08, 1e-9));
      expect(back.dy, closeTo(-0.0612, 1e-9));
      expect(back.strength, closeTo(0.876, 1e-9));
    });

    test('取样点出界就不落章（否则会搬来边缘那一条条纹）', () {
      // 贴着上边缘、取样方向朝上 → 取样点在画面外
      const bad = HealDab(x: 0.5, y: 0.01, dx: 0, dy: -0.06);
      expect(bad.sourceInside, isFalse);
      const ok = HealDab(x: 0.5, y: 0.5, dx: 0, dy: -0.06);
      expect(ok.sourceInside, isTrue);
    });

    test('液化推挤：纯推挤没有 pinch，isNoop 只认「什么都没动」', () {
      expect(const WarpStamp(x: 0.5, y: 0.5).isNoop, isTrue);
      expect(const WarpStamp(x: 0.5, y: 0.5, dx: 0.01).isNoop, isFalse);
      expect(const WarpStamp(x: 0.5, y: 0.5, pinch: -0.02).isNoop, isFalse);
      final back = WarpStamp.fromJson(
          const WarpStamp(x: 0.2, y: 0.3, radius: 0.12, pinch: 0.03).toJson());
      expect(back.pinch, closeTo(0.03, 1e-9));
      expect(back.radius, closeTo(0.12, 1e-9));
    });

    test('整个 EditDoc 往返：点涂与推挤都在，相等性也认它们', () {
      final doc = EditDoc.zero.copyWith(
        dabs: const [HealDab(x: 0.3, y: 0.4, dx: 0.02, dy: -0.05)],
        warps: const [WarpStamp(x: 0.6, y: 0.5, dx: -0.01, pinch: 0.02)],
      );
      final back = EditDoc.fromJson(doc.toJson());
      expect(back.dabs.length, 1);
      expect(back.warps.length, 1);
      expect(back, doc);
      expect(back.hashCode, doc.hashCode);
      // 只差一个点时就不相等（否则渲染缓存会命中旧图）。
      expect(doc.copyWith(dabs: const []), isNot(doc));
    });

    test('眼睛关掉修复画笔 / 液化：文档副本里清空，原文档不动', () {
      final doc = EditDoc.zero.copyWith(
        dabs: const [HealDab(x: 0.3, y: 0.4)],
        warps: const [WarpStamp(x: 0.6, y: 0.5, dx: 0.01)],
      );
      final healOff = previewDocWithout(doc, {EditModule.heal});
      expect(healOff.dabs, isEmpty);
      expect(healOff.warps.length, 1);
      final warpOff = previewDocWithout(doc, {EditModule.liquify});
      expect(warpOff.warps, isEmpty);
      expect(warpOff.dabs.length, 1);
      expect(doc.dabs.length, 1, reason: '预览副本不能写回原文档');
      expect(doc.warps.length, 1);
    });
  });

  group('偏移场栅格化', () {
    test('没有点涂 / 推挤时返回 null（调用方据此跳过绑定纹理）', () async {
      expect(await OffsetFieldRaster.heal(const [], aspect: 1.5), isNull);
      expect(await OffsetFieldRaster.warp(const [], aspect: 1.5), isNull);
      // 取样点出界的点涂也等于没有
      expect(
        await OffsetFieldRaster.heal(
            const [HealDab(x: 0.5, y: 0.005, dx: 0, dy: -0.2)],
            aspect: 1),
        isNull,
      );
    });

    test('修复画笔：RG 编码取样偏移、A 是权重，出圆范围外权重为 0', () async {
      final img = await OffsetFieldRaster.heal(
        const [HealDab(x: 0.5, y: 0.5, radius: 0.2, dx: 0.05, dy: -0.05,
            strength: 1.0)],
        aspect: 1,
      );
      expect(img, isNotNull);
      final w = img!.width;
      final h = img.height;
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      int ch(int x, int y, int c) => data!.getUint8((y * w + x) * 4 + c);

      expect(w, OffsetFieldRaster.healDim);
      // 圆心：A = 255，R = 128 + 0.05/0.18*127 ≈ 163，G = 128 - 35 ≈ 93
      final cx = w ~/ 2;
      expect(ch(cx, h ~/ 2, 3), greaterThan(240));
      expect(ch(cx, h ~/ 2, 0), closeTo(163, 3));
      expect(ch(cx, h ~/ 2, 1), closeTo(93, 3));
      // 角落完全没被覆盖：A = 0，偏移居中（128）
      expect(ch(1, 1, 3), 0);
      expect(ch(1, 1, 0), 128);
      img.dispose();
    });

    test('液化：推挤相加，并且截断在编码范围内（不会饱和成一整块）', () async {
      final img = await OffsetFieldRaster.warp(
        const [
          WarpStamp(x: 0.5, y: 0.5, radius: 0.3, dx: 0.08, dy: 0),
          WarpStamp(x: 0.5, y: 0.5, radius: 0.3, dx: 0.08, dy: 0),
        ],
        aspect: 1,
      );
      expect(img, isNotNull);
      final w = img!.width;
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      final cx = w ~/ 2;
      final value = data!.getUint8(((w ~/ 2) * w + cx) * 4);
      // 两推叠加 = 0.16 > warpMaxOffset(0.12) → 被截在 255
      expect(value, 255);
      img.dispose();
    });
  });

  group('四点透视自动吸附', () {
    /// 造一张「深色背景 + 浅色四边形」的测试图。
    ///
    /// [inside] 判断归一化坐标是否在四边形内；四条边就是检测器要找的线。
    Uint8List quadImageOf(
      int w,
      int h,
      List<ui.Offset> quad, {
      double soft = 1.5,
    }) {
      final data = Uint8List(w * h * 4);
      // 点到凸多边形的距离（负 = 在内侧），用来做软边过渡。
      double edgeDist(double px, double py) {
        var best = double.infinity;
        for (var i = 0; i < quad.length; i++) {
          final a = quad[i];
          final b = quad[(i + 1) % quad.length];
          final ax = a.dx * w, ay = a.dy * h;
          final bx = b.dx * w, by = b.dy * h;
          final ex = bx - ax, ey = by - ay;
          final len = math.sqrt(ex * ex + ey * ey);
          // 叉积定符号：凸多边形按顺序给，正值在边内侧。
          final cross = (ex * (py - ay) - ey * (px - ax)) / len;
          if (cross < best) best = cross;
        }
        return best;
      }

      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final d = edgeDist(x + 0.5, y + 0.5);
          final t = soft <= 0 ? (d >= 0 ? 1.0 : 0.0) : ((d / soft) * 0.5 + 0.5).clamp(0.0, 1.0);
          final v = (28 + 200 * t).round().clamp(0, 255);
          final o = (y * w + x) * 4;
          data[o] = v;
          data[o + 1] = v;
          data[o + 2] = v;
          data[o + 3] = 255;
        }
      }
      return data;
    }

    test('找一个正放的框：四角误差小于 4%', () {
      const w = 400, h = 320;
      const quad = [
        ui.Offset(0.12, 0.10),
        ui.Offset(0.88, 0.13),
        ui.Offset(0.86, 0.90),
        ui.Offset(0.14, 0.87),
      ];
      final res = LineDetector.detectQuad(
        rgba: quadImageOf(w, h, quad),
        width: w,
        height: h,
      );
      expect(res.ok, isTrue, reason: res.failure ?? '');
      final got = res.corners!;
      for (var i = 0; i < 4; i++) {
        expect((got[i].dx - quad[i].dx).abs(), lessThan(0.04),
            reason: '第 $i 个角的 x');
        expect((got[i].dy - quad[i].dy).abs(), lessThan(0.04),
            reason: '第 $i 个角的 y');
      }
      expect(got[0].dx, lessThan(got[1].dx)); // 左上在右上左边
      expect(got[0].dy, lessThan(got[3].dy)); // 左上在左下上边
    });

    test('没有框的画面明确失败，而不是硬凑一个歪四边形', () {
      const w = 200, h = 150;
      final data = Uint8List(w * h * 4);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          final o = (y * w + x) * 4;
          // 只有一条缓坡，没有任何直边
          final v = (60 + x * 0.4).round().clamp(0, 255);
          data[o] = v;
          data[o + 1] = v;
          data[o + 2] = v;
          data[o + 3] = 255;
        }
      }
      final res = LineDetector.detectQuad(rgba: data, width: w, height: h);
      expect(res.ok, isFalse);
      expect(res.failure, isNotNull);
    });
  });

  group('TIFF 分段写盘', () {
    /// 渐变 RGB 图，避免纯色被 deflate 压到几十字节（测不出分块效果）。
    Uint8List noiseImage(int w, int h) {
      final d = Uint8List(w * h * 4);
      for (var i = 0; i < w * h; i++) {
        final o = i * 4;
        d[o] = (i * 37) & 0xFF;
        d[o + 1] = (i * 73) & 0xFF;
        d[o + 2] = (i * 113) & 0xFF;
        d[o + 3] = 255;
      }
      return d;
    }

    test('compressStrips + assemble 与一步到位的 build 逐字节一致', () {
      final rgba = noiseImage(64, 40);
      final oneShot = TiffWriter.build(rgba: rgba, width: 64, height: 40);
      final split = TiffWriter.assemble(
        strips: TiffWriter.compressStrips(
            rgba: rgba, width: 64, height: 40),
        width: 64,
        height: 40,
      );
      expect(split.length, oneShot.length);
      expect(split, oneShot);
    });

    test('16 位也一样：分块拼出来的文件头、strip 偏移都能自洽', () {
      final rgba = noiseImage(48, 32);
      final oneShot =
          TiffWriter.build(rgba: rgba, width: 48, height: 32, bits: 16);
      final split = TiffWriter.assemble(
        strips: TiffWriter.compressStrips(
            rgba: rgba, width: 48, height: 32, bits: 16),
        width: 48,
        height: 32,
        bits: 16,
      );
      expect(split, oneShot);
    });
  });

  group('点涂 / 推挤的落章间距', () {
    // 400×400 的画布 + radius 0.05 → 一个间距 = 0.05 × 0.55 × 400 = 11px。
    //
    // 注意开头那 20px：Flutter 的拖动要越过触摸阈值（18px）才成立，否则
    // 这个手势会被判成点按，一个章都不落，测出来的「1 章」是点在起手上的。
    Future<List<StrokePoint>> pumpAndDrag(
      WidgetTester tester,
      Future<void> Function(TestGesture g) drag,
    ) async {
      final stamps = <StrokePoint>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 400,
                height: 400,
                child: SpotOverlay(
                  aspectRatio: 1,
                  radius: 0.05,
                  accent: const Color(0xFFFFFFFF),
                  onStamp: (p, delta, scale) => stamps.add(p),
                ),
              ),
            ),
          ),
        ),
      );
      final g = await tester.startGesture(
        tester.getCenter(find.byType(SpotOverlay)),
      );
      await g.moveBy(const Offset(20, 0));
      await tester.pump();
      await drag(g);
      await g.up();
      return stamps;
    }

    testWidgets('手指几乎不动（抖 7px）不再补章', (tester) async {
      final stamps = await pumpAndDrag(tester, (g) async {
        for (var i = 0; i < 10; i++) {
          await g.moveBy(const Offset(0.5, 0.5));
          await tester.pump();
        }
      });
      // 走不到 11px 就不许补章：否则液化「按住不放」会一路把位移累加到饱和。
      expect(stamps.length, 1, reason: '不足一个间距不落章');
    });

    testWidgets('按住原地不动不落章', (tester) async {
      final stamps = await pumpAndDrag(tester, (g) async {
        for (var i = 0; i < 12; i++) {
          await g.moveBy(Offset.zero);
          await tester.pump();
        }
      });
      expect(stamps.length, 1);
    });

    testWidgets('连续拖 100px 按 11px 间距补章，章距均匀', (tester) async {
      final stamps = await pumpAndDrag(tester, (g) async {
        for (var i = 0; i < 50; i++) {
          await g.moveBy(const Offset(2, 0));
          await tester.pump();
        }
      });
      // 起手 1 章 + 100px / 11px ≈ 9 章，容许一章的误差（阈值那 20px 里
      // 有一部分已经被算进第一段）。
      expect(stamps.length, inInclusiveRange(9, 11));
      final gaps = <double>[];
      for (var i = 1; i < stamps.length; i++) {
        gaps.add((stamps[i].x - stamps[i - 1].x) * 400);
      }
      for (final gap in gaps) {
        expect(gap, closeTo(11, 0.8), reason: '章与章之间就是一个间距');
      }
    });
  });
}
