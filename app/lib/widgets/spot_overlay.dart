import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../adjust/brush_mask.dart';

/// 修复画笔 / 液化共用的画面交互层。
///
/// 比 [BrushStroke] 那层简单得多：不需要画笔硬度、不需要擦除、不需要
/// 记录一笔的路径——点涂与推挤都是「落一个章」，历史按「一次操作」记。
/// 所以这里只归一化坐标 + 回调，标记点由外面按需给出（修复画笔显示
/// 点过的位置，液化什么都不画，画面上任何残留的圈都会被误认为瑕疵）。
///
/// 手势细节：
/// - 拖动过程中**按走过弧长累积**落章：不足一个间距（0.55 个半径）就一个
///   也不落，跨过几个间距就沿手指路径补几章。手指移动越快也不会漏掉中间
///   那一段，否则快速划一笔会变成两个相隔很远的章，中间那条缝补不上。
/// - 反过来，**手指几乎不动时也不许落章**。这一点对液化是要命的：收 / 放
///   每章累加一点径向位移，若按「每个 move 事件落一章」，按住不放就会越推
///   越狠，直到饱和成一块糊。间距门控让章数只跟走过的距离有关。
/// - 移动端没有悬停，光标圆只在按住时显示。
class SpotOverlay extends StatefulWidget {
  const SpotOverlay({
    super.key,
    required this.aspectRatio,
    required this.radius,
    required this.accent,
    this.markers = const [],
    this.markerRadius = 0,
    required this.onStamp,
    this.onCommit,
    this.enabled = true,
  });

  /// 照片宽高比（宽 / 高），用于算出 contain 显示矩形。
  final double aspectRatio;

  /// 笔刷半径，相对短边（画光标圈用，与落章大小同源）。
  final double radius;

  final Color accent;

  /// 要显示的标记点（归一化坐标）。液化传空列表。
  final List<Offset> markers;

  /// 标记点半径（相对短边）。0 = 不画。
  final double markerRadius;

  /// 落一个章。[delta] 是归一化的拖动量，点按为 [Offset.zero]。
  final void Function(StrokePoint point, Offset delta, double scale) onStamp;

  /// 一次手势结束时回调（记一条历史）。
  final VoidCallback? onCommit;

  final bool enabled;

  @override
  State<SpotOverlay> createState() => _SpotOverlayState();
}

class _SpotOverlayState extends State<SpotOverlay> {
  Offset? _cursor;

  /// 上一章落在哪儿（归一化），补章沿「上一章 → 当前点」这条线分配。
  Offset? _anchor;

  /// 上一个 move 事件的位置，只用来量「这一小步走了多远」，与落章位置无关。
  Offset? _last;

