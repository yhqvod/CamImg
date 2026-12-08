import 'package:camimg/theme/app_theme.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../adjust/edit_renderer.dart';
import '../adjust/render_cache.dart';
import '../models/photo.dart';
import '../services/edit_store.dart';

/// 会响应编辑记录的图片组件。
///
/// 照片库缩略图和大图预览都用它：从 sidecar 读取非破坏性编辑状态，
/// 通过与编辑页相同的管线烘焙效果；编辑保存后自动重新渲染。
/// 烘焙结果由 [RenderCache] 统一管理，来回切换页面 / 撤销都能毫秒级命中。
class EditedImage extends StatefulWidget {
  const EditedImage({
    super.key,
    required this.photo,
    this.maxDim = 400,
    this.fit = BoxFit.cover,
    this.fullRawPreview = false,
    this.placeholder,
  });

  final Photo photo;
  final int maxDim;

  /// 在父容器里的缩放方式：网格用 cover，大图用 contain。
  final BoxFit fit;

  /// 大图预览用 ARW 的全尺寸内嵌预览，缩略图用中等预览即可。
  final bool fullRawPreview;

  final Widget? placeholder;

  @override
  State<EditedImage> createState() => _EditedImageState();
}

class _EditedImageState extends State<EditedImage> {
  RenderHandle? _handle;
  String? _lastKey;
  int _token = 0;
  Timer? _debounce;

  @override
  void initState() {
    super.initState();
    EditChangeBus.instance.version.addListener(_onEditChanged);
    _render(force: true);
  }

  @override
  void didUpdateWidget(covariant EditedImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.photo.path != widget.photo.path ||
        oldWidget.photo.size != widget.photo.size ||
        oldWidget.maxDim != widget.maxDim ||
        oldWidget.fullRawPreview != widget.fullRawPreview) {
      _render(force: true);
    }
  }

  @override
  void dispose() {
    EditChangeBus.instance.version.removeListener(_onEditChanged);
    _debounce?.cancel();
    final handle = _handle;
    _handle = null;
    if (handle != null) RenderCache.instance.release(handle);
    super.dispose();
  }

  void _onEditChanged() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 80), _render);
  }

  Future<void> _render({bool force = false}) async {
    final token = ++_token;
    final rec = await EditStore.instance.load(widget.photo.path);
    final key = EditRenderer.cacheKey(
      photo: widget.photo,
      doc: rec.doc,
      maxDim: widget.maxDim,
      fullRawPreview: widget.fullRawPreview,
    );
    // 星级 / 旗标变化不会改 key，直接跳过；命中缓存时 force 也不产生烘焙。
    if (!force && _handle != null && key == _lastKey) return;
    _lastKey = key;

    RenderHandle handle;
    try {
      handle = await RenderCache.instance.acquire(
        key,
        () => EditRenderer.render(
          photo: widget.photo,
          doc: rec.doc,
          maxDim: widget.maxDim,
          fullRawPreview: widget.fullRawPreview,
        ),
      );
    } catch (_) {
      return;
    }
    // 请求已被更新的渲染取代，立即归还，别让缓存里残留无人使用的引用。
    if (!mounted || token != _token) {
      RenderCache.instance.release(handle);
      return;
    }
    final old = _handle;
    setState(() => _handle = handle);
    if (old != null) {
      // 等这一帧绘制完再归还，避免旧图被淘汰 dispose 时正好还在屏幕上。
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => RenderCache.instance.release(old),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final handle = _handle;
    if (handle == null) {
      return widget.placeholder ??
          ColoredBox(color: appTheme.photoBg);
    }
    final image = handle.image;
    return FittedBox(
      fit: widget.fit,
      alignment: Alignment.center,
      clipBehavior: Clip.hardEdge,
      child: SizedBox(
        width: image.width.toDouble(),
        height: image.height.toDouble(),
        child: RawImage(image: image, fit: BoxFit.fill),
      ),
    );
  }
}
