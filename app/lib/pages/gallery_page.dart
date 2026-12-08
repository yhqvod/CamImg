import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_widgets.dart';
import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../adjust/edit_doc.dart';
import '../adjust/edit_renderer.dart';
import '../models/album.dart';
import '../frame/frame_store.dart';
import '../models/export_options.dart';
import '../models/photo.dart';
import '../services/album_store.dart';
import '../services/camera_project.dart';
import '../services/duplicate_finder.dart';
import '../services/edit_clipboard.dart';
import '../services/edit_store.dart';
import '../services/library_service.dart';
import '../services/media_bridge.dart';
import '../services/photo_admin_service.dart';
import '../services/sftp_service.dart';
import '../widgets/album_manage_sheet.dart';
import '../widgets/batch_export_sheet.dart';
import '../widgets/camera_project_sheet.dart';
import '../widgets/duplicate_sheet.dart';
import '../widgets/inline_toast.dart';
import '../widgets/photo_thumb.dart';
import 'frame_page.dart';
import 'viewer_page.dart';

Color get _kSub => appTheme.subtext;
Color get _kAccent => appTheme.accent;
Color get _kText => appTheme.text;
enum _Filter { all, flagged, rated, edited, raw, jpeg }

enum _Sort { newest, oldest, rating, name }

/// 当前浏览的分组：全部照片 / 某一天 / 某个相册。
class _Group {
  final String kind; // all | day | album
  final String? key;

  const _Group._(this.kind, this.key);

  static const all = _Group._('all', null);

  const _Group.day(String day) : this._('day', day);
  const _Group.album(String id) : this._('album', id);

  bool get isAll => kind == 'all';
  bool get isDay => kind == 'day';
  bool get isAlbum => kind == 'album';
  String? get albumId => isAlbum ? key : null;

  bool sameAs(_Group other) => other.kind == kind && other.key == key;
}

/// 照片库：网格浏览 + 筛选排序 + 星级收藏 + 多选批量应用编辑设置。
class GalleryPage extends StatefulWidget {
  const GalleryPage({super.key});

  @override
  State<GalleryPage> createState() => _GalleryPageState();
}

class _GalleryPageState extends State<GalleryPage> {
  final LibraryService _library = LibraryService();
  final SftpService _sftp = SftpService();

  String? _dir;
  List<Photo> _photos = [];
  Map<String, PhotoRecord> _records = {};
  List<Album> _albums = [];
  Timer? _timer;
  bool _loading = true;
  bool _importing = false;

  _Filter _filter = _Filter.all;
  _Sort _sort = _Sort.newest;
  _Group _group = _Group.all;
  int _columns = 3;
  bool _selectionMode = false;
  final Set<String> _selected = {};

  /// 页内提示条（见 [InlineToastBar]）。不用 `SnackBar`：它的自动关闭计时
  /// 依赖 `ScaffoldMessenger` 的内部状态，实测会「一坏到底」——某一次没建起
  /// 计时器，之后这个 messenger 的提示全都不走，删完照片那条 5 秒的撤销条
  /// 能挂到用户杀进程为止（相框页当初就是为这个换掉的）。自己拿 Timer 管。
  String? _toastText;
  Timer? _toastTimer;
  int _toastSeq = 0;
  VoidCallback? _toastUndo;

  @override
  void initState() {
    super.initState();
    EditChangeBus.instance.version.addListener(_onEditChanged);
    _init();
  }

  @override
  void dispose() {
    EditChangeBus.instance.version.removeListener(_onEditChanged);
    _timer?.cancel();
    _toastTimer?.cancel();
    super.dispose();
  }

  void _onEditChanged() => _refresh();

  Future<void> _init() async {
    _dir = await _sftp.getIncomingDir();
    await _refresh();
    _timer = Timer.periodic(const Duration(seconds: 3), (_) => _refresh());
    // 顺手清掉废纸篓里超过保留期的照片，不阻塞首屏。
    unawaited(PhotoAdminService.instance
        .purgeExpired()
        .catchError((_) => 0)
        .then((n) {
      if (n > 0) debugPrint('废纸篓清理了 $n 个过期文件');
    }));
  }

  Future<void> _refresh() async {
    final dir = _dir;
    if (dir == null) return;
    final photos = await _library.scan(dir);
    final records = await EditStore.instance.loadMany(
      photos.map((p) => p.path).toList(),
    );
    final albums = await AlbumStore.instance.load();
    if (mounted) {
      setState(() {
        _photos = photos;
        _records = records;
        _albums = albums;
        _loading = false;
        // 只清理文件已消失的选中项，其余保持不动（批量操作后可继续操作同一批）。
        final alive = photos.map((p) => p.path).toSet();
        _selected.removeWhere((p) => !alive.contains(p));
      });
    }
  }

  PhotoRecord _recordOf(Photo p) => _records[p.path] ?? PhotoRecord.empty;

