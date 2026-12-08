/// 胶片小样的调度器：二十几支胶片一张一张地渲，永远给主预览让路。
///
/// 为什么要有这一层而不是「进页面就把 25 支全渲了」：
/// * 25 支 × 约 200 ms 是五秒级的活，一次发完会把 worker 的队列彻底堵死，
///   用户拖一下滑杆要等好几秒才看到画面；
/// * 主会话与缩略图会话共用一个引擎、一个 isolate，串行执行。所以缩略图
///   必须**一次只发一张**，发之前先问一句「主链路现在忙不忙」；
/// * 用户切胶片时要立刻看到新胶片，所以顺序是外部给的（[setOrder]），
///   选中项排在最前面。
///
/// 渲染本身用回调注入（[render]）：这一层只管什么时候渲哪一支，不管怎么渲。
/// 这样调度规则能单独测——真实的渲染要靠 Android 上的 .so，桌面跑不起来。
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

class ThumbQueue extends ChangeNotifier {
  ThumbQueue({
    required this.render,
    this.isBusy,
    this.tick = const Duration(milliseconds: 150),
  });

  /// 渲一支胶片的小样。抛异常即视为这一支失败，不再重试。
  final Future<void> Function(String stock) render;

  /// 主链路（主预览）是不是正在渲。为真时这一轮不发请求，等下一轮。
  final bool Function()? isBusy;

  /// 主链路忙 / 没东西可渲时的轮询间隔。
  final Duration tick;

  final List<String> _order = [];
  final Set<String> _done = {};
  final Set<String> _failed = {};

  bool _wanted = false;
  bool _pumping = false;
  bool _disposed = false;
  int _rendered = 0;

  Set<String> get done => Set.unmodifiable(_done);
  Set<String> get failed => Set.unmodifiable(_failed);

  /// 已经渲出来的张数（诊断用）。
  int get rendered => _rendered;

  bool get draining => _pumping;

  /// 这一支还需不需要渲（没渲过、也没失败过）。
  bool needs(String stock) => !_done.contains(stock) && !_failed.contains(stock);

  /// 换一批（或换顺序）。已经渲好的不重渲，失败过的也不再试。
  ///
  /// 顺序就是优先级：队首是用户当前选中的那一支。
  void setOrder(Iterable<String> stocks) {
    final next = <String>[];
    for (final id in stocks) {
      if (id.isEmpty || next.contains(id)) continue;
      next.add(id);
    }
    var changed = next.length != _order.length;
    if (!changed) {
      for (var i = 0; i < next.length; i++) {
        if (next[i] != _order[i]) {
          changed = true;
          break;
        }
      }
    }
    if (!changed) return;
    _order
      ..clear()
      ..addAll(next);
    unawaited(_pump());
  }

  /// 换了一张源图：全部重来。
  ///
  /// 必须在这里主动把泵叫起来——顺序往往一模一样，`setOrder` 会认为"没变化"
  /// 而不启动，结果是队列已经空了、任务列表还挂着、卡片永远不填。
  void reset() {
    _done.clear();
    _failed.clear();
    _rendered = 0;
    notifyListeners();
    unawaited(_pump());
  }

  /// 忘掉一支（小样被内存淘汰了）。
  ///
  /// 只从 `_done` 里删不够：还得让它重新排队，否则滑回来看见的永远是色卡。
  void forget(String stock) {
    if (!_done.remove(stock)) return;
    unawaited(_pump());
  }

  /// 开始（或继续）。
  void start() {
    if (_wanted) return;
    _wanted = true;
    unawaited(_pump());
  }

  /// 停下（页面切走、或用户正在导出）。已渲好的留着。
  void pause() {
    _wanted = false;
  }

  String? _nextPending() {
    for (final id in _order) {
      if (needs(id)) return id;
    }
    return null;
  }

  Future<void> _pump() async {
    if (_pumping || _disposed) return;
    _pumping = true;
    try {
      while (!_disposed && _wanted) {
        final next = _nextPending();
        if (next == null) break;
        if (isBusy?.call() ?? false) {
          await Future<void>.delayed(tick);
          continue;
        }
        try {
          await render(next);
          if (_disposed) return;
          _done.add(next);
          _rendered++;
        } catch (_) {
          // 一支渲失败就放弃这一支：重试只会把队列卡在同一支上，
          // 卡片退回色块，用户照样能选。
          if (_disposed) return;
          _failed.add(next);
        }
        notifyListeners();
      }
    } finally {
      _pumping = false;
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _wanted = false;
    super.dispose();
  }
}
