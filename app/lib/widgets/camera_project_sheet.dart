import 'package:flutter/material.dart';

import '../services/camera_project.dart';
import '../theme/app_theme.dart';

/// 按相机自动建工程的选择面板。
///
/// 只负责让用户挑哪些工程要建（或更新），真正的落地交给 [onApply]，
/// 这样面板不依赖文件系统，也方便测试。
class CameraProjectSheet extends StatefulWidget {
  const CameraProjectSheet({
    super.key,
    required this.projects,
    required this.existingIds,
    required this.onApply,
  });

  final List<CameraProject> projects;

  /// 已经存在的相册 id：这些工程点确认只会「更新」，不会重复建。
  final Set<String> existingIds;

  /// 返回实际新建的工程数与并入的照片数。
  final Future<CameraProjectResult> Function(List<CameraProject>) onApply;

  @override
  State<CameraProjectSheet> createState() => _CameraProjectSheetState();
}

class _CameraProjectSheetState extends State<CameraProjectSheet> {
  late Set<String> _picked;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _picked = widget.projects.map((p) => p.id).toSet();
  }

  List<CameraProject> get _selected =>
      widget.projects.where((p) => _picked.contains(p.id)).toList();

  int get _photos =>
      _selected.fold(0, (sum, p) => sum + p.count);

  int get _newCount =>
      _selected.where((p) => !widget.existingIds.contains(p.id)).length;

  bool _exists(CameraProject p) => widget.existingIds.contains(p.id);

  void _toggle(CameraProject p) {
    setState(() {
      if (!_picked.remove(p.id)) _picked.add(p.id);
    });
  }

  Future<void> _apply() async {
    final picked = _selected;
    if (_busy || picked.isEmpty) return;
    setState(() => _busy = true);
    final result = await widget.onApply(picked);
    if (!mounted) return;
    Navigator.pop(context, result);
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
                Text('按相机建工程',
                    style: TextStyle(
                        color: t.text,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: t.mono ? 0.5 : 0)),
                const SizedBox(width: 8),
                Text('${widget.projects.length} 个工程',
                    style: TextStyle(color: t.subtext, fontSize: 10.5)),
                const Spacer(),
                IconButton(
                  tooltip: '关闭',
                  onPressed: _busy ? null : () => Navigator.pop(context),
                  icon: Icon(Icons.close, size: 18, color: t.subtext),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                '按「相机 + 拍摄日」分组，等同于相机上每天新建的目录。已存在的工程只补新照片，不会重复建。',
                style: TextStyle(color: t.faint, fontSize: 10, height: 1.5),
              ),
            ),
            const SizedBox(height: 8),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: widget.projects.length,
                separatorBuilder: (_, _) =>
                    Divider(height: 1, color: t.line.withValues(alpha: 0.6)),
                itemBuilder: (context, i) {
                  final p = widget.projects[i];
                  final on = _picked.contains(p.id);
                  final exists = _exists(p);
                  return InkWell(
                    onTap: _busy ? null : () => _toggle(p),
                    child: Container(
                      // 最小高度而不是定高：字体放大后两行文字要能撑开。
                      constraints: const BoxConstraints(minHeight: 60),
                      child: Row(
                        children: [
                          Icon(
                            on
                                ? Icons.check_box
                                : Icons.check_box_outline_blank,
                            size: 19,
                            color: on ? t.accent : t.faint,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  p.name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color: t.text, fontSize: 12.5),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  // 「已存在」由右侧徽标表达，这里只留张数与日期，避免重复。
                                  '${p.count} 张 · ${CameraProjectPlanner.dayKey(p.day)}',
                                  style: TextStyle(color: t.faint, fontSize: 10),
                                ),
                              ],
                            ),
                          ),
                          if (exists)
                            Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: t.highlightSoft,
                                  borderRadius: BorderRadius.circular(t.hardEdges ? 0 : 4),
                                ),
                                child: Text('更新',
                                    style: TextStyle(
                                        color: t.accent, fontSize: 9)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '已选 ${_selected.length} 个 · $_photos 张'
                    '${_newCount > 0 ? ' · 新建 $_newCount 个' : ''}',
                    style: TextStyle(color: t.subtext, fontSize: 10.5),
                  ),
                ),
                TextButton(
                  onPressed: _busy
                      ? null
                      : () => setState(() {
                            if (_picked.length == widget.projects.length) {
                              _picked.clear();
                            } else {
                              _picked = widget.projects
                                  .map((p) => p.id)
                                  .toSet();
                            }
                          }),
                  child: Text(
                    _picked.length == widget.projects.length ? '全不选' : '全选',
                    style: TextStyle(color: t.subtext, fontSize: 11.5),
                  ),
                ),
                FilledButton(
                  onPressed: (_busy || _selected.isEmpty) ? null : _apply,
                  style: FilledButton.styleFrom(
                    backgroundColor: t.accent,
                    foregroundColor: t.onAccent,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(t.radius > 8 ? t.radius : 2),
                    ),
                  ),
                  child: _busy
                      ? const SizedBox(
                          width: 14,
                          height: 14,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text('建工程（${_selected.length}）',
                          style: const TextStyle(fontSize: 12)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
