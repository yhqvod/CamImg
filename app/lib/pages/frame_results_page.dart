import 'dart:io';

import 'package:flutter/material.dart';

import '../frame/frame_results.dart';
import '../theme/app_theme.dart';
import '../theme/theme_widgets.dart';

/// 相框成品集：历次「存到图库」的相框成片。
///
/// 为什么要有这一页：成品存进的是**系统相册**，而照片库只扫 SFTP 接收目录，
/// 于是「刚做的票根去哪了」在 app 里没有任何答案。这里存一份 640 长边的
/// 预览图 + 一条记录，回答的就是这个问题。
///
/// 删记录**不会**删系统相册里的文件——应用对 `Pictures/CamImg` 没有删除
/// 权限，也不该替用户删照片。这一点在删除确认里写清楚。
class FrameResultsPage extends StatefulWidget {
  const FrameResultsPage({super.key});

  @override
  State<FrameResultsPage> createState() => _FrameResultsPageState();
}

class _FrameResultsPageState extends State<FrameResultsPage> {
  List<FrameResultRecord>? _items;
  final Map<String, String> _previewPaths = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final items = await FrameResultStore.instance.all();
    final paths = <String, String>{};
    for (final r in items) {
      paths[r.id] = await FrameResultStore.instance.previewPath(r);
    }
    if (!mounted) return;
    setState(() {
      _items = items;
      _previewPaths
        ..clear()
        ..addAll(paths);
      _loading = false;
    });
  }

  Future<void> _open(FrameResultRecord record) async {
    final path = _previewPaths[record.id];
    if (path == null) return;
    final removed = await Navigator.push<bool>(
      context,
      MaterialPageRoute(
        builder: (_) => _ResultViewerPage(record: record, previewPath: path),
      ),
    );
    if (removed == true) await _load();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final t = appTheme;
        return Scaffold(
          appBar: AppBar(
            title: Text('相框成品', style: themedTitleStyle(t)),
          ),
          body: themedSurface(
            theme: t,
            child: _loading
                ? Center(
                    child: SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: t.accent),
                    ),
                  )
                : RefreshIndicator(
                    onRefresh: _load,
                    color: t.accent,
                    child: (_items?.isEmpty ?? true)
                        ? _empty(t)
                        : _grid(t, _items!),
                  ),
          ),
        );
      },
    );
  }

  Widget _empty(AppTheme t) {
    return ListView(
      // 空态也要能下拉刷新，所以是 ListView 而不是 Center。
      padding: const EdgeInsets.fromLTRB(30, 90, 30, 30),
      children: [
        Icon(Icons.photo_library_outlined, size: 40, color: t.faint),
        const SizedBox(height: 14),
        Text(
          '这里还没有成品',
          textAlign: TextAlign.center,
          style: TextStyle(
              color: t.text, fontSize: 15, fontWeight: FontWeight.w600),
        ),
        const SizedBox(height: 8),
        Text(
          '在相框编辑里点右上角 ⋮ →「存到图库」，成片会进系统相册，'
          '同时在这里留一条记录。',
          textAlign: TextAlign.center,
          style: TextStyle(color: t.subtext, fontSize: 12, height: 1.7),
        ),
      ],
    );
  }

  Widget _grid(AppTheme t, List<FrameResultRecord> items) {
    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(14, 14, 14, 40),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 10,
        mainAxisSpacing: 12,
        childAspectRatio: 0.74,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) => _card(t, items[i]),
    );
  }

  Widget _card(AppTheme t, FrameResultRecord r) {
    final path = _previewPaths[r.id];
    return Semantics(
      button: true,
      excludeSemantics: true,
      label: '${r.templateName}，${_date(r.createdAt)}',
      child: GestureDetector(
        onTap: () => _open(r),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: t.chip,
                  borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 10),
                  border: Border.all(color: t.border, width: 0.8),
                ),
                clipBehavior: Clip.antiAlias,
                child: path == null
                    ? const SizedBox.shrink()
                    : Image.file(
                        File(path),
                        // 成品的下半截就是签名/日期，裁掉等于看不见效果。
                        fit: BoxFit.contain,
                        errorBuilder: (_, _, _) => Center(
                          child: Icon(Icons.broken_image_outlined,
                              size: 22, color: t.faint),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              r.templateName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: t.text, fontSize: 12, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 2),
            Text(
              '${_date(r.createdAt)} · ${r.width}×${r.height}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.faint, fontSize: 10),
            ),
          ],
        ),
      ),
    );
  }

  static String _date(DateTime d) {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${d.year}.${two(d.month)}.${two(d.day)} ${two(d.hour)}:${two(d.minute)}';
  }
}

/// 全屏看一张成品：图片 + 一行元信息 + 删除。
class _ResultViewerPage extends StatelessWidget {
  const _ResultViewerPage({required this.record, required this.previewPath});

  final FrameResultRecord record;
  final String previewPath;

  Future<void> _delete(BuildContext context) async {
    final t = appTheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: t.surface,
        title: Text('从成品集移除？', style: TextStyle(color: t.text, fontSize: 16)),
        content: Text(
          '只删这条记录，系统相册里的「${record.galleryName}」不会被删。',
          style: TextStyle(color: t.subtext, fontSize: 12.5, height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: t.subtext)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('移除', style: TextStyle(color: t.accent)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await FrameResultStore.instance.remove(record.id);
    if (context.mounted) Navigator.pop(context, true);
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final t = appTheme;
        return Scaffold(
          backgroundColor: const Color(0xFF0B0B0C),
          appBar: AppBar(
            backgroundColor: const Color(0xFF0B0B0C),
            foregroundColor: Colors.white,
            title: Text(record.templateName,
                style: const TextStyle(fontSize: 14.5)),
            actions: [
              IconButton(
                tooltip: '从成品集移除',
                onPressed: () => _delete(context),
                icon: const Icon(Icons.delete_outline, size: 20),
              ),
            ],
          ),
          body: Column(
            children: [
              Expanded(
                child: InteractiveViewer(
                  maxScale: 4,
                  child: Center(
                    child: Image.file(
                      File(previewPath),
                      fit: BoxFit.contain,
                      errorBuilder: (_, _, _) => const Text(
                        '预览图丢了（系统相册里的成片还在）',
                        style: TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                    ),
                  ),
                ),
              ),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(18, 10, 18, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${record.sourceName} · ${record.width}×${record.height}',
                        style: const TextStyle(
                            color: Colors.white, fontSize: 12.5),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '相册文件：Pictures/CamImg/${record.galleryName}'
                        '（重名时系统会自动加序号）',
                        style: TextStyle(
                            color: t.faint.withValues(alpha: 0.9),
                            fontSize: 10.5),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
