import 'package:camimg/theme/app_theme.dart';
import 'package:flutter/material.dart';

import '../adjust/curve.dart';
import '../services/haptics.dart';

/// 可拖动的色调曲线编辑器：网格 + 对角线 + 曲线 + 控制点。
///
/// 颜色不写死：画布底色取主题的 chip，网格与对角线按底色亮度自动选
/// 黑/白；曲线本身保留通道色相，但会按底色做对比度校正——否则 RGB 通
/// 道那条近白色曲线在白底主题上等于隐形（用户反馈「黑白模式下和背景
/// 同色了」就是这个）。
class CurveEditor extends StatefulWidget {
  const CurveEditor({
    super.key,
    required this.curve,
    required this.color,
    required this.onChanged,
    required this.onCommit,
    this.histogram,
    this.background,
  });

  final ToneCurve curve;

  /// 通道色（红 / 绿 / 蓝 / 合成），实际绘制前会过一遍对比度校正。
  final Color color;
  final ValueChanged<ToneCurve> onChanged;
  final VoidCallback onCommit;
  final List<double>? histogram;

  /// 画布底色，不给就用主题的 chip。
  final Color? background;

  @override
  State<CurveEditor> createState() => _CurveEditorState();
}

/// 曲线绘制区相对画布的内缩量。
///
/// 端点画成直径 11~14 的空心环，若把 0 和 1 直接映射到画布边缘，环有
/// 一半会画到编辑框外面（用户反馈「最左右的端点溢出编辑框外」）。
/// 这里把 0..1 映射到「内缩 [_curvePad] 之后的矩形」，环就完整落在框内，
/// 曲线本身也离边框有一点呼吸空间。
const double _curvePad = 9;

/// 0..1 的曲线坐标空间对应的画布矩形（绘制与命中判定共用一个真源）。
Rect curvePlotRect(Size size) => Rect.fromLTWH(
      _curvePad,
      _curvePad,
      (size.width - _curvePad * 2).clamp(1.0, double.infinity),
      (size.height - _curvePad * 2).clamp(1.0, double.infinity),
    );

/// 控制点的命中半径（逻辑像素），按画布短边缩放。
///
/// 手机上的曲线画布通常只有 300×200 出头，固定 24 会把相邻控制点全罩进
/// 同一个圈里——想拖上面那个点，手指落下却选中了下面那个。但也不能小到
/// 手指落点偏几像素就落空，所以下限留 14。
double curveHitRadius(Size size) {
  final short = size.width < size.height ? size.width : size.height;
  return (short * 0.08).clamp(14.0, 24.0);
}

class _CurveEditorState extends State<CurveEditor> {
  /// 当前选中的点。拖动结束后保留——小屏上圆点只有 12px，留个高亮才看得
  /// 出「刚才动的是哪一个」。
  int? _active;

  /// 本次手势是否真的移动过（决定松手要不要记一条历史）。
  bool _moved = false;

  /// 本次手势是否新建了点。轻点一下也要记历史，否则「加了点」这一步
  /// 撤销不回去。
  bool _added = false;

  /// 按下时的手指点与曲线点坐标。拖动按**相对位移**算，不是「把点瞬移
  /// 到手指下」：手指按下去时可能离曲线还有十几像素，瞬移会让曲线当场
  /// 弹一下，用户以为点错了。
  Offset? _finger;
  Offset? _grab;

  /// 最近一次按下的位置，双击删点时用它反查是哪个点。
  Offset? _lastDown;
  Size _lastSize = Size.zero;

  /// 点被拖出画布这么远（dp）就进入「松手即删除」状态。
  ///
  /// 手机上双击不如桌面可靠，这条给了第二个删点入口：把点甩出曲线区，
  /// 视觉上就变红打叉，松手才真正删。要拖出 36 还不容易误触。
  static const double _dropDistance = 36;
  bool _dropDelete = false;

  @override
  void didUpdateWidget(covariant CurveEditor old) {
    super.didUpdateWidget(old);
    // 切换通道 / 应用预设后点数可能变少，别让下标悬空。
    final n = widget.curve.points.length;
    if (_active != null && _active! >= n) _active = null;
  }

  int? _hitIndex(Offset local, Size size) {
    final pts = widget.curve.points;
    final frame = curvePlotRect(size);
    var best = -1;
    var bestDist = curveHitRadius(size);
    for (var i = 0; i < pts.length; i++) {
      final p = Offset(
        frame.left + pts[i].dx * frame.width,
        frame.top + (1 - pts[i].dy) * frame.height,
      );
      final d = (p - local).distance;
      if (d < bestDist) {
        bestDist = d;
        best = i;
      }
    }
    return best >= 0 ? best : null;
  }

