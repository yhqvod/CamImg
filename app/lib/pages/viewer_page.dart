import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_widgets.dart';
import 'package:flutter/material.dart';

import '../adjust/edit_doc.dart';
import '../adjust/edit_renderer.dart';
import '../models/photo.dart';
import '../raw/exif_reader.dart';
import '../raw/raw_preview.dart';
import '../services/album_store.dart';
import '../services/batch_export_service.dart';
import '../services/edit_clipboard.dart';
import '../services/edit_store.dart';
import '../services/media_bridge.dart';
import '../services/photo_admin_service.dart';
import '../frame/frame_store.dart';
import '../widgets/edited_image.dart';
import '../widgets/export_sheet.dart';
import '../widgets/info_sheet.dart';
import '../widgets/inline_toast.dart';
import 'edit_page.dart';
import 'frame_page.dart';
import 'film_page.dart';
import 'id_photo_page.dart';

Color get _kSub => appTheme.subtext;

/// 大图页删掉一张照片后带回照片库的信息。
///
/// 撤销提示**必须由照片库弹**：这一页 `pop` 之后自己就没了，用
/// `ScaffoldMessenger.of(context)` 抓到的是**照片库**的 messenger——提示
/// 落在照片库上，计时器却不归这一页管，实测那条「已删除…撤销」会一直挂着
/// （用户只能杀进程）。把结果带回去，让照片库用自己的 `Timer` 托底。
class ViewerDeleteResult {
  const ViewerDeleteResult({
    required this.fileName,
    required this.photoPath,
    required this.trashed,
    required this.albumIds,
  });

  final String fileName;

  /// 被删照片的原路径（撤销时要把它放回这些相册）。
  final String photoPath;
  final List<TrashedPhoto> trashed;

  /// 这张照片原本属于哪些相册（撤销时放回去）。
  final List<String> albumIds;
}

/// 大图预览页：左右滑动 + 双指缩放 + 星级 / 收藏 / 信息 / 编辑入口。
class ViewerPage extends StatefulWidget {
  final List<Photo> photos;
  final int initialIndex;
  const ViewerPage({super.key, required this.photos, required this.initialIndex});

  @override
  State<ViewerPage> createState() => _ViewerPageState();
}

class _ViewerPageState extends State<ViewerPage> {
  late final PageController _controller;
  late final List<Photo> _photos;
  late int _index;
  PhotoRecord _record = PhotoRecord.empty;
  ExportOptions _exportOptions = ExportOptions.defaults;
  bool _busy = false;

  /// 页内提示条（见 [InlineToastBar]）。这一页的提示都是「正在导出…」这类
  /// 长时条，`SnackBar` 的自动关闭计时一旦坏掉就永远不走，而且它压在底部
  /// 星级栏上。自己拿 Timer 管：`_toast(null)` 立刻收起。
  String? _toastText;
  Timer? _toastTimer;
  int _toastSeq = 0;

  /// 显示一条页内提示；`text == null` 表示立刻收起（导出中 → 导出完）。
  void _toast(String? text, {int seconds = 2}) {
    if (!mounted) return;
    _toastTimer?.cancel();
    setState(() {
      _toastText = text;
      _toastSeq++;
    });
    if (text == null) return;
    _toastTimer = Timer(Duration(seconds: seconds), () {
      if (mounted) setState(() => _toastText = null);
    });
  }

  /// 当前按在屏幕上的手指数。双指缩放时 PageView 的横向拖动会和
  /// InteractiveViewer 抢手势，结果往往只缩放了一点点就翻到下一张。
  int _pointers = 0;

  /// 多点触摸期间锁住翻页；最后一根手指抬起后再延迟一会儿解锁，
  /// 否则「捏合结束先抬起一根手指」会立刻被当成单指横滑翻页。
  bool _pageLocked = false;
  Timer? _unlockTimer;

  void _onPointerDown(PointerDownEvent _) {
    _pointers++;
    if (_pointers >= 2) {
      _unlockTimer?.cancel();
      if (!_pageLocked) setState(() => _pageLocked = true);
    }
  }

