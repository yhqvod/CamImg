import 'dart:convert';
import 'dart:io';

import '../services/sftp_service.dart';
import 'frame_template.dart';

/// 一套相框参数的命名快照。
///
/// 存的是「模板 + 参数 + 署名」：单独存参数（不存模板）用起来总要再挑一次
/// 模板，反而更麻烦；而只存模板又回到「模板本来就能选」。用户心里的
/// 「我的常用风格」就是这三样的组合。
///
/// 不存照片相关的任何东西（逐张设置、当前批次），换一批照片照样能用。
class FramePreset {
  final String id;
  final String name;
  final String templateId;
  final FrameAdjust adjust;
  final String custom;
  final int createdAt;

  const FramePreset({
    required this.id,
    required this.name,
    this.templateId = '',
    this.adjust = FrameAdjust.none,
    this.custom = '',
    this.createdAt = 0,
  });

  FramePreset copyWith({
    String? name,
    String? templateId,
    FrameAdjust? adjust,
    String? custom,
  }) =>
      FramePreset(
        id: id,
        name: name ?? this.name,
        templateId: templateId ?? this.templateId,
        adjust: adjust ?? this.adjust,
        custom: custom ?? this.custom,
        createdAt: createdAt,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'templateId': templateId,
        'adjust': adjust.toJson(),
        'custom': custom,
        'createdAt': createdAt,
      };

  factory FramePreset.fromJson(dynamic json) {
    if (json is! Map) return const FramePreset(id: '', name: '');
    final id = (json['id'] as String?) ?? '';
    return FramePreset(
      id: id,
      name: ((json['name'] as String?) ?? '').trim().isEmpty
          ? '未命名预设'
          : (json['name'] as String).trim(),
      templateId: (json['templateId'] as String?) ?? '',
      adjust: FrameAdjust.fromJson(json['adjust']),
      custom: (json['custom'] as String?) ?? '',
      createdAt: (json['createdAt'] is num)
          ? (json['createdAt'] as num).toInt()
          : 0,
    );
  }
}

/// 参数预设的读写（`files/frame_presets.json`）。
///
/// 跟模板分开一个文件：模板会被导入导出（`.camframe`），预设是纯本地的
/// 习惯记录，混在一起会让「导出模板」莫名带着一堆预设。
class FramePresetStore {
  FramePresetStore._();
  static final instance = FramePresetStore._();

  /// 测试注入的根目录（`files/`）；生产走 [SftpService] 的应用私有目录。
  ///
  /// 换目录时顺手清缓存：同一个测试进程里连着跑几个用例，不改的话后一个
  /// 用例会读到前一个留下的预设（内存缓存按单例活着，跟目录无关）。
  static Future<String> Function()? get debugRootOverride => _debugRoot;
  static set debugRootOverride(Future<String> Function()? fn) {
    _debugRoot = fn;
    instance._cache = null;
  }

  static Future<String> Function()? _debugRoot;

  /// 上限。预设是给人眼看的胶囊行，超过两屏就找不着了；满了丢最早的。
  static const int maxPresets = 20;

  List<FramePreset>? _cache;

  Future<String> _path() async {
    String base;
    final override = debugRootOverride;
    if (override != null) {
      base = await override();
    } else {
      final incoming = await SftpService().getIncomingDir();
      if (incoming == null) throw StateError('无法获取应用目录');
      base = Directory(incoming).parent.path;
    }
    return '$base/frame_presets.json';
  }

  Future<List<FramePreset>> all() async {
    final cached = _cache;
    if (cached != null) return List.unmodifiable(cached);
    final out = <FramePreset>[];
    try {
      final file = File(await _path());
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        final raw = json is Map ? json['presets'] : json;
        if (raw is List) {
          for (final item in raw) {
            final p = FramePreset.fromJson(item);
            // 单条坏数据跳过，别让一条烂记录毁掉整行预设。
            if (p.id.isNotEmpty) out.add(p);
          }
        }
      }
    } catch (_) {
      // 文件坏了当作没有：预设丢了不影响出片。
    }
    return _cache = out;
  }

  Future<void> _write(List<FramePreset> list) async {
    _cache = list;
    try {
      final file = File(await _path());
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode({
        'version': 1,
        'presets': [for (final p in list) p.toJson()],
      }));
    } catch (_) {
      // 存不下也在内存里生效，本次会话照样能用。
    }
  }

  /// 新建一条。同名视为「覆盖那一条」，避免反复保存攒出五个「票根预设」。
  Future<FramePreset> create({
    required String name,
    required String templateId,
    required FrameAdjust adjust,
    String custom = '',
  }) async {
    final list = [...await all()];
    final trimmed = name.trim().isEmpty ? '未命名预设' : name.trim();
    final preset = FramePreset(
      id: 'preset_${DateTime.now().microsecondsSinceEpoch}',
      name: trimmed,
      templateId: templateId,
      adjust: adjust,
      custom: custom,
      createdAt: DateTime.now().millisecondsSinceEpoch,
    );
    final same = list.indexWhere((p) => p.name == trimmed);
    if (same >= 0) {
      // 保留原 id 与创建时间：胶囊行的位置不该因为覆盖而跳动。
      final old = list[same];
      list[same] = FramePreset(
        id: old.id,
        name: trimmed,
        templateId: templateId,
        adjust: adjust,
        custom: custom,
        createdAt: old.createdAt,
      );
      await _write(list);
      return list[same];
    }
    list.add(preset);
    while (list.length > maxPresets) {
      list.removeAt(0);
    }
    await _write(list);
    return preset;
  }

  Future<void> rename(String id, String name) async {
    final list = [...await all()];
    final i = list.indexWhere((p) => p.id == id);
    if (i < 0) return;
    list[i] = list[i].copyWith(name: name.trim().isEmpty ? '未命名预设' : name.trim());
    await _write(list);
  }

  Future<void> remove(String id) async {
    final list = [...await all()];
    list.removeWhere((p) => p.id == id);
    await _write(list);
  }
}
