import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../models/photo.dart';
import '../raw/raw_preview.dart';
import '../raw/raw_preview_cache.dart';
import '../services/lut_store.dart';
import '../services/preset_store.dart';
import 'adjust_shader.dart';
import 'adjustments.dart';
import 'brush_mask.dart';
import 'crop.dart';
import 'edit_doc.dart';
import 'face_warp.dart';
import 'filter.dart';
import 'heal_warp.dart';
import 'adjust_schema.dart';
import 'blemish.dart';
import 'seg_mask.dart';
import 'makeup_field.dart';
import 'tooth_field.dart';
import 'wrinkle_field.dart';
import 'mask.dart';

/// 编辑结果变更通知。
///
/// 每次 sidecar 里的编辑文档真正变化都会 +1；照片库缩略图和大图预览
/// 监听它并重新渲染，这样从编辑页返回时能立刻看到修改后的效果。
/// 只改星级 / 旗标时不会触发，避免无谓的 GPU 重绘。
class EditChangeBus {
  EditChangeBus._();
  static final instance = EditChangeBus._();

  final ValueNotifier<int> version = ValueNotifier<int>(0);

  void bump() => version.value++;
}

/// 把 sidecar 中的非破坏性编辑状态烘焙成一张可直接显示的 [ui.Image]。
///
/// 与编辑页共用同一条管线（裁剪 → 曲线 LUT → 调整着色器），
/// 保证缩略图 / 大图预览 / 编辑页 / 导出的效果严格一致。
class EditRenderer {
  EditRenderer._();

  /// 缓存 key：任何会影响像素结果的因素都必须进 key。
  ///
  /// 编辑文档用 JSON 全文而不是 hashCode，彻底避免碰撞；
  /// 自定义预设的版本号也必须计入，否则改了预设内容画面不会更新。
  static String cacheKey({
    required Photo photo,
    required EditDoc doc,
    required int maxDim,
    required bool fullRawPreview,
  }) {
    final docJson = jsonEncode(doc.toJson());
    return '${photo.path}|${photo.size}|'
        '${photo.modified.millisecondsSinceEpoch}|$maxDim|'
        '${fullRawPreview ? 1 : 0}|${PresetStore.instance.revision}|$docJson';
  }

  /// 源图字节：JPEG 直接读文件；RAW 取内嵌 JPEG 预览（带字节缓存）。
  static Future<Uint8List> sourceBytes(
    Photo photo, {
    bool fullSize = false,
  }) async {
    if (!photo.isRaw) return File(photo.path).readAsBytes();
    final file = File(photo.path);
    final key = RawPreviewCache.key(photo.path, photo.size,
        photo.modified.millisecondsSinceEpoch, fullSize);
    return RawPreviewCache.instance.load(key, () async {
      final bytes = fullSize
          ? await RawPreview.extractFullSize(file)
          : await RawPreview.extractThumbnail(file);
      if (bytes == null) throw StateError('无法提取 RAW 内嵌预览');
      return bytes;
    });
  }

