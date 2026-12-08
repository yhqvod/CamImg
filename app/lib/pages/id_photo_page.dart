import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_widgets.dart';
import 'package:flutter/material.dart';

import '../adjust/edit_renderer.dart';
import '../adjust/face_features.dart';
import '../adjust/portrait_anchor.dart';
import '../adjust/seg_mask.dart';
import '../export/color_space.dart';
import '../id/id_photo_composer.dart';
import '../id/id_photo_framing.dart';
import '../id/id_photo_spec.dart';
import '../models/photo.dart';
import '../services/edit_store.dart';
import '../services/gallery_service.dart';
import '../services/media_bridge.dart';
import '../widgets/inline_toast.dart';

Color get _kSub => appTheme.subtext;
Color get _kText => appTheme.text;

/// 证件照：裁切 + 换底 + 一版多张。
///
/// 这一页**不写回**编辑记录：证件照是「输出物」，不是一次调整。用户想要
/// 的另一套构图，重进一次就好；把它记进 sidecar 反而会让下次正常导出也
/// 变成证件照尺寸。
class IdPhotoPage extends StatefulWidget {
  final Photo photo;

  const IdPhotoPage({super.key, required this.photo});

  @override
  State<IdPhotoPage> createState() => _IdPhotoPageState();
}

class _IdPhotoPageState extends State<IdPhotoPage> {
  final GalleryService _gallery = GalleryService();

  IdPhotoSpec _spec = idPhotoSpecs.first;
  IdPhotoBg _bg = IdPhotoBg.white;
  double _zoom = 1.0;
  double _shift = 0.0;
  bool _sheetMode = false;

  bool _loading = true;
  bool _saving = false;

  /// 正在识别人像（第一次进来、文档里还没有分割掩码时）。
  bool _detecting = false;
  String? _error;

  /// 渲染后的源图（已带全部编辑效果）。
  ui.Image? _source;
  /// 单张证件照。
  ui.Image? _cell;
  /// 一版多张。
  ui.Image? _sheet;

  Uint8List? _segGrid;
  IdPhotoFace? _face;
  Size _srcSize = Size.zero;

  /// 参数变了就重算，拖滑杆时不要每一帧都跑一次合成。
  Timer? _debounce;
  int _token = 0;

  String? _toastText;
  Timer? _toastTimer;
  int _toastSeq = 0;

  @override
  void initState() {
    super.initState();
    _bootstrap();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _toastTimer?.cancel();
    _source?.dispose();
    _cell?.dispose();
    _sheet?.dispose();
    // 三个模型占着一百多 MB 的 native 内存，离开就放掉（与编辑页同一约定）。
    unawaited(MediaBridge.releasePerception());
    super.dispose();
  }

  void _toast(String text, {int seconds = 2}) {
    _toastTimer?.cancel();
    setState(() {
      _toastText = text;
      _toastSeq++;
    });
    _toastTimer = Timer(Duration(seconds: seconds), () {
      if (mounted) setState(() => _toastText = null);
    });
  }

