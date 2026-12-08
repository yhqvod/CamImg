import 'dart:convert';
import 'dart:io';

import '../adjust/edit_doc.dart';
import '../adjust/edit_renderer.dart';

/// 每张照片的非破坏性编辑记录（sidecar JSON）。
///
/// 文件位置：`<照片路径>.camimg.json`，与照片同目录，扩展名不会被照片库扫描到。
/// 记录内容：当前编辑状态、完整历史时间线、命名版本、星级与旗标，
/// 因此「一键还原」「撤销到任意一步」「重新打开继续编辑」都能落地。
class EditStore {
  EditStore._();
  static final instance = EditStore._();

  final Map<String, PhotoRecord> _cache = {};
  final Map<String, int> _stamp = {};

  String sidecarPath(String photoPath) => '$photoPath.camimg.json';

  bool hasRecord(String photoPath) => File(sidecarPath(photoPath)).existsSync();

  Future<PhotoRecord> load(String photoPath) async {
    final path = sidecarPath(photoPath);
    final file = File(path);
    if (!await file.exists()) {
      _cache.remove(photoPath);
      _stamp.remove(photoPath);
      return PhotoRecord.empty;
    }
    final stat = await file.stat();
    final stamp = stat.modified.millisecondsSinceEpoch;
    final cached = _cache[photoPath];
    if (cached != null && _stamp[photoPath] == stamp) return cached;

    try {
      final json = jsonDecode(await file.readAsString());
      final record = PhotoRecord.fromJson(json);
      _cache[photoPath] = record;
      _stamp[photoPath] = stamp;
      return record;
    } catch (_) {
      return PhotoRecord.empty;
    }
  }

  Future<void> save(String photoPath, PhotoRecord record) async {
    final previous = _cache[photoPath];
    final file = File(sidecarPath(photoPath));
    await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(record.toJson()));
    _cache[photoPath] = record;
    final stat = await file.stat();
    _stamp[photoPath] = stat.modified.millisecondsSinceEpoch;

    // 只有修图参数真的变了才通知缩略图 / 大图重新烘焙；
    // 改星级、旗标不触发 GPU 重绘。
    if (previous?.doc != record.doc) EditChangeBus.instance.bump();
  }

  Future<PhotoRecord> update(
    String photoPath,
    PhotoRecord Function(PhotoRecord current) transform,
  ) async {
    final current = await load(photoPath);
    final next = transform(current);
    await save(photoPath, next);
    return next;
  }

  Future<Map<String, PhotoRecord>> loadMany(List<String> paths) async {
    final result = <String, PhotoRecord>{};
    for (final p in paths) {
      result[p] = await load(p);
    }
    return result;
  }

  void invalidate(String photoPath) {
    _cache.remove(photoPath);
    _stamp.remove(photoPath);
  }
}
