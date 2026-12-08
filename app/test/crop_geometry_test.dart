import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camimg/adjust/crop.dart';
import 'package:flutter_test/flutter_test.dart';

/// 上红下蓝 + 中间白线，右上角一块绿色方块。
/// 红蓝判上下颠倒，绿块位置判旋转方向与镜像。
Future<ui.Image> _sample() async {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.drawRect(const ui.Rect.fromLTWH(0, 0, 400, 200),
      ui.Paint()..color = const ui.Color(0xFFFF0000));
  c.drawRect(const ui.Rect.fromLTWH(0, 200, 400, 200),
      ui.Paint()..color = const ui.Color(0xFF0000FF));
  c.drawRect(const ui.Rect.fromLTWH(0, 196, 400, 8),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF));
  c.drawRect(const ui.Rect.fromLTWH(300, 20, 100, 100),
      ui.Paint()..color = const ui.Color(0xFF00FF00));
  return rec.endRecording().toImage(400, 400);
}

/// 横纵渐变：每一列颜色都不同，既能查出「夹取拉平」，也不怕重采样误差。
Future<ui.Image> _gradient(int w, int h) {
  final px = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final i = (y * w + x) * 4;
      px[i] = (x * 255 ~/ (w - 1));
      px[i + 1] = (y * 255 ~/ (h - 1));
      px[i + 2] = 128;
      px[i + 3] = 255;
    }
  }
  final c = Completer<ui.Image>();
  ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888, c.complete);
  return c.future;
}

/// 120×80 横图，四象限四色：左上红 / 右上绿 / 左下蓝 / 右下品红。
/// 四色互不相同，任何旋转/镜像/错位都能从四角排布直接读出来。
Future<ui.Image> _quad() async {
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

  String at(double fx, double fy) {
    final x = (w * fx).clamp(0, w - 1).toInt();
    final y = (h * fy).clamp(0, h - 1).toInt();
    final i = (y * w + x) * 4;
    final r = d[i], g = d[i + 1], b = d[i + 2];
    if (r > 180 && g > 180 && b > 180) return '白';
    if (g > 140 && r < 120 && b < 120) return '绿';
    if (r > 140 && b > 140 && g < 120) return '品';
    if (r > 120 && r > b) return '红';
    if (b > 120 && b > r) return '蓝';
    return '?';
  }

  (double, double)? greenCenter() {
    var sx = 0.0, sy = 0.0, n = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        if (d[i + 1] > 140 && d[i] < 120 && d[i + 2] < 120) {
          sx += x;
          sy += y;
          n++;
        }
      }
    }
    return n == 0 ? null : (sx / n / w, sy / n / h);
  }

  /// 右侧是否被夹取成条纹：连续完全相同的列的最大长度。
  int maxRepeatedRun() {
    var best = 0, run = 0;
    String? prev;
    for (var x = 0; x < w; x++) {
      final sb = StringBuffer();
      for (final fy in [0.2, 0.5, 0.8]) {
        final i = ((h * fy).toInt() * w + x) * 4;
        sb.write('${d[i]},${d[i + 1]},${d[i + 2]};');
      }
      final s = sb.toString();
      if (prev != null && s == prev) {
        run++;
        if (run > best) best = run;
      } else {
        run = 0;
      }
      prev = s;
    }
    return best;
  }
}

Future<_Px> _run(ui.Image src, CropSpec spec, {double maxDim = 1600}) async {
  final im = await CropRenderer.apply(src, spec, maxDim: maxDim);
  final d = (await im.toByteData(format: ui.ImageByteFormat.rawRgba))!
      .buffer
      .asUint8List();
  return _Px(d, im.width, im.height);
}

/// 四角配色，顺序：左上 右上 左下 右下。
String _layout(_Px p) =>
    '${p.at(0.25, 0.25)}${p.at(0.75, 0.25)}${p.at(0.25, 0.75)}${p.at(0.75, 0.75)}';

/// 把一张图整体顺时针转 90°（canvas 原语，作为「屏幕上再转一次」的参照）。
Future<ui.Image> _rot90(ui.Image src) {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.translate(src.height / 2, src.width / 2);
  c.rotate(math.pi / 2);
  c.drawImage(src, ui.Offset(-src.width / 2, -src.height / 2), ui.Paint());
  return rec.endRecording().toImage(src.height, src.width);
}

