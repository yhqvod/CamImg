import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camimg/services/ai_inference_service.dart';
import 'package:camimg/services/ai_mask_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('主体蒙版选 IoU 最高的那一路，逐行输出笔触', () {
    final side = 4;
    final data = Float32List(2 * side * side);
    // 第 0 路全是背景 logit，第 1 路全是前景 logit。
    for (var i = 0; i < side * side; i++) {
      data[i] = -10;
      data[side * side + i] = 10;
    }
    final strokes = AiMaskService.toStrokes(
      AiTensor([1, 2, side, side], data),
      AiTensor([1, 2], Float32List.fromList([0.1, 0.9])),
      4,
    );
    expect(strokes.length, 4);
    for (final s in strokes) {
      expect(s.points.length, 4);
      expect(s.hardness, 0.85);
      expect(s.flow, 1);
    }
  });

  test('主体蒙版全背景时不输出笔触', () {
    final side = 4;
    final data = Float32List(side * side)..fillRange(0, side * side, -10);
    final strokes = AiMaskService.toStrokes(
      AiTensor([1, 1, side, side], data),
      AiTensor([1, 1], Float32List.fromList([0.9])),
      4,
    );
    expect(strokes, isEmpty);
  });

  test('天空 alpha 按占比判定，连续 alpha 转逐行笔触', () {
    final side = 4;
    final alpha = Float32List(side * side);
    alpha.fillRange(0, 2 * side, 1.0);
    expect(AiMaskService.alphaShare(alpha, alpha.length), 0.5);
    expect(AiMaskService.alphaShare(alpha, 0), 0);
    final strokes = AiMaskService.alphaStrokes(alpha, side, 4);
    expect(strokes.length, 2);
    expect(strokes.first.points.length, 4);
    // alpha 全为 0 时不产生笔触。
    expect(AiMaskService.alphaStrokes(Float32List(16), side, 4), isEmpty);
  });

  test('人物解码取 3x3 局部峰值并抑制重叠框', () {
    const grid = 64;
    final plane = grid * grid;
    final center = Float32List(plane)..fillRange(0, plane, -10);
    final offset = Float32List(2 * plane);
    final size = Float32List(2 * plane);
    center[10 * grid + 10] = 2; // sigmoid≈0.88
    center[10 * grid + 12] = 1; // 与前者重叠，应被抑制
    center[40 * grid + 50] = 0; // 另一个人
    size[10 * grid + 10] = math.log(8);
    size[plane + 10 * grid + 10] = math.log(16);
    size[10 * grid + 12] = math.log(8);
    size[plane + 10 * grid + 12] = math.log(16);

    final boxes = AiMaskService.decodePeople(
      AiTensor([1, 1, grid, grid], center),
      AiTensor([1, 2, grid, grid], offset),
      AiTensor([1, 2, grid, grid], size),
    );
    expect(boxes.length, 2);
    expect(boxes[0].score, greaterThan(boxes[1].score));

    final rect = AiMaskService.personCropRect(boxes[0]);
    expect(rect.x0, lessThan(rect.x1));
    expect(rect.y0, lessThan(rect.y1));
    expect(rect.x0, greaterThanOrEqualTo(0));
    expect(rect.x1, lessThanOrEqualTo(1));
  });

  test('像素转 NCHW 可只取归一化裁剪区', () {
    // 2x2 RGBA：红、绿、蓝、白。
    final rgba = Uint8List.fromList([
      255, 0, 0, 255,
      0, 255, 0, 255,
      0, 0, 255, 255,
      255, 255, 255, 255,
    ]);
    final out = AiMaskService.toNchw(
      rgba: rgba,
      srcW: 2,
      srcH: 2,
      size: 8,
    );
    expect(out.length, 3 * 8 * 8);
    expect(out.every((v) => v.isFinite), isTrue);
    // 左上角应该是红色通道偏高、绿色偏低。
    expect(out[0], greaterThan(out[8 * 8]));

    // 只取右下四分之一：归一化后应全是白/蓝附近的像素，不再是纯红。
    final crop = AiMaskService.toNchw(
      rgba: rgba,
      srcW: 2,
      srcH: 2,
      size: 8,
      crop: const AiRect(0.5, 0.5, 1, 1),
    );
    expect(crop.length, out.length);
    // 裁剪区左上角是白像素，绿通道应高于全图左上角红像素。
    expect(crop[8 * 8], greaterThan(out[8 * 8]));
  });

  _channelTests();
}

