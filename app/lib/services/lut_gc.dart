import 'dart:convert';
import 'dart:io';

import '../adjust/edit_doc.dart';
import '../adjust/filter.dart';
import 'lut_store.dart';
import 'preset_store.dart';
import 'sftp_service.dart';

/// LUT 仓库的用量统计。
class LutUsage {
  final int count;
  final int bytes;
  final int maxBytes;

  /// 未被任何预设 / 任何照片引用的 LUT 个数与占用。
  final int orphanCount;
  final int orphanBytes;

  const LutUsage({
    required this.count,
    required this.bytes,
    required this.maxBytes,
    required this.orphanCount,
    required this.orphanBytes,
  });

  static const empty = LutUsage(
    count: 0,
    bytes: 0,
    maxBytes: LutStore.maxBytes,
    orphanCount: 0,
    orphanBytes: 0,
  );

  double get fraction => maxBytes <= 0 ? 0 : (bytes / maxBytes).clamp(0.0, 1.0);
  bool get overLimit => bytes > maxBytes;
  bool get hasOrphans => orphanCount > 0;
}

/// 清理结果。
class LutGcReport {
  final int removed;
  final int freedBytes;
  const LutGcReport({required this.removed, required this.freedBytes});

  static const none = LutGcReport(removed: 0, freedBytes: 0);
}

/// LUT 孤儿回收。
///
/// 「孤儿」= 既没有预设引用、也没有照片的**当前编辑**或**命名版本**引用。
///
/// 判定刻意**不包含撤销历史**：照片一旦套过一次 LUT，那条历史会一直留着，
/// 若把它也算引用，只要用过一次就永远清不掉，清理功能等于摆设。代价是
/// 清理后「撤销回到更早那一步」会发现 LUT 没了——这属于用户主动清理时
/// 可接受的取舍，面板上也会写明释放了多少。
///
/// 图片目录读不出来时一律按「全被引用」处理（宁可不清，也不误删）。
class LutGc {
  LutGc._();

  static Future<Set<String>> referencedIds() async {
    final ids = <String>{};
    void take(Filter f) {
      final id = f.lutId;
      if (id != null && id.isNotEmpty) ids.add(id);
    }

    for (final f in BuiltinFilters.all) {
      take(f);
    }
    try {
      for (final f in await PresetStore.instance.load()) {
        take(f);
      }
    } catch (_) {
      // 预设读不出来时不要误删：宁可判成「全被引用」，一次都不清。
      return Set<String>.from(
          (await LutStore.instance.list()).map((e) => e.id));
    }

    final dir = await SftpService().getIncomingDir();
    if (dir == null) return ids;
    try {
      await for (final e
          in Directory(dir).list(recursive: true, followLinks: false)) {
        if (e is! File || !e.path.endsWith('.camimg.json')) continue;
        try {
          final record = PhotoRecord.fromJson(jsonDecode(await e.readAsString()));
          void takeDoc(EditDoc d) {
            final id = d.lutId;
            if (id != null && id.isNotEmpty) ids.add(id);
          }

          takeDoc(record.doc);
          // 命名版本是用户主动存下来的「成品」，要保护；撤销历史不保护。
          for (final v in record.versions) {
            takeDoc(v.doc);
          }
        } catch (_) {
          // 单个 sidecar 坏了不影响其它照片。
        }
      }
    } catch (_) {
      // 目录遍历失败（权限 / 正在同步）时同样保守处理。
      return Set<String>.from(
          (await LutStore.instance.list()).map((e) => e.id));
    }
    return ids;
  }

  static Future<LutUsage> usage() async {
    final entries = await LutStore.instance.list();
    if (entries.isEmpty) return LutUsage.empty;
    final refs = await referencedIds();
    var orphans = 0;
    var orphanBytes = 0;
    for (final e in entries) {
      if (refs.contains(e.id)) continue;
      orphans++;
      orphanBytes += await LutStore.instance.sizeOf(e.id);
    }
    return LutUsage(
      count: entries.length,
      bytes: await LutStore.instance.usedBytes(),
      maxBytes: LutStore.maxBytes,
      orphanCount: orphans,
      orphanBytes: orphanBytes,
    );
  }

  /// 删掉所有未被引用的 LUT，返回删除个数与释放的字节数。
  static Future<LutGcReport> cleanOrphans() async {
    final entries = await LutStore.instance.list();
    if (entries.isEmpty) return LutGcReport.none;
    final refs = await referencedIds();
    var removed = 0;
    var freed = 0;
    for (final e in entries) {
      if (refs.contains(e.id)) continue;
      try {
        freed += await LutStore.instance.sizeOf(e.id);
        await LutStore.instance.remove(e.id);
        removed++;
      } catch (_) {
        // 单个删不掉就跳过，不要把整批清空中断。
      }
    }
    return LutGcReport(removed: removed, freedBytes: freed);
  }
}

/// 人类可读的体积，`1.4 MB` / `420 KB`。
String formatBytes(int bytes) {
  if (bytes >= 1024 * 1024 * 1024) {
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) return '${(bytes / 1024).round()} KB';
  return '$bytes B';
}
