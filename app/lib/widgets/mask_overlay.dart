import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../adjust/brush_mask.dart';
import '../adjust/mask.dart';

/// 每个蒙版一种颜色，叠加时一眼能分清谁是谁。
///
/// 顺序与蒙版列表一致：第 1 个蓝、第 2 个橙、第 3 个绿、第 4 个紫。
const List<Color> kMaskColors = [
  Color(0xFF4A9EFF),
  Color(0xFFFFA33C),
  Color(0xFF4ADE80),
  Color(0xFFC084FC),
];

/// 修正型蒙版不再用「第几个」的序列色，而是按运算类型着色：
/// 相减 = 红（挖掉），相交 = 青（只留交集）。一眼能看出它不是独立的一层。
const Color kMaskSubtractColor = Color(0xFFFF5F6D);
const Color kMaskIntersectColor = Color(0xFF35D6D0);

/// 画面上叠加的蒙版可视化层：线性画渐变带 + 中心线，径向画椭圆 + 手柄，
/// 画笔把笔触画成半透明色块（擦除笔触在图层里挖洞）。
///
/// 只负责显示与交互，不参与像素渲染（真正的效果在 adjust.frag 里按同一套
/// 归一化几何/权重纹理计算），所以屏幕上看到的位置和导出结果严格一致。
///
/// 多个蒙版时，除了当前选中的那一个，其余都画成半透明、不可拖动——
/// 否则手指按下去到底是拖哪个会说不清。
class MaskOverlay extends StatefulWidget {
  const MaskOverlay({
    super.key,
    required this.masks,
    required this.activeIndex,
    required this.aspectRatio,
    required this.onChanged,
    required this.onCommit,
    this.brushRadius = 0.06,
    this.brushFlow = 0.8,
    this.brushHardness = 0.5,
    this.brushErase = false,
    this.onBrushStart,
    this.onBrushUpdate,
    this.onBrushEnd,
  });

  final List<Mask> masks;

  /// 当前正在编辑的蒙版下标（唯一可拖动的那个）。
  final int activeIndex;

  /// 照片宽高比（宽 / 高），用于算出 contain 显示矩形。
  final double aspectRatio;

  /// 拖动过程中持续回调归一化中心点。
  final void Function(int index, double cx, double cy) onChanged;

  /// 松手时回调一次，用于记一条历史。
  final VoidCallback onCommit;

  /// 落笔时的笔刷参数（大小/流量/硬度/是否擦除）。
  final double brushRadius;
  final double brushFlow;
  final double brushHardness;
  final bool brushErase;

  /// 画笔涂抹回调。为 null 时画笔蒙版不响应手势（只做显示）。
  final void Function(StrokePoint point)? onBrushStart;
  final void Function(StrokePoint point)? onBrushUpdate;
  final VoidCallback? onBrushEnd;

  @override
  State<MaskOverlay> createState() => _MaskOverlayState();
}

class _MaskOverlayState extends State<MaskOverlay> {
  Offset? _start;
  Offset? _cursor;

  Mask? get _active {
    final i = widget.activeIndex;
    if (i < 0 || i >= widget.masks.length) return null;
    return widget.masks[i];
  }

  bool get _painting => _active?.isBrush ?? false;