  double _xAt(Offset local, Size size) {
    final frame = curvePlotRect(size);
    return ((local.dx - frame.left) / frame.width).clamp(0.0, 1.0);
  }

  /// 按下：命中控制点就拖它，落在空白处就**当场加一个点**再拖它。
  ///
  /// 用 onPanDown 而不是 onTap：加点和拖动合成一次手势，点下去就能直接
  /// 拽走，不用「先点一下、再按住拖」两步——小屏上两步操作最容易丢。
  void _begin(Offset local, Size size) {
    _lastDown = local;
    _lastSize = size;
    _moved = false;
    _added = false;

    final hit = _hitIndex(local, size);
    if (hit != null) {
      _active = hit;
      _finger = local;
      _grab = widget.curve.points[hit];
      setState(() {});
      return;
    }

    // 空白处：横坐标按手指，纵坐标取曲线当前值。曲线形状不变，用户拿
    // 到手的是一枚贴在曲线上的把手，而不是一条被手指掰歪的曲线。
    final x = _xAt(local, size);
    final added = widget.curve.addPoint(x, widget.curve.eval(x));
    if (added == null) {
      _active = null;
      _finger = null;
      _grab = null;
      // 加不上只有两种原因：点满了，或者这里已经有很近的点。前者用更
      // 重的反馈提示「到上限了」，别让它看起来像点了没反应。
      if (widget.curve.points.length >= ToneCurve.maxPoints) Haptics.snap();
      setState(() {});
      return;
    }
    final (curve, index) = added;
    _active = index;
    _finger = local;
    _grab = curve.points[index];
    _added = true;
    widget.onChanged(curve);
    Haptics.tap();
    setState(() {});
  }

  void _move(Offset local, Size size) {
    final index = _active;
    final finger = _finger;
    final grab = _grab;
    if (index == null || finger == null || grab == null) return;
    final frame = curvePlotRect(size);

    // 拖出画布 = 准备丢弃。端点是曲线在 0 / 1 处的锚，不能删，所以只有
    // 中间点会进入这个状态。
    final isEnd = index == 0 || index == widget.curve.points.length - 1;
    final outside =
        local.dy < frame.top - _dropDistance ||
        local.dy > frame.bottom + _dropDistance;
    final dropping = !isEnd && outside;
    if (dropping != _dropDelete) {
      _dropDelete = dropping;
      if (dropping) Haptics.snap();
      setState(() {});
    }
    if (dropping) return;

    final next = widget.curve.movePoint(
      index,
      grab.dx + (local.dx - finger.dx) / frame.width,
      grab.dy - (local.dy - finger.dy) / frame.height,
    );
    if (next == widget.curve) return;
    final first = !_moved;
    _moved = true;
    widget.onChanged(next);
    Haptics.tick();
    // 读数条只在「开始拖」这一帧需要重新布局，之后靠父级重建带过去。
    if (first) setState(() {});
  }

  void _end() {
    final dropping = _dropDelete;
    final index = _active;
    // 先结算再清标记，否则 _moved 已经被抹掉，拖动就永远记不上历史。
    final commit = _moved || _added;
    _dropDelete = false;
    _moved = false;
    _added = false;
    _finger = null;
    _grab = null;
    if (dropping && index != null) {
      final next = widget.curve.removePoint(index);
      if (next != null) {
        _active = null;
        widget.onChanged(next);
        widget.onCommit();
        Haptics.tap();
      }
    } else if (commit) {
      widget.onCommit();
    }
    if (mounted) setState(() {});
  }

  /// 双击：中间点删掉，空白处恢复线性（顺带兜住「想加点却双击了」的
  /// 误操作——那两下加出来的点会被一起清掉）。端点固定，双击无动作。
  void _doubleTap() {
    final size = _lastSize;
    final down = _lastDown;
    if (down == null || size == Size.zero) return;
    final hit = _hitIndex(down, size);
    if (hit != null) {
      final next = widget.curve.removePoint(hit);
      if (next == null) return;
      _active = null;
      widget.onChanged(next);
      widget.onCommit();
      Haptics.tap();
      setState(() {});
      return;
    }
    _active = null;
    widget.onChanged(ToneCurve.linear);
    widget.onCommit();
    setState(() {});
  }

