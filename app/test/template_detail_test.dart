import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camimg/frame/brand_marks.dart';
import 'package:camimg/frame/builtin_templates.dart';
import 'package:camimg/frame/frame_renderer.dart';
import 'package:camimg/frame/frame_template.dart';
import 'package:camimg/raw/exif_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 细节与鲁棒性验收台。
///
/// [template_preview_test.dart] 只能证明「结构不同」——它把每套模板缩到 620px
/// 格子里看。但模板里有一大批 `0.0006 * 短边` 级别的发丝线、`1.6‰` 的撕线、
/// 半透明胶带、投影，这些东西在 620px 里是「有」还是「糊成一片」看不出来，
/// 到了导出尺寸（原图短边 2000px+）才知道守不守得住。
///
/// 所以这里有两条互不重叠的验收：
///
/// 1. **导出尺度 1:1 裁剪**（`/tmp/camimg_detail/zoom_*.png`）：按 3000×2000
///    的照片合成，再从成品里裁一块 1:1 的像素下来（不缩放）。看到的每一个像素
///    都是导出文件里真实的样子。
/// 2. **极端照片**（`/tmp/camimg_detail/photos.png`）：纯白 / 纯黑 / 黑白 /
///    高噪四张，看模板会不会崩——尤其是「底色取自照片」那套，一张黑白照片
///    会不会直接退化成一块灰卡纸。
void main() {
  const outDir = '/tmp/camimg_detail';

  Future<void> loadFonts() async {
    Future<bool> load(String family, String path) async {
      final file = File(path);
      if (!file.existsSync()) return false;
      final bytes = await file.readAsBytes();
      try {
        final loader = FontLoader(family)
          ..addFont(Future.value(ByteData.view(bytes.buffer)));
        await loader.load();
        return true;
      } catch (_) {
        return false;
      }
    }

    await load('PreviewSans', '/Library/Fonts/Arial Unicode.ttf');
    if (!await load(
        'PreviewSerif', '/System/Library/Fonts/Supplemental/Songti.ttc')) {
      await load(
          'PreviewSerif', '/System/Library/Fonts/Supplemental/Georgia.ttf');
    }
    await load('PreviewMono',
        '/System/Library/Fonts/Supplemental/Courier New.ttf');
    FrameCompositor.fontFamilyOverride = {
      FrameFont.sans: 'PreviewSans',
      FrameFont.serif: 'PreviewSerif',
      FrameFont.mono: 'PreviewMono',
      FrameFont.brand: 'PreviewSans',
    };
  }

  FrameVars vars() => FrameVars.fromExif(
        const ExifData(
          make: 'SONY',
          model: 'ILCE-7M4',
          lens: 'FE 24-70mm F2.8 GM II',
          dateTimeOriginal: '2026:11:15 17:42:08',
          exposureTime: 0.004,
          fNumber: 2.8,
          focalLength: 35,
          iso: 400,
        ),
        fileName: 'DSC05442.ARW',
        author: 'Evan Yang',
        custom: '深圳 · 大鹏半岛',
      );

  /// 导出尺度的样片：短边 2000px，等价于「24MP 原图加完留白」的常见档位。
  Future<ui.Image> exportSample(int w, int h) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final rect = Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble());
    canvas.drawRect(
      rect,
      Paint()
        ..shader = ui.Gradient.linear(
          Offset(0, 0),
          Offset(0, h.toDouble()),
          [const Color(0xFF1B3A5B), const Color(0xFFE8823C)],
        ),
    );
    canvas.drawCircle(Offset(w * 0.68, h * 0.62), math.min(w, h) * 0.09,
        Paint()..color = const Color(0xFFFFD9A0));
    final ridge = Path()
      ..moveTo(0, h.toDouble())
      ..lineTo(0, h * 0.78)
      ..lineTo(w * 0.22, h * 0.64)
      ..lineTo(w * 0.44, h * 0.80)
      ..lineTo(w * 0.62, h * 0.60)
      ..lineTo(w * 0.82, h * 0.76)
      ..lineTo(w.toDouble(), h * 0.70)
      ..lineTo(w.toDouble(), h.toDouble())
      ..close();
    canvas.drawPath(ridge, Paint()..color = const Color(0xFF23282E));
    final water = Path()
      ..moveTo(0, h * 0.86)
      ..lineTo(w.toDouble(), h * 0.83)
      ..lineTo(w.toDouble(), h.toDouble())
      ..lineTo(0, h.toDouble())
      ..close();
    canvas.drawPath(water, Paint()..color = const Color(0xFF3E4A52));
    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    picture.dispose();
    return image;
  }

  /// 极端照片。四张各有各的杀伤力：
  /// - 纯白：高调剪辑最常见的底，取色会直接变成灰。
  /// - 纯黑：夜景 / 压暗到底。
  /// - 黑白：把彩色照片转黑白是摄影师的日常，色相没了。
  /// - 高噪：ISO 12800 的颗粒，缩略图算法的平均色会被极值带偏。
  Future<ui.Image> plain(int w, int h, Color color, {bool noise = false}) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
        Paint()..color = color);
    if (noise) {
      final rnd = math.Random(7);
      final paint = Paint();
      for (var i = 0; i < 20000; i++) {
        final v = rnd.nextInt(256);
        paint.color = Color.fromARGB(255, v, v, v);
        canvas.drawCircle(
          Offset(rnd.nextDouble() * w, rnd.nextDouble() * h),
          1.5 + rnd.nextDouble() * 2,
          paint,
        );
      }
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    picture.dispose();
    return image;
  }

  testWidgets('导出尺度 1:1 细节', (tester) async {
    await tester.runAsync(() async {
      await loadFonts();
      Directory(outDir).createSync(recursive: true);
      for (final f in Directory(outDir).listSync()) {
        if (f is File) f.deleteSync();
      }

      // 横构图 3000×2000：留白按短边 2000 算，成品宽约 3100，1:1 输出。
      final photo = await exportSample(3000, 2000);
      final layout = FrameCompositor.layoutFor(photo, BuiltinFrames.all.first);

      // 每套只裁「它最拿手的那一小块」，1:1 不缩放。
      // 裁剪框用成品归一化坐标，缩略图看不出问题的地方正是这里。
      const crops = <String, Rect>{
        // 撕线 + 两端缺口 + 抖动条码
        'ticket_stub': Rect.fromLTRB(0.55, 0.70, 0.98, 0.90),
        // 朱红印章 + 竖排标题 + 竖撕线
        'retro_ticket': Rect.fromLTRB(0.60, 0.55, 1.00, 0.85),
        // 上下两排齿孔 + 金色小字
        'cinema_stub': Rect.fromLTRB(0.02, 0.04, 0.55, 0.20),
        // 双排齿孔 + 片边字
        'film_sprocket': Rect.fromLTRB(0.00, 0.00, 0.55, 0.16),
        // 三层画框剖面（亮线 / 宽木带 / 金线）
        'wood_frame': Rect.fromLTRB(0.00, 0.30, 0.22, 0.62),
        // 墙签卡片：发丝边 + 投影
        'gallery_tag': Rect.fromLTRB(0.02, 0.66, 0.55, 0.88),
        // 半透明胶带 + 歪斜手写日期
        'album_print': Rect.fromLTRB(0.00, 0.02, 0.55, 0.26),
        // 票头反白字 + 底部三栏表格（第六十七轮）
        'scenic_ticket': Rect.fromLTRB(0.02, 0.0, 0.98, 0.16),
        // 一排打孔 + 巨大编号
        'coupon_ticket': Rect.fromLTRB(0.02, 0.70, 0.98, 0.92),
        // 起终点线路：圆点 + 虚线 + 两端地名
        'waybill': Rect.fromLTRB(0.02, 0.62, 0.98, 0.88),
        // 满宽抖动条码 + 衬布内缘
        'linen_pass': Rect.fromLTRB(0.02, 0.66, 0.98, 0.90),
        // 四边齿的边角：齿是不是半圆、有没有被裁歪
        'stamp_ticket': Rect.fromLTRB(0.00, 0.60, 0.40, 0.86),
      };

      for (final entry in crops.entries) {
        final tpl =
            BuiltinFrames.all.firstWhere((t) => t.id == entry.key);
        final image = await FrameCompositor.compose(
          photo: photo,
          template: tpl,
          vars: vars(),
        );
        // 先给一张全览：局部放大能看出「有没有糊」，但看不出「构图对不对」。
        await _writeScaled(image, 760, 'full_${entry.key}');
        await _writeCrop(image, entry.value, 'zoom_${entry.key}');
        image.dispose();
      }

      // 顺手把成品尺寸打出来：8192 上限有没有顶到，决定要不要担心缩放。
      final wide = await FrameCompositor.compose(
        photo: photo,
        template: BuiltinFrames.all.first,
        vars: vars(),
      );
      // ignore: avoid_print
      print('成品 ${wide.width}×${wide.height} '
          'outputScale=${layout.outputScale} '
          '短边=${layout.shortSide}');
      wide.dispose();
      photo.dispose();
      FrameCompositor.fontFamilyOverride = null;
    });
  });

  testWidgets('极端照片', (tester) async {
    await tester.runAsync(() async {
      await loadFonts();
      Directory(outDir).createSync(recursive: true);

      final photos = <String, ui.Image>{
        '纯白': await plain(900, 600, const Color(0xFFFFFFFF)),
        '纯黑': await plain(900, 600, const Color(0xFF0B0B0C)),
        '黑白': await plain(900, 600, const Color(0xFF9A9A9A)),
        '高噪': await plain(900, 600, const Color(0xFF5A5A5A), noise: true),
      };
      // 只看依赖照片内容的三套：取色 / 压在照片上 / 白纸压白纸。
      final ids = ['duotone_band', 'timestamp', 'gallery_tag', 'polaroid'];
      final tpls = [
        for (final id in ids) BuiltinFrames.all.firstWhere((t) => t.id == id)
      ];

      const cellW = 460.0;
      const cellH = 400.0;
      const labelH = 30.0;
      final sheetW = cellW * tpls.length;
      final sheetH = (cellH + labelH) * photos.length;

      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.drawRect(Rect.fromLTWH(0, 0, sheetW, sheetH),
          Paint()..color = const Color(0xFF9C9C9C));

      var row = 0;
      for (final photo in photos.entries) {
        for (var c = 0; c < tpls.length; c++) {
          final image = await FrameCompositor.compose(
            photo: photo.value,
            template: tpls[c],
            vars: vars(),
          );
          final k = math.min(
              (cellW - 24) / image.width, (cellH - 24) / image.height);
          final w = image.width * k;
          final h = image.height * k;
          final dst = Rect.fromLTWH(
            c * cellW + (cellW - w) / 2,
            row * (cellH + labelH) + labelH + (cellH - h) / 2,
            w,
            h,
          );
          canvas.drawImageRect(
            image,
            Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
            dst,
            Paint()..filterQuality = ui.FilterQuality.high,
          );
          image.dispose();

          if (c == 0) {
            _label(canvas, photo.key, Offset(c * cellW + 12, row * (cellH + labelH) + 6));
          }
          _label(canvas, tpls[c].id,
              Offset(c * cellW + 12, row * (cellH + labelH) + 6 + 14),
              small: true);
        }
        row++;
      }

      final picture = recorder.endRecording();
      final sheet = await picture.toImage(sheetW.round(), sheetH.round());
      picture.dispose();
      final png = await sheet.toByteData(format: ui.ImageByteFormat.png);
      sheet.dispose();
      File('$outDir/photos.png').writeAsBytesSync(png!.buffer.asUint8List());

      for (final p in photos.values) {
        p.dispose();
      }
      FrameCompositor.fontFamilyOverride = null;
    });
  });
}

