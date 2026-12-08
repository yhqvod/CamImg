import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camimg/adjust/seg_mask.dart';
import 'package:camimg/id/id_photo_composer.dart';
import 'package:camimg/id/id_photo_framing.dart';
import 'package:camimg/id/id_photo_spec.dart';
import 'package:flutter/widgets.dart' show Size;
import 'package:flutter_test/flutter_test.dart';

/// 证件照的尺寸换算、排版、构图与换底。
///
/// 这几条的共同点是**错了不会崩**：像素尺寸差 1、张数少一张、眼睛偏了
/// 半厘米，界面全都正常显示，只有用户拿去冲印时才发现。所以每一条都要
/// 钉在具体数字上，而且数字从打印规格推出来，不从实现抄。
void main() {
  group('尺寸换算（300dpi）', () {
    test('一寸 25×35mm = 295×413', () {
      final s = idPhotoSpecById('one');
      expect(s.pxW, 295);
      expect(s.pxH, 413);
      expect(s.sizeLabel, '25×35mm');
    });

    test('二寸 35×49mm = 413×579', () {
      final s = idPhotoSpecById('two');
      expect(s.pxW, 413);
      expect(s.pxH, 579);
    });

    test('护照（小二寸 33×48）= 390×567 —— 这三个数字是各国签证页上印的', () {
      final s = idPhotoSpecById('small2');
      expect(s.pxW, 390);
      expect(s.pxH, 567);
    });

    test('每个模板的像素比例与毫米比例一致（差 0.5% 以内）', () {
      for (final s in idPhotoSpecs) {
        final mm = s.mmW / s.mmH;
        final px = s.pxW / s.pxH;
        expect((px - mm).abs() / mm, lessThan(0.005),
            reason: '${s.label} 的像素尺寸取整后把人像拉变形了');
      }
    });

    test('七个模板的 id 与标签都不重名', () {
      expect(idPhotoSpecs.map((s) => s.id).toSet().length,
          idPhotoSpecs.length);
      expect(idPhotoSpecs.map((s) => s.label).toSet().length,
          idPhotoSpecs.length);
    });
  });

  group('一版多张的排版', () {
    test('6 寸纸（152×102）排一寸：5 列 2 行 = 10 张', () {
      // 可用 146×96，一寸 25×35，缝 2：
      //   列：(146+2)/(25+2)=5.48 → 5
      //   行：(96+2)/(35+2)=2.64 → 2
      final sheet = idPhotoSheetFor(idPhotoSpecById('one'));
      expect(sheet.cols, 5);
      expect(sheet.rows, 2);
      expect(sheet.count, 10);
    });

    test('6 寸纸排二寸：4 列 1 行', () {
      // 列：(148)/37=4.0 → 4；行：(98)/51=1.92 → 1
      final sheet = idPhotoSheetFor(idPhotoSpecById('two'));
      expect(sheet.cols, 4);
      expect(sheet.rows, 1);
      expect(sheet.count, 4);
    });

    test('每一格都落在纸内，且互不重叠', () {
      final spec = idPhotoSpecById('one');
      final sheet = idPhotoSheetFor(spec);
      final cells = <(double, double)>[];
      for (var i = 0; i < sheet.count; i++) {
        final (x, y) = sheet.cellOriginMm(i);
        expect(x, greaterThanOrEqualTo(sheet.marginMm - 1e-9));
        expect(y, greaterThanOrEqualTo(sheet.marginMm - 1e-9));
        expect(x + spec.mmW, lessThanOrEqualTo(sheet.paperWmm - sheet.marginMm + 1e-9));
        expect(y + spec.mmH, lessThanOrEqualTo(sheet.paperHmm - sheet.marginMm + 1e-9));
        cells.add((x, y));
      }
      for (var i = 0; i < cells.length; i++) {
        for (var j = i + 1; j < cells.length; j++) {
          final (ax, ay) = cells[i];
          final (bx, by) = cells[j];
          final overlap = (ax < bx + spec.mmW - 1e-9 &&
                  bx < ax + spec.mmW - 1e-9 &&
                  ay < by + spec.mmH - 1e-9 &&
                  by < ay + spec.mmH - 1e-9);
          expect(overlap, isFalse, reason: '第 $i 张与第 $j 张重叠了');
        }
      }
    });

    test('纸太小排不下时给 0 张，而不是负数', () {
      final sheet = idPhotoSheetFor(
        idPhotoSpecById('one'),
        paperWmm: 20,
        paperHmm: 20,
      );
      expect(sheet.count, 0);
    });
  });

  group('构图', () {
    // 源图 900×1200，眼睛在 (450, 500)，下巴在 860。
    //   眼到下巴 360 ⇒ 头高 360/0.44 = 818
    //   一寸画布 295×413 ⇒ 缩放 k = 0.66×413/818 = 0.333
    //   裁切 886×1240（比例正好等于 295/413）
    const face = IdPhotoFace(eyeX: 450, eyeY: 500, chinY: 860);
    const src = Size(900, 1200);

    test('眼睛落在画面高度的 44%', () {
      final f = idPhotoFraming(
        src: src,
        canvas: const Size(295, 413),
        face: face,
      );
      final rel = (face.eyeY - f.srcRect.top) / f.srcRect.height;
      expect(rel, closeTo(kEyeLineRatio, 0.01));
    });

    test('头高占画面高度的 66%', () {
      final f = idPhotoFraming(
        src: src,
        canvas: const Size(295, 413),
        face: face,
      );
      // 头高（头顶到下巴）在源图上是 818 像素；裁切框高 1240。
      final headH = face.eyeToChin / kEyeToChinOverHead;
      final inRect = headH / f.srcRect.height;
      expect(inRect, closeTo(kHeadHeightRatio, 0.01));
    });

    test('裁切框的宽高比严格等于画布（人不会被拉扁）', () {
      for (final spec in idPhotoSpecs) {
        // 用**画布像素**比例，不是毫米比例：像素尺寸取整后两者会差千分
        // 之一（二寸 413/579 vs 35/49），而 drawImageRect 认的是前者。
        final canvas = Size(spec.pxW.toDouble(), spec.pxH.toDouble());
        final f = idPhotoFraming(src: src, canvas: canvas, face: face);
        final r = f.srcRect.width / f.srcRect.height;
        expect(r, closeTo(canvas.width / canvas.height, 1e-6),
            reason: spec.label);
      }
    });

    test('人像水平居中', () {
      final f = idPhotoFraming(
        src: src,
        canvas: const Size(295, 413),
        face: face,
      );
      expect(f.srcRect.center.dx, closeTo(face.eyeX, 0.001));
    });

    test('zoom 变大 ⇒ 人更大（裁切框变小）', () {
      final a = idPhotoFraming(
          src: src, canvas: const Size(295, 413), face: face, zoom: 1.0);
      final b = idPhotoFraming(
          src: src, canvas: const Size(295, 413), face: face, zoom: 1.3);
      expect(b.srcRect.height, lessThan(a.srcRect.height));
      // 眼睛仍在 44%，只是框变小了。
      final rel = (face.eyeY - b.srcRect.top) / b.srcRect.height;
      expect(rel, closeTo(kEyeLineRatio, 0.01));
    });

    test('shift 正数 ⇒ 裁切框下移（画面里人往上走）', () {
      final a = idPhotoFraming(
          src: src, canvas: const Size(295, 413), face: face);
      final b = idPhotoFraming(
          src: src, canvas: const Size(295, 413), face: face, shift: 0.1);
      expect(b.srcRect.top, greaterThan(a.srcRect.top));
    });

    test('没有检测到脸时给兜底构图，并标记 detected=false', () {
      final f = idPhotoFraming(src: src, canvas: const Size(295, 413));
      expect(f.detected, isFalse);
      expect(f.srcRect.width, greaterThan(0));
      expect(f.srcRect.width / f.srcRect.height,
          closeTo(295 / 413, 1e-6));
    });

    test('脸的大小离谱（点落错）时退回兜底，而不是照错的裁', () {
      // 眼到下巴只占画面 1%：多半是误检。
      const bad = IdPhotoFace(eyeX: 450, eyeY: 500, chinY: 512);
      final f = idPhotoFraming(
        src: src,
        canvas: const Size(295, 413),
        face: bad,
      );
      expect(f.detected, isFalse);
    });

    test('裁切框越界时钳回图内，且不改变宽高比', () {
      final f = idPhotoFraming(
        src: src,
        canvas: const Size(295, 413),
        face: face,
        shift: 0.2,
      );
      final rect = clampSourceRect(f.srcRect, src);
      expect(rect.left, greaterThanOrEqualTo(-1e-9));
      expect(rect.top, greaterThanOrEqualTo(-1e-9));
      expect(rect.right, lessThanOrEqualTo(src.width + 1e-9));
      expect(rect.bottom, lessThanOrEqualTo(src.height + 1e-9));
      expect(rect.width / rect.height, closeTo(295 / 413, 1e-6));
    });
  });

  group('换底色', () {
    Future<ui.Image> solid(int w, int h, ui.Color c) async {
      final rec = ui.PictureRecorder();
      final canvas = ui.Canvas(rec);
      canvas.drawRect(
        ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        ui.Paint()..color = c,
      );
      final pic = rec.endRecording();
      final img = await pic.toImage(w, h);
      pic.dispose();
      return img;
    }

    Uint8List gridOf(int cls) =>
        Uint8List(SegMask.size * SegMask.size)..fillRange(0, SegMask.size * SegMask.size, cls);

    testWidgets('整张都是背景 ⇒ 输出就是纯底色', (tester) async {
      await tester.runAsync(() async {
        final src = await solid(64, 64, const ui.Color(0xFF00FF00));
        final out = await IdPhotoComposer.compose(
          src: src,
          srcRect: const ui.Rect.fromLTWH(0, 0, 64, 64),
          spec: idPhotoSpecs.first,
          bg: IdPhotoBg.blue,
          segGrid: gridOf(0),
        );
        final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
        final px = data!.buffer.asUint8List();
        final i = ((out.height ~/ 2) * out.width + out.width ~/ 2) * 4;
        expect(px[i], IdPhotoBg.blue.r, reason: 'R');
        expect(px[i + 1], IdPhotoBg.blue.g, reason: 'G');
        expect(px[i + 2], IdPhotoBg.blue.b, reason: 'B');
        expect(out.width, 295);
        expect(out.height, 413);
        src.dispose();
        out.dispose();
      });
    });

    testWidgets('整张都是脸 ⇒ 保留原像素（不换底）', (tester) async {
      await tester.runAsync(() async {
        final src = await solid(64, 64, const ui.Color(0xFF00FF00));
        final out = await IdPhotoComposer.compose(
          src: src,
          srcRect: const ui.Rect.fromLTWH(0, 0, 64, 64),
          spec: idPhotoSpecs.first,
          bg: IdPhotoBg.red,
          segGrid: gridOf(3),
        );
        final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
        final px = data!.buffer.asUint8List();
        final i = ((out.height ~/ 2) * out.width + out.width ~/ 2) * 4;
        expect(px[i + 1], greaterThan(240), reason: '源图的绿要留着');
        expect(px[i], lessThan(20), reason: '不能混进红底');
        src.dispose();
        out.dispose();
      });
    });

    testWidgets('没有掩码时不做抠图，原样裁切', (tester) async {
      await tester.runAsync(() async {
        final src = await solid(64, 64, const ui.Color(0xFF00FF00));
        final out = await IdPhotoComposer.compose(
          src: src,
          srcRect: const ui.Rect.fromLTWH(0, 0, 64, 64),
          spec: idPhotoSpecs.first,
          bg: IdPhotoBg.blue,
        );
        final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
        final px = data!.buffer.asUint8List();
        final i = ((out.height ~/ 2) * out.width + out.width ~/ 2) * 4;
        expect(px[i + 1], greaterThan(240));
        src.dispose();
        out.dispose();
      });
    });

    /// 过渡带里的合成顺序。
    ///
    /// 这条钉的是**颜色**不是 alpha：v1.3.40 真机上描边一圈青蓝、证件照
    /// 放大后 10 个像素宽，alpha 剖面完全正常（平滑地从 1 落到 0），坏在
    /// 把 orig 直接往新底色混——orig 里那 (1-a) 份原背景被原样留下来了。
    ///
    /// 用纯黑 + 纯蓝拼一张源图：黑与白混合三通道相等，蓝漏进来 B 立刻
    /// 高过 R。判据取 B-R 而不是亮度，就是因为亮度对漏色不敏感——当初
    /// 「看起来还行」正是被亮度骗过去的。
    testWidgets('过渡带不许留原背景的色（先扣背景再补新底）', (tester) async {
      await tester.runAsync(() async {
        // 源图只有 64×64、输出 295 宽：放大 4.6 倍，硬边界会被重采样糊成
        // 一条**四五个像素宽**的混色带。这正是真机的情形——4032 宽的原图
        // 缩进证件照裁切框，边缘那几个像素本来就是「黑 · 蓝」的混合体。
        // 掩码那边按 192 格插值，过渡带只有一格多，两套插值不同步，残差
        // 就在这段里冒出来。
        const n = 64;
        final rec = ui.PictureRecorder();
        final canvas = ui.Canvas(rec);
        canvas.drawRect(
          const ui.Rect.fromLTWH(0, 0, 32, 64),
          ui.Paint()..color = const ui.Color(0xFF141414),
        );
        canvas.drawRect(
          const ui.Rect.fromLTWH(32, 0, 32, 64),
          ui.Paint()..color = const ui.Color(0xFF3C5AA0),
        );
        final pic = rec.endRecording();
        final src = await pic.toImage(n, n);
        pic.dispose();

        // 左半前景、右半背景，分界与源图的色彩分界重合。
        final grid = Uint8List(SegMask.size * SegMask.size);
        for (var y = 0; y < SegMask.size; y++) {
          for (var x = 0; x < SegMask.size; x++) {
            grid[y * SegMask.size + x] = x < SegMask.size ~/ 2 ? 3 : 0;
          }
        }

        final out = await IdPhotoComposer.compose(
          src: src,
          srcRect: const ui.Rect.fromLTWH(0, 0, 64, 64),
          spec: idPhotoSpecs.first,
          bg: IdPhotoBg.white,
          segGrid: grid,
        );
        final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
        final px = data!.buffer.asUint8List();

        // 过渡带在**输出像素**尺度上只有一格多宽（192 格 → 295 输出，
        // 一格 1.5 像素），单行取样只能命中一两个像素。所以竖着扫十几行：
        // 边界是竖直的，每行都有同样的过渡，样本才够。
        var edge = 0;
        for (var row = 24; row < out.height - 24; row += 24) {
          for (var x = 0; x < out.width; x++) {
            final i = (row * out.width + x) * 4;
            final rr = px[i], bb = px[i + 2];
            // 30..245 覆盖了整条边：中间调（a 在 0.4–0.7）走加减式，
            // 贴着 a≈0.97 的那两三个像素走颜色反解。两条路都必须把原
            // 背景扣干净——只测中间调会漏掉后者，实测那里修复前是 27。
            if (rr <= 30 || rr >= 245) continue;
            edge++;
            // 12 是这套管线的下限，不是随手定的：orig 的混色系数由图像
            // 重采样决定，a 由掩码插值决定，两套插值核在边缘几个像素里
            // 不同步，残差 = (bg−fg)·(β−a) 靠 a 本身消不掉。实测这个点
            // 修复前 30、修复后 10；要再往下压得让掩码与图像走同一条
            // 重采样路径，那是另一次改动。
            expect((bb - rr).abs(), lessThan(12),
                reason: 'y=$row x=$x 过渡带漏了原背景的蓝: '
                    'rgb($rr,${px[i + 1]},$bb)');
          }
        }
        expect(edge, greaterThan(4), reason: '这段必须有过渡带，否则测的是空集');

        src.dispose();
        out.dispose();
      });
    });
  });
}
