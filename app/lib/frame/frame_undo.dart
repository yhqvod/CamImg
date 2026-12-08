import 'dart:convert';
import 'dart:io';

import '../services/sftp_service.dart';
import 'frame_template.dart';

/// 一批照片的标识。
///
/// 撤销栈为什么要按批次分组：从「今天拍的 20 张」退出去、过两天打开「另一批
/// 5 张」，如果共用一条栈，按下撤销会把这 5 张退回**上一批**的模板，等于
/// 莫名其妙换了一套版式。所以每条快照都记着它属于哪一批。
///
/// 签名取「路径顺序 + 路径内容」的 FNV-1a：
/// - 顺序进哈希：同一批照片顺序变了，`photoIndex` 就对不上，宁可当作新批次；
/// - 每条路径后混一个分隔字节：否则 `["ab","c"]` 与 `["a","bc"]` 会撞车
///   （字符串拼接类哈希的经典坑）。
String frameBatchSignature(List<String> paths) {
  var h = 0x811c9dc5;
  for (final p in paths) {
    for (final b in utf8.encode(p)) {
      h = ((h ^ (b & 0xff)) * 0x01000193) & 0xffffffff;
    }
    h = ((h ^ 0x1f) * 0x01000193) & 0xffffffff;
  }
  return '${paths.length}-${h.toRadixString(16).padLeft(8, '0')}';
}

/// 撤销栈的一条：相框页「改之前」的整份现场。
///
/// 与 `_FrameSnap` 字段一一对应，但刻意不共用那个私有类——页面里的快照是
/// 纯内存值对象，这里的还要能落盘、要能容忍坏数据。
class FrameUndoEntry {
  const FrameUndoEntry({
    this.batch = '',
    this.globalId = '',
    this.selectedId = '',
    this.adjust = FrameAdjust.none,
    this.custom = '',
    this.overrides = const {},
    this.batchView = true,
    this.photoIndex = 0,
    this.at = 0,
  });

  /// 属于哪一批照片（见 [frameBatchSignature]）。
  final String batch;

  final String globalId;
  final String selectedId;
  final FrameAdjust adjust;
  final String custom;

  /// 照片路径 → 模板 id。
  final Map<String, String> overrides;

  final bool batchView;
  final int photoIndex;

  /// 记这一步的时间（毫秒）。只用于「保留最近几批」的取舍。
  final int at;

  FrameUndoEntry copyWith({String? batch, int? at}) => FrameUndoEntry(
        batch: batch ?? this.batch,
        globalId: globalId,
        selectedId: selectedId,
        adjust: adjust,
        custom: custom,
        overrides: overrides,
        batchView: batchView,
        photoIndex: photoIndex,
        at: at ?? this.at,
      );

  Map<String, dynamic> toJson() => {
        'batch': batch,
        'globalId': globalId,
        'selectedId': selectedId,
        'adjust': adjust.toJson(),
        'custom': custom,
        if (overrides.isNotEmpty) 'overrides': overrides,
        'batchView': batchView,
        'photoIndex': photoIndex,
        'at': at,
      };

  /// 坏数据返回 null：一条烂记录不该让整条撤销栈消失。
  static FrameUndoEntry? fromJson(dynamic json) {
    if (json is! Map) return null;
    final rawOverrides = json['overrides'];
    final overrides = <String, String>{};
    if (rawOverrides is Map) {
      rawOverrides.forEach((k, v) {
        if (k is String && v is String && v.isNotEmpty) overrides[k] = v;
      });
    }
    return FrameUndoEntry(
      batch: (json['batch'] as String?) ?? '',
      globalId: (json['globalId'] as String?) ?? '',
      selectedId: (json['selectedId'] as String?) ?? '',
      adjust: FrameAdjust.fromJson(json['adjust']),
      custom: (json['custom'] as String?) ?? '',
      overrides: overrides,
      batchView: json['batchView'] == true,
      photoIndex: (json['photoIndex'] is num)
          ? (json['photoIndex'] as num).toInt()
          : 0,
      at: (json['at'] is num) ? (json['at'] as num).toInt() : 0,
    );
  }
}

