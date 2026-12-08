import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'adjustments.dart';

/// 图像统计：直方图（64 箱 × RGB）、亮度百分位、通道均值。
/// 供「直方图」面板与「自动调整」共用。
class ImageStats {
  final List<double> red;
  final List<double> green;
  final List<double> blue;
  final double mean;
  final double p05;
  final double p95;
  final double rMean;
  final double gMean;
  final double bMean;
  final double meanSaturation;

  const ImageStats({
    required this.red,
    required this.green,
    required this.blue,
    required this.mean,
    required this.p05,
    required this.p95,
    required this.rMean,
    required this.gMean,
    required this.bMean,
    required this.meanSaturation,
  });

  static const empty = ImageStats(
    red: [],
    green: [],
    blue: [],
    mean: 0.5,
    p05: 0.05,
    p95: 0.95,
    rMean: 0.5,
    gMean: 0.5,
    bMean: 0.5,
    meanSaturation: 0.2,
  );

  static Future<ImageStats> compute(ui.Image image, {int step = 4}) async {
    final byteData = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (byteData == null) return empty;
    final Uint8List pixels = byteData.buffer.asUint8List(
      byteData.offsetInBytes,
      byteData.lengthInBytes,
    );
    const bins = 64;
    final r = List<double>.filled(bins, 0);
    final g = List<double>.filled(bins, 0);
    final b = List<double>.filled(bins, 0);
    final luma = List<int>.filled(256, 0);
    double sumR = 0, sumG = 0, sumB = 0, sumL = 0, sumSat = 0;
    int count = 0;

    final total = image.width * image.height;
    final stride = math.max(1, step);
    for (var i = 0; i < total; i += stride) {
      final o = i * 4;
      if (o + 3 >= pixels.length) break;
      final rr = pixels[o] / 255.0;
      final gg = pixels[o + 1] / 255.0;
      final bb = pixels[o + 2] / 255.0;
      final ll = 0.299 * rr + 0.587 * gg + 0.114 * bb;
      r[(rr * (bins - 1)).round()]++;
      g[(gg * (bins - 1)).round()]++;
      b[(bb * (bins - 1)).round()]++;
      luma[(ll * 255).clamp(0, 255).round()]++;
      final mx = math.max(rr, math.max(gg, bb));
      final mn = math.min(rr, math.min(gg, bb));
      sumSat += mx - mn;
      sumR += rr;
      sumG += gg;
      sumB += bb;
      sumL += ll;
      count++;
    }
    if (count == 0) return empty;

    double percentile(double q) {
      final target = count * q;
      int acc = 0;
      for (var i = 0; i < 256; i++) {
        acc += luma[i];
        if (acc >= target) return i / 255.0;
      }
      return 1.0;
    }

    return ImageStats(
      red: r.map((v) => v / count).toList(),
      green: g.map((v) => v / count).toList(),
      blue: b.map((v) => v / count).toList(),
      mean: sumL / count,
      p05: percentile(0.05),
      p95: percentile(0.95),
      rMean: sumR / count,
      gMean: sumG / count,
      bMean: sumB / count,
      meanSaturation: sumSat / count,
    );
  }
}

double _clamp(double v, double lo, double hi) => v.clamp(lo, hi).toDouble();

/// Lightroom 的「自动」：依据亮度分布与通道均值给出一组温和的推荐调整。
Adjustments autoAdjustments(ImageStats s) {
  final ev = _clamp(
    math.log(0.46 / math.max(s.mean, 0.02)) / math.ln2,
    -1.4,
    1.4,
  );
  final range = s.p95 - s.p05;
  final contrast = _clamp((0.70 - range) * 65, -20, 35);
  final highlights = _clamp((0.90 - s.p95) * 220, -40, 18);
  final shadows = _clamp((0.10 - s.p05) * -220, -12, 42);
  final whites = _clamp((0.96 - s.p95) * 100, -12, 18);
  final blacks = _clamp((s.p05 - 0.05) * 120, -14, 18);
  final temperature = _clamp((s.bMean - s.rMean) * 130, -22, 22);
  final tint = _clamp((s.gMean - (s.rMean + s.bMean) / 2) * -140, -18, 18);
  final vibrance = _clamp((0.22 - s.meanSaturation) * 90, 0, 22);

  return Adjustments.zero.withValues({
    'exposure': (ev * 100).round() / 100,
    'contrast': contrast.roundToDouble(),
    'highlights': highlights.roundToDouble(),
    'shadows': shadows.roundToDouble(),
    'whites': whites.roundToDouble(),
    'blacks': blacks.roundToDouble(),
    'temperature': temperature.roundToDouble(),
    'tint': tint.roundToDouble(),
    'vibrance': vibrance.roundToDouble(),
    'clarity': 8,
  });
}