void _label(Canvas canvas, String text, Offset at, {bool small = false}) {
  final tp = TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontFamily: 'PreviewMono',
        fontSize: small ? 12 : 18,
        color: const Color(0xFF1A1A1A),
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  tp.paint(canvas, at);
}

/// 整幅缩到指定宽度，用来看构图与比例。
Future<void> _writeScaled(ui.Image image, double targetW, String name) async {
  final k = targetW / image.width;
  final w = targetW.round();
  final h = (image.height * k).round();
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawImageRect(
    image,
    Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    Paint()..filterQuality = ui.FilterQuality.high,
  );
  final picture = recorder.endRecording();
  final scaled = await picture.toImage(w, h);
  picture.dispose();
  final png = await scaled.toByteData(format: ui.ImageByteFormat.png);
  scaled.dispose();
  File('/tmp/camimg_detail/$name.png')
      .writeAsBytesSync(png!.buffer.asUint8List());
}

/// 从成品里 1:1 裁一块出来（不缩放，导出文件的真实像素）。
Future<void> _writeCrop(ui.Image image, Rect norm, String name) async {
  final src = Rect.fromLTRB(
    norm.left * image.width,
    norm.top * image.height,
    norm.right * image.width,
    norm.bottom * image.height,
  );
  // 上限 1000px，太长看不清；1:1 就是 1:1，不做任何插值。
  const maxEdge = 1000.0;
  final k = math.min(1.0, maxEdge / math.max(src.width, src.height));
  final w = (src.width * k).round();
  final h = (src.height * k).round();

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawImageRect(image, src, Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      Paint()..filterQuality = ui.FilterQuality.high);
  final picture = recorder.endRecording();
  final crop = await picture.toImage(w, h);
  picture.dispose();
  final png = await crop.toByteData(format: ui.ImageByteFormat.png);
  crop.dispose();
  File('/tmp/camimg_detail/$name.png')
      .writeAsBytesSync(png!.buffer.asUint8List());
}
