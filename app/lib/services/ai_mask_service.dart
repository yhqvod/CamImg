import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../adjust/brush_mask.dart';
import 'ai_inference_service.dart';

/// 本机 AI 蒙版：把 Core ML 的主体分割结果变成 CamImg 自己的画笔蒙版。
///
/// 为什么不新造一种蒙版类型：CamImg 的 `adjust.frag` 只有 4 个蒙版槽，
/// sampler 也排到 11 了。AI 出一张 1024² 的 alpha，再占一个 sampler 要把
/// 着色器、导出、sidecar 全动一遍，风险远大于收益。画笔蒙版本来就有
/// 一张权重纹理，还会自动进预览、导出和撤销栈——把 AI 选区栅格化成
/// 一串笔触，用户能接着用画笔改，比新造类型更好用。
///
/// 模型来自 AlcedoStudio 的 AI Mask 包（SAM 2.1 / S3OD），本机验证不发布。
/// 张量名不在这里硬编码成"模型结构"：先从 [AiInferenceService.modelInfo]
/// 自省，缺失就报错，不去猜。
class AiMaskService {
  AiMaskService({AiInferenceService? inference})
      : _inference = inference ?? AiInferenceService();

  final AiInferenceService _inference;

  /// 本机模型目录，界面上告诉用户把 `.mlmodelc` 放哪里。
  Future<String?> get modelDir => _inference.modelDir();

  /// 主体分割模型在不在本机。没有模型时界面不该显示 AI 入口。
  Future<bool> get subjectAvailable async {
    final models = await _inference.listModels();
    return models.models.any((m) => m.id == 's3od');
  }

  /// 跑主体分割，返回一组可直接塞进 `Mask(type: brush)` 的笔触。
  ///
  /// [pngBytes] 是预览图，本服务只用它取像素，不改原图。
  /// [grid] 是输出笔触的网格边长：96 行笔触、每行若干点，1080 短边下
  /// 一格约 11px，边缘够细，sidecar 也不会被 AI 结果撑爆。
  Future<AiMaskResult> subjectStrokes(
    Uint8List pngBytes, {
    int grid = 96,
  }) async {
    if (grid < 32 || grid > 192) {
      return AiMaskResult.fail('网格边长需在 32–192 之间');
    }
    final models = await _inference.listModels();
    if (!models.models.any((m) => m.id == 's3od')) {
      return AiMaskResult.fail('未安装主体分割模型 s3od');
    }

    final info = await _inference.modelInfo('s3od');
    if (info == null) return AiMaskResult.fail('s3od 模型无法加载');
    // 上游 AI Mask 包里，S3OD 的输入是 pixel_values，输出是 masks + iou_scores。
    // 这里只校验这些名字在自省结果里存在；名字变了就明确报错，不静默推理。
    if (!info.ins.any((f) => f.name == 'pixelValues' || f.name == 'pixel_values')) {
      return AiMaskResult.fail('s3od 输入张量名与预期不符：'
          '${info.ins.map((f) => f.name).join(', ')}');
    }
    final hasMasks = info.outs.any((f) => f.name == 'masks');
    final hasScores = info.outs.any((f) => f.name == 'iou_scores');
    if (!hasMasks || !hasScores) {
      return AiMaskResult.fail('s3od 输出张量名与预期不符：'
          '${info.outs.map((f) => f.name).join(', ')}');
    }

    final codec = await ui.instantiateImageCodec(pngBytes);
    final frame = await codec.getNextFrame();
    final image = frame.image;
    final side = 1024;
    try {
      final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (rgba == null) return AiMaskResult.fail('预览图解码失败');
      final pixels = rgba.buffer.asUint8List(
        rgba.offsetInBytes,
        rgba.lengthInBytes,
      );
      final tensor = toNchw(
        rgba: pixels,
        srcW: image.width,
        srcH: image.height,
        size: side,
      );
      final inputName = info.ins.any((f) => f.name == 'pixel_values')
          ? 'pixel_values'
          : 'pixelValues';
      final r = await _inference.inferTensors(
        id: 's3od',
        inputs: {inputName: AiTensor([1, 3, side, side], tensor)},
        outputs: const ['masks', 'iou_scores'],
      );
      if (!r.ok) return AiMaskResult.fail(r.error ?? '主体推理失败');
      final masks = r.tensors['masks'];
      final scores = r.tensors['iou_scores'];
      if (masks == null || scores == null) {
        return AiMaskResult.fail('主体推理没有返回蒙版');
      }
      final strokes = toStrokes(masks, scores, grid);
      if (strokes.isEmpty) return AiMaskResult.fail('没有找到主体区域');
      return AiMaskResult.ok(strokes);
    } catch (e) {
      return AiMaskResult.fail('主体推理失败：$e');
    } finally {
      image.dispose();
      codec.dispose();
    }
  }

