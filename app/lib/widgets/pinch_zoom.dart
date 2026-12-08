import 'package:flutter/material.dart';

/// 预览的双指缩放 / 平移状态。
///
/// 为什么不用 [InteractiveViewer]：它把手势注册进「手势竞技场」，会跟裁剪
/// 取景框的拖动、蒙版画笔抢同一个单指手势；实测包一层之后裁剪框就拖不动了。
/// 这里改用「原始指针事件 + 自己算变换」：指针事件不参与竞技场，单指手势
/// 照旧落到子组件上，只有两根手指同时按下才开始缩放。
///
/// 数学部分单独放在这个类里，是为了能脱离界面被测试（见
/// `test/pinch_zoom_test.dart`）。
class PinchZoomController extends ChangeNotifier {
  static const double maxScale = 8;

  double _scale = 1;
  Offset _pan = Offset.zero;

  double _startScale = 1;
  Offset _startPan = Offset.zero;
  Offset _startFocal = Offset.zero;
  double _startDistance = 0;

  Size _viewport = Size.zero;
  int _pointers = 0;

  double get scale => _scale;
  Offset get pan => _pan;

  /// 当前是否放大过（用于显示倍数角标、决定要不要复位）。
  bool get isZoomed => _scale > 1.001;

  /// 是否正在双指操作（裁剪框拖动要在这时让开）。
  bool get isPinching => _pointers > 1;

  /// 变换矩阵：先平移再缩放，围绕控件中心（`Transform.alignment` 负责）。
  Matrix4 get matrix => Matrix4.identity()
    ..translateByDouble(_pan.dx, _pan.dy, 0, 1)
    ..scaleByDouble(_scale, _scale, 1, 1);

  /// 控件把自己量到的尺寸报进来，用于夹取平移量。
  void setViewport(Size size) => _viewport = size;

  void pointerDown() => _pointers++;

  void pointerUp() {
    if (_pointers > 0) _pointers--;
    if (_pointers < 2) _startDistance = 0;
  }

  /// 两根手指（第 2 根落下或其中一根抬起后重新锚定）。
  void begin(Offset a, Offset b) {
    final d = (a - b).distance;
    if (d <= 0) return;
    _startDistance = d;
    _startFocal = (a + b) / 2;
    _startScale = _scale;
    _startPan = _pan;
  }

  void update(Offset a, Offset b) {
    if (_startDistance <= 0) return;
    final d = (a - b).distance;
    if (d <= 0) return;
    final next = (_startScale * d / _startDistance).clamp(1.0, maxScale);
    // 双指距离变化 → 缩放；双指整体移动 → 平移。平移量跟着焦点走。
    final focal = (a + b) / 2;
    final pan = _startPan + (focal - _startFocal);
    _apply(next, _clampPan(pan, next));
  }

  void reset() {
    _startDistance = 0;
    _apply(1, Offset.zero);
  }

  /// 画面始终铺满预览区：放大 s 倍后，平移量最多是「多出来的那一半」。
  Offset _clampPan(Offset pan, double scale) {
    if (scale <= 1.001) return Offset.zero;
    final maxX = _viewport.width * (scale - 1) / 2;
    final maxY = _viewport.height * (scale - 1) / 2;
    return Offset(pan.dx.clamp(-maxX, maxX), pan.dy.clamp(-maxY, maxY));
  }

  void _apply(double scale, Offset pan) {
    if (scale == _scale && pan == _pan) return;
    _scale = scale;
    _pan = pan;
    notifyListeners();
  }
}

/// 把子组件包成「可双指缩放」的一层。
///
/// 单指永远不接管——这是和 [InteractiveViewer] 最关键的区别。
class PinchZoomView extends StatefulWidget {
  const PinchZoomView({
    super.key,
    required this.child,
    required this.controller,
  });

  final Widget child;
  final PinchZoomController controller;

  @override
  State<PinchZoomView> createState() => _PinchZoomViewState();
}

class _PinchZoomViewState extends State<PinchZoomView> {
  final Map<int, Offset> _points = <int, Offset>{};

  void _down(PointerDownEvent e) {
    _points[e.pointer] = e.localPosition;
    widget.controller.pointerDown();
    if (_points.length == 2) {
      final pts = _points.values.take(2).toList();
      widget.controller.begin(pts[0], pts[1]);
    }
  }

  void _move(PointerMoveEvent e) {
    if (!_points.containsKey(e.pointer)) return;
    _points[e.pointer] = e.localPosition;
    if (_points.length < 2) return;
    final pts = _points.values.take(2).toList();
    if (pts.length < 2) return;
    widget.controller.update(pts[0], pts[1]);
  }

  void _up(PointerEvent e) {
    if (_points.remove(e.pointer) == null) return;
    widget.controller.pointerUp();
    if (_points.length >= 2) {
      // 三指抬成两指：重新锚定，避免缩放倍数跳一下。
      final pts = _points.values.take(2).toList();
      widget.controller.begin(pts[0], pts[1]);
    }
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, c) {
        widget.controller.setViewport(Size(c.maxWidth, c.maxHeight));
        return Listener(
          onPointerDown: _down,
          onPointerMove: _move,
          onPointerUp: _up,
          onPointerCancel: _up,
          child: ClipRect(
            child: AnimatedBuilder(
              animation: widget.controller,
              builder: (context, child) => Transform(
                alignment: Alignment.center,
                transform: widget.controller.matrix,
                child: child,
              ),
              child: widget.child,
            ),
          ),
        );
      },
    );
  }
}
