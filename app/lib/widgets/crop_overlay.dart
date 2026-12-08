import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../adjust/crop.dart';

/// 可拖动的裁剪取景框。
///
/// 以前这里是一层 `IgnorePointer` 的纯装饰网格：框只能靠面板里的四个
/// 边距滑杆挪，手指在画面上怎么拖都没反应——用户的原话是「裁剪的时候
/// 居然不能拖动图片到想要的位置」。
///
/// 现在「拖动图片 ↔ 拖动取景框」是同一件事：手指在框内拖，框随之平移
/// （画面内容相对不动，构图就跟着动了）；捏住角或边则改框的大小，锁了
/// 比例时按比例缩。所有计算都走 [CropGeometry]，和纯函数共用一套边界。
class CropOverlay extends StatefulWidget {
  const CropOverlay({
    super.key,
    required this.rect,
    required this.imageAspect,
    required this.aspect,
    required this.onChanged,
    required this.onCommit,
    this.isPinching,
    this.showGrid = true,
  });

  /// 归一化裁剪框（相对旋转后的画面）。
  final ui.Rect rect;

  /// 画面宽高比（旋转之后），用来把归一化坐标映射到屏幕像素。
  final double imageAspect;

  /// 锁定的宽高比（归一化坐标系里的 w/h）；null = 自由裁剪。
  final double? aspect;

  final ValueChanged<ui.Rect> onChanged;

  /// 松手时提交一条历史记录。
  final VoidCallback onCommit;

  /// 双指缩放中：此时不接管拖动，否则缩放会顺带把框拖走。
  final bool Function()? isPinching;

  /// 三分构图线。
  final bool showGrid;

  @override
  State<CropOverlay> createState() => _CropOverlayState();
}

class _CropOverlayState extends State<CropOverlay> {
  CropHandle _handle = CropHandle.none;

  /// 画面在控件里的实际矩形（contain 之后）。
  ui.Rect _imageRect(Size size) {
    final ar = widget.imageAspect <= 0 ? 1.0 : widget.imageAspect;
    final boxAr = size.width / size.height;
    double w, h;
    if (ar > boxAr) {
      w = size.width;
      h = w / ar;
    } else {
      h = size.height;
      w = h * ar;
    }
    return ui.Rect.fromLTWH((size.width - w) / 2, (size.height - h) / 2, w, h);
  }

  ui.Rect _pixelRect(ui.Rect img) => ui.Rect.fromLTRB(
        img.left + widget.rect.left * img.width,
        img.top + widget.rect.top * img.height,
        img.left + widget.rect.right * img.width,
        img.top + widget.rect.bottom * img.height,
      );

  void _start(Offset local, ui.Rect img) {
    _handle = CropGeometry.hitTest(
      pixelRect: _pixelRect(img),
      point: local,
    );
  }

  void _update(Offset delta, ui.Rect img) {
    if (_handle == CropHandle.none) return;
    if (widget.isPinching?.call() ?? false) return;
    if (img.width <= 0 || img.height <= 0) return;
    final nd = Offset(delta.dx / img.width, delta.dy / img.height);
    final next = _handle == CropHandle.move
        ? CropGeometry.move(widget.rect, nd)
        : CropGeometry.resize(
            rect: widget.rect,
            handle: _handle,
            delta: nd,
            aspect: widget.aspect,
          );
    if (next != widget.rect) widget.onChanged(next);
  }

  void _end() {
    if (_handle != CropHandle.none) widget.onCommit();
    _handle = CropHandle.none;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        final size = Size(c.maxWidth, c.maxHeight);
        final img = _imageRect(size);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) => _start(d.localPosition, img),
          onPanUpdate: (d) => _update(d.delta, img),
          onPanEnd: (_) => _end(),
          onPanCancel: () => _handle = CropHandle.none,
          child: CustomPaint(
            painter: _CropFramePainter(
              imageRect: img,
              cropRect: _pixelRect(img),
              showGrid: widget.showGrid,
              active: _handle != CropHandle.none && _handle != CropHandle.move,
            ),
            child: const SizedBox.expand(),
          ),
        );
      },
    );
  }
}