  /// RGBA → 1024² 的 NCHW Float32，按 ImageNet 均值/方差归一化。
  ///
  /// 上游参考实现用 `ToTensor` + `Resize((1024,1024))` + `Normalize`，
  /// 这里在 Dart 里做纯 CPU 双线性缩放——不用 `PictureRecorder` 离屏
  /// 烘图，那条路在 Impeller 上会产出全透明纹理。
  static Float32List toNchw({
    required Uint8List rgba,
    required int srcW,
    required int srcH,
    required int size,
  }) {
    const mean = <double>[0.485, 0.456, 0.406];
    const std = <double>[0.229, 0.224, 0.225];
    final out = Float32List(3 * size * size);
    if (srcW <= 0 || srcH <= 0 || rgba.length < srcW * srcH * 4) return out;
    final sx = srcW / size;
    final sy = srcH / size;
    for (var y = 0; y < size; y++) {
      final fy = (y + 0.5) * sy - 0.5;
      final y0 = math.max(0, math.min(srcH - 1, fy.floor()));
      final y1 = math.max(0, math.min(srcH - 1, y0 + 1));
      final wy = (fy - y0).clamp(0.0, 1.0);
      for (var x = 0; x < size; x++) {
        final fx = (x + 0.5) * sx - 0.5;
        final x0 = math.max(0, math.min(srcW - 1, fx.floor()));
        final x1 = math.max(0, math.min(srcW - 1, x0 + 1));
        final wx = (fx - x0).clamp(0.0, 1.0);
        final i00 = (y0 * srcW + x0) * 4;
        final i01 = (y0 * srcW + x1) * 4;
        final i10 = (y1 * srcW + x0) * 4;
        final i11 = (y1 * srcW + x1) * 4;
        for (var c = 0; c < 3; c++) {
          final top = rgba[i00 + c] * (1 - wx) + rgba[i01 + c] * wx;
          final bottom = rgba[i10 + c] * (1 - wx) + rgba[i11 + c] * wx;
          final v = (top * (1 - wy) + bottom * wy) / 255.0;
          out[c * size * size + y * size + x] = (v - mean[c]) / std[c];
        }
      }
    }
    return out;
  }

  /// 取 IoU 最高的一路 mask，降采样成逐行笔触。
  ///
  /// S3OD 输出 [1,3,1024,1024] 的 logits 和 [1,3] 的分数，选分数最高那路
  /// 做 sigmoid，>=0.5 算前景。降采样用格内最大值而不是均值：主体边缘
  /// 只有一两个模型格宽的细部（发丝、手指）取均值会整格消失。
  static List<BrushStroke> toStrokes(
    AiTensor masks,
    AiTensor scores,
    int grid,
  ) {
    final shape = masks.shape;
    if (shape.length != 4 || shape[0] != 1) return const [];
    final planes = shape[1];
    final side = shape[2];
    if (planes <= 0 || shape[3] != side || masks.data.length < planes * side * side) {
      return const [];
    }
    var best = 0;
    for (var i = 1; i < math.min(planes, scores.data.length); i++) {
      if (scores.data[i] > scores.data[best]) best = i;
    }
    final base = best * side * side;
    final cell = side / grid;
    final radius = 0.75 / grid;
    final strokes = <BrushStroke>[];
    for (var gy = 0; gy < grid; gy++) {
      final y0 = (gy * cell).floor();
      final y1 = math.min(side, ((gy + 1) * cell).ceil());
      final points = <StrokePoint>[];
      for (var gx = 0; gx < grid; gx++) {
        final x0 = (gx * cell).floor();
        final x1 = math.min(side, ((gx + 1) * cell).ceil());
        var peak = -1e30;
        for (var y = y0; y < y1; y++) {
          var idx = base + y * side + x0;
          for (var x = x0; x < x1; x++, idx++) {
            final v = masks.data[idx];
            if (v > peak) peak = v;
          }
        }
        // sigmoid(logit)。上游 select_mask 也按同一路 logits 取 alpha。
        final alpha = 1.0 / (1.0 + math.exp(-peak.clamp(-30.0, 30.0)));
        if (alpha >= 0.5) {
          points.add(StrokePoint((gx + 0.5) / grid, (gy + 0.5) / grid));
        }
      }
      if (points.isNotEmpty) {
        strokes.add(BrushStroke(
          points: points,
          radius: radius,
          hardness: 0.85,
          flow: 1,
        ));
      }
    }
    return strokes;
  }
}

class AiMaskResult {
  final String? error;
  final List<BrushStroke> strokes;

  const AiMaskResult._({this.error, this.strokes = const []});

  factory AiMaskResult.ok(List<BrushStroke> strokes) =>
      AiMaskResult._(strokes: strokes);

  factory AiMaskResult.fail(String error) => AiMaskResult._(error: error);

  bool get ok => error == null;
}