  /// 亮度范围蒙版没有中心点可拖（它的权重只跟像素亮度有关），
  /// 关掉拖动，免得「拖了半天画面纹丝不动」还白记一条历史。
  bool get _draggable {
    final a = _active;
    return a != null && !a.isBrush && !a.isLuminance;
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final rect = _containRect(
          Size(constraints.maxWidth, constraints.maxHeight),
          widget.aspectRatio,
        );
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 只认 onTapUp：点一下补一个点。不用 onTapDown——按住稍久再拖会让
          // tap 和 pan 在竞技场里反复，可能多留下一笔（还多一条历史）。
          onTapUp: _painting
              ? (d) {
                  _brushDown(d.localPosition, rect);
                  _brushUp();
                }
              : null,
          onPanStart: _painting
              ? (d) => _brushDown(d.localPosition, rect)
              : (_draggable ? (_) => _dragStart() : null),
          onPanUpdate: _painting
              ? (d) => _brushMove(d.localPosition, rect)
              : (_draggable ? (d) => _dragUpdate(d, rect) : null),
          onPanEnd: _painting
              ? (_) => _brushUp()
              : (_draggable ? (_) => _dragEnd() : null),
          onPanCancel: _painting || !_draggable ? null : () => _start = null,
          child: CustomPaint(
            painter: _MaskPainter(
              masks: widget.masks,
              activeIndex: widget.activeIndex,
              rect: rect,
              cursor: _cursor,
              cursorRadius: widget.brushRadius,
              showCursor: _painting,
            ),
          ),
        );
      },
    );
  }

  // —— 几何蒙版：拖动中心点 ——

  void _dragStart() {
    final a = _active;
    if (a == null) return;
    _start = Offset(a.cx, a.cy);
  }

  void _dragUpdate(DragUpdateDetails d, Rect rect) {
    final start = _start;
    if (start == null || rect.width == 0 || rect.height == 0) return;
    final nx = (start.dx + d.delta.dx / rect.width).clamp(0.0, 1.0);
    final ny = (start.dy + d.delta.dy / rect.height).clamp(0.0, 1.0);
    _start = Offset(nx, ny);
    widget.onChanged(widget.activeIndex, nx, ny);
  }

  void _dragEnd() {
    if (_start == null) return;
    _start = null;
    widget.onCommit();
  }

  // —— 画笔：把触点换算成归一化坐标交给页面 ——

  void _brushDown(Offset local, Rect rect) {
    final p = _normalize(local, rect);
    if (p == null) return;
    setState(() => _cursor = local);
    widget.onBrushStart?.call(p);
  }

  void _brushMove(Offset local, Rect rect) {
    final p = _normalize(local, rect);
    if (p == null) return;
    setState(() => _cursor = local);
    widget.onBrushUpdate?.call(p);
  }

  void _brushUp() {
    if (_cursor != null) setState(() => _cursor = null);
    widget.onBrushEnd?.call();
  }

  StrokePoint? _normalize(Offset local, Rect rect) {
    if (rect.width <= 0 || rect.height <= 0) return null;
    return StrokePoint(
      ((local.dx - rect.left) / rect.width).clamp(0.0, 1.0),
      ((local.dy - rect.top) / rect.height).clamp(0.0, 1.0),
    );
  }

  /// BoxFit.contain 下照片在容器里的实际矩形。
  static Rect _containRect(Size box, double aspect) {
    if (box.width <= 0 || box.height <= 0) return Rect.zero;
    var w = box.width;
    var h = w / aspect;
    if (h > box.height) {
      h = box.height;
      w = h * aspect;
    }
    return Rect.fromLTWH((box.width - w) / 2, (box.height - h) / 2, w, h);
  }
}

class _MaskPainter extends CustomPainter {
  _MaskPainter({
    required this.masks,
    required this.activeIndex,
    required this.rect,
    required this.cursor,
    required this.cursorRadius,
    required this.showCursor,
  });

  final List<Mask> masks;
  final int activeIndex;
  final Rect rect;
  final Offset? cursor;
  final double cursorRadius;
  final bool showCursor;

  @override
  void paint(Canvas canvas, Size size) {
    if (rect.isEmpty) return;
    for (var i = 0; i < masks.length; i++) {
      // 停用的蒙版不参与渲染，叠加层也别画，免得看起来还在生效。
      if (!masks[i].enabled) continue;
      final color = switch (masks[i].combine) {
        MaskCombine.subtract => kMaskSubtractColor,
        MaskCombine.intersect => kMaskIntersectColor,
        // 并集与相加同属「扩大选区」，沿用该组的基础色。
        MaskCombine.add => kMaskColors[i % kMaskColors.length],
        MaskCombine.union => kMaskColors[i % kMaskColors.length],
      };
      final active = i == activeIndex;
      if (masks[i].isLuminance) {
        // 亮度范围没有几何形状可画，效果直接体现在画面上；画个框反而像
        // 「整幅都被选中」那样误导人。列表芯片里会写清它是第几个。
        continue;
      }
      if (masks[i].isBrush) {
        _paintBrush(canvas, masks[i], color, active);
      } else {
        _paintMask(canvas, masks[i], color, active);
      }
    }
    if (showCursor && cursor != null) _paintCursor(canvas);
  }