/// 撤销栈的读写（`files/frame_undo.json`）。
///
/// 为什么要落盘：相框页的栈本来只在内存里，退出页面就没了。可是「退出去看
/// 一眼原图、再回来接着调」是真实动作，回来发现撤销按钮是灰的，等于这一
/// 轮白调。
///
/// 只存参数不存图，一条几十到几百字节；按批次隔离，每批最多 [maxPerBatch]
/// 条、文件里最多留 [maxBatches] 个批次。
class FrameUndoStore {
  FrameUndoStore._();
  static final instance = FrameUndoStore._();

  /// 测试注入的根目录（`files/`）；生产走 [SftpService] 的应用私有目录。
  /// 换目录顺手清缓存，否则同一测试进程里后一个用例会读到前一个的栈。
  static Future<String> Function()? get debugRootOverride => _debugRoot;
  static set debugRootOverride(Future<String> Function()? fn) {
    _debugRoot = fn;
    instance._cache = null;
  }

  static Future<String> Function()? _debugRoot;

  /// 每批留多少步。相框页内存栈是 30，落盘只留最近的 20——跨会话能退回
  /// 二十步已经远超实用。
  static const int maxPerBatch = 20;

  /// 文件里留几个批次。4 批 × 20 步，量级几百 KB，够用也不会无限长。
  static const int maxBatches = 4;

  List<FrameUndoEntry>? _cache;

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
    return '$base/frame_undo.json';
  }

  /// 读某一批的栈（旧 → 新）。文件坏了当作没有：撤销栈丢了不影响出片。
  Future<List<FrameUndoEntry>> load(String batch) async {
    final all = await _readAll();
    final mine = [for (final e in all) if (e.batch == batch) e];
    if (mine.length <= maxPerBatch) return mine;
    return mine.sublist(mine.length - maxPerBatch);
  }

  /// 整批覆盖写。相框页每记一步就调一次，文件小、写整份最省心。
  Future<void> save(String batch, List<FrameUndoEntry> entries) async {
    if (batch.isEmpty) return;
    final all = [...await _readAll()];
    all.removeWhere((e) => e.batch == batch);
    final tail = entries.length <= maxPerBatch
        ? entries
        : entries.sublist(entries.length - maxPerBatch);
    final stamp = DateTime.now().millisecondsSinceEpoch;
    all.addAll([
      for (var i = 0; i < tail.length; i++)
        tail[i].copyWith(batch: batch, at: i == tail.length - 1 ? stamp : 0),
    ]);
    // 批次按「最近写过」排序：先出现在开头的是最久没动过的。
    final order = <String>[];
    for (final e in all) {
      if (!order.contains(e.batch)) order.add(e.batch);
    }
    while (order.length > maxBatches) {
      final drop = order.removeAt(0);
      all.removeWhere((e) => e.batch == drop);
    }
    await _write(all);
  }

  Future<void> clear() async {
    _cache = const [];
    try {
      final file = File(await _path());
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 删不掉不影响本会话：内存里已经清空。
    }
  }

  Future<List<FrameUndoEntry>> _readAll() async {
    final cached = _cache;
    if (cached != null) return cached;
    final out = <FrameUndoEntry>[];
    try {
      final file = File(await _path());
      if (await file.exists()) {
        final json = jsonDecode(await file.readAsString());
        final raw = json is Map ? json['entries'] : json;
        if (raw is List) {
          for (final item in raw) {
            final e = FrameUndoEntry.fromJson(item);
            if (e != null) out.add(e);
          }
        }
      }
    } catch (_) {
      // 同上：坏文件等于空栈。
    }
    return _cache = out;
  }

  Future<void> _write(List<FrameUndoEntry> list) async {
    _cache = list;
    try {
      final file = File(await _path());
      await file.parent.create(recursive: true);
      await file.writeAsString(jsonEncode({
        'version': 1,
        'entries': [for (final e in list) e.toJson()],
      }));
    } catch (_) {
      // 存不下也在内存里生效，本次会话照样能撤销。
    }
  }
}