  /// 画布内的引导文案：只在「还没动过」或「点满了」时出现，不占布局
  /// 高度——曲线本身在小屏上已经很挤了。
  String? get _hint {
    final pts = widget.curve.points;
    if (pts.length >= ToneCurve.maxPoints) {
      return '已到 ${ToneCurve.maxPoints} 点上限 · 双击可删除';
    }
    if (widget.curve.isLinear && pts.length <= 5) {
      return '轻点加点 · 拖动调整 · 双击删点';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final bg = widget.background ?? appTheme.chip;
    // 辅助线永远用「背景的反面」，浅色主题才不会白线画在白底上。
    final onBg = bg.computeLuminance() > 0.5
        ? const Color(0xFF14151A)
        : const Color(0xFFF2F2F5);
    final line = visibleOn(widget.color, bg, appTheme.highlight);
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        return ClipRRect(
          borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 8),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onPanDown: (d) => _begin(d.localPosition, size),
            onPanUpdate: (d) => _move(d.localPosition, size),
            onPanEnd: (_) => _end(),
            onPanCancel: _end,
            onDoubleTap: _doubleTap,
            child: CustomPaint(
              painter: _CurvePainter(
                curve: widget.curve,
                color: line,
                background: bg,
                onBg: onBg,
                active: _active,
                dragging: _moved,
                dropDelete: _dropDelete,
                hint: _hint,
                histogram: widget.histogram,
              ),
              child: SizedBox.expand(),
            ),
          ),
        );
      },
    );
  }
}

/// 让 [fg] 在 [bg] 上看得见：保留色相与饱和度，只往安全方向推明度。
///
/// 曲线通道色是固定的红 / 绿 / 蓝 / 近白，其中合成通道的近白在浅色主题
/// 上对比度只有 1.05，等于没画。这里按「亮背景压暗、暗背景提亮」逐步逼
/// 近到对比度 3.0，最多推 24 步推不动就退回 [fallback]（主题highlight），
/// 再不行就用纯黑/纯白，保证任何主题下都有一条能看见的线。
Color visibleOn(Color fg, Color bg, Color fallback) {
  // 3.0 只是「看得见」的下限，曲线是 2.2px 细线，压到 3.0 会发虚。
  // 4.0 在浅底上能出一条实心的线，又不至于把色相推没。
  const target = 4.0;
  if (contrastRatio(fg, bg) >= target) return fg;
  final hsl = HSLColor.fromColor(fg);
  final lighten = bg.computeLuminance() < 0.35;
  var l = hsl.lightness;
  for (var i = 0; i < 24; i++) {
    l = (l + (lighten ? 0.05 : -0.05)).clamp(0.0, 1.0);
    final c = hsl.withLightness(l).toColor();
    if (contrastRatio(c, bg) >= target) return c;
    if (l <= 0.0 || l >= 1.0) break;
  }
  if (contrastRatio(fallback, bg) >= target) return fallback;
  return lighten ? Colors.white : Colors.black;
}

class _CurvePainter extends CustomPainter {
  const _CurvePainter({
    required this.curve,
    required this.color,
    required this.background,
    required this.onBg,
    required this.active,
    required this.dragging,
    required this.dropDelete,
    required this.hint,
    this.histogram,
  });

