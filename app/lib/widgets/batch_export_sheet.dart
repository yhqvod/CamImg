import 'package:camimg/theme/app_theme.dart';
import 'package:flutter/material.dart';

import '../frame/frame_store.dart';
import '../models/export_options.dart';
import '../models/photo.dart';
import '../services/batch_export_service.dart';
import '../services/export_meta_store.dart';
import 'export_form.dart';

Color get _kPanel => appTheme.surface;
Color get _kText => appTheme.text;
Color get _kSub => appTheme.subtext;
Color get _kAccent => appTheme.accent;

enum _Phase { options, running, done }

/// 时长的口语写法。只在导出面板用，所以不去碰全局格式化工具。
String _fmtDur(Duration d) {
  final s = d.inSeconds;
  if (s <= 0) return '不到 1 秒';
  if (s < 60) return '$s 秒';
  final m = s ~/ 60;
  final r = s % 60;
  return r == 0 ? '$m 分' : '$m 分 $r 秒';
}

/// 批量导出到相册。表单与单张共用 [ExportForm]，只是页脚与进度不一样。
Future<void> showBatchExportSheet(
  BuildContext context, {
  required List<Photo> photos,
  required ExportOptions initial,
}) {
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: _kPanel,
    isScrollControlled: true,
    // 选项一多整块会顶到屏幕最上面、标题压住状态栏；useSafeArea 让弹层
    // 从状态栏下面开始，clipBehavior 让滚动内容不盖住上面的圆角。
    useSafeArea: true,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => _BatchExportSheet(photos: photos, initial: initial),
  );
}

class _BatchExportSheet extends StatefulWidget {
  const _BatchExportSheet({required this.photos, required this.initial});
  final List<Photo> photos;
  final ExportOptions initial;

  @override
  State<_BatchExportSheet> createState() => _BatchExportSheetState();
}

class _BatchExportSheetState extends State<_BatchExportSheet> {
  _Phase _phase = _Phase.options;
  late ExportOptions _options;
  late BatchExportProgress _progress;
  bool _cancelled = false;

  /// 同时处理 2 张。默认关：实测在这台模拟器上比串行慢 29%（见
  /// `BatchExportService.defaultParallelism`），留开关是给真机上碰运气的。
  bool _parallel = false;

  @override
  void initState() {
    super.initState();
    _options = widget.initial;
    _hydrate();
    _progress = BatchExportProgress(
      done: 0,
      total: widget.photos.length,
      current: '',
      failed: 0,
      errors: const [],
    );
  }

  Future<void> _hydrate() async {
    final next = await hydrateExportOptions(widget.initial);
    if (mounted) setState(() => _options = next);
  }