  void _onPointerEnd(PointerEvent _) {
    _pointers = math.max(0, _pointers - 1);
    if (_pointers >= 2 || !_pageLocked) return;
    _unlockTimer?.cancel();
    _unlockTimer = Timer(const Duration(milliseconds: 350), () {
      if (mounted && _pointers < 2) setState(() => _pageLocked = false);
    });
  }

  @override
  void initState() {
    super.initState();
    _photos = List<Photo>.from(widget.photos);
    _index = widget.initialIndex;
    _controller = PageController(initialPage: widget.initialIndex);
    EditChangeBus.instance.version.addListener(_onEditChanged);
    _loadRecord();
  }

  @override
  void dispose() {
    _unlockTimer?.cancel();
    _toastTimer?.cancel();
    EditChangeBus.instance.version.removeListener(_onEditChanged);
    _controller.dispose();
    super.dispose();
  }

  void _onEditChanged() => _loadRecord();

  Photo get _photo => _photos[_index];

  Future<void> _loadRecord() async {
    final rec = await EditStore.instance.load(_photo.path);
    if (mounted) setState(() => _record = rec);
  }

  Future<void> _update(PhotoRecord Function(PhotoRecord) transform) async {
    final next = await EditStore.instance.update(_photo.path, transform);
    if (mounted) setState(() => _record = next);
  }

  void _setRating(int rating) =>
      _update((r) => r.copyWith(rating: r.rating == rating ? 0 : rating));

  void _toggleFlag() => _update((r) => r.copyWith(flagged: !r.flagged));

  void _copySettings() {
    EditClipboard.instance.copy(_record.doc, _photo.fileName);
    _toast('已复制编辑设置', seconds: 1);
  }

