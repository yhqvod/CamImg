import 'package:flutter/material.dart';

import '../adjust/image_stats.dart';

/// 悬浮在照片上的 RGB 直方图（Lightroom 的「直方图」面板）。
///
/// 它是浮层而不是固定区：编辑时用户可以把它拖到不挡画面的角落。
class HistogramPanel extends StatelessWidget {
  const HistogramPanel({
    super.key,
    required this.stats,
    this.height = defaultHeight,
    this.width = defaultWidth,
  });

  /// 默认尺寸。调用方在夹取拖动位置时也用这两个值算边界。
  static const double defaultWidth = 190;
  static const double defaultHeight = 76;

  final ImageStats stats;
  final double height;
  final double width;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        height: height,
        width: width,
        decoration: BoxDecoration(
          color: const Color(0xE6101013),
          border: Border.all(color: const Color(0x44FFFFFF), width: 0.6),
          borderRadius: BorderRadius.circular(8),
          // 浮在照片上要有厚度感，否则深色照片上完全看不出边界。
          boxShadow: const [
            BoxShadow(color: Color(0x66000000), blurRadius: 10, spreadRadius: 0),
          ],
        ),
        padding: const EdgeInsets.all(6),
        child: CustomPaint(
          painter: _HistogramPainter(stats),
          child: const SizedBox.expand(),
        ),
      ),
    );
  }
}

class _HistogramPainter extends CustomPainter {
  const _HistogramPainter(this.stats);
  final ImageStats stats;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    final grid = Paint()
      ..color = const Color(0x22FFFFFF)
      ..strokeWidth = 0.6;
    for (var i = 1; i < 4; i++) {
      final x = w * i / 4;
      canvas.drawLine(Offset(x, 0), Offset(x, h), grid);
    }
    canvas.drawLine(Offset(0, h / 2), Offset(w, h / 2), grid);

    if (stats.red.isEmpty) return;

    void drawChannel(List<double> bins, Color color) {
      if (bins.isEmpty) return;
      // 用最大值归一化，避免低频峰把整体压平
      var peak = 0.0;
      for (final v in bins) {
        if (v > peak) peak = v;
      }
      if (peak <= 0) return;
      final path = Path()..moveTo(0, h);
      for (var i = 0; i < bins.length; i++) {
        final x = i / (bins.length - 1) * w;
        final y = h - (bins[i] / peak) * h * 0.92;
        path.lineTo(x, y);
      }
      path.lineTo(w, h);
      path.close();
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..blendMode = BlendMode.plus
          ..style = PaintingStyle.fill,
      );
    }

    drawChannel(stats.red, const Color(0x88E8504B));
    drawChannel(stats.green, const Color(0x8855C86A));
    drawChannel(stats.blue, const Color(0x884A86F0));
  }

  @override
  bool shouldRepaint(covariant _HistogramPainter old) => old.stats != stats;
}
