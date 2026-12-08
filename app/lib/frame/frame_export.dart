import 'dart:ui' as ui;

import '../models/export_options.dart';
import '../raw/exif_reader.dart';
import 'brand_marks.dart';
import 'frame_renderer.dart';
import 'frame_store.dart';

/// 合成结果：拿着它去编码、落盘。
class FrameResult {
  final ui.Image image;
  final String templateId;
  final String templateName;

  const FrameResult({
    required this.image,
    required this.templateId,
    required this.templateName,
  });
}

/// 导出侧的相框入口。单张导出与批量导出都只调这一个函数，
/// 保证两条路径产出的成品一致（这是上次 TIFF 与 JPEG 各写一遍踩过的坑）。
class FrameExport {
  const FrameExport._();

  /// 「存到相册」时**重新渲染底图**用的长边上限。
  ///
  /// 相框工作室里的 `_source` 只有 820px（预览够用、成片必糊）：它是为了
  /// 拖滑杆时实时重合成而压过的，直接拿它加留白存进相册，短边只剩 800 上下，
  /// 在 1080p 手机屏上糊成一团——这正是「预览挺清楚、存下来却糊」的来源。
  ///
  /// 保存必须和批量导出同一个上限，否则同一张照片「批量导出」清晰、
  /// 「工作室存图库」糊，用户没法理解为什么。
  static const int exportSourceMaxDim = 8192;

  /// 这张照片最终用哪个模板 id：逐张设置优先，没设过走整批那个。
  ///
  /// 抽出来是为了能直接测——渲染一张 900px 的图只为断言「用了哪套模板」
  /// 太贵，而这段判断恰恰是最容易写错的地方（空串、无相框、路径对不上）。
  static String templateIdFor(ExportOptions options, String photoPath) {
    final override =
        photoPath.isEmpty ? null : options.frameOverrides[photoPath];
    if (override != null && override.isNotEmpty) return override;
    return options.frameTemplateId;
  }

  /// 按 [options] 给 [image] 加相框。
  ///
  /// 没开相框返回 null，调用方继续用原图。返回的图是**新图**，
  /// 原图仍然由调用方释放。
  ///
  /// [photoPath] 用来查逐张模板（`options.frameOverrides`）：批量里每张
  /// 都可能不一样，所以模板 id 必须在**每张**这里定，不能在调用方算好一个
  /// 传进来。
  static Future<FrameResult?> composeFor(
    ui.Image image,
    ExportOptions options, {
    ExifData? exif,
    String fileName = '',
    String photoPath = '',
  }) async {
    if (!options.frameEnabled) return null;

    final store = FrameStore.instance;
    final prefs = await store.load();
    // 逐张设置优先；没设过的照片走全局那一个。
    final id = templateIdFor(options, photoPath);
    // 逐张选「无相框」是合法选择：整批加框、其中一张不要（比如拼图素材）。
    if (id == kNoFrameId) return null;
    final auto = id == kAutoFrameId || (id.isEmpty && prefs.autoMatch);
    final template =
        auto ? await store.autoPick(exif) : await store.resolve(id);

    final vars = FrameVars.fromExif(
      exif,
      fileName: fileName,
      author: options.author,
      copyright: options.copyright,
      custom: options.frameCustom.isEmpty ? prefs.custom : options.frameCustom,
    );
    final adjust = options.frameAdjust.isNone ? prefs.adjust : options.frameAdjust;
    final framed = await FrameCompositor.compose(
      photo: image,
      template: template,
      // 用户在相框页勾掉的变量（机身 / 镜头 / 日期…）在这里真正生效。
      vars: vars.without(adjust.hidden),
      adjust: adjust,
    );
    return FrameResult(
      image: framed,
      templateId: template.id,
      templateName: template.name,
    );
  }

  /// 给 UI 显示用：这次导出会用哪套模板（不做任何渲染）。
  static Future<String> templateNameFor(ExportOptions options,
      {ExifData? exif}) async {
    if (!options.frameEnabled) return '';
    final store = FrameStore.instance;
    final prefs = await store.load();
    final id = options.frameTemplateId;
    if (id == kAutoFrameId || (id.isEmpty && prefs.autoMatch)) {
      return (await store.autoPick(exif)).name;
    }
    return (await store.resolve(id)).name;
  }
}