  Album? _albumById(String id) {
    for (final a in _albums) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// 分组用的日期键 `yyyy-MM-dd`，取自文件修改时间（相机推送时保留拍摄时间）。
  static String _dayKey(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

  String _dayLabel(String key) {
    final now = DateTime.now();
    if (key == _dayKey(now)) return '今天';
    if (key == _dayKey(now.subtract(const Duration(days: 1)))) return '昨天';
    final p = key.split('-');
    if (p.length == 3) {
      return int.parse(p[0]) == now.year
          ? '${int.parse(p[1])} 月 ${int.parse(p[2])} 日'
          : key;
    }
    return key;
  }

  /// 当前照片库里出现过的日期，倒序。
  List<String> _dayKeys() {
    final keys = <String>{};
    for (final p in _photos) {
      keys.add(_dayKey(p.modified));
    }
    final list = keys.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  int _countOnDay(String key) =>
      _photos.where((p) => _dayKey(p.modified) == key).length;

  List<Photo> get _visible {
    Set<String>? albumPaths;
    if (_group.isAlbum) {
      albumPaths = _albumById(_group.albumId!)?.photoPaths.toSet() ?? <String>{};
    }

    final list = _photos.where((p) {
      final r = _recordOf(p);
      if (_group.isDay && _dayKey(p.modified) != _group.key) return false;
      if (albumPaths != null && !albumPaths.contains(p.path)) return false;
      return switch (_filter) {
        _Filter.all => true,
        _Filter.flagged => r.flagged,
        _Filter.rated => r.rating > 0,
        _Filter.edited => !r.doc.isDefault,
        _Filter.raw => p.isRaw,
        _Filter.jpeg => !p.isRaw,
      };
    }).toList();

    switch (_sort) {
      case _Sort.newest:
        list.sort((a, b) => b.modified.compareTo(a.modified));
      case _Sort.oldest:
        list.sort((a, b) => a.modified.compareTo(b.modified));
      case _Sort.rating:
        list.sort((a, b) {
          final byRating =
              _recordOf(b).rating.compareTo(_recordOf(a).rating);
          return byRating != 0
              ? byRating
              : b.modified.compareTo(a.modified);
        });
      case _Sort.name:
        list.sort((a, b) => a.fileName.compareTo(b.fileName));
    }
    return list;
  }

  void _openViewer(int index) {
    final visible = _visible;
    Navigator.push<ViewerDeleteResult>(
      context,
      MaterialPageRoute<ViewerDeleteResult>(
        builder: (_) => ViewerPage(photos: visible, initialIndex: index),
      ),
    ).then((deleted) {
      _refresh();
      if (deleted == null || !mounted) return;
      // 大图页删完就 pop 了，撤销条由这里弹——提示条的计时器归这一页的
      // State 管，才会到点自己走（大图页自己 showSnackBar 时抓到的是
      // 本页的 messenger，计时器没人管，那条提示会一直挂着）。
      _toastWithUndo(
        '已删除 ${deleted.fileName}',
        deleted.trashed,
        albumMap: {
          for (final id in deleted.albumIds) id: [deleted.photoPath],
        },
      );
    });
  }

  void _toggleSelect(String path) {
    setState(() {
      if (_selected.contains(path)) {
        _selected.remove(path);
      } else {
        _selected.add(path);
      }
    });
  }

  Future<void> _batchPaste() async {
    final copied = EditClipboard.instance.doc;
    if (copied == null) {
      _toast('剪贴板里还没有编辑设置，请先在一张照片里复制');
      return;
    }
    final count = _selected.length;
    for (final path in _selected.toList()) {
      final rec = await EditStore.instance.load(path);
      final history = List<HistoryEntry>.from(rec.history)
        ..add(HistoryEntry(
          label: '批量粘贴设置',
          time: DateTime.now(),
          doc: copied,
        ));
      await EditStore.instance.save(
        path,
        rec.copyWith(doc: copied, history: history, historyIndex: history.length - 1),
      );
    }
    await _refresh();
    // 批量操作后保留当前选择，方便连续做多项操作。
    _toast('已把设置应用到 $count 张照片');
  }

  Future<void> _batchRate(int rating) async {
    final count = _selected.length;
    for (final path in _selected.toList()) {
      final rec = await EditStore.instance.load(path);
      await EditStore.instance.save(path, rec.copyWith(rating: rating));
    }
    await _refresh();
    _toast(rating == 0
        ? '已清除 $count 张照片的星级'
        : '已把 $count 张照片评为 $rating 星');
  }

  Future<void> _batchFlag() async {
    final count = _selected.length;
    for (final path in _selected.toList()) {
      final rec = await EditStore.instance.load(path);
      await EditStore.instance.save(path, rec.copyWith(flagged: true));
    }
    await _refresh();
    _toast('已把 $count 张照片标记为收藏');
  }

  /// 简单的单行文本输入对话框。
  Future<String?> _promptText(String title, String hint,
      {String initial = ''}) async {
    final controller = TextEditingController(text: initial);
    final result = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: appTheme.photoBg,
        title: Text(title, style: TextStyle(fontSize: 15, color: _kText)),
        content: TextField(
          controller: controller,
          autofocus: true,
          style: TextStyle(fontSize: 13, color: _kText),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: TextStyle(color: _kSub, fontSize: 12),
          ),
          onSubmitted: (v) => Navigator.pop(dialogContext, v),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: Text('取消', style: TextStyle(color: _kSub)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, controller.text),
            child: const Text('确定'),
          ),
        ],
      ),
    );
    // 对话框关闭动画期间 TextField 还持有 controller，立刻 dispose 会
    // 触发 framework 的 _dependents 断言（红屏），延迟到动画结束再释放。
    Future.delayed(const Duration(milliseconds: 500), controller.dispose);
    if (result == null) return null;
    final trimmed = result.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  Future<void> _createAlbum({List<String>? withPhotos}) async {
    final name = await _promptText('新建相册', '例如：11 月海边外拍');
    if (name == null) return;
    final album = await AlbumStore.instance.create(name);
    if (withPhotos != null && withPhotos.isNotEmpty) {
      await AlbumStore.instance.addPhotos(album.id, withPhotos);
    }
    await _refresh();
    setState(() => _group = _Group.album(album.id));
    _toast(withPhotos == null || withPhotos.isEmpty
        ? '已创建相册「${album.name}」'
        : '已把 ${withPhotos.length} 张照片放进「${album.name}」');
  }

