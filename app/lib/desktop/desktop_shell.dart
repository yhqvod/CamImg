/// CamImg 桌面工作台：布局参考 SpektraLab / spektrafilm，功能仍是 CamImg
/// 安卓版那一套——同一台显影引擎、同一份参数 schema、同一份胶片目录。
///
/// 桌面端和手机端共用 FilmDeveloper / FilmCatalog / GalleryService，只把
/// 平台相关的部分换掉：Metal 动态库代替 aarch64 .so，NSOpenPanel 代替 SAF。
library;

import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../film/film_catalog.dart';
import '../film/film_developer.dart';
import '../film/film_params.dart';
import '../models/photo.dart';
import '../pages/edit_page.dart';
import '../pages/gallery_page.dart';
import '../pages/receive_page.dart';
import '../services/gallery_service.dart';
import '../services/media_bridge.dart';
import '../services/sftp_service.dart';
import '../theme/app_theme.dart';
import '../widgets/lr_slider.dart';

/// 实测规格（逻辑点）。改这些值要同步 test/desktop_layout_test.dart。
class DesktopMetrics {
  static const double windowWidth = 1496;
  static const double windowHeight = 1050;
  static const double minWindowWidth = 1100;
  static const double minWindowHeight = 720;

  static const double topBar = 42;
  static const double statusBar = 26;
  static const double leftRail = 370;
  static const double rightRail = 498;
  static const double divider = 1;

  /// 画布实测 584 逻辑点；窗口更宽时由中间栏吸收剩余宽度。
  static const double canvasWidth = 584;
}

class DesktopShell extends StatefulWidget {
  const DesktopShell({super.key, required this.catalog});

  final FilmCatalog catalog;

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  final FilmDeveloper _dev = FilmDeveloper();

  int _tab = 1; // 0 图库 / 1 冲洗 / 2 编辑 / 3 接收（相机 WiFi 传图）
  String _stockFilter = 'all';
  String _search = '';
  String _section = 'main';
  bool _showOriginal = false;
  bool _busy = false;
  bool _exporting = false;
  String? _error;
  Photo? _photo;
  List<Photo> _library = const [];

  FilmCatalog get _catalog => _dev.catalog ?? widget.catalog;

  @override
  void initState() {
    super.initState();
    _dev.addListener(_onDevChanged);
    unawaited(_boot());
  }

  @override
  void dispose() {
    _dev.removeListener(_onDevChanged);
    _dev.dispose();
    super.dispose();
  }

