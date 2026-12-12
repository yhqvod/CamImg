import 'dart:typed_data';

import 'package:flutter/services.dart';

/// 本机 AI 推理桥（macOS Core ML）。
///
/// 与 Android 的 MediaPipe 感知通道分开：这个通道只做「加载模型 → 跑推理」，
/// 不认识蒙版/降噪/语义搜索的业务。模型的输入输出名由调用方从
/// [modelInfo] 里挑——三款模型的张量名不同，写死等于只接一款。
///
/// 模型不随安装包分发。通道启动时扫两个目录：
/// 用户目录 `~/Library/Containers/.../CamImg/models`（本机验证放这里）与
/// bundle 的 `Contents/Resources/AIModels`（内置）。都没有时 [listModels]
/// 返回空列表——这是正常状态，调用方提示用户放模型，不是报错。
class AiInferenceService {
  AiInferenceService({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel('com.camimg.camimg/inference');

  final MethodChannel _channel;

  /// 通道是否可用。Android 端没注册这个通道，调用方据此隐藏 AI 入口。
  static bool get isDesktopPlatform =>
      // 只在 macOS 桌面入口构造；手机端不创建本服务，自然不会调用。
      true;

  /// 列出已发现的模型。`id` 是不带 .mlmodelc 的文件名，`source` 是 user/bundle。
  Future<AiModelsResult> listModels() async {
    final raw = await _callList('listModels');
    final items = <AiModelInfo>[];
    for (final e in raw) {
      if (e is Map) {
        items.add(AiModelInfo(
          id: (e['id'] as String?) ?? '',
          source: (e['source'] as String?) ?? '',
        ));
      }
    }
    return AiModelsResult(models: items, dir: await modelDir());
  }

  /// 用户模型目录路径，用于在界面上告诉用户"把模型放这里"。
  Future<String?> modelDir() async {
    final r = await _invoke<Map<dynamic, dynamic>>('modelDir');
    if (r == null) return null;
    return r['path'] as String?;
  }

  /// 查询模型输入输出名与类型。`type` 为 image/multiArray/...。
  ///
  /// 返回的 [AiModelInfo.ins] / [outs] 供界面显示，也给 [inferImage] 的
  /// input/output 参数提供合法取值——不猜张量名。
  Future<AiModelInfo?> modelInfo(String id) async {
    final r = await _invoke<Map<dynamic, dynamic>>('modelInfo', {'id': id});
    if (r == null || r['error'] != null) return null;
    return AiModelInfo(
      id: id,
      ins: _features(r['inputs']),
      outs: _features(r['outputs']),
    );
  }

  /// 加载指定路径的 .mlmodelc。成功返回输入输出名列表。
  Future<AiLoadResult> load(String id, String path) async {
    final r = await _invoke<Map<dynamic, dynamic>>('load', {
      'id': id,
      'path': path,
    });
    if (r == null) return AiLoadResult.fail('通道无返回');
    final error = r['error'] as String?;
    if (error != null) return AiLoadResult.fail(error);
    return AiLoadResult.ok(
      ins: (r['inputs'] as List?)?.cast<String>() ?? const [],
      outs: (r['outputs'] as List?)?.cast<String>() ?? const [],
    );
  }

  /// 图像进、图像出。蒙版分割用，返回 PNG 字节与原样尺寸。
  Future<AiImageResult> inferMask({
    required String id,
    required Uint8List pngBytes,
    required String input,
    required String output,
  }) async {
    final r = await _infer(id, pngBytes, input, output);
    final error = r['error'] as String?;
    if (error != null) return AiImageResult.fail(error);
    final bytes = r['bytes'];
    if (bytes is! Uint8List) return AiImageResult.fail('模型没有返回图像');
    return AiImageResult.ok(
      bytes,
      width: (r['width'] as num?)?.toInt() ?? 0,
      height: (r['height'] as num?)?.toInt() ?? 0,
    );
  }

  /// 图像进、浮点向量出。语义搜索 embedding 用。
  Future<AiVectorResult> inferEmbedding({
    required String id,
    required Uint8List pngBytes,
    required String input,
    required String output,
  }) async {
    final r = await _infer(id, pngBytes, input, output, 'inferEmbedding');
    final error = r['error'] as String?;
    if (error != null) return AiVectorResult.fail(error);
    final raw = r['vector'];
    if (raw is! List) return AiVectorResult.fail('模型没有返回向量');
    final vector = Float32List(raw.length);
    for (var i = 0; i < raw.length; i++) {
      vector[i] = (raw[i] as num?)?.toDouble() ?? 0;
    }
    return AiVectorResult.ok(vector);
  }

  /// 多输入 → 多输出的 Float32 张量推理。
  ///
  /// `inferImage` 只够「一张图进、一张图出」；SAM2 的 encoder 一张图出三个
  /// 特征数组，decoder 再吃这三个数组加提示点，S3OD 吃 NCHW 像素出 masks
  /// 和 scores。这些都是张量级的事，所以这一层只传名字、形状和字节，由调用方
  /// 从 [modelInfo] 自省出合法张量名——不在这里写死任何一款模型的结构。
  Future<AiTensorResult> inferTensors({
    required String id,
    required Map<String, AiTensor> inputs,
    required List<String> outputs,
  }) async {
    final payload = <String, dynamic>{
      'id': id,
      'inputs': <String, dynamic>{
        for (final entry in inputs.entries)
          entry.key: <String, dynamic>{
            'shape': entry.value.shape,
            'data': entry.value.data,
          },
      },
      'outputs': outputs,
    };
    final r = await _invoke<Map<dynamic, dynamic>>('inferTensors', payload);
    if (r == null) return AiTensorResult.fail('通道无返回');
    final error = r['error'] as String?;
    if (error != null) return AiTensorResult.fail(error);
    final tensors = <String, AiTensor>{};
    for (final name in outputs) {
      final raw = r[name];
      if (raw is! Map) return AiTensorResult.fail('模型没有返回张量 $name');
      final shape = (raw['shape'] as List?)?.cast<int>() ?? const <int>[];
      final bytes = raw['data'];
      if (bytes is! Uint8List) {
        return AiTensorResult.fail('张量 $name 数据格式错误');
      }
      // 先复制成自己的 buffer：MethodChannel 给的 Uint8List 可能是别的
      // TypedData 上的 view，offsetInBytes 不保证 4 字节对齐，直接
      // Float32List.view 会抛 RangeError（测试里用 sublistView 就复现了）。
      final aligned = Uint8List.fromList(bytes);
      final floats = Float32List.view(aligned.buffer, 0, aligned.lengthInBytes ~/ 4);
      tensors[name] = AiTensor(shape, Float32List.fromList(floats));
    }
    return AiTensorResult.ok(tensors);
  }

  Future<void> release({String? id}) =>
      _invoke('release', {'id':? id}).then((_) => null);

  // MARK: - 内部

  Future<Map<dynamic, dynamic>> _infer(
    String id,
    Uint8List bytes,
    String input,
    String output, [
    String method = 'inferImage',
  ]) async {
    final r = await _invoke<Map<dynamic, dynamic>>(method, {
      'id': id,
      'bytes': bytes,
      'input': input,
      'output': output,
    });
    return r ?? {'error': '通道无返回'};
  }

  Future<List<dynamic>> _callList(String method) async {
    final r = await _invoke<List<dynamic>>(method);
    return r ?? const [];
  }

  /// 统一收口 PlatformException。旧包/手机端没这个通道时，
  /// MISSING_PLUGIN_IMPLEMENTATION 也算"没有模型"，不往上抛异常。
  Future<T?> _invoke<T>(String method, [dynamic args]) async {
    try {
      return await _channel.invokeMethod<T>(method, args);
    } on PlatformException catch (e) {
      // 先建成 Map 再 cast：直接写 <dynamic>{...} as T? 会被当成 set 字面量，
      // 里面的 key: value 反而报「map entry not in map literal」。
      final Map<dynamic, dynamic> err = {
        'error': '${e.code}: ${e.message ?? "未知错误"}',
      };
      return err as T?;
    } on MissingPluginException {
      return null;
    }
  }

  static List<AiFeature> _features(dynamic raw) {
    final out = <AiFeature>[];
    for (final e in (raw as List?) ?? const []) {
      if (e is Map) {
        out.add(AiFeature(
          name: (e['name'] as String?) ?? '',
          type: (e['type'] as String?) ?? '',
        ));
      } else if (e is String) {
        out.add(AiFeature(name: e, type: ''));
      }
    }
    return out;
  }
}

class AiModelInfo {
  final String id;
  final String source;
  final List<AiFeature> ins;
  final List<AiFeature> outs;

  const AiModelInfo({
    required this.id,
    this.source = '',
    this.ins = const [],
    this.outs = const [],
  });
}

class AiFeature {
  final String name;
  final String type;

  const AiFeature({required this.name, required this.type});
}

class AiModelsResult {
  final List<AiModelInfo> models;
  final String? dir;

  const AiModelsResult({this.models = const [], this.dir});

  bool get isEmpty => models.isEmpty;
}

class AiLoadResult {
  final String? error;
  final List<String> ins;
  final List<String> outs;

  const AiLoadResult._({this.error, this.ins = const [], this.outs = const []});

  factory AiLoadResult.ok({required List<String> ins, required List<String> outs}) =>
      AiLoadResult._(ins: ins, outs: outs);

  factory AiLoadResult.fail(String error) => AiLoadResult._(error: error);

  bool get ok => error == null;
}

class AiImageResult {
  final String? error;
  final Uint8List? bytes;
  final int width;
  final int height;

  const AiImageResult._({this.error, this.bytes, this.width = 0, this.height = 0});

  factory AiImageResult.ok(Uint8List bytes, {required int width, required int height}) =>
      AiImageResult._(bytes: bytes, width: width, height: height);

  factory AiImageResult.fail(String error) => AiImageResult._(error: error);

  bool get ok => error == null;
}

class AiVectorResult {
  final String? error;
  final Float32List? vector;

  const AiVectorResult._({this.error, this.vector});

  factory AiVectorResult.ok(Float32List vector) => AiVectorResult._(vector: vector);

  factory AiVectorResult.fail(String error) => AiVectorResult._(error: error);

  bool get ok => error == null;
}

/// 一个 Float32 张量：形状 + 按 C 顺序展开的数据。
class AiTensor {
  final List<int> shape;
  final Float32List data;

  const AiTensor(this.shape, this.data);

  int get count => shape.fold(1, (a, b) => a * b);
}

/// [AiInferenceService.inferTensors] 的结果。按输出名索引，不再写死张量名。
class AiTensorResult {
  final String? error;
  final Map<String, AiTensor> tensors;

  const AiTensorResult._({this.error, this.tensors = const {}});

  factory AiTensorResult.ok(Map<String, AiTensor> tensors) =>
      AiTensorResult._(tensors: tensors);

  factory AiTensorResult.fail(String error) => AiTensorResult._(error: error);

  bool get ok => error == null;
}
