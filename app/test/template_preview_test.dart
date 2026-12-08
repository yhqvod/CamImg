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

/// 模板对照图。
///
/// 这是**唯一**能一眼看出「这套模板是不是只换了个颜色」的手段：
/// 把全部模板按同一张样片渲成一张联系表（contact sheet），横竖各一张。
/// 跑完看 `/tmp/camimg_preview/portrait.png` 与 `landscape.png`。
///
/// 字体必须换成系统真字体：`flutter_test` 默认只有 Ahem（每个字符都是方块），
/// 摆得对不对能看出来，好不好看完全看不出来。
void main() {
  const outDir = '/tmp/camimg_preview';

  Future<bool> loadFont(String family, String path) async {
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

  /// 样片：天空渐变 + 落日 + 山脊，横竖两种构图。
  /// 用真实感的画面而不是纯色，是因为留白与照片的明暗关系会影响观感。
  Future<ui.Image> sample(int w, int h) async {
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

  testWidgets('模板对照图', (tester) async {
    await tester.runAsync(() async {
      await loadFont('PreviewSans', '/Library/Fonts/Arial Unicode.ttf');
      // 衬线优先用宋体：它同时有拉丁与中文，模板里的中文署名才不是豆腐块。
      // 宋体是 .ttc 合订本，装不上就退回 Georgia（只有拉丁）。
      if (!await loadFont(
          'PreviewSerif', '/System/Library/Fonts/Supplemental/Songti.ttc')) {
        await loadFont(
            'PreviewSerif', '/System/Library/Fonts/Supplemental/Georgia.ttf');
      }
      await loadFont('PreviewMono',
          '/System/Library/Fonts/Supplemental/Courier New.ttf');
      FrameCompositor.fontFamilyOverride = {
        FrameFont.sans: 'PreviewSans',
        FrameFont.serif: 'PreviewSerif',
        FrameFont.mono: 'PreviewMono',
        FrameFont.brand: 'PreviewSans',
      };

      Directory(outDir).createSync(recursive: true);
      // 换图时旧图先删掉，避免看到上一轮的残留以为改好了。
      for (final f in Directory(outDir).listSync()) {
        if (f is File) f.deleteSync();
      }

      final portrait = await sample(1000, 1500);
      final landscape = await sample(1500, 1000);

      // 分页输出：一页 6 套，每套一张图。格子必须够大——缩到 400px 宽时
      // 0.012 的小字只剩 4px，什么也看不出来。
      const perSheet = 6;
      for (final entry in [('p', portrait), ('l', landscape)]) {
        for (var i = 0; i < BuiltinFrames.all.length; i += perSheet) {
          await _sheet(
            tester,
            name: '${entry.$1}${i ~/ perSheet + 1}',
            photo: entry.$2,
            vars: vars(),
            from: i,
            count: perSheet,
          );
        }
      }

      portrait.dispose();
      landscape.dispose();
      FrameCompositor.fontFamilyOverride = null;
    });
  });
}

/// 一张联系表：3 列，每格一套模板。
Future<void> _sheet(
  WidgetTester tester, {
  required String name,
  required ui.Image photo,
  required FrameVars vars,
  int from = 0,
  int count = 6,
}) async {
  const cols = 3;
  const cellW = 620.0;
  const imgH = 700.0;
  const labelH = 28.0;
  final templates = BuiltinFrames.all
      .skip(from)
      .take(count)
      .toList(growable: false);
  final rows = (templates.length / cols).ceil();
  final sheetW = cols * cellW;
  final sheetH = rows * (imgH + labelH);

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(Rect.fromLTWH(0, 0, sheetW, sheetH),
      Paint()..color = const Color(0xFFF2F2F0));

  for (var i = 0; i < templates.length; i++) {
    final t = templates[i];
    final image = await FrameCompositor.compose(
      photo: photo,
      template: t,
      vars: vars,
    );
    final col = i % cols;
    final row = i ~/ cols;
    final cellX = col * cellW;
    final cellY = row * (imgH + labelH);

    // 等比缩进格子里。
    final k = math.min((cellW - 24) / image.width, (imgH - 20) / image.height);
    final w = image.width * k;
    final h = image.height * k;
    final dst = Rect.fromLTWH(
      cellX + (cellW - w) / 2,
      cellY + labelH + (imgH - 20 - h) / 2,
      w,
      h,
    );
    canvas.drawRect(dst.inflate(3), Paint()..color = const Color(0xFFDDDDD9));
    canvas.drawImageRect(
      image,
      Rect.fromLTWH(0, 0, image.width.toDouble(), image.height.toDouble()),
      dst,
      Paint()..filterQuality = ui.FilterQuality.high,
    );
    image.dispose();

    final tp = TextPainter(
      text: TextSpan(
        text: '${t.id}  ${t.category.key}',
        style: const TextStyle(
          fontFamily: 'PreviewMono',
          fontSize: 18,
          color: Color(0xFF333333),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(cellX + 14, cellY + 4));
  }

  final picture = recorder.endRecording();
  final sheet = await picture.toImage(sheetW.round(), sheetH.round());
  picture.dispose();
  final png = await sheet.toByteData(format: ui.ImageByteFormat.png);
  sheet.dispose();
  File('/tmp/camimg_preview/$name.png')
      .writeAsBytesSync(png!.buffer.asUint8List());
}