  final ToneCurve curve;
  final Color color;
  final Color background;
  final Color onBg;
  final int? active;
  final bool dragging;
  final bool dropDelete;
  final String? hint;
  final List<double>? histogram;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = background);

    // 曲线 / 网格 / 直方图全部画在内缩后的绘制区里，
    // 端点环因此不会越出编辑框（见 [curvePlotRect]）。
    final frame = curvePlotRect(size);
    final w = frame.width;
    final h = frame.height;
    canvas.save();
    canvas.translate(frame.left, frame.top);

    final grid = Paint()
      ..color = onBg.withValues(alpha: 0.18)
      ..strokeWidth = 0.7;
    for (var i = 1; i < 4; i++) {
      canvas.drawLine(Offset(w * i / 4, 0), Offset(w * i / 4, h), grid);
      canvas.drawLine(Offset(0, h * i / 4), Offset(w, h * i / 4), grid);
    }
    canvas.drawLine(
      Offset(0, h),
      Offset(w, 0),
      Paint()
        ..color = onBg.withValues(alpha: 0.28)
        ..strokeWidth = 1,
    );

    final hist = histogram;
    if (hist != null && hist.isNotEmpty) {
      var peak = 0.0;
      for (final v in hist) {
        if (v > peak) peak = v;
      }
      if (peak > 0) {
        final path = Path()..moveTo(0, h);
        for (var i = 0; i < hist.length; i++) {
          path.lineTo(i / (hist.length - 1) * w, h - hist[i] / peak * h * 0.85);
        }
        path.lineTo(w, h);
        path.close();
        canvas.drawPath(path, Paint()..color = onBg.withValues(alpha: 0.12));
      }
    }

    final curvePath = Path();
    for (var i = 0; i <= 100; i++) {
      final x = i / 100.0;
      final y = curve.eval(x);
      final px = x * w;
      final py = (1 - y) * h;
      if (i == 0) {
        curvePath.moveTo(px, py);
      } else {
        curvePath.lineTo(px, py);
      }
    }
    canvas.drawPath(
      curvePath,
      Paint()
        ..color = color
        ..strokeWidth = 2.2
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round,
    );

    for (var i = 0; i < curve.points.length; i++) {
      final p = curve.points[i];
      final center = Offset(p.dx * w, (1 - p.dy) * h);
      final selected = i == active;
      // 两个端点（黑场 / 白场）画成空心环：能拖、但只上下走，
      // 空心是为了和中间点区分开，一眼看出「这个点不能左右掰」。
      final isEnd = i == 0 || i == curve.points.length - 1;
      if (isEnd) {
        canvas.drawCircle(
          center,
          selected ? 7 : 5.5,
          Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = selected ? 2.4 : 1.8,
        );
        continue;
      }
      if (selected && dropDelete) {
        // 丢弃态：红底白叉，松手才真的删。
        canvas.drawCircle(
          center,
          9,
          Paint()..color = const Color(0xFFE05252),
        );
        final cross = Paint()
          ..color = Colors.white
          ..strokeWidth = 1.8
          ..strokeCap = StrokeCap.round;
        canvas.drawLine(center.translate(-3.2, -3.2),
            center.translate(3.2, 3.2), cross);
        canvas.drawLine(center.translate(3.2, -3.2),
            center.translate(-3.2, 3.2), cross);
        continue;
      }
      if (selected) {
        // 选中不用反色实心（看起来像曲线破了个洞），改成「点变大 + 外圈
        // 一道同色细环」，仍然一眼能认出是刚才动的那个。
        canvas.drawCircle(
          center,
          10.5,
          Paint()
            ..color = color.withValues(alpha: 0.30)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
      }
      canvas.drawCircle(
        center,
        selected ? 8 : 6,
        Paint()..color = onBg.withValues(alpha: selected ? 0.52 : 0.42),
      );
      canvas.drawCircle(
        center,
        selected ? 6.5 : 5,
        Paint()..color = color,
      );
    }
    canvas.restore();

    _paintOverlay(canvas, size);
  }

  /// 画布内的两条浮动信息：拖动时的输入/输出读数，以及未编辑时的操作
  /// 引导。都放在「当前点相反的一端」，尽量不压住正在拖的那个圆点。
  void _paintOverlay(Canvas canvas, Size size) {
    String? text;
    var anchorTop = false;
    final idx = active;
    if (dropDelete && idx != null && idx < curve.points.length) {
      text = '松手删除这个点';
      anchorTop = true;
    } else if (dragging && idx != null && idx < curve.points.length) {
      final p = curve.points[idx];
      text = '输入 ${(p.dx * 100).round()} · 输出 ${(p.dy * 100).round()}';
      anchorTop = p.dy < 0.5;
    } else {
      text = hint;
    }
    if (text == null || text.isEmpty) return;

    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          fontSize: 9.5,
          height: 1.1,
          fontWeight: FontWeight.w500,
          color: onBg.withValues(alpha: 0.78),
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width - 16);

    const padH = 7.0;
    const padV = 3.0;
    final bw = tp.width + padH * 2;
    final bh = tp.height + padV * 2;
    final left = (size.width - bw) / 2;
    final top = anchorTop ? 3.0 : size.height - bh - 3;
    final rrect = RRect.fromRectAndRadius(
      Rect.fromLTWH(left, top, bw, bh),
      Radius.circular(bh / 2),
    );
    canvas.drawRRect(
      rrect,
      Paint()..color = onBg.withValues(alpha: 0.10),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = onBg.withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8,
    );
    tp.paint(canvas, Offset(left + padH, top + padV));
    tp.dispose();
  }

  @override
  bool shouldRepaint(covariant _CurvePainter old) =>
      old.curve != curve ||
      old.color != color ||
      old.background != background ||
      old.onBg != onBg ||
      old.active != active ||
      old.dragging != dragging ||
      old.dropDelete != dropDelete ||
      old.hint != hint;
}
