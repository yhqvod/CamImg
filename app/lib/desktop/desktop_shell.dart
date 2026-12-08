/// CamImg 桌面工作台。
///
/// 布局不是"参考上游项目"得来的，而是把**手机端已有的页面原样铺开**：
/// 顶栏只放应用级入口（图库 / 编辑 / 胶片显影 / 接收 / 导入），左侧是照片栏，
/// 右侧工作区直接放 GalleryPage / EditPage / FilmPage / ReceivePage。
/// 用户截图里那套「大图 + 预设网格 + 强度滑杆 + 底部模块栏」就是 EditPage
/// 本身，桌面端不另造一套抽象参数面板。
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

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

  /// 左侧照片栏宽度。固定值——切页签时它不能消失，否则工作区宽度跳变。
  static const double photoRail = 232;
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

  static const _extensions = [
    '.jpg', '.jpeg', '.png', '.heic', '.tif', '.tiff',
    '.arw', '.dng', '.nef', '.cr2', '.raf', '.rw2',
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

  /// 点照片栏里的图：进编辑页。与手机「图库 → 看图 → 编辑」是同一条路。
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
              Expanded(
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SizedBox(width: DesktopMetrics.photoRail, child: _photoRail(t)),
                    _divider(t),
                    Expanded(child: _workspace(t)),
                  ],
                ),
              ),
              SizedBox(height: DesktopMetrics.statusBar, child: _statusBar(t)),
            ],
          ),
        );
      },
    );
  }

  Widget _divider(AppTheme t) =>
      Container(width: DesktopMetrics.divider, color: t.line);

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

  /// 左侧照片栏：就是「图库」的另一种视图。点一张进编辑页。
  Widget _photoRail(AppTheme t) {
    return Container(
      color: t.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
            child: Text('照片 · ${_library.length}',
                style: TextStyle(color: t.text, fontSize: 12, fontWeight: FontWeight.w600)),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Text(_error!,
                  style: TextStyle(color: t.danger, fontSize: 10.5)),
            ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.only(bottom: 8),
              itemCount: _library.length,
              itemBuilder: (context, i) {
                final p = _library[i];
                final selected = p.path == _photo?.path;
                return ListTile(
                  dense: true,
                  selected: selected,
                  selectedTileColor: t.accent.withValues(alpha: 0.13),
                  leading: Icon(
                    p.type == PhotoType.raw ? Icons.raw_on : Icons.image_outlined,
                    size: 17,
                    color: selected ? t.accent : t.subtext,
                  ),
                  title: Text(p.fileName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11, color: selected ? t.text : t.subtext)),
                  subtitle: Text('${(p.size / 1024 / 1024).toStringAsFixed(1)} MB',
                      style: TextStyle(fontSize: 9.5, color: t.faint)),
                  onTap: () => unawaited(_openPhoto(p)),
                  onLongPress: () => unawaited(_openFilm(p)),
                );
              },
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(9),
            child: Text('点按编辑 · 长按胶片显影',
                style: TextStyle(color: t.faint, fontSize: 9.5)),
          ),
        ],
      ),
    );
  }

  /// 右侧工作区：全屏铺开手机端真实页面，宽高不随页签变化。
  Widget _workspace(AppTheme t) {
    return switch (_tab) {
      0 => const GalleryPage(),
      1 => _photo == null
          ? _empty(t, '从左侧照片栏选一张，或点「导入照片」')
          : EditPage(
              photo: _photo!,
              onBack: () => setState(() => _tab = 0),
              desktopPanelSide: true,
            ),
      2 => _filmSource == null
          ? _empty(t, '在照片栏长按一张，进入胶片显影')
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
