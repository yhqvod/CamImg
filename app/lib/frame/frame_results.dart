import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../services/sftp_service.dart';

/// 一条「已经存到相册」的相框成品。
///
/// 只留预览图（640 长边 PNG）而不是整张成片：成片在系统相册里，应用再存
/// 一份等于把用户的存储翻倍占用。预览图的作用是「在 app 里能看见自己做过
/// 什么」，不是二次分发。
class FrameResultRecord {
  final String id;

  /// 原文件名（不含扩展名），列表里显示成「DSC05442 · 票根」。
  final String sourceName;

  /// 存的时候用的模板名。模板后来改名/删除也不影响这条记录。
  final String templateName;

  /// 系统相册里的文件名，用来告诉用户去哪儿找。
  final String galleryName;

  final int width;
  final int height;

  /// 成片字节数（提示文件大小用）。
  final int bytes;

  /// 预览图文件名（相对 `frame_results/`）。
  final String previewName;

  final DateTime createdAt;

  const FrameResultRecord({
    required this.id,
    required this.sourceName,
    required this.templateName,
    required this.galleryName,
    required this.width,
    required this.height,
    required this.bytes,
    required this.previewName,
    required this.createdAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'sourceName': sourceName,
        'templateName': templateName,
        'galleryName': galleryName,
        'width': width,
        'height': height,
        'bytes': bytes,
        'preview': previewName,
        'createdAt': createdAt.toIso8601String(),
      };

  factory FrameResultRecord.fromJson(dynamic json) {
    if (json is! Map) throw const FormatException('记录不是对象');
    return FrameResultRecord(
      id: (json['id'] as String?) ?? '',
      sourceName: (json['sourceName'] as String?) ?? '照片',
      templateName: (json['templateName'] as String?) ?? '相框',
      galleryName: (json['galleryName'] as String?) ?? '',
      width: _int(json['width']),
      height: _int(json['height']),
      bytes: _int(json['bytes']),
      previewName: (json['preview'] as String?) ?? '',
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.now(),
    );
  }

  static int _int(dynamic v) => v is int ? v : int.tryParse('$v') ?? 0;
}

/// 相框成品的索引与预览图（`files/frame_results.json` + `files/frame_results/`）。
///
/// 只记「存过」，不接管系统相册：删记录不会删相册里的文件（应用对
/// `Pictures/CamImg` 没有删除权限，也不该悄悄删用户的东西）。
class FrameResultStore {
  FrameResultStore._();
  static final instance = FrameResultStore._();

  /// 测试注入的根目录（`files/`）。
  static Future<String> Function()? debugRootOverride;

  /// 保留条数上限。预览图 640 长边约 300–600KB，100 条约 40MB，
  /// 是「翻得到历史」和「不占太多空间」之间的折中。
  static const int maxRecords = 100;

  List<FrameResultRecord>? _cache;

  Future<String> _rootPath() async {
    final override = debugRootOverride;
    if (override != null) return override();
    final incoming = await SftpService().getIncomingDir();
    if (incoming == null) throw StateError('无法获取应用目录');
    return Directory(incoming).parent.path;
  }

  Future<File> _indexFile() async => File('${await _rootPath()}/frame_results.json');

  Future<Directory> _previewDir() async {
    final dir = Directory('${await _rootPath()}/frame_results');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 预览图的绝对路径。文件不在了也返回路径，由 UI 决定怎么降级。
  Future<String> previewPath(FrameResultRecord record) async =>
      '${await _rootPath()}/frame_results/${record.previewName}';

  Future<List<FrameResultRecord>> all() async {
    final cached = _cache;
    if (cached != null) return cached;
    try {
      final file = await _indexFile();
      if (!await file.exists()) return _cache = [];
      final json = jsonDecode(await file.readAsString());
      final raw = json is Map ? json['items'] : json;
      final out = <FrameResultRecord>[];
      if (raw is List) {
        for (final item in raw) {
          try {
            final r = FrameResultRecord.fromJson(item);
            if (r.id.isNotEmpty) out.add(r);
          } catch (_) {
            // 单条坏数据跳过。
          }
        }
      }
      out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return _cache = out;
    } catch (_) {
      return _cache = [];
    }
  }

  Future<FrameResultRecord> add({
    required Uint8List previewPng,
    required String sourceName,
    required String templateName,
    required String galleryName,
    required int width,
    required int height,
    required int bytes,
  }) async {
    final id = 'fr_${DateTime.now().microsecondsSinceEpoch}';
    final previewName = '$id.png';
    final dir = await _previewDir();
    await File('${dir.path}/$previewName').writeAsBytes(previewPng, flush: true);

    final record = FrameResultRecord(
      id: id,
      sourceName: sourceName,
      templateName: templateName,
      galleryName: galleryName,
      width: width,
      height: height,
      bytes: bytes,
      previewName: previewName,
      createdAt: DateTime.now(),
    );
    final list = [record, ...await all()];
    // 超上限先丢最老的（连预览图一起删，别让目录无限长）。
    while (list.length > maxRecords) {
      final dropped = list.removeLast();
      await _deletePreview(dropped);
    }
    await _write(list);
    return record;
  }

  Future<void> remove(String id) async {
    final list = await all();
    final hit = list.where((r) => r.id == id).toList();
    for (final r in hit) {
      await _deletePreview(r);
    }
    await _write(list.where((r) => r.id != id).toList());
  }

  Future<void> _deletePreview(FrameResultRecord record) async {
    if (record.previewName.isEmpty) return;
    try {
      // 注意用 .path：Directory 的 toString() 是 "Directory: '/x'"，直接插值
      // 会拼出一个不存在的路径，删不掉还不报错（踩过）。
      final dir = await _previewDir();
      final file = File('${dir.path}/${record.previewName}');
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 删不掉就留着，不影响记录。
    }
  }

  Future<void> _write(List<FrameResultRecord> list) async {
    _cache = list;
    try {
      final file = await _indexFile();
      await file.writeAsString(jsonEncode({
        'version': 1,
        'items': list.map((r) => r.toJson()).toList(),
      }));
    } catch (_) {
      // 内存里生效即可。
    }
  }

  void resetCache() {
    _cache = null;
  }
}
