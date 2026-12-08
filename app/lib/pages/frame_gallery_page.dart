import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../adjust/edit_renderer.dart';
import '../frame/brand_marks.dart';
import '../frame/frame_renderer.dart';
import '../frame/frame_store.dart';
import '../frame/frame_template.dart';
import '../models/photo.dart';
import '../raw/exif_reader.dart';
import '../services/edit_store.dart';
import '../services/export_meta_store.dart';
import '../theme/app_theme.dart';
import '../theme/theme_widgets.dart';

/// 全屏模板选择页：按「纸感 / 暗调 / 白净 / 彩色」分组，每套都是**当前这张
/// 照片真实渲染**出来的大图。
///
/// 为什么需要这一页：模板条是 56px 缩略图横滑，10 套还能划，14 套就只能靠
/// 记忆找——用户根本不知道后面还有「影院存根」「登机牌」。分组和名字是
/// 「找得到」的前提，大图是「选得准」的前提。
///
/// 返回值是选中的模板 id（含 [kNoFrameId] / [kAutoFrameId]），null 表示取消。
class FrameGalleryPage extends StatefulWidget {
  const FrameGalleryPage({
    super.key,
    required this.photos,
    this.selectedId = kNoFrameId,
  });

  final List<Photo> photos;
  final String selectedId;

  @override
  State<FrameGalleryPage> createState() => _FrameGalleryPageState();
}

class _FrameGalleryPageState extends State<FrameGalleryPage> {
  final Map<String, ui.Image> _thumbs = {};

  List<FrameTemplate> _templates = const [];
  FrameTemplate? _autoTemplate;
  FrameVars _vars = FrameVars.empty;
  FrameAdjust _adjust = FrameAdjust.none;
  ui.Image? _source;

  bool _loading = true;
  String? _error;
  int _done = 0;

