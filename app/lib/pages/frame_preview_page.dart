import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../frame/brand_marks.dart';
import '../frame/frame_renderer.dart';
import '../frame/frame_template.dart';
import '../widgets/pinch_tap_guard.dart';

/// 全屏预览里的一「套」：模板条上的一格。
///
/// [template] 为 null 表示「无相框」——那一格没有合成产物，直接看底图。
class FramePreviewItem {
  const FramePreviewItem({
    required this.id,
    required this.label,
    this.template,
  });

  final String id;
  final String label;
  final FrameTemplate? template;
}

/// 相框预览的全屏查看页。
///
/// 做四件事：黑底铺满、双指缩放（1~5 倍）、**左右翻页换套**、单击退出。
/// 不做 AppBar，也不放「适应宽度 / 实际像素」这类控件——进来就是为了看清边缘
/// 有没有白边、留白是否对得上，任何一条工具条都是在挡要看的那块画面。
///
/// 与相框页共用同一个合成器（`FrameCompositor`），所以这里看到的就是导出后的
/// 成片，不存在「全屏是另一套渲染」。
///
/// ## 为什么不卡
///
/// 翻页要「手指一动图就在」，而合成一张是几十毫秒。三条一起做：
/// 1. 当前套由相框页直接给（[initialImage]），进来立刻有图，零等待；
/// 2. 首帧之后就**后台预合成左右邻居**，滑过去时图已经在手上；
/// 3. 合成**串行**并优先离当前页最近的那张——同时开三个合成会各自抢 UI 线程，
///    表现就是拖动一顿一顿。
class FramePreviewPage extends StatefulWidget {
  const FramePreviewPage({
    super.key,
    required this.items,
    required this.initialIndex,
    required this.source,
    required this.vars,
    required this.adjust,
    this.initialImage,
    this.onSettle,
  });

  /// 模板条的全部格子，顺序与相框页一致。
  final List<FramePreviewItem> items;

  final int initialIndex;

  /// 合成用的底图（相框页的 `_source`）。**本页负责 dispose**，调用方传 clone。
  ///
  /// 传 clone 而不是原图：相框页被这条路由压住之后仍在跑防抖合成，
  /// 一合成就会把旧图 dispose 掉，全屏页手里会是一张失效的图（整块黑屏）。
  final ui.Image source;

  final FrameVars vars;
  final FrameAdjust adjust;

  /// 当前套已经合成好的整图，省掉进来那一次等待。**本页负责 dispose**。
  final ui.Image? initialImage;

  /// 用户停在了第几套。相框页收到后要真的把模板切过去——「滑到哪套就用哪套」。
  final ValueChanged<int>? onSettle;

  @override
  State<FramePreviewPage> createState() => _FramePreviewPageState();
}

class _FramePreviewPageState extends State<FramePreviewPage> {
  late int _index = widget.initialIndex;
  late final PageController _pager = PageController(initialPage: _index);

  /// 已经合成好的整图，**本页负责 dispose**。
  final Map<int, ui.Image> _cache = {};

  /// 排队等合成的页号。按离当前页的距离取，最近的先做。
  final Set<int> _wanted = {};
  bool _pumping = false;

  /// 捏合与单击的仲裁：捏合松手那一下不该被当成「点一下退出」。
  final PinchTapGuard _pinch = PinchTapGuard();

  /// 多点触摸期间冻住翻页：双指缩放时横拖会和 PageView 抢手势，表现是
  /// 「只放大了一点点就翻到下一套」。判据与大图页同一套。
  bool _pageLocked = false;
  int _pointers = 0;
  Timer? _unlockTimer;

  /// 远端页的图不立刻 dispose：翻页动画还没走完，旧页的 `RawImage` 可能
  /// 仍引用着它，提前释放会在下一帧抛「图片已释放」。等动画落地再放。
  final List<Timer> _retireTimers = [];
  final List<ui.Image> _retiring = [];