  /// 自上一章以来走过、但还没花掉的弧长（归一化）。攒够一个间距才落章。
  double _residual = 0;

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
          onTapUp: widget.enabled
              ? (d) {
                  final p = _normalize(d.localPosition, rect);
                  if (p == null) return;
                  widget.onStamp(p, Offset.zero, 1.0);
                  widget.onCommit?.call();
                  if (mounted) setState(() => _cursor = null);
                }
              : null,
          onPanStart: widget.enabled
              ? (d) {
                  final p = _normalize(d.localPosition, rect);
                  if (p == null) return;
                  _anchor = Offset(p.x, p.y);
                  _last = Offset(p.x, p.y);
                  _residual = 0;
                  setState(() => _cursor = d.localPosition);
                  widget.onStamp(p, Offset.zero, 1.0);
                }
              : null,
          onPanUpdate: widget.enabled
              ? (d) {
                  if (rect.width <= 0 || rect.height <= 0) return;
                  setState(() => _cursor = d.localPosition);
                  final p = _normalize(d.localPosition, rect);
                  if (p == null) return;
                  final anchor = _anchor;
                  final prev = _last;
                  final here = Offset(p.x, p.y);
                  _last = here;
                  if (anchor == null || prev == null) {
                    _anchor = here;
                    _residual = 0;
                    widget.onStamp(p, Offset.zero, 1.0);
                    return;
                  }
                  final seg = here - anchor;
                  final step = widget.radius * 0.55;
                  if (step <= 0) {
                    // 半径退化成 0 时退回「每个事件一章」，不会空转。
                    _anchor = here;
                    _residual = 0;
                    widget.onStamp(p, here - prev, 1.0);
                    return;
                  }
                  _residual += (here - prev).distance;
                  // 没攒够一个间距：一个章也不落。手指原地抖动、按住不放
                  // 都不该产生新的章（液化会累加位移，多落几章就过头了）。
                  if (_residual < step) return;
                  final span = _residual;
                  final n = (span / step).floor().clamp(1, 64);
                  // 每一章分得的是「一个间距」的位移，不是整段。
                  final per = seg * (step / span);
                  for (var i = 1; i <= n; i++) {
                    final at = anchor + seg * (step * i / span);
                    widget.onStamp(StrokePoint(at.dx, at.dy), per, 1.0);
                  }
                  _anchor = anchor + seg * (step * n / span);
                  _residual = span - step * n;
                }
              : null,
          onPanEnd: widget.enabled
              ? (_) {
                  _anchor = null;
                  _last = null;
                  _residual = 0;
                  widget.onCommit?.call();
                  if (mounted) setState(() => _cursor = null);
                }
              : null,
          onPanCancel: widget.enabled
              ? () {
                  _anchor = null;
                  _last = null;
                  _residual = 0;
                  if (mounted) setState(() => _cursor = null);
                }
              : null,
          child: CustomPaint(
            painter: _SpotPainter(
              rect: rect,
              cursor: _cursor,
              cursorRadius: widget.radius,
              accent: widget.accent,
              markers: widget.markers,
              markerRadius: widget.markerRadius,
            ),
          ),
        );
      },
    );
  }

  StrokePoint? _normalize(Offset local, Rect rect) {
    if (rect.width <= 0 || rect.height <= 0) return null;
    final x = (local.dx - rect.left) / rect.width;
    final y = (local.dy - rect.top) / rect.height;
    // 落在照片外面的点直接丢掉：归一化会被 clamp 到边上，等于在边角
    // 反复盖章，效果会跑到用户没碰过的地方。
    if (x < -0.02 || x > 1.02 || y < -0.02 || y > 1.02) return null;
    return StrokePoint(x.clamp(0.0, 1.0), y.clamp(0.0, 1.0));
  }

  /// BoxFit.contain 下照片在容器里的实际矩形（与 MaskOverlay 同一套算法）。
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

class _SpotPainter extends CustomPainter {
  _SpotPainter({
    required this.rect,
    required this.cursor,
    required this.cursorRadius,
    required this.accent,
    required this.markers,
    required this.markerRadius,
  });

  final Rect rect;
  final Offset? cursor;
  final double cursorRadius;
  final Color accent;
  final List<Offset> markers;
  final double markerRadius;

  @override
  void paint(Canvas canvas, Size size) {
    if (rect.width <= 0) return;

    if (markerRadius > 0) {
      final shortSide = math.min(rect.width, rect.height);
      final r = markerRadius * shortSide;
      final fill = Paint()..color = accent.withValues(alpha: 0.22);
      final stroke = Paint()
        ..color = accent.withValues(alpha: 0.75)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2;
      for (final m in markers) {
        final c = Offset(
          rect.left + m.dx * rect.width,
          rect.top + m.dy * rect.height,
        );
        canvas.drawCircle(c, r, fill);
        canvas.drawCircle(c, r, stroke);
      }
    }

    final cur = cursor;
    if (cur == null) return;
    final rr = cursorRadius * math.min(rect.width, rect.height);
    canvas.drawCircle(
      cur,
      rr,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
    canvas.drawCircle(
      cur,
      rr + 1.2,
      Paint()
        ..color = Colors.black.withValues(alpha: 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0,
    );
  }

  @override
  bool shouldRepaint(covariant _SpotPainter old) =>
      old.rect != rect ||
      old.cursor != cursor ||
      old.cursorRadius != cursorRadius ||
      old.markers.length != markers.length ||
      old.markerRadius != markerRadius ||
      old.accent != accent;
}