  Future<void> _start() async {
    // 作者 / 版权与相框选择都是全局偏好：批量导完下次打开还是这套。
    await ExportMetaStore.instance.save(
      ExportMeta(author: _options.author, copyright: _options.copyright),
    );
    final prefs = await FrameStore.instance.load();
    await FrameStore.instance.save(prefs.copyWith(
      enabled: _options.frameEnabled,
      templateId: _options.frameTemplateId,
      adjust: _options.frameAdjust,
      custom: _options.frameCustom,
    ));
    if (!mounted) return;
    setState(() {
      _phase = _Phase.running;
      _cancelled = false;
    });
    final result = await BatchExportService.instance.run(
      photos: widget.photos,
      options: _options,
      // 界面开关优先；关的时候走默认（也就是串行）。
      parallelism: _parallel ? 2 : null,
      onProgress: (p) {
        if (mounted) setState(() => _progress = p);
      },
      isCancelled: () => _cancelled,
    );
    if (mounted) {
      setState(() {
        _progress = result;
        _phase = _Phase.done;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // 弹层外面已经包了 SafeArea（useSafeArea），约束就是「整屏 − 状态栏」，
    // 不用再自己算状态栏高度；键盘只用 Padding 让位。
    final mq = MediaQuery.of(context);
    final keyboard = mq.viewInsets.bottom;
    final safeBottom = keyboard > 0 ? 0.0 : mq.padding.bottom;
    final isOptions = _phase == _Phase.options;
    return PopScope(
      canPop: _phase != _Phase.running,
      child: Padding(
        padding: EdgeInsets.only(bottom: keyboard),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              margin: const EdgeInsets.only(top: 9),
              width: 34,
              height: 4,
              decoration: BoxDecoration(
                color: appTheme.line,
                borderRadius: BorderRadius.circular(appTheme.hardEdges ? 0 : 2),
              ),
            ),
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  18,
                  10,
                  18,
                  10 + (isOptions ? 0 : safeBottom),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      isOptions ? '批量导出到相册' : '正在导出',
                      style: TextStyle(
                        color: _kText,
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      isOptions
                          ? '已选 ${widget.photos.length} 张 · ${exportSummary(_options)}'
                          : '已选 ${widget.photos.length} 张 · 每张按各自的修改记录渲染'
                              '${_progress.parallel > 1 ? ' · ${_progress.parallel} 张并行' : ''}',
                      style: TextStyle(fontSize: 11, color: _kSub),
                    ),
                    const SizedBox(height: 14),
                    if (isOptions) ...[
                      ExportForm(
                        value: _options,
                        photos: widget.photos,
                        onChanged: (v) => setState(() => _options = v),
                      ),
                      const SizedBox(height: 12),
                      _parallelRow(),
                    ],
                    if (_phase == _Phase.running) ..._buildRunning(),
                    if (_phase == _Phase.done) ..._buildDone(),
                  ],
                ),
              ),
            ),
            if (isOptions) _footer(safeBottom),
          ],
        ),
      ),
    );
  }

  /// 并发开关。
  ///
  /// 实话写进副标题：模拟器上两路比串行慢（栅格线程只有一条），但真机
  /// 有大核、写盘更慢，未必一样。与其猜，不如让用户在真机上自己试一次。
  Widget _parallelRow() {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
      decoration: BoxDecoration(
        border: Border.all(color: appTheme.line, width: 0.7),
        borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 10),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '同时处理 2 张',
                  style: TextStyle(fontSize: 12.5, color: _kText),
                ),
                const SizedBox(height: 2),
                Text(
                  '内存翻倍；部分机型反而更慢，默认关闭',
                  style: TextStyle(fontSize: 10.5, color: _kSub),
                ),
              ],
            ),
          ),
          Switch(
            value: _parallel,
            activeThumbColor: _kAccent,
            onChanged: (v) => setState(() => _parallel = v),
          ),
        ],
      ),
    );
  }

  Widget _footer(double safeBottom) {
    return Container(
      decoration: BoxDecoration(
        color: _kPanel,
        border: Border(top: BorderSide(color: appTheme.line, width: 0.7)),
      ),
      padding: EdgeInsets.fromLTRB(18, 10, 18, 10 + safeBottom),
      child: SizedBox(
        width: double.infinity,
        child: FilledButton(
          style: FilledButton.styleFrom(
            // 最小高度而不是定高：字体放大后按钮要能自己长高。
            minimumSize: Size.fromHeight(46),
            backgroundColor: _kAccent,
            foregroundColor: appTheme.onAccent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 10),
            ),
          ),
          onPressed: _start,
          child: Text(
            '开始导出 ${widget.photos.length} 张',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }

  /// 「已用 1 分 12 秒 · 预计还剩 2 分 03 秒 · 平均 6.1 秒/张」
  ///
  /// 二十张 24MP 的批量导出是分钟级操作。只给一根进度条，用户会盯着它怀疑
  /// 卡死；给出「还剩多久」之后，同样长的时间就变得可以接受。前两张不出
  /// ETA——第一张含解码器与着色器的首次预热，按它推算会放大好几倍。
  String _timingLine() {
    final p = _progress;
    final parts = <String>['已用 ${_fmtDur(p.elapsed)}'];
    final eta = p.eta;
    if (eta != null) parts.add('预计还剩 ${_fmtDur(eta)}');
    final avg = p.average;
    if (avg != null && avg.inMilliseconds >= 100) {
      parts.add('平均 ${(avg.inMilliseconds / 1000).toStringAsFixed(1)} 秒/张');
    }
    return parts.join(' · ');
  }

  String _doneTimingLine() {
    final p = _progress;
    final head = '用时 ${_fmtDur(p.elapsed)}';
    final avg = p.average;
    if (avg == null || avg.inMilliseconds < 100) return head;
    return '$head · 平均 ${(avg.inMilliseconds / 1000).toStringAsFixed(1)} 秒/张';
  }

  List<Widget> _buildRunning() => [
        ClipRRect(
          borderRadius: BorderRadius.circular(appTheme.hardEdges ? 0 : 4),
          child: LinearProgressIndicator(
            value: _progress.fraction,
            minHeight: 6,
            backgroundColor: appTheme.line,
            valueColor: AlwaysStoppedAnimation(_kAccent),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Text(
              '${_progress.done}/${_progress.total}',
              style: TextStyle(
                color: _kAccent,
                fontSize: 20,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Spacer(),
            if (_progress.failed > 0)
              Text('失败 ${_progress.failed}',
                  style: TextStyle(color: appTheme.danger, fontSize: 12)),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          _progress.current.isEmpty ? '准备中…' : _progress.current,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: _kSub, fontSize: 11.5),
        ),
        const SizedBox(height: 8),
        Text(
          _timingLine(),
          style: TextStyle(color: _kSub, fontSize: 11),
        ),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: Size.fromHeight(42),
              side: BorderSide(color: appTheme.line),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 10),
              ),
            ),
            onPressed: () => setState(() => _cancelled = true),
            child: Text('停止导出',
                style: TextStyle(color: _kText, fontSize: 13)),
          ),
        ),
      ];

  List<Widget> _buildDone() => [
        Row(
          children: [
            Icon(
              _progress.failed == 0
                  ? Icons.check_circle_outline
                  : Icons.error_outline,
              color: _progress.failed == 0 ? _kAccent : appTheme.danger,
              size: 22,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                _progress.cancelled
                    ? '已停止，成功导出 ${_progress.done - _progress.failed} 张'
                    : '完成，成功导出 ${_progress.done - _progress.failed} 张',
                style: TextStyle(color: _kText, fontSize: 14),
              ),
            ),
          ],
        ),
        if (_progress.errors.isNotEmpty) ...[
          const SizedBox(height: 10),
          Container(
            constraints: const BoxConstraints(maxHeight: 110),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: appTheme.chip,
              borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 8),
            ),
            child: ListView(
              shrinkWrap: true,
              children: _progress.errors
                  .map((e) => Padding(
                        padding: const EdgeInsets.symmetric(vertical: 2),
                        child: Text(e,
                            style: TextStyle(
                                color: appTheme.danger, fontSize: 10.5)),
                      ))
                  .toList(),
            ),
          ),
        ],
        const SizedBox(height: 10),
        Text(_doneTimingLine(), style: TextStyle(color: _kSub, fontSize: 11)),
        const SizedBox(height: 3),
        Text('文件保存在相册 Pictures/CamImg',
            style: TextStyle(color: _kSub, fontSize: 11)),
        const SizedBox(height: 18),
        SizedBox(
          width: double.infinity,
          child: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: Size.fromHeight(46),
              backgroundColor: _kAccent,
              foregroundColor: appTheme.onAccent,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 10),
              ),
            ),
            onPressed: () => Navigator.pop(context),
            child: const Text('完成',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
          ),
        ),
      ];
}
