import 'dart:ui' show Offset;

/// 一次横滑的结果。语义按**页面**说，不按手指方向说：
/// 手指往左拨 = 看下一套（[next]），往右拨 = 上一套（[prev]）。
enum SwipeTurn { none, next, prev }

/// 预览区「左右滑动换模板」的判定器。
///
/// 为什么不用 `GestureDetector` 的 `onHorizontalDragEnd`：预览区里还套着
/// `InteractiveViewer`，它内部的 `ScaleGestureRecognizer` 单指也能接受手势，
/// 会先赢下手势竞技场，外层的 drag 回调根本收不到。`Listener` 拿到的是原始
/// 指针事件，不参与仲裁，想什么时候判就什么时候判。
///
/// 判据分两段，缺一段都会让手感变差：
/// ① **起步**——横向位移过 [slop]，且明显大于纵向位移（[axisRatio]），
///    才算「这是一次横滑」。不设纵向判据的话，随手斜着划一下就换模板。
/// ② **落点**——松手时位移过 [distance]；或者位移过一半、但速度过
///    [flingSpeed]（轻扫）。只有位移判据的话，轻扫要拖很远才有反应；
///    只有速度判据的话，慢慢拖到位再停住反而不切。
class SwipeTracker {
  /// 判定为「横滑」的最小位移。
  static const double slop = 10;

  /// 松手时切换所需的位移。
  static const double distance = 48;

  /// 轻扫判据：位移过半但速度够快也算切换。
  static const double flingSpeed = 520; // px/s

  /// 横向位移要大于纵向的多少倍才算横滑。
  static const double axisRatio = 1.4;

  int? _pointer;
  Offset _start = Offset.zero;
  double _dx = 0;
  bool _armed = false;

  /// 起手过线的那一刻，算轻扫速度要用。
  Duration _armedAt = Duration.zero;

  /// 是否已经确认是横滑（此后 [dx] 才有意义）。
  bool get active => _armed;

  /// 跟手位移：左负右正。
  double get dx => _dx;

  /// 当前跟踪的指针。第二根手指落下时页面会 [cancel]，所以这里只可能是 0 或 1 个。
  int? get pointer => _pointer;

  void begin(int pointer, Offset position) {
    _pointer = pointer;
    _start = position;
    _dx = 0;
    _armed = false;
  }

  /// 返回 true 表示「这是一次横滑，调用方可以跟手」。
  bool move(int pointer, Offset position, Duration stamp) {
    if (pointer != _pointer) return false;
    final d = position - _start;
    if (!_armed) {
      if (d.dx.abs() < slop) return false;
      if (d.dx.abs() <= d.dy.abs() * axisRatio) return false;
      _armed = true;
      _armedAt = stamp;
    }
    _dx = d.dx;
    return true;
  }

  /// 松手。返回该切到哪一套——**[SwipeTurn.none] 表示不够格，画面该回弹**。
  SwipeTurn end(Duration stamp) {
    final armed = _armed;
    final d = _dx;
    final elapsed = (stamp - _armedAt).inMicroseconds / 1e6;
    cancel();
    if (!armed) return SwipeTurn.none;
    final ad = d.abs();
    var hit = ad >= distance;
    if (!hit && ad >= distance * 0.5 && elapsed >= 0.001) {
      // 位移不够但够快：轻扫。用起手过线到松手这段的速度——把 slop 之前
      // 那条慢慢挪的尾巴算进去，会把手抖也判成轻扫。
      hit = ad / elapsed >= flingSpeed;
    }
    if (!hit) return SwipeTurn.none;
    return d < 0 ? SwipeTurn.next : SwipeTurn.prev;
  }

  /// 第二根手指落下、系统取消手势、页面失焦：一律作废，别留半个状态。
  void cancel() {
    _pointer = null;
    _dx = 0;
    _armed = false;
  }
}