class _CropFramePainter extends CustomPainter {
  const _CropFramePainter({
    required this.imageRect,
    required this.cropRect,
    required this.showGrid,
    required this.active,
  });

  final ui.Rect imageRect;
  final ui.Rect cropRect;
  final bool showGrid;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    if (cropRect.isEmpty || imageRect.isEmpty) return;

    // 框外压暗：四块矩形拼一圈，比拼 Path 简单也更快。
    final dim = Paint()..color = const Color(0xB3000000);
    canvas.drawRect(
        ui.Rect.fromLTRB(imageRect.left, imageRect.top, imageRect.right,
            cropRect.top),
        dim);
    canvas.drawRect(
        ui.Rect.fromLTRB(
            imageRect.left, cropRect.bottom, imageRect.right, imageRect.bottom),
        dim);
    canvas.drawRect(
        ui.Rect.fromLTRB(
            imageRect.left, cropRect.top, cropRect.left, cropRect.bottom),
        dim);
    canvas.drawRect(
        ui.Rect.fromLTRB(
            cropRect.right, cropRect.top, imageRect.right, cropRect.bottom),
        dim);

    // 深色衬底 + 浅色主线：亮部暗部都看得清（和原来那层网格同一套做法）。
    final shadow = Paint()
      ..color = const Color(0x99000000)
      ..strokeWidth = 3.4
      ..style = PaintingStyle.stroke;
    final line = Paint()
      ..color = const Color(0xF2FFFFFF)
      ..strokeWidth = 1.2
      ..style = PaintingStyle.stroke;

    if (showGrid) {
      final thin = Paint()
        ..color = const Color(0x59FFFFFF)
        ..strokeWidth = 0.9;
      for (var i = 1; i < 3; i++) {
        final x = cropRect.left + cropRect.width * i / 3;
        final y = cropRect.top + cropRect.height * i / 3;
        canvas.drawLine(
            Offset(x, cropRect.top), Offset(x, cropRect.bottom), thin);
        canvas.drawLine(
            Offset(cropRect.left, y), Offset(cropRect.right, y), thin);
      }
    }

    canvas.drawRect(cropRect, shadow);
    canvas.drawRect(cropRect, line);

    // 四角 L 形手柄 + 四边短杠：明确「这里能拉」。
    final handle = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..strokeWidth = active ? 4 : 3
      ..strokeCap = StrokeCap.round;
    final handleShadow = Paint()
      ..color = const Color(0x99000000)
      ..strokeWidth = (active ? 4 : 3) + 2
      ..strokeCap = StrokeCap.round;
    final len = (cropRect.shortestSide * 0.16).clamp(12.0, 26.0);

    void corner(Offset p, double sx, double sy) {
      final a = Offset(p.dx + sx * len, p.dy);
      final b = Offset(p.dx, p.dy + sy * len);
      canvas.drawLine(p, a, handleShadow);
      canvas.drawLine(p, b, handleShadow);
      canvas.drawLine(p, a, handle);
      canvas.drawLine(p, b, handle);
    }

    corner(cropRect.topLeft, 1, 1);
    corner(cropRect.topRight, -1, 1);
    corner(cropRect.bottomLeft, 1, -1);
    corner(cropRect.bottomRight, -1, -1);

    // 边中点的小横杠，给「只改一边」一个视觉抓手。
    final mid = Offset(cropRect.center.dx, cropRect.center.dy);
    void bar(Offset p, bool horizontal) {
      final half = len * 0.45;
      final a = horizontal
          ? Offset(p.dx - half, p.dy)
          : Offset(p.dx, p.dy - half);
      final b = horizontal
          ? Offset(p.dx + half, p.dy)
          : Offset(p.dx, p.dy + half);
      canvas.drawLine(a, b, handleShadow);
      canvas.drawLine(a, b, handle);
    }

    bar(Offset(mid.dx, cropRect.top), true);
    bar(Offset(mid.dx, cropRect.bottom), true);
    bar(Offset(cropRect.left, mid.dy), false);
    bar(Offset(cropRect.right, mid.dy), false);
  }

  @override
  bool shouldRepaint(covariant _CropFramePainter old) =>
      old.cropRect != cropRect ||
      old.imageRect != imageRect ||
      old.showGrid != showGrid ||
      old.active != active;
}
