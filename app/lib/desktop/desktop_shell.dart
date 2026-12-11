/// CamImg 桌面工作台。
///
/// 顶栏是手机那四个入口（图库 / 编辑 / 胶片显影 / 接收 / 导入），
/// 底部是 Lightroom 式横向胶片条，中间工作区铺手机端真实页面。
/// 编辑页在桌面端切成 Lightroom 骨架（左导航器/预设/历史、中预览、
/// 右直方图+折叠调整组），但面板内容与交互仍是 EditPage 那套。
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../adjust/edit_renderer.dart';
import '../film/film_catalog.dart';
import '../models/photo.dart';
import '../pages/edit_page.dart';
import '../pages/film_page.dart';
import '../pages/gallery_page.dart';
import '../pages/receive_page.dart';
import '../services/media_bridge.dart';
import '../services/sftp_service.dart';
import '../theme/app_theme.dart';

/// 实测窗口规格。改这些值要同步 test/desktop_layout_test.dart。
class DesktopMetrics {
  static const double windowWidth = 1496;
  static const double windowHeight = 1050;
  static const double minWindowWidth = 1100;
  static const double minWindowHeight = 720;

  static const double topBar = 42;
  static const double statusBar = 26;

  /// 底部胶片条高度。Lightroom 式横向缩略图，四个页签恒在。
  static const double filmstrip = 92;
  static const double divider = 1;
}

class DesktopShell extends StatefulWidget {
  const DesktopShell({super.key, required this.catalog});