  void _onDevChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _boot() async {
    try {
      await _dev.start();
      await _refreshLibrary();
    } catch (e) {
      if (mounted) setState(() => _error = '引擎启动失败：$e');
    }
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
      // 测试环境没有原生通道；图库留空即可，不能让整个工作台崩掉。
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

  /// ui.Image 交给显影页前必须 clone：解码出来的 codec 帧会被本方法释放。
  Future<void> _openPhoto(Photo photo) async {
    setState(() => _busy = true);
    try {
      final bytes = await File(photo.path).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      try {
        await _dev.open(frame.image);
      } finally {
        frame.image.dispose();
        codec.dispose();
      }
      if (mounted) {
        setState(() {
          _photo = photo;
          _tab = 1;
          _error = null;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = '打开照片失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _export() async {
    if (!_dev.opened) return;
    setState(() => _exporting = true);
    try {
      final image = await _dev.renderFull();
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (data == null) throw StateError('编码 PNG 失败');
      final stamp = DateTime.now()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.\-]'), '')
          .substring(0, 14);
      await GalleryService().saveToGallery(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        'camimg_film_$stamp.png',
        format: 'png',
      );
    } catch (e) {
      if (mounted) setState(() => _error = '导出失败：$e');
    } finally {
      if (mounted) setState(() => _exporting = false);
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
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    // 三栏尺寸恒定：切图库/编辑只换中间区域，不拆掉左右栏。
                    // 之前 tab != 1 时整块换成单页，窗口宽度突然从「画布 584」
                    // 跳到全宽，用户看到的就是「点一下尺寸就变」。
                    final spare = constraints.maxWidth -
                        DesktopMetrics.leftRail -
                        DesktopMetrics.rightRail -
                        DesktopMetrics.divider * 2;
                    final scale = spare < 240
                        ? (constraints.maxWidth - 240 - DesktopMetrics.divider * 2) /
                            (DesktopMetrics.leftRail + DesktopMetrics.rightRail)
                        : 1.0;
                    final left = (DesktopMetrics.leftRail * scale).clamp(180.0, DesktopMetrics.leftRail);
                    final right = (DesktopMetrics.rightRail * scale).clamp(220.0, DesktopMetrics.rightRail);
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(width: left, child: _leftRail(t)),
                        _divider(t),
                        Expanded(
                          child: switch (_tab) {
                            0 => GalleryPage(),
                            2 => _photo == null
                                ? _empty(t, '先在图库里选一张照片')
                                : EditPage(photo: _photo!),
                            3 => const ReceivePage(),
                            _ => _canvas(t),
                          },
                        ),
                        _divider(t),
                        SizedBox(width: right, child: _rightRail(t)),
                      ],
                    );
                  },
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
          Center(
            child: _segments(
              t,
              items: const ['图库', '接收', '冲洗', '编辑'],
              active: switch (_tab) {
                0 => '图库', 1 => '冲洗', 2 => '编辑', _ => '接收'
              },
              onTap: (label) => setState(() => _tab = switch (label) {
                    '图库' => 0, '接收' => 3, '冲洗' => 1, _ => 2,
                  }),
            ),
          ),
          const Spacer(),
          TextButton(
            onPressed: _busy ? null : _import,
            child: Text(_busy ? '导入中…' : '导入照片',
                style: TextStyle(color: t.text, fontSize: 12)),
          ),
          const SizedBox(width: 8),
          TextButton(
            onPressed: _exporting || !_dev.opened ? null : _export,
            style: TextButton.styleFrom(
              backgroundColor: t.accent,
              foregroundColor: t.onAccent,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            ),
            child: Text(_exporting ? '导出中…' : '导出',
                style: const TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _segments(AppTheme t,
      {required List<String> items,
      required String active,
      required ValueChanged<String> onTap,
      bool compact = false}) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: t.chip, borderRadius: BorderRadius.circular(7)),
      child: Row(
        mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
        children: [
          for (final item in items)
            GestureDetector(
              onTap: () => onTap(item),
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 14, vertical: 5),
                decoration: BoxDecoration(
                  color: item == active ? t.highlight : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(item,
                    style: TextStyle(
                      color: item == active ? t.onHighlight : t.subtext,
                      fontSize: 12,
                      fontWeight: item == active ? FontWeight.w600 : FontWeight.normal,
                    )),
              ),
            ),
        ],
      ),
    );
  }

  Widget _leftRail(AppTheme t) {
    final fields = _fieldsForSection();
    return DefaultTextStyle(
      style: TextStyle(color: t.text, fontSize: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            height: 34,
            color: t.chip,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                for (final s in const ['main', 'film', 'print', 'advanced'])
                  Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: GestureDetector(
                      onTap: () => setState(() => _section = s),
                      child: Text(
                        switch (s) {
                          'main' => 'MAIN', 'film' => 'FILM',
                          'print' => 'PRINT', _ => 'ADVANCED',
                        },
                        style: TextStyle(
                          color: _section == s ? t.accent : t.faint,
                          fontSize: 10,
                          fontWeight: _section == s ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
              children: [
                if (_error != null) _errorCard(t, _error!),
                for (final f in fields) _field(t, f),
                if (fields.isEmpty && _error == null)
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text('正在读取引擎参数…',
                        style: TextStyle(color: t.faint, fontSize: 11)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 左栏四页签与引擎的六栏工序对齐：MAIN 只放常用几项，ADVANCED 收后三栏。
  List<FilmParamField> _fieldsForSection() {
    final all = _dev.schema;
    if (all.isEmpty) return const [];
    final mainNames = {
      'film_exposure', 'grain_amount', 'halation_amount',
      'print_exposure', 'white_balance_temperature', 'white_balance_tint',
    };
    return switch (_section) {
      'main' => [
          for (final f in all)
            if (mainNames.contains(f.name)) f,
        ],
      'film' => _dev.fieldsOf(FilmPanel.film),
      'print' => _dev.fieldsOf(FilmPanel.print),
      _ => [
          ..._dev.fieldsOf(FilmPanel.scene),
          ..._dev.fieldsOf(FilmPanel.effects),
          ..._dev.fieldsOf(FilmPanel.image),
        ],
    };
  }

  Widget _field(AppTheme t, FilmParamField f) {
    final settings = _dev.settings;
    if (settings == null) return const SizedBox.shrink();
    final value = settings[f.name];
    final inactive = _dev.isInactive(f.name);
    final fallback = f.defaultValue is num ? (f.defaultValue as num).toDouble() : 0.0;
    final label = Text(f.label,
        style: TextStyle(color: inactive ? t.faint : t.subtext, fontSize: 11));
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: switch (f.type) {
        FilmFieldType.boolean => Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              label,
              Checkbox(
                value: value is bool ? value : false,
                activeColor: t.accent,
                onChanged: inactive ? null : (v) => _dev.set(f.name, v ?? false),
              ),
            ],
          ),
        FilmFieldType.text => f.options.isEmpty
            ? Row(
                children: [
                  SizedBox(width: 110, child: label),
                  Expanded(
                    child: TextFormField(
                      initialValue: value?.toString() ?? '',
                      style: TextStyle(color: t.text, fontSize: 11),
                      onFieldSubmitted: (v) => _dev.set(f.name, v),
                    ),
                  ),
                ],
              )
            : Row(
                children: [
                  SizedBox(width: 110, child: label),
                  Expanded(
                    child: DropdownButton<String>(
                      value: settings.text(f.name, f.options.first.value),
                      isExpanded: true,
                      dropdownColor: t.surface,
                      style: TextStyle(color: t.text, fontSize: 11),
                      items: [
                        for (final o in f.options)
                          DropdownMenuItem(value: o.value, child: Text(o.label)),
                      ],
                      onChanged: inactive
                          ? null
                          : (v) {
                              if (v != null) _dev.set(f.name, v);
                            },
                    ),
                  ),
                ],
              ),
        _ => f.isSlider
            ? LrSlider(
                label: f.label,
                value: settings.number(f.name, fallback),
                min: f.lo!,
                max: f.hi!,
                center: f.lo! < 0 && f.hi! > 0 ? 0 : null,
                decimals: f.type == FilmFieldType.integer ? 0 : 2,
                enabled: !inactive,
                onChanged: (v) => _dev.set(
                  f.name,
                  f.type == FilmFieldType.integer ? v.round() : v,
                ),
                onFeedback: (_) {},
              )
            : Row(
                children: [
                  SizedBox(width: 110, child: label),
                  Expanded(
                    child: TextFormField(
                      initialValue: '${value ?? ''}',
                      style: TextStyle(color: t.text, fontSize: 11),
                      onFieldSubmitted: (v) => _dev.set(
                        f.name,
                        f.type == FilmFieldType.integer
                            ? int.tryParse(v) ?? 0
                            : double.tryParse(v) ?? 0,
                      ),
                    ),
                  ),
                ],
              ),
      },
    );
  }

  Widget _errorCard(AppTheme t, String message) {
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: t.danger),
      ),
      child: Text(message, style: TextStyle(color: t.text, fontSize: 10)),
    );
  }

  Widget _canvas(AppTheme t) {
    final image = _showOriginal ? _dev.source : _dev.image;
    return Container(
      color: t.photoBg,
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (image != null)
            Positioned.fill(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: RawImage(image: image, fit: BoxFit.contain),
              ),
            )
          else
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.photo_size_select_actual_outlined,
                    size: 44, color: t.faint),
                const SizedBox(height: 10),
                Text('从图库选择照片，或点上方「导入照片」',
                    style: TextStyle(color: t.subtext, fontSize: 13)),
                const SizedBox(height: 4),
                Text('同一台显影引擎：Metal 版在 Mac 上直接冲洗',
                    style: TextStyle(color: t.faint, fontSize: 11)),
              ],
            ),
          if (image != null)
            Positioned(
              right: 10,
              top: 8,
              child: GestureDetector(
                onTap: () => setState(() => _showOriginal = !_showOriginal),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: t.bar.withValues(alpha: 0.8),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(_showOriginal ? '显示成品' : '查看原图',
                      style: TextStyle(color: t.text, fontSize: 10)),
                ),
              ),
            ),
          Positioned(
            left: 12,
            bottom: 8,
            child: Text(
              '${_photo?.fileName ?? '未选照片'}  •  ${_dev.busy ? '冲洗中' : '已就绪'}  •  '
              '${_catalog.stock(_dev.settings?.filmStock ?? '')?.name ?? '—'}',
              style: TextStyle(color: t.subtext, fontSize: 10),
            ),
          ),
        ],
      ),
    );
  }

  Widget _rightRail(AppTheme t) {
    final all = switch (_stockFilter) {
      'film' => _catalog.films,
      'paper' => _catalog.papers,
      _ => _catalog.stocks,
    };
    final query = _search.trim().toLowerCase();
    final stocks = query.isEmpty
        ? all
        : all.where((s) =>
            s.name.toLowerCase().contains(query) ||
            s.id.toLowerCase().contains(query)).toList();
    final selected = _dev.settings?.filmStock;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Text('${stocks.length} 个胶片', style: TextStyle(color: t.text, fontSize: 11)),
              const SizedBox(width: 10),
              SizedBox(
                width: 140,
                child: _segments(
                  t,
                  items: const ['全部', '胶片', '相纸'],
                  compact: true,
                  active: switch (_stockFilter) {
                    'film' => '胶片', 'paper' => '相纸', _ => '全部',
                  },
                  onTap: (label) => setState(() => _stockFilter = switch (label) {
                        '胶片' => 'film', '相纸' => 'paper', _ => 'all',
                      }),
                ),
              ),
              const Spacer(),
              SizedBox(
                width: 130,
                child: TextField(
                  style: TextStyle(color: t.text, fontSize: 11),
                  decoration: InputDecoration(
                    hintText: '搜索',
                    hintStyle: TextStyle(color: t.faint, fontSize: 11),
                    isDense: true,
                  ),
                  onChanged: (v) => setState(() => _search = v),
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 0.82,
            ),
            itemCount: stocks.length,
            itemBuilder: (context, i) {
              final s = stocks[i];
              final isSelected = s.id == selected;
              return GestureDetector(
                onTap: () => s.isFilm ? _dev.setFilm(s.id) : _dev.setPrint(s.id),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: _swatch(s),
                          borderRadius: BorderRadius.circular(5),
                          border: isSelected
                              ? Border.all(color: t.highlight, width: 2)
                              : Border.all(color: t.line, width: 1),
                        ),
                        child: Center(
                          child: Text(s.shortName,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.9),
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                                shadows: const [Shadow(color: Colors.black54, blurRadius: 3)],
                              )),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: t.subtext, fontSize: 9)),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _statusBar(AppTheme t) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: t.bar,
      child: Row(
        children: [
          Text('CamImg · 桌面工作台 · ${_dev.schema.length} 个可调参数',
              style: TextStyle(color: t.faint, fontSize: 10)),
          const Spacer(),
          Text('${_dev.lastTier.isEmpty ? '待机' : _dev.lastTier} '
              '${_dev.lastRenderMs}ms · 胶片 ${_catalog.stocks.length} 支',
              style: TextStyle(color: t.faint, fontSize: 10)),
        ],
      ),
    );
  }

  Widget _empty(AppTheme t, String text) => Container(
        color: t.bg,
        alignment: Alignment.center,
        child: Text(text, style: TextStyle(color: t.faint, fontSize: 13)),
      );

  Color _swatch(FilmStock? s) {
    if (s == null) return Colors.grey.shade700;
    final value = int.tryParse(s.swatch.replaceFirst('#', ''), radix: 16);
    if (value == null) return Colors.grey.shade700;
    return Color(value | 0xFF000000);
  }
}
