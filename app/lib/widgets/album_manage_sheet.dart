import 'dart:io';

import 'package:flutter/material.dart';

import '../models/album.dart';
import '../services/album_store.dart';
import '../theme/app_theme.dart';
import 'album_cover_picker.dart';

/// 相册管理：拖动排序、选封面、重命名 / 清除封面 / 删除。
///
/// 排序以前是两个上下箭头，一张一张挪；相册多了以后要按十几次。
/// 现在改成右侧手柄拖拽。封面也不再只能从「本相册里多选一张」来，
/// 每行菜单里可以直接打开全库选择器。
class AlbumManageSheet extends StatefulWidget {
  const AlbumManageSheet({
    super.key,
    required this.albums,
    required this.onChanged,
    required this.onRename,
    required this.onDelete,
  });

  final List<Album> albums;
  final VoidCallback onChanged;
  final Future<void> Function(Album) onRename;
  final Future<void> Function(Album) onDelete;

  @override
  State<AlbumManageSheet> createState() => _AlbumManageSheetState();
}

class _AlbumManageSheetState extends State<AlbumManageSheet> {
  late List<Album> _albums;

  @override
  void initState() {
    super.initState();
    _albums = List<Album>.from(widget.albums);
  }

  Future<void> _reload() async {
    final next = await AlbumStore.instance.load();
    if (mounted) setState(() => _albums = List<Album>.from(next));
    widget.onChanged();
  }

  /// 拖完先本地重排（不然松手那一帧会跳回原位），再落盘。
  Future<void> _onReorder(int oldIndex, int newIndex) async {
    setState(() {
      _albums = AlbumStore.movedTo(_albums, oldIndex, newIndex);
    });
    await AlbumStore.instance.moveTo(oldIndex, newIndex);
    await _reload();
  }

  Future<void> _pickCover(Album album) async {
    final path = await showAlbumCoverPicker(context);
    if (path == null) return;
    await AlbumStore.instance.setCover(album.id, path);
    await _reload();
  }

  Future<void> _clearCover(Album album) async {
    await AlbumStore.instance.setCover(album.id, null);
    await _reload();
  }

  Future<void> _run(Future<void> Function(Album) action, Album album) async {
    await action(album);
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    return SafeArea(
      top: false,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.72,
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Text('管理相册',
                    style: TextStyle(
                        color: t.text,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: t.mono ? 0.5 : 0)),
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
              child: Text('拖右侧手柄调整顺序；点菜单里的「选择封面」可从全部照片挑。',
                  style: TextStyle(color: t.subtext, fontSize: 10.5)),
            ),
            const SizedBox(height: 8),
            if (_albums.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: Text('还没有相册',
                    style: TextStyle(color: t.faint, fontSize: 12)),
              )
            else
              Flexible(
                child: ReorderableListView.builder(
                  shrinkWrap: true,
                  buildDefaultDragHandles: false,
                  itemCount: _albums.length,
                  onReorderItem: _onReorder,
                  proxyDecorator: (child, index, animation) => Material(
                    color: t.surface,
                    elevation: 4,
                    child: child,
                  ),
                  itemBuilder: (context, i) {
                    final album = _albums[i];
                    return Container(
                      key: ValueKey(album.id),
                      height: 58,
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: t.line.withValues(alpha: 0.6),
                            width: 0.6,
                          ),
                        ),
                      ),
                      child: Row(
                        children: [
                          _cover(album, 36, t),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(album.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: t.text, fontSize: 12.5)),
                                const SizedBox(height: 2),
                                Text(
                                  '${album.count} 张'
                                  '${album.coverPath == null ? '' : ' · 自定义封面'}',
                                  style: TextStyle(
                                      color: t.faint, fontSize: 10),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuButton<String>(
                            tooltip: '更多',
                            color: t.surface,
                            icon: Icon(Icons.more_horiz,
                                size: 18, color: t.subtext),
                            onSelected: (v) {
                              switch (v) {
                                case 'cover':
                                  _pickCover(album);
                                case 'rename':
                                  _run(widget.onRename, album);
                                case 'clearCover':
                                  _clearCover(album);
                                case 'delete':
                                  _run(widget.onDelete, album);
                              }
                            },
                            itemBuilder: (_) => [
                              PopupMenuItem(
                                value: 'cover',
                                height: 38,
                                child: Text('选择封面…',
                                    style: TextStyle(
                                        color: t.text, fontSize: 12)),
                              ),
                              PopupMenuItem(
                                value: 'rename',
                                height: 38,
                                child: Text('重命名',
                                    style: TextStyle(
                                        color: t.text, fontSize: 12)),
                              ),
                              if (album.coverPath != null)
                                PopupMenuItem(
                                  value: 'clearCover',
                                  height: 38,
                                  child: Text('清除封面',
                                      style: TextStyle(
                                          color: t.text, fontSize: 12)),
                                ),
                              PopupMenuItem(
                                value: 'delete',
                                height: 38,
                                child: Text('删除相册',
                                    style: TextStyle(
                                        color: t.danger, fontSize: 12)),
                              ),
                            ],
                          ),
                          // 显式拖拽手柄：移动端默认是长按整行拖动，
                          // 会和行的点击 / 菜单打架，这里只让手柄可拖。
                          ReorderableDragStartListener(
                            index: i,
                            child: SizedBox(
                              width: 32,
                              height: 44,
                              child: Icon(Icons.drag_handle,
                                  size: 18, color: t.faint),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _cover(Album album, double size, AppTheme t) {
    final path = album.effectiveCover;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: t.chip,
        borderRadius: BorderRadius.circular(t.hardEdges ? 0 : 5),
        border: Border.all(color: t.border.withValues(alpha: 0.6), width: 0.7),
      ),
      clipBehavior: Clip.antiAlias,
      child: path == null
          ? Icon(Icons.photo_album_outlined, size: size * 0.45, color: t.faint)
          : Image.file(
              File(path),
              fit: BoxFit.cover,
              cacheWidth: (size * 3).round(),
              errorBuilder: (_, _, _) => Icon(
                  Icons.image_not_supported_outlined,
                  size: size * 0.45,
                  color: t.faint),
            ),
    );
  }
}