  Future<void> _renameAlbum(Album album) async {
    final name =
        await _promptText('重命名相册', '相册名称', initial: album.name);
    if (name == null) return;
    await AlbumStore.instance.rename(album.id, name);
    await _refresh();
    _toast('已重命名为「$name」');
  }

  Future<void> _deleteAlbum(Album album) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: appTheme.photoBg,
        title: Text('删除相册「${album.name}」？',
            style: TextStyle(fontSize: 15, color: _kText)),
        content: Text(
          '只删除相册本身，里面的照片不会被删除，也不会影响任何编辑记录。',
          style: TextStyle(fontSize: 12, color: _kSub, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('取消', style: TextStyle(color: _kSub)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('删除相册',
                style: TextStyle(color: appTheme.danger)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    await AlbumStore.instance.remove(album.id);
    if (mounted) setState(() => _group = _Group.all);
    await _refresh();
    _toast('已删除相册「${album.name}」');
  }

  /// 把当前选中的照片加入相册（可选「新建相册并加入」）。
  Future<void> _addToAlbum() async {
    if (_selected.isEmpty) return;
    final albums = await AlbumStore.instance.load();
    if (!mounted) return;
    final count = _selected.length;
    final choice = await showDialog<String>(
      context: context,
      builder: (dialogContext) => SimpleDialog(
        backgroundColor: appTheme.photoBg,
        titlePadding: const EdgeInsets.fromLTRB(20, 18, 20, 6),
        contentPadding: const EdgeInsets.only(bottom: 12),
        title: Text('把 $count 张照片加入相册',
            style: TextStyle(fontSize: 14, color: _kText)),
        children: [
          for (final a in albums)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(dialogContext, a.id),
              child: Row(
                children: [
                  Expanded(
                    child: Text(a.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: _kText)),
                  ),
                  SizedBox(width: 10),
                  Text('${a.count} 张',
                      style: TextStyle(fontSize: 11, color: _kSub)),
                ],
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, '__new__'),
            child: Text('＋ 新建相册…',
                style: TextStyle(fontSize: 13, color: _kAccent)),
          ),
        ],
      ),
    );
    if (choice == null) return;

    if (choice == '__new__') {
      await _createAlbum(withPhotos: _selected.toList());
      return;
    }
    final n = await AlbumStore.instance.addPhotos(choice, _selected.toList());
    await _refresh();
    final album = _albumById(choice);
    _toast(n > 0
        ? '已把 $n 张照片加入「${album?.name ?? '相册'}」'
        : '这些照片都已在相册里了');
  }

  Future<void> _confirmDelete() async {
    if (_selected.isEmpty) return;
    final count = _selected.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: appTheme.photoBg,
        title: Text('删除 $count 张照片？',
            style: TextStyle(fontSize: 15, color: _kText)),
        content: Text(
          '照片和它的编辑记录会移到应用内废纸篓，24 小时后自动清理，这期间可以撤销。',
          style: TextStyle(fontSize: 12, color: _kSub, height: 1.5),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('取消', style: TextStyle(color: _kSub)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('删除', style: TextStyle(color: appTheme.danger)),
          ),
        ],
      ),
    );
    if (ok != true) return;