/// 走完整通道的契约测试：验证天空/人物两条链真的把正确的输入张量送到原生。
/// 不依赖真实模型，防止「滑杆数字动、像素没动」那类接口错接。
void _channelTests() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channelName = 'com.camimg.camimg/inference';
  final calls = <MethodCall>[];
  Map<dynamic, dynamic> replies = {};

  setUp(() {
    calls.clear();
    replies = {};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(channelName), (call) async {
      calls.add(call);
      if (call.method == 'inferTensors') {
        final args = call.arguments as Map;
        final custom = replies['${call.method}:${args['id']}'];
        if (custom != null) return custom;
      }
      return replies[call.method];
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(channelName), null);
  });

  const pngBase64 =
      'iVBORw0KGgoAAAANSUhEUgAAAAQAAAAECAYAAACp8Z5+AAAAFElEQVR4nGP4z8DwH4Sh1H8G0gUALFAf4TOCTgoAAAAASUVORK5CYII=';

  Map<String, dynamic> tensor(List<int> shape, Float32List data) => {
        'shape': shape,
        'data': Uint8List.sublistView(data),
      };

  test('天空链：encoder 特征 + 原始像素一并送进 sky_head', () async {
    final features = Float32List(4)..fillRange(0, 4, 0.5);
    final alpha = Float32List(32 * 32)
      ..fillRange(0, 16 * 32, 1.0)
      ..fillRange(16 * 32, 32 * 32, -10.0);
    replies = {
      'listModels': [
        {'id': 'point_encoder'},
        {'id': 'sky_head'},
      ],
      'modelInfo': {
        'inputs': [
          {'name': 'pixel_values'},
          {'name': 'high_res_feats_0'},
          {'name': 'high_res_feats_1'},
          {'name': 'image_embed'},
        ],
        'outputs': [
          {'name': 'sky_alpha'},
          {'name': 'high_res_feats_0'},
          {'name': 'high_res_feats_1'},
          {'name': 'image_embed'},
        ],
      },
      'inferTensors:point_encoder': {
        'high_res_feats_0': tensor([1, 1, 2, 2], features),
        'high_res_feats_1': tensor([1, 1, 2, 2], features),
        'image_embed': tensor([1, 1, 2, 2], features),
      },
      'inferTensors:sky_head': {
        'sky_alpha': tensor([1, 1, 32, 32], alpha),
      },
    };

    final r = await AiMaskService()
        .skyStrokes(base64.decode(pngBase64), grid: 32);
    expect(r.ok, isTrue, reason: r.error);
    expect(r.strokes.length, 16);
    final skyCall = calls.lastWhere((c) =>
        c.method == 'inferTensors' &&
        (c.arguments as Map)['id'] == 'sky_head');
    final inputs = (skyCall.arguments as Map)['inputs'] as Map;
    expect(inputs.keys, containsAll([
      'pixel_values',
      'high_res_feats_0',
      'high_res_feats_1',
      'image_embed',
    ]));
    final tensorShape = (inputs['pixel_values'] as Map)['shape'];
    expect(tensorShape, [1, 3, 1024, 1024]);
  });

  test('人物链：head 找到人后才跑 S3OD，框外裁剪映射到全图', () async {
    final center = Float32List(64 * 64)..fillRange(0, 64 * 64, -10);
    center[10 * 64 + 10] = 5;
    final presence = Float32List.fromList([0, 5]);
    final masks = Float32List(32 * 32)..fillRange(0, 32 * 32, 10);
    replies = {
      'listModels': [
        {'id': 'point_encoder'},
        {'id': 'people_sky_head'},
        {'id': 's3od'},
      ],
      'modelInfo': {
        'inputs': [
          {'name': 'pixel_values'},
          {'name': 'image_embed'},
          {'name': 'masks'},
          {'name': 'iou_scores'},
        ],
        'outputs': [
          {'name': 'image_embed'},
          {'name': 'center_logits'},
          {'name': 'center_offset'},
          {'name': 'log_size'},
          {'name': 'presence_logits'},
          {'name': 'masks'},
          {'name': 'iou_scores'},
        ],
      },
      'inferTensors:point_encoder': {
        'high_res_feats_0': tensor([1, 1, 2, 2], Float32List(4)),
        'high_res_feats_1': tensor([1, 1, 2, 2], Float32List(4)),
        'image_embed': tensor([1, 1, 2, 2], Float32List(4)),
      },
      'inferTensors:people_sky_head': {
        'center_logits': tensor([1, 1, 64, 64], center),
        'center_offset': tensor([1, 2, 64, 64], Float32List(2 * 64 * 64)),
        'log_size': tensor([1, 2, 64, 64], Float32List(2 * 64 * 64)),
        'presence_logits': tensor([1, 2], presence),
      },
      'inferTensors:s3od': {
        'masks': tensor([1, 1, 32, 32], masks),
        'iou_scores': tensor([1, 1], Float32List.fromList([0.9])),
      },
    };

    final r = await AiMaskService()
        .peopleStrokes(base64.decode(pngBase64), grid: 32);
    expect(r.ok, isTrue, reason: r.error);
    expect(r.strokes, isNotEmpty);
    expect(
      r.strokes.every((s) => s.points.every((p) =>
          p.x >= 0 && p.x <= 1 && p.y >= 0 && p.y <= 1)),
      isTrue,
    );
    expect(
      calls.where((c) =>
          c.method == 'inferTensors' && (c.arguments as Map)['id'] == 's3od'),
      hasLength(1),
    );
  });
}

