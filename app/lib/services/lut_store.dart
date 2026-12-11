import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../adjust/cube_lut.dart';
import 'sftp_service.dart';

/// 已导入的 3D LUT 条目。
class LutEntry {
  final String id;
  final String name;
  final CubeLutData data;

  const LutEntry({required this.id, required this.name, required this.data});

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'lut': data.toJson(),
      };

  factory LutEntry.fromJson(dynamic json) => LutEntry(
        id: (json['id'] as String?) ?? '',
        name: (json['name'] as String?) ?? '未命名 LUT',
        data: CubeLutData.fromJson(json['lut']),
      );
}

/// LUT 仓库：把导入的 .cube 持久化到应用私有目录，并缓存解码后的 GPU 纹理。
class LutStore {
  LutStore._();
  static final instance = LutStore._();

  final Map<String, LutEntry> _entries = {};
  final Map<String, ui.Image> _images = {};
  final Map<String, Future<ui.Image?>> _inflight = {};
  /// remove() 自增对应 id 的代次；在途 decode 发现代次变了就丢弃结果，
  /// 不把已删 LUT 的纹理重新塞回 _images。
  final Map<String, int> _generation = {};
  bool _loaded = false;

  /// LUT 仓库的软上限。一个 33³ 的 .cube 存成 JSON 大约 1~3 MB，
  /// 96 MB 够放几十个；超了只在管理页提示，不阻断导入——用户可能
  /// 正在导入一个刚下载的大表，直接拒绝会让人一头雾水。
  static const int maxBytes = 96 * 1024 * 1024;

  Future<Directory> _dir() async {
    final incoming = await SftpService().getIncomingDir();
    if (incoming == null) throw StateError('无法获取应用目录');
    final dir = Directory('${Directory(incoming).parent.path}/luts');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    final dir = await _dir();
    await for (final file in dir.list()) {
      if (file is! File || !file.path.endsWith('.json')) continue;
      try {
        final entry = LutEntry.fromJson(jsonDecode(await file.readAsString()));
        if (entry.id.isNotEmpty) _entries[entry.id] = entry;
      } catch (_) {
        // 跳过损坏的条目
      }
    }
    _loaded = true;
  }

  Future<List<LutEntry>> list() async {
    await _ensureLoaded();
    return _entries.values.toList()
      ..sort((a, b) => a.name.compareTo(b.name));
  }

  Future<CubeLutData?> data(String id) async {
    await _ensureLoaded();
    return _entries[id]?.data;
  }

  Future<LutEntry?> entry(String id) async {
    await _ensureLoaded();
    return _entries[id];
  }

  /// 保存并返回可用于 EditDoc.lutId 的稳定 id。
  Future<String> save(String name, CubeLutData data) async {
    await _ensureLoaded();
    final id = 'lut_${DateTime.now().microsecondsSinceEpoch}';
    final entry = LutEntry(id: id, name: name, data: data);
    final dir = await _dir();
    await File('${dir.path}/$id.json').writeAsString(jsonEncode(entry.toJson()));
    _entries[id] = entry;
    return id;
  }

  Future<void> remove(String id) async {
    await _ensureLoaded();
    _generation[id] = (_generation[id] ?? 0) + 1;
    _entries.remove(id);
    _images.remove(id)?.dispose();
    final dir = await _dir();
    final file = File('${dir.path}/$id.json');
    if (await file.exists()) await file.delete();
  }

  /// 整个仓库占了多少磁盘（按文件实际大小算，比按条目估算准）。
  Future<int> usedBytes() async {
    await _ensureLoaded();
    final dir = await _dir();
    var total = 0;
    await for (final e in dir.list()) {
      if (e is File && e.path.endsWith('.json')) total += await e.length();
    }
    return total;
  }

  /// 单个 LUT 的落盘大小，用于「清理释放了多少」的提示。
  Future<int> sizeOf(String id) async {
    final dir = await _dir();
    final file = File('${dir.path}/$id.json');
    if (!await file.exists()) return 0;
    return file.length();
  }

  Future<int> count() async {
    await _ensureLoaded();
    return _entries.length;
  }

  /// 取得可传给着色器的纹理；同一 id 只解码一次。
  Future<ui.Image?> image(String id) async {
    final cached = _images[id];
    if (cached != null) return cached;
    final running = _inflight[id];
    if (running != null) return running;
    final gen = _generation[id] ?? 0;
    final future = _decodeGuarded(id, gen);
    _inflight[id] = future;
    try {
      return await future;
    } finally {
      _inflight.remove(id);
    }
  }

  /// 代次校验放在 future 内部，并发拿同一 future 的调用方也拿到同样结果。
  Future<ui.Image?> _decodeGuarded(String id, int gen) async {
    final image = await _buildImage(id);
    if (gen != (_generation[id] ?? 0)) {
      // 等待期间 LUT 被删了：纹理不能回流缓存，直接释放。
      image?.dispose();
      return null;
    }
    if (image != null) _images[id] = image;
    return image;
  }

  Future<ui.Image?> _buildImage(String id) async {
    final lut = await data(id);
    if (lut == null) return null;
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      Uint8List.fromList(lut.rgba),
      lut.width,
      lut.height,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }
}
