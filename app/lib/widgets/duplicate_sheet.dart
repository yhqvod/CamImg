import 'dart:io';

import 'package:flutter/material.dart';

import '../models/photo.dart';
import '../services/duplicate_finder.dart';
import '../theme/app_theme.dart';

/// 重复照片清理面板：每组保留最新一张，其余交给父级走废纸篓。
class DuplicateSheet extends StatefulWidget {
  const DuplicateSheet({
    super.key,
    required this.groups,
    required this.onClean,
  });

  final List<DuplicateGroup> groups;

  /// 返回 true 表示确实清理了，面板把该组移除。
  final Future<bool> Function(List<Photo> removable) onClean;

  @override
  State<DuplicateSheet> createState() => _DuplicateSheetState();
}

class _DuplicateSheetState extends State<DuplicateSheet> {
  late List<DuplicateGroup> _groups;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _groups = List<DuplicateGroup>.from(widget.groups);
  }

  int get _totalRemovable =>
      _groups.fold(0, (sum, g) => sum + g.removable.length);

  int get _wastedBytes =>
      _groups.fold(0, (sum, g) => sum + g.wastedBytes);

  String _mb(int bytes) => (bytes / 1024 / 1024).toStringAsFixed(1);

  Future<void> _clean(List<DuplicateGroup> groups) async {
    if (_busy || groups.isEmpty) return;
    final removable = <Photo>[
      for (final g in groups) ...g.removable,
    ];
    setState(() => _busy = true);
    final ok = await widget.onClean(removable);
    if (!mounted) return;
    setState(() {
      _busy = false;
      if (ok) _groups.removeWhere(groups.contains);
    });
    if (ok && _groups.isEmpty) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    return SafeArea(
      top: false,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.74,
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text('重复照片',
                    style: TextStyle(
                        color: t.text,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: t.mono ? 0.5 : 0)),
                const SizedBox(width: 8),
                Text('${_groups.length} 组 · 可省 ${_mb(_wastedBytes)} MB',
                    style: TextStyle(color: t.subtext, fontSize: 10.5)),
                const Spacer(),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close, size: 18, color: t.subtext),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Text('每组保留最新的一张，其余移入废纸篓，24 小时内可撤销。',
                  style: TextStyle(color: t.faint, fontSize: 10)),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: _groups.length,
                separatorBuilder: (_, _) =>
                    Divider(height: 1, color: t.line.withValues(alpha: 0.6)),
                itemBuilder: (context, i) {
                  final g = _groups[i];
                  return Container(
                    // 最小高度而不是定高：系统字体放大后两行文字会撑高，
                    // 写死 64 会把下面那行小字切掉。
                    constraints: const BoxConstraints(minHeight: 64),
                    child: Row(
                      children: [
                        _thumb(g.keep, 44, t),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${g.count} 张重复',
                                  style: TextStyle(
                                      color: t.text, fontSize: 12.5)),
                              const SizedBox(height: 2),
                              Text(
                                '每张 ${_mb(g.bytesEach)} MB · 可省 ${_mb(g.wastedBytes)} MB',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                    color: t.faint, fontSize: 10),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: _busy ? null : () => _clean([g]),
                          child: Text('清理',
                              style: TextStyle(
                                  color: t.accent,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600)),
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            if (_groups.length > 1) ...[
              const SizedBox(height: 6),
              SizedBox(
                width: double.infinity,
                child: FilledButton(
                  onPressed: _busy ? null : () => _clean(List.of(_groups)),
                  style: FilledButton.styleFrom(
                    backgroundColor: t.accent,
                    foregroundColor: t.onAccent,
                    minimumSize: const Size.fromHeight(40),
                  ),
                  child: Text('全部清理（$_totalRemovable 张）',
                      style: const TextStyle(fontSize: 12.5)),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _thumb(Photo photo, double size, AppTheme t) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: t.chip,
        borderRadius: BorderRadius.circular(t.hardEdges ? 0 : 5),
        border: Border.all(color: t.border.withValues(alpha: 0.55), width: 0.7),
      ),
      clipBehavior: Clip.antiAlias,
      child: Image.file(
        File(photo.path),
        fit: BoxFit.cover,
        cacheWidth: (size * 3).round(),
        errorBuilder: (_, _, _) =>
            Icon(Icons.image_outlined, size: size * 0.45, color: t.faint),
      ),
    );
  }
}