  /// 保留构造参数兼容已有测试；真正的胶片目录由 FilmPage 自己从引擎取。
  final FilmCatalog catalog;

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  /// 0 图库 / 1 编辑 / 2 胶片显影 / 3 接收
  int _tab = 0;
  bool _busy = false;
  String? _error;
  Photo? _photo;
  ui.Image? _filmSource;
  List<Photo> _library = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_refreshLibrary());
  }

  @override
  void dispose() {
    _filmSource?.dispose();
    super.dispose();
  }

  /// 接收目录就是安卓照片库的落盘点，桌面版由原生通道给出。
  Future<String> get _incoming async =>
      await SftpService().getIncomingDir() ??
      '${Platform.environment['HOME']}/Pictures/CamImg/incoming';

  // 与手机端 LibraryService.commonExts / RawPreview.extensions 逐项对齐：
  // heic/heif 是转码集，tif/tiff 未被扫描白名单收录——收进来只会得到打不开的项。
  // cr3/orf 是受支持的 RAW，必须收录。改这里请同步 import_formats_test.dart 的比对。
  static const _extensions = [
    '.jpg', '.jpeg', '.png',
    '.arw', '.dng', '.nef', '.cr2', '.cr3', '.raf', '.rw2', '.orf',
  ];

  static const _rawExtensions = [
    '.arw', '.dng', '.nef', '.cr2', '.raf', '.rw2',
  ];

  Future<void> _refreshLibrary() async {
    try {
      final dir = Directory(await _incoming);
      if (!dir.existsSync()) return;
      final items = <Photo>[];
      await for (final entity in dir.list()) {
        if (entity is! File) continue;
        final lower = entity.path.toLowerCase();
        if (!_extensions.any(lower.endsWith)) continue;
        final stat = await entity.stat();
        items.add(Photo(
          path: entity.path,
          type: _rawExtensions.any(lower.endsWith) ? PhotoType.raw : PhotoType.jpeg,
          size: stat.size,
          modified: stat.modified,
        ));
      }
      items.sort((a, b) => b.modified.compareTo(a.modified));
      if (mounted) setState(() => _library = items);
    } catch (_) {
      // 测试环境没有原生通道；图库留空即可，不能让整个壳崩掉。
    }
  }

  Future<void> _import() async {
    setState(() => _busy = true);
    try {
      final result = await MediaBridge.importPhotos(await _incoming);
      if (result == null || result.count == 0) {
        if (result?.skipped.isNotEmpty ?? false) {
          if (mounted) setState(() => _error = '导入失败：${result!.skipped.join('；')}');
        }
        return;
      }
      await _refreshLibrary();
      if (_library.isEmpty) {
        if (mounted) setState(() => _error = '导入完成，但没有在读到的目录里找到文件');
        return;
      }
      final newest = _library.firstWhere(
        (p) => p.fileName == result.imported.last,
        orElse: () => _library.first,
      );
      await _openPhoto(newest);
    } catch (e) {
      if (mounted) setState(() => _error = '导入失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 点胶片条里的图：进编辑页。与手机「图库 → 看图 → 编辑」是同一条路。
  Future<void> _openPhoto(Photo photo) async {
    if (mounted) setState(() {
      _photo = photo;
      _tab = 1;
      _error = null;
    });
  }

  /// 胶片显影要一份自己的 ui.Image（EditPage 和 FilmPage 各自持有，
  /// 不能共用同一份被别处 dispose 的帧）。
  Future<void> _openFilm(Photo photo) async {
    setState(() => _busy = true);
    try {
      final bytes = await File(photo.path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final copy = await frame.image.clone();
      frame.image.dispose();
      codec.dispose();
      _filmSource?.dispose();
      _filmSource = copy;
      if (mounted) setState(() {
        _photo = photo;
        _tab = 2;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '打开胶片显影失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final t = AppState.instance.theme.forBrightness(Brightness.dark);
        return Material(
          color: t.bg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: DesktopMetrics.topBar, child: _topBar(t)),
              Expanded(child: _workspace(t)),
              // Lightroom 式底部胶片条：横向缩略图，点一张进编辑。
              SizedBox(height: DesktopMetrics.filmstrip, child: _filmstrip(t)),
              SizedBox(height: DesktopMetrics.statusBar, child: _statusBar(t)),
            ],
          ),
        );
      },
    );
  }

  Widget _topBar(AppTheme t) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      color: t.bar,
      child: Row(
        children: [
          for (final c in [t.danger, t.star, t.success])
            Container(
              width: 9,
              height: 9,
              margin: const EdgeInsets.only(right: 7),
              decoration: BoxDecoration(color: c, shape: BoxShape.circle),
            ),
          const SizedBox(width: 14),
          Text('CamImg',
              style: TextStyle(color: t.text, fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(width: 18),
          _segments(
            t,
            items: const ['图库', '编辑', '胶片显影', '接收'],
            active: switch (_tab) {
              0 => '图库', 1 => '编辑', 2 => '胶片显影', _ => '接收'
            },
            onTap: (label) => setState(() => _tab = switch (label) {
                  '图库' => 0, '编辑' => 1, '胶片显影' => 2, _ => 3,
                }),
          ),
          const Spacer(),
          TextButton(
            onPressed: _busy ? null : _import,
            child: Text(_busy ? '导入中…' : '导入照片',
                style: TextStyle(color: t.text, fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _segments(AppTheme t, {
    required List<String> items,
    required String active,
    required void Function(String) onTap,
  }) {
    return Container(
      height: 28,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(7),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final label in items)
            GestureDetector(
              onTap: () => onTap(label),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: active == label ? t.accent : null,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(label,
                    style: TextStyle(
                        color: active == label ? t.onAccent : t.subtext,
                        fontSize: 11.5)),
              ),
            ),
        ],
      ),
    );
  }

  /// Lightroom 式底部胶片条：横向缩略图，点一张进编辑，长按进胶片显影。
  /// 四个页签恒在，切页签时工作区高度不跳。
  Widget _filmstrip(AppTheme t) {
    return Container(
      color: t.bar,
      child: Column(
        children: [
          Expanded(
            child: _library.isEmpty
                ? Center(
                    child: Text('导入照片后，这里显示胶片条',
                        style: TextStyle(color: t.faint, fontSize: 11)))
                : ListView.builder(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    itemCount: _library.length,
                    itemBuilder: (context, i) => _filmCell(t, _library[i]),
                  ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(_error!, style: TextStyle(color: t.danger, fontSize: 10)),
            ),
        ],
      ),
    );
  }

  Widget _filmCell(AppTheme t, Photo p) {
    final selected = p.path == _photo?.path;
    return GestureDetector(
      onTap: () => unawaited(_openPhoto(p)),
      onLongPress: () => unawaited(_openFilm(p)),
      child: Container(
        width: 96,
        margin: const EdgeInsets.only(right: 6),
        decoration: BoxDecoration(
          border: Border.all(
            color: selected ? t.accent : t.line,
            width: selected ? 2 : 0.6,
          ),
          borderRadius: BorderRadius.circular(t.radius > 8 ? 6 : 2),
        ),
        child: Column(
          children: [
            Expanded(
              child: _FilmThumb(photo: p),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Text(
                p.fileName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 9,
                    color: selected ? t.text : t.subtext),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 右侧工作区：全屏铺开手机端真实页面，宽高不随页签变化。
  Widget _workspace(AppTheme t) {
    return switch (_tab) {
      0 => const GalleryPage(),
      1 => _photo == null
          ? _empty(t, '从底部胶片条选一张，或点「导入照片」')
          : EditPage(
              photo: _photo!,
              onBack: () => setState(() => _tab = 0),
              lightroom: true,
            ),
      2 => _filmSource == null
          ? _empty(t, '在底部胶片条长按一张，进入胶片显影')
          : FilmPage(
              source: _filmSource!,
              title: _photo?.fileName ?? '胶片显影',
              fileBase: _photo?.fileName.split('.').first ?? 'camimg',
            ),
      _ => const ReceivePage(),
    };
  }

  Widget _empty(AppTheme t, String text) => Center(
        child: Text(text, style: TextStyle(color: t.subtext, fontSize: 12)),
      );

  Widget _statusBar(AppTheme t) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: t.bar,
      child: Row(
        children: [
          Text('CamImg · 桌面工作台',
              style: TextStyle(color: t.faint, fontSize: 10)),
          const SizedBox(width: 14),
          Text(_photo?.fileName ?? '未选照片',
              style: TextStyle(color: t.subtext, fontSize: 10)),
          const Spacer(),
          Text('${_library.length} 张照片',
              style: TextStyle(color: t.faint, fontSize: 10)),
        ],
      ),
    );
  }
}

/// 胶片条单元格：JPEG 直接解码，RAW 取内嵌预览（走 EditRenderer 的缓存）。
/// 每张只解一次，结果按路径缓存，滚动胶片条不会反复啃 40MB 的 ARW。
class _FilmThumb extends StatefulWidget {
  const _FilmThumb({required this.photo});

  final Photo photo;

  @override
  State<_FilmThumb> createState() => _FilmThumbState();
}

class _FilmThumbState extends State<_FilmThumb> {
  static final Map<String, ui.Image> _cache = {};
  ui.Image? _image;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(covariant _FilmThumb old) {
    super.didUpdateWidget(old);
    if (old.photo.path != widget.photo.path) unawaited(_load());
  }

  Future<void> _load() async {
    final key = widget.photo.path;
    final cached = _cache[key];
    if (cached != null) {
      if (mounted) setState(() => _image = cached);
      return;
    }
    try {
      final bytes = await EditRenderer.sourceBytes(widget.photo, fullSize: false);
      final codec = await ui.instantiateImageCodec(bytes, targetWidth: 160);
      final frame = await codec.getNextFrame();
      codec.dispose();
      _cache[key] = frame.image;
      if (mounted) setState(() => _image = frame.image);
    } catch (_) {
      // 解不出来的文件留个图标占位，不能让整条胶片条崩掉。
    }
  }

  @override
  Widget build(BuildContext context) {
    final img = _image;
    if (img == null) {
      return Center(
        child: Icon(
          widget.photo.type == PhotoType.raw ? Icons.raw_on : Icons.image_outlined,
          size: 22,
          color: appTheme.faint,
        ),
      );
    }
    return FittedBox(
      fit: BoxFit.cover,
      child: SizedBox(
        width: img.width.toDouble(),
        height: img.height.toDouble(),
        child: RawImage(image: img),
      ),
    );
  }
}
