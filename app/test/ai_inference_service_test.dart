import 'dart:typed_data';

import 'package:camimg/services/ai_inference_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 推理通道的契约测试。用 mock MethodChannel 验证 Dart 侧：
/// - 没模型时返回空列表而不是异常（本机验证第一步的场景）
/// - 输入图像/张量名原样传给原生，不自己猜
/// - 原生返回的错误字符串收进结果对象，不抛到 UI
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channelName = 'com.camimg.camimg/inference';
  final log = <MethodCall>[];
  Map<dynamic, dynamic> replies = {};

  setUp(() {
    log.clear();
    replies = {};
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(channelName), (call) async {
      log.add(call);
      return replies[call.method];
    });
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(channelName), null);
  });

  test('模型未安装时 listModels 返回空，不抛异常', () async {
    final svc = AiInferenceService();
    replies = {
      'listModels': <dynamic>[],
      'modelDir': {'path': '/tmp/models'},
    };
    final result = await svc.listModels();
    expect(result.isEmpty, isTrue);
    expect(result.dir, '/tmp/models');
    expect(log.map((e) => e.method), contains('listModels'));
  });

  test('模型自省结果转成 AiModelInfo，张量名来自原生不猜', () async {
    replies = {
      'modelInfo': {
        'inputs': [
          {'name': 'image', 'type': 'image'},
        ],
        'outputs': [
          {'name': 'mask', 'type': 'multiArray'},
        ],
      },
    };
    final info = await AiInferenceService().modelInfo('sam2');
    expect(info, isNotNull);
    expect(info!.ins.single.name, 'image');
    expect(info.ins.single.type, 'image');
    expect(info.outs.single.name, 'mask');
    final call = log.single;
    expect(call.arguments, {'id': 'sam2'});
  });

  test('inferMask 把 bytes/input/output 原样送达，PNG 与尺寸回传', () async {
    replies = {
      'inferImage': {
        'bytes': Uint8List.fromList([1, 2, 3]),
        'width': 512,
        'height': 512,
      },
    };
    final png = Uint8List.fromList([9, 8, 7]);
    final r = await AiInferenceService().inferMask(
      id: 'sam2',
      pngBytes: png,
      input: 'image',
      output: 'mask',
    );
    expect(r.ok, isTrue);
    expect(r.bytes, [1, 2, 3]);
    expect(r.width, 512);
    expect(r.height, 512);
    final args = log.single.arguments as Map;
    expect(args['id'], 'sam2');
    expect(args['bytes'], png);
    expect(args['input'], 'image');
    expect(args['output'], 'mask');
  });

  test('原生返回 error 时收进结果对象，不抛异常', () async {
    replies = {'inferImage': {'error': '推理失败：模型未加载'}};
    final r = await AiInferenceService().inferMask(
      id: 'missing',
      pngBytes: Uint8List(4),
      input: 'image',
      output: 'mask',
    );
    expect(r.ok, isFalse);
    expect(r.error, '推理失败：模型未加载');
  });

  test('embedding 向量按 Float32List 回传', () async {
    replies = {'inferEmbedding': {'vector': [0.1, 0.25, -0.5]}};
    final r = await AiInferenceService().inferEmbedding(
      id: 'siglip2',
      pngBytes: Uint8List(4),
      input: 'pixel_values',
      output: 'embedding',
    );
    expect(r.ok, isTrue);
    expect(r.vector!.length, 3);
    expect(r.vector![1], closeTo(0.25, 1e-6));
    expect(log.single.method, 'inferEmbedding');
  });

  test('inferTensors 多输入多输出按名字回传，不写死张量结构', () async {
    final pixels = Float32List.fromList([0.1, 0.2, 0.3, 0.4]);
    final feature = Float32List.fromList([1, 2, 3, 4, 5, 6]);
    replies = {
      'inferTensors': {
        'image_embed': {
          'shape': [1, 2, 3],
          'data': Uint8List.sublistView(feature),
        },
        'iou_scores': {
          'shape': [1, 1],
          'data': Uint8List.sublistView(Float32List.fromList([0.9])),
        },
      },
    };
    final r = await AiInferenceService().inferTensors(
      id: 'point_encoder',
      inputs: {
        'pixel_values': AiTensor([1, 1, 2, 2], pixels),
      },
      outputs: ['image_embed', 'iou_scores'],
    );
    expect(r.ok, isTrue);
    expect(r.tensors['image_embed']!.shape, [1, 2, 3]);
    expect(r.tensors['image_embed']!.data, [1, 2, 3, 4, 5, 6]);
    expect(r.tensors['iou_scores']!.data.single, closeTo(0.9, 1e-6));
    final args = log.single.arguments as Map;
    expect(args['id'], 'point_encoder');
    final sent = (args['inputs'] as Map)['pixel_values'] as Map;
    expect(sent['shape'], [1, 1, 2, 2]);
    expect(sent['data'], pixels);
  });

  test('inferTensors 原生报错时收进结果对象', () async {
    replies = {'inferTensors': {'error': '模型未加载或不存在：s3od'}};
    final r = await AiInferenceService().inferTensors(
      id: 's3od',
      inputs: {'pixel_values': AiTensor([1], Float32List(1))},
      outputs: ['masks'],
    );
    expect(r.ok, isFalse);
    expect(r.error, '模型未加载或不存在：s3od');
  });

  test('通道不存在（手机端）时全部返回空，不崩', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(channelName), null);
    final svc = AiInferenceService();
    final models = await svc.listModels();
    expect(models.isEmpty, isTrue);
    final load = await svc.load('sam2', '/tmp/sam2.mlmodelc');
    expect(load.ok, isFalse);
  });
}