  /// 画笔：把笔触按同一套归一化坐标画成半透明色块。
  ///
  /// 擦除笔触必须在独立图层里用 clear，否则会把照片本身一起擦掉。
  void _paintBrush(Canvas canvas, Mask mask, Color color, bool active) {
    if (mask.strokes.isEmpty) return;
    final alpha = active ? 1.0 : 0.5;
    final shortSide = math.min(rect.width, rect.height);
    canvas.saveLayer(rect, Paint());
    for (final stroke in mask.strokes) {
      if (stroke.points.isEmpty) continue;
      final radius = math.max(1.0, stroke.radius * shortSide);
      final paint = Paint()
        ..style = stroke.points.length == 1
            ? PaintingStyle.fill
            : PaintingStyle.stroke
        ..strokeWidth = radius * 2
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..isAntiAlias = true
        ..color = color.withValues(alpha: 0.32 * alpha)
        ..blendMode = stroke.erase ? BlendMode.clear : BlendMode.srcOver;
      if (stroke.points.length == 1) {
        canvas.drawCircle(_pt(stroke.points.first), radius, paint);
      } else {
        final path = Path();
        final first = _pt(stroke.points.first);
        path.moveTo(first.dx, first.dy);
        for (var i = 1; i < stroke.points.length; i++) {
          final p = _pt(stroke.points[i]);
          path.lineTo(p.dx, p.dy);
        }
        canvas.drawPath(path, paint);
      }
    }
    canvas.restore();
  }

  Offset _pt(StrokePoint p) =>
      Offset(rect.left + p.x * rect.width, rect.top + p.y * rect.height);

  void _paintCursor(Canvas canvas) {
    final c = cursor!;
    final r = math.max(2.0, cursorRadius * math.min(rect.width, rect.height));
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4
        ..color = Colors.white.withValues(alpha: 0.9),
    );
    canvas.drawCircle(
      c,
      r + 1,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = Colors.black.withValues(alpha: 0.45),
    );
  }

  void _paintMask(Canvas canvas, Mask mask, Color color, bool active) {
    // 未选中的蒙版压低存在感，避免几个蒙版叠在一起看不清主角。
    final alpha = active ? 1.0 : 0.5;
    final c = color;

    final center = Offset(
      rect.left + mask.cx * rect.width,
      rect.top + mask.cy * rect.height,
    );
    final shortSide = math.min(rect.width, rect.height);

    if (mask.isRadial) {
      final rx = mask.size * shortSide;
      final ry = rx * mask.aspect;
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(mask.angle * math.pi / 180);
      final oval =
          Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2);
      canvas.drawOval(oval, Paint()..color = c.withValues(alpha: 0.16 * alpha));
      canvas.drawOval(
        oval,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = active ? 1.4 : 1.0
          ..color = c.withValues(alpha: 0.85 * alpha),
      );
      // 内圈标出羽化起点
      final inner = Rect.fromCenter(
        center: Offset.zero,
        width: rx * 2 * (1 - mask.feather / 100).clamp(0.1, 1.0),
        height: ry * 2 * (1 - mask.feather / 100).clamp(0.1, 1.0),
      );
      canvas.drawOval(
        inner,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8
          ..color = c.withValues(alpha: 0.35 * alpha),
      );
      canvas.restore();
    } else {
      // 线性：渐变带两侧各 size*短边，中心线在中间
      final half = mask.size * shortSide;
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(mask.angle * math.pi / 180 - math.pi / 2);
      final band =
          Rect.fromLTWH(-shortSide * 2, -half, shortSide * 4, half * 2);
      final shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          c.withValues(alpha: 0),
          c.withValues(alpha: 0.26 * alpha),
        ],
      ).createShader(band);
      canvas.drawRect(band, Paint()..shader = shader);

      final line = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = active ? 1.4 : 1.0
        ..color = c.withValues(alpha: 0.9 * alpha);
      canvas.drawLine(
          Offset(-shortSide * 2, 0), Offset(shortSide * 2, 0), line);
      final edge = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = c.withValues(alpha: 0.35 * alpha);
      canvas.drawLine(
          Offset(-shortSide * 2, -half), Offset(shortSide * 2, -half), edge);
      canvas.drawLine(
          Offset(-shortSide * 2, half), Offset(shortSide * 2, half), edge);
      canvas.restore();
    }

    // 中心手柄：只有选中的才画实心白边圆点，其余画个小空心圈
    if (active) {
      canvas.drawCircle(center, 6, Paint()..color = c.withValues(alpha: 0.9));
      canvas.drawCircle(
        center,
        6,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = Colors.white.withValues(alpha: 0.9),
      );
    } else {
      canvas.drawCircle(
        center,
        4,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2
          ..color = c.withValues(alpha: 0.8),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MaskPainter old) =>
      old.activeIndex != activeIndex ||
      old.rect != rect ||
      old.cursor != cursor ||
      old.cursorRadius != cursorRadius ||
      old.showCursor != showCursor ||
      !_sameMasks(old.masks, masks);

  static bool _sameMasks(List<Mask> a, List<Mask> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }
}