  Photo get _photo => widget.photos.first;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  void dispose() {
    for (final img in _thumbs.values) {
      img.dispose();
    }
    _thumbs.clear();
    _source?.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    try {
      final store = FrameStore.instance;
      final prefs = await store.load();
      final templates = await store.all();
      final exif = await ExifReader.read(_photo.path);
      final meta = await ExportMetaStore.instance.load();
      final record = await EditStore.instance.load(_photo.path);

      final vars = FrameVars.fromExif(
        exif,
        fileName: _photo.fileName,
        author: meta.author,
        copyright: meta.copyright,
        custom: prefs.custom,
      );

      // 预览用 700 长边的图：14 套各渲一次，原图尺寸会把这一页拖成十几秒。
      final source = await EditRenderer.render(
        photo: _photo,
        doc: record.doc,
        maxDim: 700,
        fullRawPreview: true,
      );

      if (!mounted) {
        source.dispose();
        return;
      }

      setState(() {
        _templates = templates;
        _autoTemplate = null;
        _vars = vars.without(prefs.adjust.hidden);
        _adjust = prefs.adjust;
        _source = source;
        _loading = false;
      });

      final auto = await store.autoPick(exif);
      if (!mounted) return;
      setState(() => _autoTemplate = auto);
      await _composeThumbs();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = '预览生成失败：$e';
        });
      }
    }
  }

  Future<void> _composeThumbs() async {
    final source = _source;
    if (source == null) return;
    final list = <FrameTemplate>[
      ?_autoTemplate,
      ..._templates,
    ];
    for (final t in list) {
      if (!mounted) return;
      if (_thumbs.containsKey(t.id)) continue;
      final img = await FrameCompositor.compose(
        photo: source,
        template: t,
        vars: _vars,
        adjust: _adjust,
      );
      if (!mounted) {
        img.dispose();
        return;
      }
      setState(() {
        _thumbs[t.id] = img;
        _done++;
      });
    }
  }

  void _pick(String id) => Navigator.pop(context, id);

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final t = appTheme;
        return Scaffold(
          appBar: AppBar(
            title: Text('选择模板', style: themedTitleStyle(t)),
            actions: [
              TextButton(
                onPressed: () => _pick(widget.selectedId),
                child: Text('取消', style: TextStyle(color: t.subtext)),
              ),
            ],
          ),
          body: themedSurface(theme: t, child: _body(t)),
        );
      },
    );
  }

  Widget _body(AppTheme t) {
    if (_loading) {
      return Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(strokeWidth: 2, color: t.accent),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(26),
          child: Text(_error!,
              textAlign: TextAlign.center,
              style: TextStyle(color: t.subtext, fontSize: 12)),
        ),
      );
    }

    final total = _templates.length + (_autoTemplate == null ? 0 : 1);
    return ListView(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 40),
      children: [
        _quickRow(t),
        const SizedBox(height: 6),
        if (_done < total)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              '正在生成预览 $_done / $total',
              style: TextStyle(color: t.faint, fontSize: 10.5),
            ),
          ),
        for (final category in FrameCategory.values)
          if (_byCategory(category).isNotEmpty) ...[
            _sectionHeader(t, category),
            _grid(t, _byCategory(category)),
            const SizedBox(height: 10),
          ],
      ],
    );
  }

  List<FrameTemplate> _byCategory(FrameCategory c) =>
      _templates.where((t) => t.category == c).toList();

  /// 「无相框 / 自动」放最上面：这两个不是某套模板，但用得最多。
  Widget _quickRow(AppTheme t) {
    return Row(
      children: [
        Expanded(
          child: _quickCard(
            t,
            id: kNoFrameId,
            icon: Icons.block,
            title: '无相框',
            hint: '保留原图满幅',
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: _quickCard(
            t,
            id: kAutoFrameId,
            icon: Icons.auto_awesome,
            title: '自动',
            hint: _autoTemplate == null
                ? '按机型挑一套'
                : '这台相机用「${_autoTemplate!.name}」',
          ),
        ),
      ],
    );
  }

  Widget _quickCard(
    AppTheme t, {
    required String id,
    required IconData icon,
    required String title,
    required String hint,
  }) {
    final selected = widget.selectedId == id;
    return GestureDetector(
      onTap: () => _pick(id),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          color: selected ? t.selectedFill : t.surface,
          borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 10),
          border: Border.all(
            color: selected ? t.accent : t.border,
            width: selected ? 1.6 : 0.8,
          ),
        ),
        child: Row(
          children: [
            Icon(icon,
                size: 18,
                color: selected ? t.selectedInk.text : t.subtext),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(title,
                      style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: selected ? t.selectedInk.text : t.text)),
                  const SizedBox(height: 1),
                  Text(hint,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 9.5,
                          color: selected ? t.selectedInk.faint : t.faint)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _sectionHeader(AppTheme t, FrameCategory c) {
    return Padding(
      padding: const EdgeInsets.only(top: 8, bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(c.label,
              style: TextStyle(
                  color: t.text, fontSize: 13.5, fontWeight: FontWeight.w700)),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              c.hint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.faint, fontSize: 9.5),
            ),
          ),
          Text('${_byCategory(c).length} 套',
              style: TextStyle(color: t.faint, fontSize: 9.5)),
        ],
      ),
    );
  }

  Widget _grid(AppTheme t, List<FrameTemplate> items) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.zero,
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 10,
        mainAxisSpacing: 10,
        childAspectRatio: 0.80,
      ),
      itemCount: items.length,
      itemBuilder: (context, i) => _card(t, items[i]),
    );
  }

  Widget _card(AppTheme t, FrameTemplate template) {
    final selected = widget.selectedId == template.id;
    final thumb = _thumbs[template.id];
    return Semantics(
      button: true,
      selected: selected,
      // 卡片里的名字/说明已经是文字，不要再被朗读一遍。
      excludeSemantics: true,
      label: '选择模板 ${template.name}，${template.hint}',
      child: GestureDetector(
        onTap: () => _pick(template.id),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Container(
                width: double.infinity,
                decoration: BoxDecoration(
                  color: t.chip,
                  borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 10),
                  border: Border.all(
                    color: selected ? t.accent : t.border,
                    width: selected ? 2.4 : 0.8,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    // 用 contain 而不是 cover：票根/宝丽来的识别点全在下方
                    // 留白里，裁掉就变成「四套看起来一样」。
                    if (thumb != null)
                      RawImage(image: thumb, fit: BoxFit.contain)
                    else
                      const SizedBox.shrink(),
                    if (selected)
                      Positioned(
                        right: 6,
                        top: 6,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: t.accent,
                            shape: BoxShape.circle,
                          ),
                          child: Icon(Icons.check,
                              size: 12, color: t.onAccent),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              template.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w600,
                color: t.accentAsText ? t.accent : t.text,
              ),
            ),
            const SizedBox(height: 1),
            Text(
              template.hint,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.faint, fontSize: 9.5),
            ),
          ],
        ),
      ),
    );
  }
}