  /// 等比缩放解码（只按最长边限制，绝不拉伸破坏宽高比）。
  static Future<ui.Image> decode(Uint8List bytes, {int? maxDim}) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    final codec = await ui.instantiateImageCodecWithSize(
      buffer,
      getTargetSize: (int iw, int ih) {
        if (maxDim == null) return const ui.TargetImageSize();
        final longest = math.max(iw, ih);
        if (longest <= maxDim) return const ui.TargetImageSize();
        final scale = maxDim / longest;
        return ui.TargetImageSize(
          width: math.max(1, (iw * scale).round()),
          height: math.max(1, (ih * scale).round()),
        );
      },
    );
    final frame = await codec.getNextFrame();
    return frame.image;
  }

  /// 手动调整 + 预设（按强度混合）后的最终参数。
  static Future<Adjustments> effective(EditDoc doc) async {
    if (doc.filterId == 'none') return doc.adjustments;
    final custom = await PresetStore.instance.load();
    final filter = BuiltinFilters.resolve(doc.filterId, custom);
    return doc.adjustments.blend(filter.adjustments, doc.strength / 100);
  }

  /// 取出编辑文档引用的 3D LUT 纹理（供编辑页预览与导出共用）。
  static Future<CubeLutBinding?> cubeBinding(EditDoc doc) async {
    final id = doc.lutId;
    if (id == null) return null;
    final entry = await LutStore.instance.entry(id);
    if (entry == null) return null;
    final image = await LutStore.instance.image(id);
    if (image == null) return null;
    return CubeLutBinding(
      image: image,
      size: entry.data.size,
      strength: doc.lutStrength,
    );
  }

  /// 生成画笔蒙版的权重纹理；没有画笔蒙版（或还没涂）时返回 null。
  ///
  /// 返回的图**由调用方负责 dispose**，和 LUT 纹理不同（那边由 LutStore 管）。
  static Future<ui.Image?> brushTextureFor(
    List<Mask> masks, {
    required double aspect,
    int maxDim = 1024,
  }) async {
    for (final m in masks) {
      if (m.isBrush && m.strokes.isNotEmpty) {
        return BrushRaster.build(m.strokes, aspect: aspect, maxDim: maxDim);
      }
    }
    return null;
  }

  /// 修复画笔的偏移场；没有点涂时返回 null。返回图**由调用方 dispose**。
  static Future<ui.Image?> healTextureFor(List<HealDab> dabs,
      {required double aspect}) {
    if (dabs.isEmpty) return Future.value(null);
    return OffsetFieldRaster.heal(dabs, aspect: aspect);
  }

  /// 液化位移场；没有推挤时返回 null。返回图**由调用方 dispose**。
  static Future<ui.Image?> warpTextureFor(List<WarpStamp> stamps,
      {required double aspect}) {
    if (stamps.isEmpty) return Future.value(null);
    return OffsetFieldRaster.warp(stamps, aspect: aspect);
  }

  /// 面部整形位移场。没有面部地标、或几何参数全是默认值时返回 null，
  /// 着色器据此退回解析式的大眼 / 瘦脸。
  ///
  /// 返回的缓存**由调用方清理**（或者干脆在渲染结束时 `clear()`）：
  /// 位移场每帧重建太贵，但要跨帧复用得有个地方存着。
  static Future<FaceWarpCache> faceWarpFor({
    required EditDoc doc,
    required Adjustments adj,
    required double aspect,
  }) async {
    final cache = FaceWarpCache();
    await cache.resolve(
      features: doc.faceFeatures,
      aspect: aspect,
      read: adj.get,
    );
    return cache;
  }

  /// 烘焙出用于显示的图片。
  ///
  /// 返回的 ui.Image 所有权交给 [RenderCache]（组件通过 RenderHandle 借用），
  /// 调用方不要自行 dispose。未编辑的照片只做一次解码，不进入 GPU 管线。
  static Future<ui.Image> render({
    required Photo photo,
    required EditDoc doc,
    required int maxDim,
    bool fullRawPreview = false,
  }) async {
    final bytes = await sourceBytes(photo, fullSize: fullRawPreview);
    final base = await decode(bytes, maxDim: maxDim);
    if (doc.isDefault) return base;

    ui.Image work = base;
    final cropped = !doc.crop.isIdentity;
    if (cropped) {
      work = await CropRenderer.apply(base, doc.crop,
          maxDim: maxDim.toDouble());
      base.dispose();
    }

    final lut = await doc.curves.buildLut();
    final adj = await effective(doc);
    final cube = await cubeBinding(doc);
    final brush = await brushTextureFor(
      doc.masks,
      aspect: work.width / work.height,
      maxDim: maxDim.clamp(256, 1024),
    );
    final heal =
        await healTextureFor(doc.dabs, aspect: work.width / work.height);
    final warp =
        await warpTextureFor(doc.warps, aspect: work.width / work.height);
    final faceWarp = await faceWarpFor(
      doc: doc,
      adj: adj,
      aspect: work.width / work.height,
    );
    // 分割掩码：文档里带着就重建。相框页 / 批量导出都走这条路径，
    // 没有它，磨皮会连背景一起磨、背景虚化等三项直接失效。
    final seg = await SegMask.toImage(doc.segGrid);
    // 瑕疵图：文档里存的是位置表（400 字节上下），纹理由它重建。
    // 不重建的话「编辑页里痘没了、导出还是有」——相框页与批量导出走的
    // 就是这条路径。
    final spots = BlemishField.decode(doc.blemish);
    final blemish =
        spots.isEmpty ? null : await BlemishField.textureOf(spots);
    // 牙齿掩码：文档里不存（它是派生的，位置表比掩码本身还大），按同一份
    // FaceFeatures 重算。只在「牙齿」真被拖起来时才算——批量导出 20 张时
    // 这一次 256 缩放 + 6 万像素遍历不是免费的。
    final tooth = adj.get('teethWhite') > 0.5
        ? await ToothField.detect(image: work, face: doc.faceFeatures)
        : null;
    // 妆区图：**纯几何**，几毫秒的事，所以只要有特征就算。它同时被
    // 口红 / 腮红 / 眼影 / 祛妆 / 唇纹五处用，按「用到才算」反而要写
    // 五遍条件，还会出现「预览有唇形、导出没有」这种最难查的不一致。
    final makeup = await MakeupField.build(face: doc.faceFeatures);
    // 纹路图：要跑一次 DoG，比妆区图贵一个量级 ⇒ 九项里一根被拖起来
    // 才算。批量导出 20 张时这一次 384 缩放不是免费的。
    final wantWrinkle = AdjustSchema.params
        .where((p) => p.key.endsWith('Line') || p.key == 'crowFeet')
        .any((p) => adj.get(p.key).abs() > 0.5);
    final wrinkle = wantWrinkle
        ? await WrinkleField.detect(image: work, face: doc.faceFeatures)
        : null;
    final shader = await AdjustShader.load();

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final s = shader.configure(work, lut, adj, cube: cube, masks: doc.masks,
        flipImageY: cropped, brush: brush, heal: heal, warp: warp,
        faceWarp: faceWarp.image,
        faceWarpRect: faceWarp.rect,
        segMask: seg,
        blemish: blemish,
        tooth: tooth?.texture,
        makeup: makeup?.texture,
        wrinkle: wrinkle?.texture,
        face: doc.face, body: doc.body, features: doc.faceFeatures);
    canvas.drawRect(
      ui.Rect.fromLTWH(
          0, 0, work.width.toDouble(), work.height.toDouble()),
      ui.Paint()..shader = s,
    );
    final picture = recorder.endRecording();
    final out = await picture.toImage(work.width, work.height);

    lut.dispose();
    blemish?.dispose();
    tooth?.texture.dispose();
    makeup?.texture.dispose();
    wrinkle?.texture.dispose();
    brush?.dispose();
    heal?.dispose();
    warp?.dispose();
    faceWarp.clear();
    seg?.dispose();
    work.dispose();
    return out;
  }
}