  @override
  void initState() {
    super.initState();
    final init = widget.initialImage;
    if (init != null && _index >= 0 && _index < widget.items.length) {
      // 进了 _cache 就由本页统一释放，不要再单独 dispose 一次。
      _cache[_index] = init;
    } else {
      init?.dispose();
    }
    // 首帧之后再合成邻居：别和「首帧上屏、纹理上传」抢同一帧。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _prefetch(_index);
    });
  }

  @override
  void dispose() {
    _unlockTimer?.cancel();
    for (final t in _retireTimers) {
      t.cancel();
    }
    _retireTimers.clear();
    for (final img in _retiring) {
      img.dispose();
    }
    _retiring.clear();
    for (final img in _cache.values) {
      img.dispose();
    }
    _cache.clear();
    _pager.dispose();
    // 底图也是本页接手的（调用方传的是 clone）。
    widget.source.dispose();
    super.dispose();
  }

  /// 这一页该画哪张图。[template] 为 null（无相框）时直接看底图。
  ui.Image? _imageOf(int i) {
    final cached = _cache[i];
    if (cached != null) return cached;
    if (widget.items[i].template == null) return widget.source;
    return null;
  }

  /// 把当前页与左右邻居排进合成队列。
  void _prefetch(int center) {
    for (final d in const [0, 1, -1]) {
      final i = center + d;
      if (i < 0 || i >= widget.items.length) continue;
      if (_imageOf(i) != null) continue;
      _wanted.add(i);
    }
    // 翻页动画还在跑的时候别开始合成：一张几十毫秒，正好卡在动画中间，
    // 表现就是「滑到一半顿一下」。等滚动停下（[ScrollEndNotification]）再说。
    if (_pager.hasClients && _pager.position.isScrollingNotifier.value) return;
    _pump();
  }

  /// 串行合成：一次只做一张，取离当前页最近的那张。
  Future<void> _pump() async {
    if (_pumping) return;
    _pumping = true;
    while (mounted && _wanted.isNotEmpty) {
      final i = _wanted.reduce(
          (a, b) => (a - _index).abs() <= (b - _index).abs() ? a : b);
      _wanted.remove(i);
      if (_imageOf(i) != null) continue;
      final template = widget.items[i].template;
      if (template == null) continue;
      final img = await FrameCompositor.compose(
        photo: widget.source,
        template: template,
        vars: widget.vars,
        adjust: widget.adjust,
      );
      if (!mounted) {
        img.dispose();
        break;
      }
      // 合成这几十毫秒里用户可能已经滑远了：别为没人看的页占内存。
      if ((i - _index).abs() > 2) {
        img.dispose();
        continue;
      }
      setState(() => _cache[i] = img);
      // 一张一让：连着做三张会把事件循环占满，期间进来的输入全排队。
      await Future<void>.delayed(Duration.zero);
    }
    _pumping = false;
  }

  void _onPageChanged(int i) {
    final dropped = <ui.Image>[];
    setState(() {
      _index = i;
      final stale = [for (final k in _cache.keys) if ((k - i).abs() > 2) k];
      for (final k in stale) {
        final img = _cache.remove(k);
        if (img != null) dropped.add(img);
      }
    });
    if (dropped.isNotEmpty) _retire(dropped);
    // 「滑到哪套就用哪套」：真的通知相框页切过去，不是止于预览。
    widget.onSettle?.call(i);
    _prefetch(i);
  }

  /// 过一会儿再释放：翻页动画期间旧页可能还在画。
  void _retire(List<ui.Image> imgs) {
    _retiring.addAll(imgs);
    late final Timer t;
    t = Timer(const Duration(milliseconds: 320), () {
      _retireTimers.remove(t);
      for (final img in imgs) {
        _retiring.remove(img);
        img.dispose();
      }
    });
    _retireTimers.add(t);
  }

  void _close() {
    if (!_pinch.tapAllowed()) return;
    if (Navigator.canPop(context)) Navigator.pop(context);
  }

  void _onPointerDown(PointerDownEvent e) {
    _pinch.down(e);
    _pointers++;
    if (_pointers >= 2) {
      _unlockTimer?.cancel();
      if (!_pageLocked) setState(() => _pageLocked = true);
    }
  }

  void _onPointerEnd(PointerUpEvent e) {
    _pinch.up(e);
    _releasePointer();
  }

  void _onPointerCancel(PointerCancelEvent e) {
    _pinch.cancel(e);
    _releasePointer();
  }

  void _releasePointer() {
    if (_pointers > 0) _pointers--;
    if (_pointers >= 2 || !_pageLocked) return;
    // 与「捏合松手那一下不算单击」同数：手指抬完再等 350ms 才允许翻页，
    // 否则捏合结束时剩下那根手指的移动会立刻把页翻走。
    _unlockTimer?.cancel();
    _unlockTimer = Timer(const Duration(milliseconds: 350), () {
      if (mounted && _pointers < 2) setState(() => _pageLocked = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final label = widget.items[_index].label;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onPointerDown,
          onPointerUp: _onPointerEnd,
          onPointerCancel: _onPointerCancel,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _close,
                  child: NotificationListener<ScrollEndNotification>(
                    // 翻页停下立刻补上邻居的合成（滑动期间是刻意不做的，
                    // 见 [_prefetch]）。
                    onNotification: (_) {
                      _pump();
                      return false;
                    },
                    child: PageView.builder(
                      controller: _pager,
                      physics: _pageLocked
                          ? const NeverScrollableScrollPhysics()
                          : const PageScrollPhysics(),
                      itemCount: widget.items.length,
                      onPageChanged: _onPageChanged,
                      itemBuilder: (context, i) {
                        final img = _imageOf(i);
                        if (img == null) {
                          return _PendingPage(label: widget.items[i].label);
                        }
                        return _ZoomPage(
                          // 换一套就换一个 State：缩放状态不跨套继承，
                          // 否则翻到新套看到的还是上一套留下来的放大框。
                          key: ValueKey<String>(widget.items[i].id),
                          image: img,
                        );
                      },
                    ),
                  ),
                ),
              ),
              // 两行提示都套 IgnorePointer：多一个可点的浮层，就等于多一个
              // 「点了没反应」的区域。
              Positioned(
                left: 18,
                top: 14,
                child: IgnorePointer(
                  child: Text(
                    label,
                    style: const TextStyle(
                      color: Colors.white70,
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 18,
                child: IgnorePointer(
                  child: Center(
                    child: Text(
                      '双指缩放 · 左右滑动换相框 · 单击退出',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.55),
                        fontSize: 11.5,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 一页 = 一张可缩放的图。
///
/// `panEnabled` 跟着缩放走：1 倍时关掉平移，横拖才能交给外层 `PageView` 翻页；
/// 放大之后横拖是看画面边角，此时不翻页（也没法翻，用户正对着细节）。
class _ZoomPage extends StatefulWidget {
  const _ZoomPage({super.key, required this.image});

  final ui.Image image;

  @override
  State<_ZoomPage> createState() => _ZoomPageState();
}

class _ZoomPageState extends State<_ZoomPage> {
  final TransformationController _zoom = TransformationController();

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _zoom,
      builder: (context, _) => InteractiveViewer(
        transformationController: _zoom,
        panEnabled: _zoom.value.getMaxScaleOnAxis() > 1.001,
        minScale: 1,
        maxScale: 5,
        child: Center(
          child: RawImage(image: widget.image, fit: BoxFit.contain),
        ),
      ),
    );
  }
}

/// 还没合成出来的那一页：给个名字，别让画面是纯黑（纯黑看起来像崩了）。
class _PendingPage extends StatelessWidget {
  const _PendingPage({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 1.6,
              color: Colors.white24,
            ),
          ),
          const SizedBox(height: 10),
          Text(
            label,
            style: const TextStyle(color: Colors.white30, fontSize: 12),
          ),
        ],
      ),
    );
  }
}