    final paths = _selected.toList();
    // 记下这些照片原本属于哪些相册，撤销时一并恢复。
    final albumMap = <String, List<String>>{
      for (final a in _albums)
        if (a.photoPaths.any(paths.contains))
          a.id: a.photoPaths.where(paths.contains).toList(),
    };
    final trashed = await PhotoAdminService.instance.trash(paths);
    // 相册里只存路径引用，照片删掉后同步清理，避免出现死链。
    await AlbumStore.instance.removePhotos(paths);
    setState(() => _selected.clear());
    await _refresh();
    if (!mounted) return;
    if (trashed.isEmpty) {
      _toast('删除失败：文件可能已被移除');
      return;
    }
    _toastWithUndo('已删除 ${trashed.length} 张照片', trashed, albumMap: albumMap);
  }

  /// 带「撤销」的提示条：撤销把照片从废纸篓搬回原位，编辑记录与相册归属一并恢复。
  ///
  /// 走页内提示条而不是 `SnackBar`：删除是**最需要提示会自己走**的操作——
  /// 它盖在网格底部，不走就一直挡着最后一行照片（v1.3.36 实测：删完一张，
  /// 那条「已删除…撤销」挂了整整一屏时间，用户只能杀进程）。
  void _toastWithUndo(
    String text,
    List<TrashedPhoto> trashed, {
    Map<String, List<String>> albumMap = const {},
    int seconds = 5,
  }) {
    _toast(
      text,
      seconds: seconds,
      undo: () async {
        final n = await PhotoAdminService.instance.restore(trashed);
        for (final e in albumMap.entries) {
          await AlbumStore.instance.addPhotos(e.key, e.value);
        }
        await _refresh();
        _toast(n > 0 ? '已恢复 $n 张照片' : '照片已无法恢复');
      },
    );
  }

  /// 加相框：先选模板（带当前照片的真实预览），再进批量导出面板。
  Future<void> _batchFrame() async {
    final paths = _selected.toList();
    final picked = _photos.where((p) => paths.contains(p.path)).toList()
      ..sort((a, b) => b.modified.compareTo(a.modified));
    if (picked.isEmpty) return;
    final sel = await Navigator.push<FrameSelection>(
      context,
      MaterialPageRoute(
        builder: (_) => FramePage(photos: picked),
      ),
    );
    if (sel == null || !mounted) return;
    final store = FrameStore.instance;
    final prefs = await store.load();
    await store.save(prefs.copyWith(
      templateId: sel.templateId,
      adjust: sel.adjust,
      custom: sel.custom,
      enabled: true,
    ));
    if (!mounted) return;
    await showBatchExportSheet(
      context,
      photos: picked,
      initial: ExportOptions.defaults.copyWith(
        frameEnabled: sel.enabled,
        frameTemplateId: sel.templateId,
        frameAdjust: sel.adjust,
        frameCustom: sel.custom,
        frameOverrides: sel.overrides,
      ),
    );
  }

  Future<void> _batchExport() async {
    final paths = _selected.toList();
    final picked = _photos.where((p) => paths.contains(p.path)).toList()
      ..sort((a, b) => b.modified.compareTo(a.modified));
    if (picked.isEmpty) return;
    await showBatchExportSheet(context, photos: picked, initial: ExportOptions.defaults);
  }

  /// 页内提示：到点必走。`undo` 给了就在右侧挂「撤销」。
  ///
  /// 计时器归 State 管，不用 `SnackBar`（原因见 [InlineToastBar] 的注释）。
  /// 连弹两次同一句话靠 [_toastSeq] 递增，`AnimatedSwitcher` 才认得出是新的一条。
  void _toast(String text, {VoidCallback? undo, int seconds = 2}) {
    if (!mounted) return;
    _toastTimer?.cancel();
    setState(() {
      _toastText = text;
      _toastUndo = undo;
      _toastSeq++;
    });
    _toastTimer = Timer(Duration(seconds: seconds), () {
      if (!mounted) return;
      setState(() {
        _toastText = null;
        _toastUndo = null;
      });
    });
  }

  /// 从系统相册/文件管理器多选照片，复制进接收目录。
  ///
  /// 以前进照片的路只有相机 SFTP 推送，手机里现成的照片根本进不来。
  /// 这里走系统的 SAF 选择器（不需要任何存储权限），选中的文件由原生层
  /// 流式复制进 `incoming/`，随后一次 [_refresh] 就会出现在网格里。
  Future<void> _importFromGallery() async {
    final dir = _dir;
    if (dir == null || _importing) return;
    setState(() => _importing = true);
    try {
      final res = await MediaBridge.importPhotos(dir);
      if (!mounted) return;
      if (res == null) return; // 用户取消，不打扰
      await _refresh();
      if (!mounted) return;
      _toast(res.toastMessage());
    } catch (e) {
      if (mounted) _toast('导入失败：$e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  String get _groupTitle {
    if (_group.isAll) return '';
    if (_group.isDay) return _dayLabel(_group.key!);
    return _albumById(_group.albumId!)?.name ?? '相册';
  }

  /// 相册封面：有手动封面用封面，否则用第一张；RAW 解码失败时退回占位图标。
  Widget _albumCover(Album album, double size) {
    final path = album.effectiveCover;
    final t = appTheme;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: t.chip,
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: t.border.withValues(alpha: 0.55), width: 0.6),
      ),
      clipBehavior: Clip.antiAlias,
      child: path == null
          ? Icon(Icons.photo_album_outlined,
              size: size * 0.55, color: t.faint)
          : Image.file(
              File(path),
              fit: BoxFit.cover,
              cacheWidth: (size * 3).round(),
              errorBuilder: (_, _, _) => Icon(
                  Icons.image_not_supported_outlined,
                  size: size * 0.55,
                  color: t.faint),
            ),
    );
  }

  Future<void> _openAlbumManage() async {
    final albums = await AlbumStore.instance.load();
    if (!mounted) return;
    final t = appTheme;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.surface,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(t.radius > 8 ? t.radius : 2),
        ),
      ),
      builder: (_) => AlbumManageSheet(
        albums: albums,
        onChanged: _refresh,
        onRename: _renameAlbum,
        onDelete: _deleteAlbum,
      ),
    );
    await _refresh();
  }

  /// 多选一张时把它设为当前相册的封面。
  Future<void> _setAlbumCover() async {
    final albumId = _group.albumId;
    if (albumId == null || _selected.length != 1) return;
    await AlbumStore.instance.setCover(albumId, _selected.first);
    await _refresh();
    _toast('已设为相册封面');
  }

  Future<void> _findDuplicates() async {
    if (_photos.length < 2) {
      _toast('照片太少，不需要查重');
      return;
    }
    _toast('正在比对 ${_photos.length} 张照片…');
    final groups = await DuplicateFinder.find(_photos);
    if (!mounted) return;
    if (groups.isEmpty) {
      _toast('没有发现重复照片');
      return;
    }
    final t = appTheme;
    await showModalBottomSheet<void>(
      context: context,
      backgroundColor: t.surface,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(t.radius > 8 ? t.radius : 2),
        ),
      ),
      builder: (_) => DuplicateSheet(groups: groups, onClean: _cleanDuplicates),
    );
    await _refresh();
  }

  /// 按「相机 + 拍摄日」自动建工程：读 EXIF 拿机身和拍摄时间，聚合成相册。
  ///
  /// 读 EXIF 要逐张扫文件头（最多 512KB），所以只在用户主动点的时候跑，
  /// 3 秒一次的自动刷新不会碰它。
  Future<void> _autoProjects() async {
    if (_photos.isEmpty) {
      _toast('照片库里还没有照片');
      return;
    }
    _toast('正在读取 ${_photos.length} 张照片的相机信息…');
    final shots = await CameraProjectPlanner.readShots(_photos);
    if (!mounted) return;
    final projects = CameraProjectPlanner.group(shots);
    if (projects.isEmpty) {
      _toast('没有可用于建工程的照片');
      return;
    }
    final existing = _albums.map((a) => a.id).toSet();
    final t = appTheme;
    final result = await showModalBottomSheet<CameraProjectResult>(
      context: context,
      backgroundColor: t.surface,
      isScrollControlled: true,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(t.radius > 8 ? t.radius : 2),
        ),
      ),
      builder: (_) => CameraProjectSheet(
        projects: projects,
        existingIds: existing,
        onApply: CameraProjectPlanner.apply,
      ),
    );
    await _refresh();
    if (!mounted || result == null) return;
    if (result.created > 0) {
      _toast('已创建 ${result.created} 个工程，共并入 ${result.photos} 张照片');
    } else if (result.photos > 0) {
      _toast('已补进 ${result.photos} 张新照片');
    } else {
      _toast('工程都已存在，没有新照片');
    }
  }

  /// 清理一组重复：保留最新，其余移入废纸篓，并给出可撤销提示。
  Future<bool> _cleanDuplicates(List<Photo> removable) async {
    if (removable.isEmpty) return false;
    final t = appTheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: t.surface,
        title: Text('清理 ${removable.length} 张重复照片？',
            style: TextStyle(fontSize: 15, color: t.text)),
        content: Text('每组保留最新的一张，其余移到废纸篓，24 小时内可以撤销。',
            style: TextStyle(fontSize: 12, color: t.subtext, height: 1.5)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text('取消', style: TextStyle(color: t.subtext)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text('清理', style: TextStyle(color: t.danger)),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return false;

    final paths = removable.map((p) => p.path).toList();
    // 先记下相册归属，撤销时放回去。
    final albums = <String, List<Album>>{};
    for (final path in paths) {
      albums[path] = await AlbumStore.instance.albumsOf(path);
    }

    final trashed = await PhotoAdminService.instance.trash(paths);
    await AlbumStore.instance.removePhotos(paths);
    await _refresh();
    if (!mounted || trashed.isEmpty) return trashed.isNotEmpty;

    // 走页内提示条（原因见 [_toast]）。查重清理一次删的可能是几十张，
    // 「撤销」尤其不能丢——提示条要是常驻或提前消失，用户就没法恢复。
    _toast(
      '已清理 ${trashed.length} 张重复照片',
      seconds: 6,
      undo: () async {
        final n = await PhotoAdminService.instance.restore(trashed);
        for (final entry in albums.entries) {
          for (final album in entry.value) {
            await AlbumStore.instance.addPhotos(album.id, [entry.key]);
          }
        }
        await _refresh();
        _toast(n > 0 ? '已恢复 $n 张照片' : '照片已无法恢复');
      },
    );
    return true;
  }

  /// 分组菜单里的一行：名称 + 数量 + 选中勾。
  PopupMenuItem<String> _groupItem(
    String value,
    String label, {
    int? count,
    bool selected = false,
    bool accent = false,
    bool danger = false,
    Widget? leading,
  }) {
    final color =
        danger ? appTheme.danger : (accent ? _kAccent : (selected ? _kAccent : _kText));
    return PopupMenuItem<String>(
      value: value,
      height: 38,
      child: Row(
        children: [
          if (leading != null) ...[leading, const SizedBox(width: 8)],
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                color: color,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
          if (count != null) ...[
            SizedBox(width: 10),
            Text('$count', style: TextStyle(fontSize: 11, color: _kSub)),
          ],
          if (selected) ...[
            const SizedBox(width: 6),
            Icon(Icons.check, size: 13, color: color),
          ],
        ],
      ),
    );
  }

  Widget _buildGroupMenu() {
    return PopupMenuButton<String>(
      tooltip: '相册与分组',
      icon: Icon(Icons.photo_library_outlined, size: 19),
      color: appTheme.surface,
      onSelected: (v) async {
        if (v == '__all__') {
          setState(() => _group = _Group.all);
        } else if (v == '__newalbum__') {
          await _createAlbum();
        } else if (v == '__managealbums__') {
          await _openAlbumManage();
        } else if (v == '__duplicates__') {
          await _findDuplicates();
        } else if (v == '__cameraprojects__') {
          await _autoProjects();
        } else if (v == '__renamealbum__') {
          final a = _albumById(_group.albumId ?? '');
          if (a != null) await _renameAlbum(a);
        } else if (v == '__deletealbum__') {
          final a = _albumById(_group.albumId ?? '');
          if (a != null) await _deleteAlbum(a);
        } else if (v.startsWith('day|')) {
          setState(() => _group = _Group.day(v.substring(4)));
        } else if (v.startsWith('album|')) {
          setState(() => _group = _Group.album(v.substring(6)));
        }
      },
      itemBuilder: (_) => [
        _groupItem('__all__', '全部照片',
            count: _photos.length, selected: _group.isAll),
        PopupMenuDivider(),
        PopupMenuItem<String>(
          enabled: false,
          height: 26,
          child: Text('按日期',
              style: TextStyle(fontSize: 10, color: _kSub)),
        ),
        for (final d in _dayKeys())
          _groupItem('day|$d', _dayLabel(d),
              count: _countOnDay(d),
              selected: _group.isDay && _group.key == d),
        PopupMenuDivider(),
        PopupMenuItem<String>(
          enabled: false,
          height: 26,
          child: Text('我的相册',
              style: TextStyle(fontSize: 10, color: _kSub)),
        ),
        for (final a in _albums)
          _groupItem('album|${a.id}', a.name,
              count: a.count,
              selected: _group.albumId == a.id,
              leading: _albumCover(a, 24)),
        _groupItem('__newalbum__', '＋ 新建相册…', accent: true),
        if (_albums.isNotEmpty) _groupItem('__managealbums__', '管理相册…'),
        if (_group.isAlbum) ...[
          const PopupMenuDivider(),
          _groupItem('__renamealbum__', '重命名相册'),
          _groupItem('__deletealbum__', '删除相册', danger: true),
        ],
        const PopupMenuDivider(),
        _groupItem('__duplicates__', '查找重复照片…'),
        _groupItem('__cameraprojects__', '按相机自动建工程…'),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // 只重建页面内容：切主题时不碰 Navigator 栈。
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) => Scaffold(
      appBar: AppBar(
        // 标题固定在左边：之前用 AppBar 默认居中，标题会随副标题长度左右浮动，
        // 和下面的筛选条、网格左边缘对不齐。
        centerTitle: false,
        titleSpacing: 16,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                Text('照片库', style: themedTitleStyle(appTheme)),
                if (!_loading) ...[
                  const SizedBox(width: 8),
                  Text('${_visible.length}/${_photos.length}',
                      style: TextStyle(fontSize: 11, color: _kSub)),
                ],
              ],
            ),
            if (!_group.isAll)
              Text(_groupTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 10, color: _kSub)),
          ],
        ),
        actions: [
          // 导入放在最前面：以前只有相机推图这一条路，手机里现成的照片
          // 进不来，「用自己照片试相框」根本做不到。
          IconButton(
            tooltip: '从手机相册导入',
            icon: _importing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.add_photo_alternate_outlined, size: 21),
            onPressed: _importing ? null : _importFromGallery,
          ),
          _buildGroupMenu(),
          PopupMenuButton<_Sort>(
            icon: Icon(Icons.sort, size: 20),
            color: appTheme.surface,
            onSelected: (v) => setState(() => _sort = v),
            itemBuilder: (_) => const [
              PopupMenuItem(value: _Sort.newest, child: _SortItem('最新优先')),
              PopupMenuItem(value: _Sort.oldest, child: _SortItem('最早优先')),
              PopupMenuItem(value: _Sort.rating, child: _SortItem('按星级')),
              PopupMenuItem(value: _Sort.name, child: _SortItem('按文件名')),
            ],
          ),
          IconButton(
            tooltip: '切换网格密度',
            icon: const Icon(Icons.grid_view, size: 20),
            onPressed: () => setState(
                () => _columns = _columns == 3 ? 4 : (_columns == 4 ? 5 : 3)),
          ),
          IconButton(
            tooltip: _selectionMode ? '退出多选' : '多选',
            icon: Icon(_selectionMode ? Icons.close : Icons.checklist,
                size: 20),
            onPressed: () => setState(() {
              _selectionMode = !_selectionMode;
              _selected.clear();
            }),
          ),
        ],
      ),
      body: themedSurface(
        child: Stack(
          children: [
            Column(
              children: [
                _buildFilterBar(),
                if (_selectionMode) _buildSelectionBar(),
                Expanded(child: _buildBody()),
              ],
            ),
            // 提示条浮在网格最后一行上面，6dp 边距；不进 Column 是为了不
            // 让它的出现/消失把网格高度顶来顶去。
            //
            // 必须用 `Positioned`（相框页踩过这个坑）：`Stack` 给非定位子
            // 节点的是 loose 约束，`Align` 在里面撑不满，提示条会挂在屏幕
            // 正中、背景竖条被拉成一整块灰。
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: InlineToastBar(
                text: _toastText,
                seq: _toastSeq,
                onAction: _toastUndo,
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Widget _buildFilterBar() {
    const labels = {
      _Filter.all: '全部',
      _Filter.flagged: '收藏',
      _Filter.rated: '已评分',
      _Filter.edited: '已编辑',
      _Filter.raw: 'RAW',
      // 这一档是「非 RAW 的一切」，PNG 也在里面（第 112 轮修好导入后）。
      // 继续写 JPEG 会让人以为 PNG 被排除在筛选外。
      _Filter.jpeg: 'JPEG/PNG',
    };
    return SizedBox(
      // 横向能滚，但高度要跟字号走：大字体下定高 38 会把筛选字上下切。
      height: MediaQuery.textScalerOf(context).scale(38),
      child: ListView.separated(
        padding: const EdgeInsets.symmetric(horizontal: 10),
        scrollDirection: Axis.horizontal,
        itemCount: _Filter.values.length,
        separatorBuilder: (_, _) => const SizedBox(width: 7),
        itemBuilder: (context, i) {
          final f = _Filter.values[i];
          final selected = f == _filter;
          return Padding(
            padding: const EdgeInsets.only(right: 2),
            child: ThemedChip(
              label: labels[f]!,
              selected: selected,
              onTap: () => setState(() => _filter = f),
            ),
          );
        },
      ),
    );
  }

  /// 全选当前筛选。已经全选时再点就是取消全选。
  void _toggleSelectAll() {
    final visible = _visible.map((p) => p.path).toList();
    final allSelected =
        visible.isNotEmpty && visible.every(_selected.contains);
    setState(() {
      if (allSelected) {
        _selected.removeAll(visible);
      } else {
        _selected.addAll(visible);
      }
    });
  }

  Widget _buildSelectionBar() {
    final visible = _visible.map((p) => p.path).toList();
    final allSelected =
        visible.isNotEmpty && visible.every(_selected.contains);
    return Container(
      // 最小高度：大字体时这一行要能自己长高，不能把里面的字压扁。
      constraints: const BoxConstraints(minHeight: 42),
      color: appTheme.surface,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          IconButton(
            tooltip: allSelected ? '取消全选' : '全选当前筛选',
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints.tightFor(width: 26, height: 26),
            style: IconButton.styleFrom(
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              padding: EdgeInsets.zero,
              minimumSize: const Size(26, 26),
            ),
            icon: Icon(
              allSelected ? Icons.deselect : Icons.select_all,
              size: 17,
              color: _kAccent,
            ),
            onPressed: _toggleSelectAll,
          ),
          const SizedBox(width: 4),
          Text('已选 ${_selected.length}/${visible.length}',
              style: TextStyle(color: _kText, fontSize: 11.5)),
          const SizedBox(width: 6),
          // 动作按钮放进横向滚动区：窄屏 + 大字号时以前会直接
          // RenderFlex 溢出（右上角黄色警告条），现在永远不会。
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  IconButton(
                    tooltip: '加入相册',
                    padding: EdgeInsets.zero,
                    constraints:
                        const BoxConstraints.tightFor(width: 30, height: 30),
                    style: IconButton.styleFrom(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      padding: EdgeInsets.zero,
                      minimumSize: const Size(30, 30),
                    ),
                    icon: Icon(Icons.library_add_outlined,
                        size: 16, color: _kAccent),
                    onPressed: _selected.isEmpty ? null : _addToAlbum,
                  ),
                  if (_group.isAlbum && _selected.length == 1)
                    IconButton(
                      tooltip: '设为相册封面',
                      padding: EdgeInsets.zero,
                      constraints:
                          const BoxConstraints.tightFor(width: 30, height: 30),
                      style: IconButton.styleFrom(
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(30, 30),
                      ),
                      icon: Icon(Icons.wallpaper, size: 16, color: _kAccent),
                      onPressed: _setAlbumCover,
                    ),
                  _barAction('相框', _selected.isEmpty ? null : _batchFrame),
                  _barAction('导出', _selected.isEmpty ? null : _batchExport),
                  _barAction(
                      '粘贴设置', _selected.isEmpty ? null : _batchPaste),
                  _RateMenu(
                    enabled: _selected.isNotEmpty,
                    onSelected: _batchRate,
                  ),
                  _barAction('收藏', _selected.isEmpty ? null : _batchFlag),
                  _barAction('删除', _selected.isEmpty ? null : _confirmDelete,
                      danger: true),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 选择栏上的文字动作。padding 压到 6 是为了七个动作能一屏排下。
  Widget _barAction(String label, VoidCallback? onTap, {bool danger = false}) {
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        minimumSize: const Size(0, 30),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: Text(
        label,
        style: TextStyle(fontSize: 11, color: danger ? appTheme.danger : null),
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return Center(
        child: CircularProgressIndicator(color: _kAccent, strokeWidth: 2),
      );
    }
    final visible = _visible;
    if (visible.isEmpty) {
      final title = _photos.isEmpty
          ? '还没有照片'
          : _group.isAlbum
              ? '相册「$_groupTitle」还是空的'
              : _group.isDay
                  ? '这一天没有照片'
                  : '当前筛选下没有照片';
      final hint = _photos.isEmpty
          ? '用相机推送，或直接从手机相册导入'
          : _group.isAlbum
              ? '选中照片后点顶部的相册图标加入'
              : '试试切换到「全部照片」';
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              width: 72,
              height: 72,
              decoration: BoxDecoration(
                color: appTheme.surface,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Icon(Icons.photo_library_outlined,
                  size: 32, color: appTheme.faint),
            ),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: TextStyle(
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                  color: _kText),
            ),
            SizedBox(height: 6),
            Text(
              hint,
              style: TextStyle(fontSize: 12, color: _kSub),
            ),
            if (_photos.isEmpty) ...[
              const SizedBox(height: 18),
              FilledButton.tonalIcon(
                onPressed: _importing ? null : _importFromGallery,
                icon: _importing
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Icon(Icons.add_photo_alternate_outlined, size: 17),
                label: Text(_importing ? '正在导入…' : '从手机相册导入'),
              ),
            ],
          ],
        ),
      );
    }
    final t = appTheme;
    return GridView.builder(
      padding: EdgeInsets.all(t.gridGap),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: _columns,
        crossAxisSpacing: t.gridGap,
        mainAxisSpacing: t.gridGap,
      ),
      itemCount: visible.length,
      itemBuilder: (context, i) {
        final photo = visible[i];
        final rec = _recordOf(photo);
        final selected = _selected.contains(photo.path);
        Widget thumb = PhotoThumb(photo: photo);
        thumb = ClipRRect(
          borderRadius: BorderRadius.circular(t.tileRadius),
          child: thumb,
        );
        if (t.paper || t.hardEdges) {
          thumb = Container(
            padding: EdgeInsets.all(t.paper ? 3 : 0),
            decoration: BoxDecoration(
              color: t.paper ? t.surface : null,
              borderRadius: BorderRadius.circular(t.tileRadius),
              border: t.hardEdges
                  ? Border.all(color: t.border, width: 0.8)
                  : null,
            ),
            child: thumb,
          );
        }
        if (selected) {
          thumb = ColorFiltered(
            colorFilter: ColorFilter.mode(
              t.accent.withValues(alpha: 0.4),
              BlendMode.srcATop,
            ),
            child: thumb,
          );
        }
        return GestureDetector(
          onTap: () {
            if (_selectionMode) {
              _toggleSelect(photo.path);
            } else {
              _openViewer(i);
            }
          },
          onLongPress: () {
            if (!_selectionMode) setState(() => _selectionMode = true);
            _toggleSelect(photo.path);
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              thumb,
              if (photo.isRaw && !_selectionMode)
                const Positioned(
                  right: 4,
                  top: 4,
                  child: _Badge('RAW'),
                ),
              if (_selectionMode)
                // 多选时 RAW 徽标与方形选框排成一行，徽标在选框左边，避免互相遮挡。
                Positioned(
                  right: 4,
                  top: 4,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (photo.isRaw) ...[
                        const _Badge('RAW'),
                        const SizedBox(width: 4),
                      ],
                      _SelectBox(selected: selected),
                    ],
                  ),
                ),
              if (!rec.doc.isDefault)
                const Positioned(
                  left: 4,
                  top: 4,
                  child: _Dot(),
                ),
              if (rec.flagged)
                Positioned(
                  right: 4,
                  bottom: 4,
                  child: Icon(Icons.flag, size: 14, color: _kAccent),
                ),
              if (rec.rating > 0)
                Positioned(
                  left: 4,
                  bottom: 4,
                  child: Text(
                    List.filled(rec.rating, '★').join(),
                    style: TextStyle(
                      fontSize: 9,
                      color: appTheme.star,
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

class _SortItem extends StatelessWidget {
  const _SortItem(this.text);
  final String text;
  @override
  Widget build(BuildContext context) =>
      Text(text, style: TextStyle(color: _kText, fontSize: 12.5));
}

class _Badge extends StatelessWidget {
  const _Badge(this.text);
  final String text;
  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.68),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
            color: Colors.white.withValues(alpha: 0.18), width: 0.5),
      ),
      child: Text(
        text,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 9,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.5,
        ),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  const _Dot();
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        color: _kAccent,
        shape: BoxShape.circle,
      ),
    );
  }
}

/// 多选模式的方形选框：未选中是空心白框，选中是主题高光底 + 对比色勾。
///
/// 勾的颜色不能写死白色：编辑部网格的高光是柠檬绿，白勾在上面几乎看不见。
class _SelectBox extends StatelessWidget {
  const _SelectBox({required this.selected});
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    return Container(
      width: 18,
      height: 18,
      decoration: BoxDecoration(
        color: selected ? t.highlight : Colors.black.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(t.hardEdges ? 0 : 4),
        border: Border.all(
          color: selected ? t.highlight : Colors.white.withValues(alpha: 0.85),
          width: 1.3,
        ),
      ),
      child: selected
          ? Icon(Icons.check, size: 12, color: t.onHighlight)
          : null,
    );
  }
}