/// 把一张图整体左右镜像。
Future<ui.Image> _mirrorH(ui.Image src) {
  final rec = ui.PictureRecorder();
  final c = ui.Canvas(rec);
  c.translate(src.width / 2, src.height / 2);
  c.scale(-1, 1);
  c.drawImage(src, ui.Offset(-src.width / 2, -src.height / 2), ui.Paint());
  return rec.endRecording().toImage(src.width, src.height);
}

Future<double> _diff(ui.Image a, ui.Image b) async {
  if (a.width != b.width || a.height != b.height) return 999;
  final da = (await a.toByteData(format: ui.ImageByteFormat.rawRgba))!
      .buffer
      .asUint8List();
  final db = (await b.toByteData(format: ui.ImageByteFormat.rawRgba))!
      .buffer
      .asUint8List();
  var sum = 0;
  for (var i = 0; i < da.length; i += 4) {
    sum += (da[i] - db[i]).abs() +
        (da[i + 1] - db[i + 1]).abs() +
        (da[i + 2] - db[i + 2]).abs();
  }
  return sum / (a.width * a.height * 3);
}

void main() {
  test('透视不上下颠倒，且梯形盖住取景框不露白', () async {
    final src = await _sample();
    for (final pv in [40.0, -40.0]) {
      final p = await _run(src, CropSpec(perspectiveV: pv));
      expect(p.at(0.5, 0.08), '红', reason: 'pv=$pv 顶部应为红色内容');
      expect(p.at(0.5, 0.92), '蓝', reason: 'pv=$pv 底部应为蓝色内容');
    }
  });

  test('角度正值为顺时针', () async {
    final src = await _sample();
    final cw = (await _run(src, const CropSpec(angle: 15))).greenCenter()!;
    final ccw = (await _run(src, const CropSpec(angle: -15))).greenCenter()!;
    // 右上角的绿块顺时针转后应该更靠下、更靠右
    expect(cw.$2, greaterThan(ccw.$2));
    expect(cw.$1, greaterThan(ccw.$1));
  });

  test('90° 旋转与水平翻转方向', () async {
    final src = await _sample();
    final r = (await _run(src, const CropSpec(quarterTurns: 1, angle: 0.01)))
        .greenCenter()!;
    // 右上角顺时针转 90° 落到右下角
    expect(r.$1, greaterThan(0.5));
    expect(r.$2, greaterThan(0.5));

    final f = (await _run(src, const CropSpec(flipH: true, angle: 0.01)))
        .greenCenter()!;
    expect(f.$1, lessThan(0.5));
  });

  test('翻转作用在屏幕上，不被 90° 旋转带偏', () async {
    final src = await _quad();
    // 原图：红 绿 / 蓝 品。顺时针 90° 后红从左上转到右上。
    expect(_layout(await _run(src, const CropSpec(quarterTurns: 1))), '蓝红品绿');
    // 旋转后按「水平翻转」必须左右互换（而不是上下互换——那是图像坐标系的翻）
    expect(
      _layout(await _run(src, const CropSpec(quarterTurns: 1, flipH: true))),
      '红蓝绿品',
    );
    // 旋转后按「垂直翻转」必须上下互换
    expect(
      _layout(await _run(src, const CropSpec(quarterTurns: 1, flipV: true))),
      '品绿蓝红',
    );
    // 翻转状态下再按「右转」，等价于「先右转再翻转」，不能跳变
    expect(
      _layout(await _run(src, const CropSpec(quarterTurns: 2, flipH: true))),
      _layout(await _run(src, const CropSpec(flipH: true, quarterTurns: 2))),
    );
  });

  test('旋转 / 翻转按钮作用在屏幕上，不是图像坐标系', () async {
    final src = await _quad();
    const states = <CropSpec>[
      CropSpec(),
      CropSpec(quarterTurns: 1),
      CropSpec(quarterTurns: 1, flipH: true),
      CropSpec(quarterTurns: 2, flipV: true),
      CropSpec(quarterTurns: 3, flipH: true),
      CropSpec(flipV: true),
    ];
    for (final s in states) {
      final base = await CropRenderer.apply(src, s);
      // 按「右转」后的结果，必须等于把当前画面整体再顺时针转 90°
      final wantRot = await _rot90(base);
      final gotRot = await CropRenderer.apply(src, s.rotatedCw());
      expect(await _diff(wantRot, gotRot), lessThan(8),
          reason: 'turns=${s.quarterTurns} flipH=${s.flipH} flipV=${s.flipV} 右转');

      // 按「水平翻转」后，必须等于把当前画面整体左右镜像
      final wantFlip = await _mirrorH(base);
      final gotFlip = await CropRenderer.apply(src, s.flippedH());
      expect(await _diff(wantFlip, gotFlip), lessThan(8),
          reason: 'turns=${s.quarterTurns} flipH=${s.flipH} flipV=${s.flipV} 水平翻转');

      // 再按一次「左转」应该回到原样
      final back = await CropRenderer.apply(src, s.rotatedCw().rotatedCcw());
      expect(await _diff(base, back), lessThan(8),
          reason: 'turns=${s.quarterTurns} flipH=${s.flipH} flipV=${s.flipV} 右转+左转复原');
    }
  });

  test('裁剪框在几何路径下裁的是同一块（不被居中、不被压扁）', () async {
    final src = await _quad();
    // 不带动画时走 canvas 原语路径；加 0.02° 走烘焙 + 着色器路径
    const specs = <CropSpec>[
      CropSpec(rect: ui.Rect.fromLTWH(0, 0, 0.5, 1)),
      CropSpec(rect: ui.Rect.fromLTWH(0.5, 0, 0.5, 1)),
      CropSpec(rect: ui.Rect.fromLTWH(0, 0, 1, 0.5)),
      CropSpec(rect: ui.Rect.fromLTWH(0, 0.5, 1, 0.5)),
      CropSpec(rect: ui.Rect.fromLTWH(0, 0, 0.5, 0.5)),
      CropSpec(rect: ui.Rect.fromLTWH(0, 0, 1, 0.5), quarterTurns: 1),
    ];
    for (final s in specs) {
      final plain = _layout(await _run(src, s));
      final geo = _layout(
        await _run(src, s.copyWith(angle: 0.02)),
      );
      expect(geo, plain, reason: 'rect=${s.rect} turns=${s.quarterTurns}');
    }
    // 再钉死具体内容，防止两条路径一起错
    expect(_layout(await _run(src, specs[0])), '红红蓝蓝'); // 左半：只有左侧两色
    expect(_layout(await _run(src, specs[2])), '红绿红绿'); // 上半：只有上侧两色
    expect(_layout(await _run(src, specs[3])), '蓝品蓝品'); // 下半
    expect(_layout(await _run(src, specs[4])), '红红红红'); // 左上角
    expect(_layout(await _run(src, specs[5])), '蓝红蓝红'); // 转 90° 后裁上半
  });

  test('透视 + 裁剪组合：仍只出取景框里的内容', () async {
    final src = await _quad();
    final p = await _run(
      src,
      const CropSpec(rect: ui.Rect.fromLTWH(0, 0, 0.5, 1), perspectiveV: 40),
    );
    expect(_layout(p), '红红蓝蓝');
  });

  test('输出与烘焙尺寸无关（无越界、无整体缩放偏移）', () async {
    final src = await _gradient(900, 600);
    const spec = CropSpec(angle: 12, perspectiveV: 30);
    final small = await _run(src, spec, maxDim: 300);
    final big = await _run(src, spec, maxDim: 900);

    expect(small.maxRepeatedRun(), lessThan(4));
    expect(big.maxRepeatedRun(), lessThan(12));

    // 大图缩到小图尺寸后应基本一致（阈值留给重采样误差）
    final rec = ui.PictureRecorder();
    ui.Canvas(rec).drawImageRect(
      await CropRenderer.apply(src, spec, maxDim: 900),
      ui.Rect.fromLTWH(0, 0, big.w.toDouble(), big.h.toDouble()),
      ui.Rect.fromLTWH(0, 0, small.w.toDouble(), small.h.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final scaled = await rec.endRecording().toImage(small.w, small.h);
    final sd = (await scaled.toByteData(format: ui.ImageByteFormat.rawRgba))!
        .buffer
        .asUint8List();
    var diff = 0.0;
    for (var i = 0; i < sd.length; i += 4) {
      for (var k = 0; k < 3; k++) {
        diff += (sd[i + k] - small.d[i + k]).abs();
      }
    }
    final meanDiff = diff / (small.w * small.h * 3);
    // ignore: avoid_print
    print('两尺度平均像素差 = ${meanDiff.toStringAsFixed(2)}');
    expect(meanDiff, lessThan(6));
  });
}
