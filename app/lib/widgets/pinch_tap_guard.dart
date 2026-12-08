import 'package:flutter/gestures.dart' show PointerEvent;

/// 「双指捏合」与「单击」的仲裁器。
///
/// 这两个手势落在同一块区域上会打架：捏合结束时两根手指不是同时离屏的，
/// 第二根抬起之后剩下的那一次「抬起」在手势层看起来就是一次干净的单击——
/// 于是用户想放大，结果跳进了全屏预览。
///
/// 大图页（`viewer_page.dart`）早就踩过同一个坑：双指缩放时 PageView 的
/// 横滑会和 InteractiveViewer 抢手势，「只缩放了一点点就翻到下一张」。那边
/// 的解法是**数屏幕上的手指数**，多点期间锁住翻页；这里沿用同一套判据，只是
/// 锁的对象换成单击。
///
/// 为什么还要留一个 [window] 的尾巴：光看「当前几根手指」不够。第一根手指
/// 抬起时计数已经回到 1、第二根抬起时回到 0，那两次抬起都会通过「只有一根
/// 手指」的检查。所以要记**最后一次多点触摸的时刻**，在它之后的短窗口内
/// 一律不当单击。
class PinchTapGuard {
  /// 多点之后多久之内的「抬起」不算单击。
  ///
  /// 350ms 与大图页解锁翻页用的是同一个数：短于这个值会放过「捏合刚结束
  /// 顺手点了一下」的误触，长于它会让人点了没反应。
  static const Duration window = Duration(milliseconds: 350);

  /// 当前按在屏幕上的手指数。
  int _pointers = 0;

  /// 最后一次「屏幕上有两根以上手指」的时刻。
  DateTime? _multiAt;

  int get pointers => _pointers;

  void down(PointerEvent _) {
    _pointers++;
    if (_pointers >= 2) _multiAt = DateTime.now();
  }

  void up(PointerEvent _) {
    // 先判再减：2 → 1 的那次抬起正是「捏合结束」，必须记下来。
    if (_pointers >= 2) _multiAt = DateTime.now();
    if (_pointers > 0) _pointers--;
  }

  /// 系统把手势抢走（来电、返回手势）时计数也要落地，否则会永远卡在 ≥2。
  ///
  /// 参数不能写成 `_`：那是 Dart 的通配符，函数体里引用不到它。
  void cancel(PointerEvent e) => up(e);

  /// 此刻发生的一次 tap 该不该当成「单击」。
  ///
  /// [now] 只给测试用：真机上不传，走系统时钟。
  bool tapAllowed([DateTime? now]) {
    final multi = _multiAt;
    if (multi == null) return true;
    return (now ?? DateTime.now()).difference(multi) >= window;
  }
}