/// 多选栏的评星下拉：1–5 星 + 清除，批量应用到所选照片。
class _RateMenu extends StatelessWidget {
  const _RateMenu({required this.enabled, required this.onSelected});

  final bool enabled;
  final ValueChanged<int> onSelected;

  @override
  Widget build(BuildContext context) {
    final color = enabled ? _kAccent : appTheme.faint;
    return PopupMenuButton<int>(
      enabled: enabled,
      tooltip: '批量评星',
      color: appTheme.surface,
      padding: EdgeInsets.zero,
      offset: const Offset(0, 32),
      onSelected: onSelected,
      itemBuilder: (_) => [
        for (var r = 5; r >= 1; r--)
          PopupMenuItem<int>(
            value: r,
            height: 34,
            child: Row(
              children: [
                Text(List.filled(r, '★').join(),
                    style: TextStyle(
                        color: appTheme.star, fontSize: 13)),
                SizedBox(width: 8),
                Text('$r 星',
                    style: TextStyle(color: _kSub, fontSize: 11)),
              ],
            ),
          ),
        PopupMenuItem<int>(
          value: 0,
          height: 34,
          child: Text('清除星级',
              style: TextStyle(color: _kSub, fontSize: 12)),
        ),
      ],
      child: Container(
        constraints: const BoxConstraints(minHeight: 30),
        padding: const EdgeInsets.symmetric(horizontal: 7),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('评星', style: TextStyle(fontSize: 11, color: color)),
            Icon(Icons.arrow_drop_down, size: 15, color: color),
          ],
        ),
      ),
    );
  }
}