  Future<void> _openEdit() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => EditPage(photo: _photo)),
    );
    await _loadRecord();
  }

  Future<void> _showInfo() async {
    final exif = await ExifReader.read(_photo.path);
    var w = exif.width ?? 0;
    var h = exif.height ?? 0;
    if ((w == 0 || h == 0) && _photo.isRaw) {
      // 有些 RAW 的 EXIF 里没有像素尺寸（导出过的、或被工具改写过），
      // 而「解码尺寸」本来就该是实际解码出来的大小——用已经解析出的
      // 内嵌预览尺寸兜底，比显示 0 × 0 有用。
      final slices = await RawPreview.findPreviews(File(_photo.path));
      if (slices.isNotEmpty) {
        w = slices.last.width;
        h = slices.last.height;
      }
    }
    if (!mounted) return;
    await showInfoSheet(
      context,
      photo: _photo,
      record: _record,
      exif: exif,
      pixelWidth: w,
      pixelHeight: h,
    );
  }

  /// 单张导出：与批量导出共用 [BatchExportService]，保证成品与屏幕所见一致。
  Future<void> _export() async {
    final photo = _photo;
    final options = await showExportSheet(
      context,
      initial: _exportOptions,
      fileName: photo.fileName,
      photo: photo,
    );
    if (options == null || !mounted) return;

    // 历史上这里用 SnackBar，删照片那次才发现「不消失」的坑在同一个
    // messenger 上；导出中 → 导出完的替换也走页内提示条，一次收干净。
    setState(() {
      _exportOptions = options;
      _busy = true;
    });
    _toast('正在导出…', seconds: 30);
    try {
      final progress = await BatchExportService.instance.run(
        photos: [photo],
        options: options,
        onProgress: (_) {},
        isCancelled: () => false,
      );
      _toast(
        progress.failed > 0
            ? '导出失败：${progress.errors.first}'
            : '已导出到相册（Pictures/CamImg）',
        seconds: 2,
      );
    } catch (e) {
      _toast('导出失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 分享：渲染一张 2048 长边的图写进缓存，直接调系统分享面板。
  ///
  /// 不走相册：分享是「发出去就完了」，没必要在用户相册里再留一份；
  /// 也不弹导出面板——想发朋友圈的人不该先看见「格式 / 色域 / 位深」。
  Future<void> _share() async {
    final photo = _photo;
    // 带上用户刚才在导出面板里配过的相框与作者信息，但尺寸固定 2048：
    // 33MP 的原图（17MB）发微信会被二次压缩到看不出好处，反而更慢。
    final options = _exportOptions.copyWith(
      format: 'jpeg',
      quality: 100,
      maxDim: 2048,
      suffix: '',
    );
    setState(() => _busy = true);
    _toast('正在生成分享图…', seconds: 30);
    try {
      final path =
          await BatchExportService.instance.shareOne(photo, options);
      _toast(null);
      final ok = await MediaBridge.shareFile(path, mime: 'image/jpeg');
      if (!ok && mounted) _toast('没有可以接收分享的应用');
    } catch (e) {
      _toast('分享失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 加相框：选模板 → 带着选择直接进导出面板（少一次来回）。
  Future<void> _addFrame() async {
    final sel = await Navigator.push<FrameSelection>(
      context,
      MaterialPageRoute(builder: (_) => FramePage(photos: [_photo])),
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
    setState(() {
      _exportOptions = _exportOptions.copyWith(
        frameEnabled: sel.enabled,
        frameTemplateId: sel.templateId,
        frameAdjust: sel.adjust,
        frameCustom: sel.custom,
        frameOverrides: sel.overrides,
      );
    });
    await _export();
  }

  /// 证件照：裁切 + 换底 + 一版多张。只做输出，不改这张照片本身。
  Future<void> _openIdPhoto() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => IdPhotoPage(photo: _photo)),
    );
  }

  /// 胶片显影：把**编辑后的**这一帧送进光谱暗房。
  ///
  /// 送编辑后的图而不是原图，是因为用户在这里看到的就该是"我修完的样子过
  /// 一遍胶片"，而不是把修图步骤丢掉重来。长边 2400 是暗房的工作尺寸：
  /// 胶片链路本身会做光谱上采样，再大只是白等在 `spk_open` 上，出片时
  /// 这一页会按 `full` 档重新冲一张。
  Future<void> _openFilm() async {
    final photo = _photo;
    if (_busy) return;
    setState(() => _busy = true);
    _toast('正在准备底片…', seconds: 30);
    ui.Image? source;
    try {
      final rec = await EditStore.instance.load(photo.path);
      source = await EditRenderer.render(
        photo: photo,
        doc: rec.doc,
        maxDim: 2400,
        fullRawPreview: false,
      );
      if (!mounted) {
        source.dispose();
        return;
      }
      _toast(null);
      setState(() => _busy = false);
      final base = photo.fileName.contains('.')
          ? photo.fileName.substring(0, photo.fileName.lastIndexOf('.'))
          : photo.fileName;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => FilmPage(
            source: source!.clone(),
            title: '胶片显影',
            fileBase: base,
          ),
        ),
      );
    } catch (e) {
      _toast('打开胶片暗房失败：$e', seconds: 3);
      if (mounted) setState(() => _busy = false);
    } finally {
      // 页面已经拿到自己的 clone，这里的这份可以放了。
      source?.dispose();
    }
  }

  /// 删除当前照片（移到应用内废纸篓，可撤销）。
  Future<void> _delete() async {
    final photo = _photo;
    final t = appTheme;
    final ok = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: t.surface,
        title: Text('删除这张照片？',
            style: TextStyle(fontSize: 15, color: t.text)),
        content: Text(
          '${photo.fileName}\n\n照片和编辑记录会移到废纸篓，24 小时后自动清理，期间可撤销。',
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
    if (ok != true || !mounted) return;

    // 记下这张照片原本在哪些相册里，撤销时放回去。
    final albums = await AlbumStore.instance.albumsOf(photo.path);
    final trashed = await PhotoAdminService.instance.trash([photo.path]);
    if (trashed.isEmpty) {
      _toast('删除失败：文件可能已被移除');
      return;
    }
    await AlbumStore.instance.removePhotos([photo.path]);
    if (!mounted) return;

    // 删除当前张后回到照片库，**撤销提示交给照片库弹**。
    // 这一页 pop 之后自己就销毁了：在这里 showSnackBar，抓到的其实是照片库
    // 的 messenger，而计时归这个 messenger 管——实测那条「已删除…撤销」
    // 从此不再消失（用户只能杀进程）。把要撤销的东西带回去，让照片库
    // 用自己的 Timer 托底（见 [ViewerDeleteResult]）。
    Navigator.pop(
      context,
      ViewerDeleteResult(
        fileName: photo.fileName,
        photoPath: photo.path,
        trashed: trashed,
        albumIds: [for (final a in albums) a.id],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final t = appTheme;
        return Scaffold(
      // 查看页也要跟主题走：深浅两个模式下背景、箭头、菜单文字都取令牌，
      // 之前写死黑底白字，浅色主题下箭头会被 AppBarTheme 的深色图标盖成黑底黑字。
      backgroundColor: t.bg,
      appBar: AppBar(
        backgroundColor: t.bg,
        foregroundColor: t.text,
        iconTheme: IconThemeData(color: t.text),
        title: Column(
          children: [
            Text(_photo.fileName, style: TextStyle(fontSize: 13)),
            Text(
              '${_photo.formatLabel}  ·  ${_record.rating == 0 ? "未评分" : "${_record.rating} 星"}',
              style: TextStyle(fontSize: 10, color: _kSub),
            ),
          ],
        ),
        actions: [
          if (_busy)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 12),
              child: Center(
                child: SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(strokeWidth: 1.6),
                ),
              ),
            ),
          PopupMenuButton<String>(
            tooltip: '更多',
            color: appTheme.surface,
            enabled: !_busy,
            onSelected: (v) {
              switch (v) {
                case 'copy':
                  _copySettings();
                case 'info':
                  _showInfo();
                case 'idphoto':
                  _openIdPhoto();
                case 'frame':
                  _addFrame();
                case 'film':
                  _openFilm();
                case 'export':
                  _export();
                case 'share':
                  _share();
                case 'delete':
                  _delete();
              }
            },
            itemBuilder: (_) => [
              PopupMenuItem(
                value: 'copy',
                height: 40,
                child: Row(
                  children: [
                    Icon(Icons.content_copy, size: 16, color: t.subtext),
                    const SizedBox(width: 10),
                    Text('复制编辑设置',
                        style: TextStyle(fontSize: 12.5, color: t.text)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'info',
                height: 40,
                child: Row(
                  children: [
                    Icon(Icons.info_outline, size: 16, color: t.subtext),
                    const SizedBox(width: 10),
                    Text('照片信息',
                        style: TextStyle(fontSize: 12.5, color: t.text)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'idphoto',
                height: 40,
                child: Row(
                  children: [
                    Icon(Icons.account_box_outlined, size: 16, color: t.subtext),
                    const SizedBox(width: 10),
                    Text('证件照',
                        style: TextStyle(fontSize: 12.5, color: t.text)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'frame',
                height: 40,
                child: Row(
                  children: [
                    Icon(Icons.filter_frames, size: 16, color: t.subtext),
                    const SizedBox(width: 10),
                    Text('加相框',
                        style: TextStyle(fontSize: 12.5, color: t.text)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'film',
                height: 40,
                child: Row(
                  children: [
                    Icon(Icons.camera_roll_outlined, size: 16, color: t.subtext),
                    const SizedBox(width: 10),
                    Text('胶片显影',
                        style: TextStyle(fontSize: 12.5, color: t.text)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'export',
                height: 40,
                child: Row(
                  children: [
                    Icon(Icons.save_alt, size: 16, color: t.subtext),
                    const SizedBox(width: 10),
                    Text('导出到相册',
                        style: TextStyle(fontSize: 12.5, color: t.text)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'share',
                height: 40,
                child: Row(
                  children: [
                    Icon(Icons.ios_share, size: 16, color: t.subtext),
                    const SizedBox(width: 10),
                    Text('分享到微信 / 朋友圈',
                        style: TextStyle(fontSize: 12.5, color: t.text)),
                  ],
                ),
              ),
              PopupMenuItem(
                value: 'delete',
                height: 40,
                child: Row(
                  children: [
                    Icon(Icons.delete_outline, size: 16, color: t.danger),
                    const SizedBox(width: 10),
                    Text('删除照片',
                        style: TextStyle(fontSize: 12.5, color: t.danger)),
                  ],
                ),
              ),
            ],
          ),
          IconButton(
            tooltip: '编辑',
            onPressed: _openEdit,
            icon: const Icon(Icons.tune),
          ),
        ],
      ),
      body: themedSurface(
        theme: t,
        child: Stack(
          children: [
            // 多点触摸时冻结翻页：双指缩放优先，别被横向拖动抢走。
            // Listener 只观察指针、不吃事件（translucent），单指滑动照常翻页。
            Positioned.fill(
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: _onPointerDown,
          onPointerUp: _onPointerEnd,
          onPointerCancel: _onPointerEnd,
          child: PageView.builder(
            controller: _controller,
            physics: _pageLocked
                ? const NeverScrollableScrollPhysics()
                : const PageScrollPhysics(),
            itemCount: _photos.length,
            onPageChanged: (i) {
              setState(() => _index = i);
              _loadRecord();
            },
            itemBuilder: (context, i) => _PhotoView(photo: _photos[i]),
          ),
              ),
            ),
            // 同照片库：`Stack` 里的非定位子节点是 loose 约束，用 `Align`
            // 会挂在屏幕正中，必须 `Positioned` 钉到底部。
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: InlineToastBar(text: _toastText, seq: _toastSeq),
            ),
          ],
        ),
      ),
      bottomNavigationBar: Container(
        height: 58,
        color: t.bar,
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            ...List.generate(5, (i) {
              final star = i + 1;
              // 这条底栏自成一色（编辑部网格是纯黑条），主题的 subtext/accent
              // 是按纸白底挑的，压上去几乎看不见。前景统一按 bar 现算。
              final ink = t.inkOn(t.bar);
              return IconButton(
                padding: EdgeInsets.zero,
                constraints:
                    const BoxConstraints.tightFor(width: 34, height: 34),
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  padding: EdgeInsets.zero,
                  minimumSize: const Size(34, 34),
                ),
                onPressed: () => _setRating(star),
                icon: Icon(
                  _record.rating >= star ? Icons.star : Icons.star_border,
                  color: _record.rating >= star
                      ? readableOn(t.star, t.bar, min: 4.0)
                      : ink.subtext,
                  size: 21,
                ),
              );
            }),
            IconButton(
              tooltip: '收藏',
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints.tightFor(width: 36, height: 36),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: EdgeInsets.zero,
                minimumSize: Size(36, 36),
              ),
              onPressed: _toggleFlag,
              icon: Icon(
                _record.flagged ? Icons.flag : Icons.outlined_flag,
                color: _record.flagged
                    ? t.inkOn(t.bar).accent
                    : t.inkOn(t.bar).subtext,
                size: 20,
              ),
            ),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                // 主操作用高光实底：编辑部网格的 accent 是墨黑，而这条底栏
                // 也是黑的，黑底黑按钮等于没有按钮。
                backgroundColor: t.highlight,
                foregroundColor: t.onHighlight,
                minimumSize: const Size(62, 32),
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              onPressed: _openEdit,
              icon: const Icon(Icons.tune, size: 14),
              label: const Text('编辑', style: TextStyle(fontSize: 11)),
            ),
          ],
        ),
      ),
        );
      },
    );
  }
}

class _PhotoView extends StatelessWidget {
  final Photo photo;
  const _PhotoView({required this.photo});

  @override
  Widget build(BuildContext context) {
    return InteractiveViewer(
      minScale: 0.5,
      maxScale: 5,
      child: Center(
        child: EditedImage(
          photo: photo,
          maxDim: 1600,
          fit: BoxFit.contain,
          fullRawPreview: true,
          placeholder: Center(
            child: CircularProgressIndicator(color: appTheme.accent),
          ),
        ),
      ),
    );
  }
}
