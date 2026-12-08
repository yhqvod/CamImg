import 'package:camimg/theme/app_theme.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../adjust/crop.dart';

Color get _kAccent => appTheme.accent;
/// 四点透视校正的手柄层。
///
/// 坐标与 [CropOverlay] 一致：整个工作区内按 [aspectRatio] 自行算出 contain
/// 后的照片矩形，四角用归一化 0..1 表示，和 `CropSpec.corners` 完全同源。
///
/// 交互刻意做成「两段式」：拖动时只改本组件的草稿、不触发整页重渲染
/// （手指跟手、零延迟），松手才通过 [onCommit] 把结果写进编辑文档。
/// 这样预览在调整期间始终是**未变形的图**，四角框与画面内容一一对应；
/// 如果边拖边变形，手柄会追着已经拉正的内容跑，根本没法对准。
class QuadOverlay extends StatefulWidget {
  const QuadOverlay({
    super.key,
    required this.corners,
    required this.aspectRatio,
    required this.onCommit,
    required this.onFeedback,
  });

  final List<Offset> corners;
  final double aspectRatio;

  /// 松手时提交最终四边形（编辑页负责写 sidecar 与重渲染）。
  final ValueChanged<List<Offset>> onCommit;
  final ValueChanged<String?> onFeedback;

  @override
  State<QuadOverlay> createState() => _QuadOverlayState();
}

class _QuadOverlayState extends State<QuadOverlay> {
  late List<Offset> _draft;
  int? _active;

  /// 起手时「角点 − 手指」的偏移。用相对位移而不是把角点直接钉到手指下，
  /// 否则一按下去角点会先跳几十像素（命中半径有多大就跳多大）。
  Offset? _grabOffset;

  @override
  void initState() {
    super.initState();
    _draft = List<Offset>.of(widget.corners);
  }

  @override
  void didUpdateWidget(covariant QuadOverlay old) {
    super.didUpdateWidget(old);
    // 「重新调整四角」会带新的四边形进来；拖动过程中不覆盖草稿。
    if (_active == null && !_sameQuad(old.corners, widget.corners)) {
      _draft = List<Offset>.of(widget.corners);
    }
  }

  static bool _sameQuad(List<Offset> a, List<Offset> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Rect _photoRect(Size size) {
    final containerRatio = size.width / size.height;
    final a = widget.aspectRatio > 0 ? widget.aspectRatio : 1.0;
    final double w;
    final double h;
    if (a > containerRatio) {
      w = size.width;
      h = w / a;
    } else {
      h = size.height;
      w = h * a;
    }
    return Rect.fromLTWH((size.width - w) / 2, (size.height - h) / 2, w, h);
  }

  List<Offset> _screenPoints(Rect rect) => [
        for (final p in _draft)
          Offset(rect.left + p.dx * rect.width, rect.top + p.dy * rect.height),
      ];

  void _start(Offset local, Size size) {
    final rect = _photoRect(size);
    final pts = _screenPoints(rect);
    var best = -1;
    var bestD = double.infinity;
    for (var i = 0; i < pts.length; i++) {
      final d = (pts[i] - local).distance;
      if (d < bestD) {
        bestD = d;
        best = i;
      }
    }
    // 命中半径给到 100px：四角默认贴着屏幕左右边缘，半径太小的话
    // 用户（以及自动化测试）只能从屏幕最外侧起手，会被系统的边缘返回
    // 手势抢走。100px 在 1080 宽的画面上仍远小于相邻两角的间距，
    // 不会误抓；落在四边形中央时也不启动拖动。
    _active = bestD <= 100 ? best : null;
    _grabOffset = _active == null ? null : pts[_active!] - local;
  }

  void _update(Offset local, Size size) {
    final i = _active;
    if (i == null) return;
    final rect = _photoRect(size);
    final target = local + (_grabOffset ?? Offset.zero);
    final p = Offset(
      ((target.dx - rect.left) / rect.width).clamp(0.0, 1.0),
      ((target.dy - rect.top) / rect.height).clamp(0.0, 1.0),
    );
    final next = List<Offset>.of(_draft)..[i] = p;
    if (!CropSpec.isValidQuad(next)) {
      // 拖成凹四边形 / 过窄时保留上一个合法形状，并给出原因。
      widget.onFeedback('四角必须保持凸四边形，且不能太窄');
      return;
    }
    setState(() => _draft = next);
  }

  void _end() {
    if (_active == null) return;
    _active = null;
    _grabOffset = null;
    widget.onFeedback(null);
    widget.onCommit(List<Offset>.unmodifiable(_draft));
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final size = Size(constraints.maxWidth, constraints.maxHeight);
        final rect = _photoRect(size);
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onPanStart: (d) => _start(d.localPosition, size),
          onPanUpdate: (d) => _update(d.localPosition, size),
          onPanEnd: (_) => _end(),
          onPanCancel: () {
            _active = null;
            _grabOffset = null;
            widget.onFeedback(null);
            setState(() => _draft = List<Offset>.of(widget.corners));
          },
          child: CustomPaint(
            painter: _QuadPainter(_screenPoints(rect)),
            child: const SizedBox.expand(),
          ),
        );
      },
    );
  }
}