  Future<void> _bootstrap() async {
    try {
      final rec = await EditStore.instance.load(widget.photo.path);
      final doc = rec.doc;
      final src = await EditRenderer.render(
        photo: widget.photo,
        doc: doc,
        maxDim: 2400,
        fullRawPreview: true,
      );
      if (!mounted) {
        src.dispose();
        return;
      }
      _srcSize = Size(src.width.toDouble(), src.height.toDouble());
      var face = _faceOf(doc.faceFeatures, _srcSize);
      var grid = doc.segGrid;
      // 文档里没有掩码：这一页自己检测一次。
      //
      // 不指望用户「先到人像里打开一次」——编辑页只在**真的拖了美颜滑杆**
      // 时才把掩码写进 sidecar，只在人像面板里逛一圈是什么都不会留下的。
      // 而换底色正是证件照的核心，没有掩码这一页等于残废。
      if (grid == null) {
        setState(() => _detecting = true);
        final anchor = await _detect(src);
        if (!mounted) {
          src.dispose();
          return;
        }
        if (anchor != null) {
          if (anchor.seg != null) {
            grid = SegMask.reduce(anchor.seg, anchor.segW, anchor.segH);
          }
          final detected = FaceFeatures.from(anchor);
          if (detected != null) {
            face = _faceOf(detected, _srcSize) ?? face;
          }
        }
      }
      if (!mounted) {
        src.dispose();
        return;
      }
      setState(() {
        _source = src;
        _segGrid = grid;
        _face = face;
        _loading = false;
        _detecting = false;
      });
      await _rebuild();
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _detecting = false;
          _error = '读取照片失败：$e';
        });
      }
    }
  }

  /// 跑一次人像感知，只取分割结果。
  ///
  /// 长边 640 足够：MediaPipe 内部本来就会把人脸裁出来放大，再大只是
  /// 多花时间。检测失败返回 null，界面退回「不换底」并说明原因。
  Future<PortraitAnchor?> _detect(ui.Image src) async {
    ui.Image? small;
    try {
      final long = math.max(src.width, src.height).toDouble();
      final scale = long > 640 ? 640 / long : 1.0;
      final w = (src.width * scale).round();
      final h = (src.height * scale).round();
      small = scale >= 1.0 ? null : await _resize(src, w, h);
      final work = small ?? src;
      final data = await work.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return null;
      final rgba =
          data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);

      // 证件照换底全靠这条分割边界，值得多给它一倍输入分辨率。
      // 关键点与姿态不用，仍走 640 那张。
      ui.Image? segWork;
      Uint8List? segRgba;
      var segW = work.width;
      var segH = work.height;
      try {
        const segLong = 1280.0;
        if (long > segLong) {
          final ss = segLong / long;
          segW = (src.width * ss).round();
          segH = (src.height * ss).round();
          segWork = await _resize(src, segW, segH);
          final sd = await segWork.toByteData(format: ui.ImageByteFormat.rawRgba);
          if (sd != null) {
            segRgba = sd.buffer.asUint8List(sd.offsetInBytes, sd.lengthInBytes);
          }
        } else {
          segRgba = rgba;
        }
      } finally {
        segWork?.dispose();
      }
      return await MediaBridge.detectPortrait(
        rgba,
        work.width,
        work.height,
        segRgba: segRgba,
        segW: segW,
        segH: segH,
      );
    } catch (_) {
      return null;
    } finally {
      small?.dispose();
    }
  }

  static Future<ui.Image> _resize(ui.Image src, int w, int h) async {
    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec);
    canvas.drawImageRect(
      src,
      ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final pic = rec.endRecording();
    final out = await pic.toImage(w, h);
    pic.dispose();
    return out;
  }

  /// 归一化的五官点 → 构图需要的那三个量（源图像素）。
  static IdPhotoFace? _faceOf(FaceFeatures? f, Size src) {
    if (f == null || src.width <= 0) return null;
    final eyeX = (f.eyeLeft.dx + f.eyeRight.dx) * 0.5 * src.width;
    final eyeY = (f.eyeLeft.dy + f.eyeRight.dy) * 0.5 * src.height;
    final chinY = f.chin.dy * src.height;
    final face = IdPhotoFace(eyeX: eyeX, eyeY: eyeY, chinY: chinY);
    return face.eyeToChin > 1 ? face : null;
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 180), _rebuild);
  }

  Future<void> _rebuild() async {
    final src = _source;
    if (src == null || !mounted) return;
    final token = ++_token;
    try {
      final framing = idPhotoFraming(
        src: _srcSize,
        canvas: Size(_spec.pxW.toDouble(), _spec.pxH.toDouble()),
        face: _face,
        zoom: _zoom,
        shift: _shift,
      );
      final cell = await IdPhotoComposer.compose(
        src: src,
        srcRect: framing.srcRect,
        spec: _spec,
        bg: _bg,
        segGrid: _segGrid,
      );
      if (!mounted || token != _token) {
        cell.dispose();
        return;
      }
      final oldCell = _cell;
      _cell = cell;
      oldCell?.dispose();

      ui.Image? sheet;
      IdPhotoSheet? layout;
      if (_sheetMode) {
        layout = idPhotoSheetFor(_spec);
        if (layout.count > 0) {
          sheet = await IdPhotoComposer.composeSheet(
            cell: cell,
            sheet: layout,
          );
        }
      }
      if (!mounted || token != _token) {
        sheet?.dispose();
        return;
      }
      final oldSheet = _sheet;
      _sheet = sheet;
      oldSheet?.dispose();
      setState(() {
        _sheetLayout = layout;
      });
    } catch (e) {
      if (mounted) setState(() => _error = '合成失败：$e');
    }
  }

  IdPhotoSheet? _sheetLayout;

  Future<void> _save() async {
    final image = _sheetMode ? (_sheet ?? _cell) : _cell;
    if (image == null || _saving) return;
    setState(() => _saving = true);
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null) throw StateError('图像编码失败');
      final bytes = png.buffer.asUint8List(png.offsetInBytes, png.lengthInBytes);
      final icc = ColorProfile.buildIcc(ExportColorSpace.srgb);
      final stamp = DateTime.now();
      String two(int n) => n.toString().padLeft(2, '0');
      final suffix = _sheetMode ? 'sheet' : _spec.id;
      final name = 'idphoto_${suffix}_'
          '${stamp.year}${two(stamp.month)}${two(stamp.day)}_'
          '${two(stamp.hour)}${two(stamp.minute)}${two(stamp.second)}.jpg';
      await _gallery.saveToGallery(
        bytes,
        name,
        format: 'jpeg',
        quality: 95,
        icc: icc,
      );
      _toast('已保存到相册（Pictures/CamImg）');
    } catch (e) {
      _toast('保存失败：$e');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final t = appTheme;
        return Scaffold(
          backgroundColor: t.bg,
          appBar: AppBar(
            backgroundColor: t.bg,
            foregroundColor: t.text,
            iconTheme: IconThemeData(color: t.text),
            title: Text('证件照', style: themedTitleStyle(t)),
            actions: [
              TextButton(
                onPressed: _saving || _loading ? null : _save,
                child: Text(
                  _saving ? '保存中…' : '保存',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _saving || _loading ? t.faint : t.accent,
                  ),
                ),
              ),
              const SizedBox(width: 6),
            ],
          ),
          body: themedSurface(
            child: Stack(
              children: [
                Column(
                  children: [
                    Expanded(child: _buildPreview(t)),
                    _buildControls(t),
                  ],
                ),
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: InlineToastBar(text: _toastText, seq: _toastSeq),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildPreview(AppTheme t) {
    if (_loading) {
      return const Center(
        child: SizedBox(
          width: 26,
          height: 26,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _error!,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12.5, color: _kSub, height: 1.5),
          ),
        ),
      );
    }
    final img = _sheetMode ? _sheet : _cell;
    final aspect = _sheetMode
        ? (_sheetLayout != null && _sheetLayout!.count > 0
            ? _sheetLayout!.widthPx / _sheetLayout!.heightPx
            : 152 / 102)
        : _spec.aspect;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
      child: Center(
        child: AspectRatio(
          aspectRatio: aspect,
          child: Container(
            decoration: BoxDecoration(
              color: t.surface,
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.12),
                  blurRadius: 12,
                  offset: const Offset(0, 3),
                ),
              ],
            ),
            child: img == null
                ? const Center(
                    child: SizedBox(
                      width: 20,
                      height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                  )
                : RawImage(image: img, fit: BoxFit.contain),
          ),
        ),
      ),
    );
  }

  Widget _buildControls(AppTheme t) {
    final hasMask = _segGrid != null &&
        _segGrid!.length == SegMask.size * SegMask.size;
    return Container(
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(top: BorderSide(color: t.line, width: 0.6)),
      ),
      padding: EdgeInsets.fromLTRB(
          0, 10, 0, 10 + MediaQuery.of(context).padding.bottom * 0.2),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _chipRow<IdPhotoSpec>(
            items: idPhotoSpecs,
            isSelected: (s) => s.id == _spec.id,
            labelOf: (s) => s.label,
            onPick: (s) {
              setState(() => _spec = s);
              _rebuild();
            },
          ),
          const SizedBox(height: 8),
          _chipRow<IdPhotoBg>(
            items: IdPhotoBg.values,
            isSelected: (b) => b == _bg,
            labelOf: (b) => b.label,
            onPick: (b) {
              setState(() => _bg = b);
              _rebuild();
            },
            leading: Padding(
              padding: const EdgeInsets.only(left: 16, right: 8),
              child: Icon(Icons.palette_outlined, size: 14, color: _kSub),
            ),
          ),
          const SizedBox(height: 6),
          _slider(
            label: '人像大小',
            value: _zoom,
            min: 0.75,
            max: 1.45,
            onChanged: (v) {
              setState(() => _zoom = v);
              _schedule();
            },
          ),
          _slider(
            label: '上下位置',
            value: _shift,
            min: -0.18,
            max: 0.18,
            onChanged: (v) {
              setState(() => _shift = v);
              _schedule();
            },
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    _detecting
                        ? '正在识别人像，稍等…'
                        : hasMask
                            ? '共 ${_spec.pixelLabel} 像素 · ${_spec.sizeLabel} · 300dpi'
                            : '没识别到人像，底色不会生效（换底要靠人像分割）',
                    style: TextStyle(
                      fontSize: 10.5,
                      height: 1.35,
                      color: hasMask || _detecting ? _kSub : t.danger,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _sheetToggle(t),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sheetToggle(AppTheme t) {
    final layout = _sheetLayout ?? idPhotoSheetFor(_spec);
    final text = _sheetMode
        ? (layout.count > 0 ? '一版 ${layout.count} 张' : '这一版排不下')
        : '一版多张';
    return GestureDetector(
      onTap: () {
        setState(() => _sheetMode = !_sheetMode);
        _rebuild();
      },
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 28),
        padding: const EdgeInsets.symmetric(horizontal: 10),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: _sheetMode ? t.accent.withValues(alpha: 0.14) : Colors.transparent,
          borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 14),
          border: Border.all(
            color: _sheetMode ? t.accent : t.line,
            width: 0.8,
          ),
        ),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: _sheetMode ? t.accent : _kSub,
          ),
        ),
      ),
    );
  }

  Widget _chipRow<T>({
    required List<T> items,
    required bool Function(T) isSelected,
    required String Function(T) labelOf,
    required ValueChanged<T> onPick,
    Widget? leading,
  }) {
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(36),
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        padding: EdgeInsets.only(left: leading == null ? 12 : 0, right: 12),
        itemCount: items.length + (leading == null ? 0 : 1),
        separatorBuilder: (_, _) => const SizedBox(width: 6),
        itemBuilder: (context, i) {
          if (leading != null && i == 0) return Center(child: leading);
          final item = items[i - (leading == null ? 0 : 1)];
          return Center(
            child: ThemedChip(
              label: labelOf(item),
              selected: isSelected(item),
              onTap: () => onPick(item),
            ),
          );
        },
      ),
    );
  }

  Widget _slider({
    required String label,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    final t = appTheme;
    final pct = ((value - min) / (max - min) * 100).round();
    return SizedBox(
      height: MediaQuery.textScalerOf(context).scale(34),
      child: Row(
        children: [
          SizedBox(
            width: 62,
            child: Padding(
              padding: const EdgeInsets.only(left: 16),
              child: Text(
                label,
                style: TextStyle(fontSize: 11, color: _kSub),
              ),
            ),
          ),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 2,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                activeTrackColor: t.accent,
                inactiveTrackColor: t.line,
                thumbColor: t.accent,
              ),
              child: Slider(
                value: value.clamp(min, max),
                min: min,
                max: max,
                onChanged: onChanged,
              ),
            ),
          ),
          SizedBox(
            width: 34,
            child: Text(
              '$pct',
              textAlign: TextAlign.right,
              style: TextStyle(fontSize: 11, color: _kText),
            ),
          ),
          const SizedBox(width: 12),
        ],
      ),
    );
  }
}
