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
  /// 天空 alpha 中 ≥0.5 的像素占比阈值。来源：AlcedoStudio 的 SM3.E 计划 S3。
  static const double kSkyFoundShare = 5e-4;

  /// 人物 presence / 框列表阈值。来源：模型目录 people_sky_head.json 的
  /// validation.presence_best_f1_person.threshold 与 person_list_best_f1_nms.threshold。
  static const double kPersonPresenceThreshold = 0.533202052116394;
  static const double kPeopleListThreshold = 0.3132133185863495;

  static const int _headGrid = 64;
  static const int _personPeakCount = 20;
  static const double _personMinScore = 0.05;
  static const double _personOverlapLimit = 0.5;
  static const double _personCropMargin = 0.1;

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

  /// 本机 AI 天空蒙版：SAM2 encoder + 天空头 → 整幅图的 alpha。
  ///
  /// 上游规则：alpha ≥ 0.5 的像素占比至少 5e-4 才算找到天空。
  /// 出处：zidage, AlcedoStudio, phase_sm3e_fine_sky_head_plan.md，S3。
  Future<AiMaskResult> skyStrokes(
    Uint8List pngBytes, {
    int grid = 96,
  }) async {
    final gridError = _checkGrid(grid);
    if (gridError != null) return AiMaskResult.fail(gridError);
    final missing = await _requireModels(const ['point_encoder', 'sky_head']);
    if (missing != null) return AiMaskResult.fail(missing);

    final encoderInfo = await _inference.modelInfo('point_encoder');
    final skyInfo = await _inference.modelInfo('sky_head');
    if (encoderInfo == null || skyInfo == null) {
      return AiMaskResult.fail('天空模型无法加载');
    }
    const encoderIn = 'pixel_values';
    const encoderOuts = [
      'high_res_feats_0',
      'high_res_feats_1',
      'image_embed',
    ];
    if (!encoderInfo.ins.any((f) => f.name == encoderIn) ||
        !encoderOuts.every((n) => encoderInfo.outs.any((f) => f.name == n))) {
      return AiMaskResult.fail('point_encoder 张量名与预期不符');
    }
    const skyOut = 'sky_alpha';
    if (!skyInfo.ins.any((f) => f.name == encoderIn) ||
        !skyInfo.ins.any((f) => f.name == 'high_res_feats_0') ||
        !skyInfo.ins.any((f) => f.name == 'high_res_feats_1') ||
        !skyInfo.ins.any((f) => f.name == 'image_embed') ||
        !skyInfo.outs.any((f) => f.name == skyOut)) {
      return AiMaskResult.fail('sky_head 张量名与预期不符');
    }

    final decoded = await _decode(pngBytes);
    if (decoded.error != null) return AiMaskResult.fail(decoded.error!);
    try {
      const side = 1024;
      final pixels = toNchw(
        rgba: decoded.rgba!,
        srcW: decoded.width,
        srcH: decoded.height,
        size: side,
      );
      final enc = await _inference.inferTensors(
        id: 'point_encoder',
        inputs: {encoderIn: AiTensor([1, 3, side, side], pixels)},
        outputs: encoderOuts,
      );
      if (!enc.ok) return AiMaskResult.fail(enc.error ?? '图像编码失败');
      final sky = await _inference.inferTensors(
        id: 'sky_head',
        inputs: {
          encoderIn: AiTensor([1, 3, side, side], pixels),
          'high_res_feats_0': enc.tensors[encoderOuts[0]]!,
          'high_res_feats_1': enc.tensors[encoderOuts[1]]!,
          'image_embed': enc.tensors[encoderOuts[2]]!,
        },
        outputs: const [skyOut],
      );
      if (!sky.ok) return AiMaskResult.fail(sky.error ?? '天空推理失败');
      final alpha = sky.tensors[skyOut];
      if (alpha == null || alpha.shape.length != 4) {
        return AiMaskResult.fail('天空推理没有返回 alpha');
      }
      final sideOut = alpha.shape[2];
      if (alpha.data.length < sideOut * sideOut) {
        return AiMaskResult.fail('天空 alpha 形状异常');
      }
      final share = alphaShare(alpha.data, sideOut * sideOut);
      if (share < kSkyFoundShare) {
        return AiMaskResult.fail('未找到天空（alpha 占比 ${(share * 100).toStringAsFixed(3)}%）');
      }
      final strokes = alphaStrokes(alpha.data, sideOut, grid);
      if (strokes.isEmpty) return AiMaskResult.fail('没有找到天空区域');
      return AiMaskResult.ok(strokes);
    } catch (e) {
      return AiMaskResult.fail('天空推理失败：$e');
    } finally {
      decoded.dispose();
    }
  }

  /// 本机 AI 人物蒙版：head 找人 → 每个人裁剪后跑 S3OD。
  ///
  /// 这是上游 People/Person 任务的规则（task_masks.rs + engine.rs）：
  /// head 出中心热图与框，框按 10% 外扩裁剪，裁剪图再送 S3OD 出 alpha。
  /// 阈值来自模型目录里的 people_sky_head.json（best F1）。
  Future<AiMaskResult> peopleStrokes(
    Uint8List pngBytes, {
    int grid = 96,
  }) async {
    final gridError = _checkGrid(grid);
    if (gridError != null) return AiMaskResult.fail(gridError);
    final missing = await _requireModels(
        const ['point_encoder', 'people_sky_head', 's3od']);
    if (missing != null) return AiMaskResult.fail(missing);

    final encoderInfo = await _inference.modelInfo('point_encoder');
    final headInfo = await _inference.modelInfo('people_sky_head');
    final subjectInfo = await _inference.modelInfo('s3od');
    if (encoderInfo == null || headInfo == null || subjectInfo == null) {
      return AiMaskResult.fail('人物模型无法加载');
    }
    const headOuts = [
      'center_logits',
      'center_offset',
      'log_size',
      'presence_logits',
    ];
    if (!encoderInfo.ins.any((f) => f.name == 'pixel_values') ||
        !encoderInfo.outs.any((f) => f.name == 'image_embed') ||
        !headOuts.every((n) => headInfo.outs.any((f) => f.name == n)) ||
        !subjectInfo.ins.any((f) => f.name == 'pixel_values') ||
        !subjectInfo.outs.any((f) => f.name == 'masks') ||
        !subjectInfo.outs.any((f) => f.name == 'iou_scores')) {
      return AiMaskResult.fail('人物模型张量名与预期不符');
    }

    final decoded = await _decode(pngBytes);
    if (decoded.error != null) return AiMaskResult.fail(decoded.error!);
    try {
      const side = 1024;
      final pixels = toNchw(
        rgba: decoded.rgba!,
        srcW: decoded.width,
        srcH: decoded.height,
        size: side,
      );
      final enc = await _inference.inferTensors(
        id: 'point_encoder',
        inputs: {'pixel_values': AiTensor([1, 3, side, side], pixels)},
        outputs: const ['high_res_feats_0', 'high_res_feats_1', 'image_embed'],
      );
      if (!enc.ok) return AiMaskResult.fail(enc.error ?? '图像编码失败');
      final head = await _inference.inferTensors(
        id: 'people_sky_head',
        inputs: {'image_embed': enc.tensors['image_embed']!},
        outputs: headOuts,
      );
      if (!head.ok) return AiMaskResult.fail(head.error ?? '人物检测失败');
      final presenceTensor = head.tensors['presence_logits'];
      if (presenceTensor == null || presenceTensor.data.length < 2) {
        return AiMaskResult.fail('人物检测没有返回 presence');
      }
      final presence = _sigmoid(presenceTensor.data[1]);
      if (presence < kPersonPresenceThreshold) {
        return AiMaskResult.fail('未找到人物（presence ${presence.toStringAsFixed(3)}）');
      }
      final center = head.tensors['center_logits'];
      final offset = head.tensors['center_offset'];
      final size = head.tensors['log_size'];
      if (center == null || offset == null || size == null) {
        return AiMaskResult.fail('人物检测缺少中心热图');
      }
      var people = decodePeople(center, offset, size);
      people = people.where((p) => p.score >= kPeopleListThreshold).toList();
      if (people.isEmpty && presence >= kPersonPresenceThreshold) {
        people = decodePeople(center, offset, size).take(1).toList();
      }
      if (people.isEmpty) return AiMaskResult.fail('未找到人物框');
      people.sort((a, b) => a.centerX.compareTo(b.centerX));

      final strokes = <BrushStroke>[];
      for (final person in people) {
        final rect = personCropRect(person);
        final crop = toNchw(
          rgba: decoded.rgba!,
          srcW: decoded.width,
          srcH: decoded.height,
          size: side,
          crop: rect,
        );
        final r = await _inference.inferTensors(
          id: 's3od',
          inputs: {'pixel_values': AiTensor([1, 3, side, side], crop)},
          outputs: const ['masks', 'iou_scores'],
        );
        if (!r.ok) continue;
        final masks = r.tensors['masks'];
        final scores = r.tensors['iou_scores'];
        if (masks == null || scores == null) continue;
        for (final s in toStrokes(masks, scores, grid)) {
          strokes.add(BrushStroke(
            points: s.points
                .map((p) => StrokePoint(
                      rect.x0 + p.x * (rect.x1 - rect.x0),
                      rect.y0 + p.y * (rect.y1 - rect.y0),
                    ))
                .toList(),
            radius: s.radius,
            hardness: s.hardness,
            flow: s.flow,
          ));
        }
      }
      if (strokes.isEmpty) return AiMaskResult.fail('没有找到人物区域');
      return AiMaskResult.ok(strokes);
    } catch (e) {
      return AiMaskResult.fail('人物推理失败：$e');
    } finally {
      decoded.dispose();
    }
  }

  String? _checkGrid(int grid) =>
      grid < 32 || grid > 192 ? '网格边长需在 32–192 之间' : null;

  Future<String?> _requireModels(List<String> ids) async {
    final models = await _inference.listModels();
    final have = models.models.map((m) => m.id).toSet();
    final missing = ids.where((id) => !have.contains(id)).toList();
    if (missing.isEmpty) return null;
    final dir = await modelDir;
    return '未安装模型 ${missing.join('、')}：把对应 .mlmodelc 放到 '
        '${dir ?? '应用支持目录/CamImg/models'}';
  }

  Future<_DecodedImage> _decode(Uint8List pngBytes) async {
    try {
      final codec = await ui.instantiateImageCodec(pngBytes);
      final frame = await codec.getNextFrame();
      final image = frame.image;
      final rgba = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (rgba == null) {
        image.dispose();
        codec.dispose();
        return _DecodedImage.error('预览图解码失败');
      }
      return _DecodedImage(
        image: image,
        codec: codec,
        rgba: rgba.buffer.asUint8List(
          rgba.offsetInBytes,
          rgba.lengthInBytes,
        ),
        width: image.width,
        height: image.height,
      );
    } catch (e) {
      return _DecodedImage.error('预览图解码失败：$e');
    }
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

  static double _sigmoid(double v) => 1.0 / (1.0 + math.exp(-v.clamp(-30.0, 30.0)));

  /// alpha ≥ 0.5 的像素占比。上游 SM3.E 的「找到天空」判据。
  static double alphaShare(Float32List alpha, int count) {
    if (count <= 0 || count > alpha.length) return 0;
    var inside = 0;
    for (var i = 0; i < count; i++) {
      if (alpha[i] >= 0.5) inside++;
    }
    return inside / count;
  }

  /// 连续 alpha（已在 0..1）降采样成逐行画笔笔触。
  /// 格内取最大值：天空里的细枝不能被均值抹掉。
  static List<BrushStroke> alphaStrokes(
    Float32List alpha,
    int side,
    int grid,
  ) {
    if (side <= 0 || alpha.length < side * side || grid <= 0) return const [];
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
        var peak = 0.0;
        for (var y = y0; y < y1; y++) {
          var idx = y * side + x0;
          for (var x = x0; x < x1; x++, idx++) {
            if (alpha[idx] > peak) peak = alpha[idx];
          }
        }
        if (peak >= 0.5) {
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

  /// 上游 head_model.decode_people：3×3 局部极大、取前 20 个、按框 IoU≥0.5 抑制。
  /// 坐标单位是 head 网格（64×64），不是像素。
  static List<AiPersonBox> decodePeople(
    AiTensor centerLogits,
    AiTensor centerOffset,
    AiTensor logSize,
  ) {
    final plane = _headGrid * _headGrid;
    if (centerLogits.data.length < plane ||
        centerOffset.data.length < 2 * plane ||
        logSize.data.length < 2 * plane) {
      return const [];
    }
    final heat = Float32List(plane);
    for (var i = 0; i < plane; i++) {
      heat[i] = _sigmoid(centerLogits.data[i]);
    }
    final peaks = <(double, int)>[];
    for (var cell = 0; cell < plane; cell++) {
      final row = cell ~/ _headGrid;
      final col = cell % _headGrid;
      var max = -1.0;
      for (var y = math.max(0, row - 1);
          y <= math.min(_headGrid - 1, row + 1);
          y++) {
        for (var x = math.max(0, col - 1);
            x <= math.min(_headGrid - 1, col + 1);
            x++) {
          final v = heat[y * _headGrid + x];
          if (v > max) max = v;
        }
      }
      if (heat[cell] == max) peaks.add((heat[cell], cell));
    }
    peaks.sort((a, b) {
      final byScore = b.$1.compareTo(a.$1);
      return byScore != 0 ? byScore : a.$2.compareTo(b.$2);
    });
    final boxes = <AiPersonBox>[];
    for (final (score, cell) in peaks.take(_personPeakCount)) {
      if (score < _personMinScore) continue;
      final cx = (cell % _headGrid) + centerOffset.data[cell];
      final cy = (cell ~/ _headGrid) + centerOffset.data[plane + cell];
      final w = math.exp(logSize.data[cell].clamp(-20.0, 20.0));
      final h = math.exp(logSize.data[plane + cell].clamp(-20.0, 20.0));
      boxes.add(AiPersonBox(
        x0: cx - w / 2,
        y0: cy - h / 2,
        x1: cx + w / 2,
        y1: cy + h / 2,
        score: score,
      ));
    }
    final keep = List<bool>.filled(boxes.length, true);
    for (var i = 0; i < boxes.length; i++) {
      if (!keep[i]) continue;
      for (var j = i + 1; j < boxes.length; j++) {
        if (_iou(boxes[i], boxes[j]) >= _personOverlapLimit) keep[j] = false;
      }
    }
    final out = <AiPersonBox>[];
    for (var i = 0; i < boxes.length; i++) {
      if (keep[i]) out.add(boxes[i]);
    }
    return out;
  }

  static double _iou(AiPersonBox a, AiPersonBox b) {
    final w = math.max(0.0, math.min(a.x1, b.x1) - math.max(a.x0, b.x0));
    final h = math.max(0.0, math.min(a.y1, b.y1) - math.max(a.y0, b.y0));
    final inter = w * h;
    return inter / math.max(1e-9, a.area + b.area - inter);
  }

  /// 人物框外扩 10% 后夹到图像范围。坐标是归一化 0..1。
  static AiRect personCropRect(AiPersonBox person) {
    final x0 = person.x0 / _headGrid;
    final y0 = person.y0 / _headGrid;
    final x1 = person.x1 / _headGrid;
    final y1 = person.y1 / _headGrid;
    final mx = _personCropMargin * (x1 - x0);
    final my = _personCropMargin * (y1 - y0);
    return AiRect(
      (x0 - mx).clamp(0.0, 1.0),
      (y0 - my).clamp(0.0, 1.0),
      (x1 + mx).clamp(0.0, 1.0),
      (y1 + my).clamp(0.0, 1.0),
    );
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
    AiRect? crop,
  }) {
    const mean = <double>[0.485, 0.456, 0.406];
    const std = <double>[0.229, 0.224, 0.225];
    final out = Float32List(3 * size * size);
    if (srcW <= 0 || srcH <= 0 || rgba.length < srcW * srcH * 4) return out;
    final left = crop == null ? 0 : (crop.x0 * srcW).floor().clamp(0, srcW - 1);
    final top = crop == null ? 0 : (crop.y0 * srcH).floor().clamp(0, srcH - 1);
    final right = crop == null
        ? srcW
        : (crop.x1 * srcW).ceil().clamp(left + 1, srcW);
    final bottom = crop == null
        ? srcH
        : (crop.y1 * srcH).ceil().clamp(top + 1, srcH);
    final sx = (right - left) / size;
    final sy = (bottom - top) / size;
    for (var y = 0; y < size; y++) {
      final fy = top + (y + 0.5) * sy - 0.5;
      final y0 = math.max(top, math.min(bottom - 1, fy.floor()));
      final y1 = math.max(top, math.min(bottom - 1, y0 + 1));
      final wy = (fy - y0).clamp(0.0, 1.0);
      for (var x = 0; x < size; x++) {
        final fx = left + (x + 0.5) * sx - 0.5;
        final x0 = math.max(left, math.min(right - 1, fx.floor()));
        final x1 = math.max(left, math.min(right - 1, x0 + 1));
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

/// 归一化图像矩形，左上 (x0,y0)，右下 (x1,y1)。
class AiRect {
  final double x0;
  final double y0;
  final double x1;
  final double y1;

  const AiRect(this.x0, this.y0, this.x1, this.y1);
}

/// head 网格坐标里的人框（64×64 网格）。
class AiPersonBox {
  final double x0;
  final double y0;
  final double x1;
  final double y1;
  final double score;

  const AiPersonBox({
    required this.x0,
    required this.y0,
    required this.x1,
    required this.y1,
    required this.score,
  });

  double get centerX => (x0 + x1) / 2;
  double get area => math.max(0.0, x1 - x0) * math.max(0.0, y1 - y0);
}

class _DecodedImage {
  final ui.Image? image;
  final ui.Codec? codec;
  final Uint8List? rgba;
  final int width;
  final int height;
  final String? error;

  _DecodedImage({
    this.image,
    this.codec,
    this.rgba,
    required this.width,
    required this.height,
    this.error,
  });

  factory _DecodedImage.error(String message) => _DecodedImage(
        width: 0,
        height: 0,
        error: message,
      );

  void dispose() {
    image?.dispose();
    codec?.dispose();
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