class _QuadPainter extends CustomPainter {
  const _QuadPainter(this.pts);

  final List<Offset> pts;

  Offset _mid(int a, int b) => (pts[a] + pts[b]) / 2;

  @override
  void paint(Canvas canvas, Size size) {
    if (pts.length != 4) return;
    final path = Path()
      ..moveTo(pts[0].dx, pts[0].dy)
      ..lineTo(pts[1].dx, pts[1].dy)
      ..lineTo(pts[2].dx, pts[2].dy)
      ..lineTo(pts[3].dx, pts[3].dy)
      ..close();

    // 深色衬底 + 浅色主线：亮部/暗部背景上都能看清
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0x99000000)
        ..strokeWidth = 5
        ..style = PaintingStyle.stroke,
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = const Color(0xF2FFFFFF)
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke,
    );

    // 对边中点连线：对齐建筑垂直线时很好用的中心十字
    final guide = Paint()
      ..color = const Color(0x66FFFFFF)
      ..strokeWidth = 1.0;
    canvas.drawLine(_mid(0, 1), _mid(3, 2), guide);
    canvas.drawLine(_mid(0, 3), _mid(1, 2), guide);

    for (final p in pts) {
      canvas.drawCircle(
        p,
        19,
        Paint()..color = appTheme.highlight.withValues(alpha: 0.20),
      );
      canvas.drawCircle(
        p,
        10,
        Paint()..color = const Color(0xFF101016),
      );
      canvas.drawCircle(
        p,
        9,
        Paint()..color = Colors.white,
      );
      canvas.drawCircle(
        p,
        4.5,
        Paint()..color = _kAccent,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _QuadPainter old) {
    if (old.pts.length != pts.length) return true;
    for (var i = 0; i < pts.length; i++) {
      if ((old.pts[i] - pts[i]).distance > 0.01) return true;
    }
    return false;
  }
}

/// 供面板显示「四角偏移」的简短描述，避免直接把浮点坐标摆到 UI 上。
String quadSummary(List<Offset> q) {
  double d(int i, bool x) => x ? q[i].dx : q[i].dy;
  final top = (d(1, true) - d(0, true)).abs();
  final bottom = (d(2, true) - d(3, true)).abs();
  final left = (d(3, false) - d(0, false)).abs();
  final right = (d(2, false) - d(1, false)).abs();
  final skew = math.max((top - bottom).abs(), (left - right).abs());
  return skew < 0.02
      ? '四边平行，当前无透视修正'
      : '透视量 ${(skew * 100).round()}%';
}
