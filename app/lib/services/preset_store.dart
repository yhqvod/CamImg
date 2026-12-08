import 'dart:convert';
import 'dart:io';

import '../adjust/adjustments.dart';
import '../adjust/edit_doc.dart';
import '../adjust/filter.dart';
import 'sftp_service.dart';

/// 用户自定义预设的持久化（保存在应用私有目录，与接收目录同级）。
class PresetStore {
  PresetStore._();
  static final instance = PresetStore._();

  List<Filter>? _cache;
  Set<String>? _favoriteCache;

  /// 自定义预设每次写入都 +1，用于让 EditRenderer 的烘焙缓存失效。
  /// 否则预设内容变了、filterId 没变，缓存会一直返回旧画面。
  int _revision = 0;
  int get revision => _revision;

  Future<String> _filePath() async {
    final dir = await SftpService().getIncomingDir();
    if (dir == null) throw StateError('无法获取应用目录');
    return '${Directory(dir).parent.path}/user_presets.json';
  }

  Future<String> _favoritePath() async {
    final dir = await SftpService().getIncomingDir();
    if (dir == null) throw StateError('无法获取应用目录');
    return '${Directory(dir).parent.path}/preset_favorites.json';
  }

  Future<List<Filter>> load() async {
    final cached = _cache;
    if (cached != null) return cached;
    try {
      final file = File(await _filePath());
      if (!await file.exists()) return _cache = <Filter>[];
      final json = jsonDecode(await file.readAsString()) as List;
      return _cache = json
          .map((e) => Filter.fromJson(e as Map<dynamic, dynamic>))
          .toList();
    } catch (_) {
      return _cache = <Filter>[];
    }
  }

  Future<void> _write(List<Filter> items) async {
    final file = File(await _filePath());
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(
        items.map((f) => f.toJson()).toList(),
      ),
    );
    _cache = items;
    _revision++;
  }

  Future<Filter> create(String name, EditDoc doc) async {
    final items = List<Filter>.from(await load());
    final id = 'user_${DateTime.now().millisecondsSinceEpoch}';
    final filter = customFilterFrom(id, name, doc, items);
    items.add(filter);
    await _write(items);
    return filter;
  }

  /// 导入外部预设文件时使用：直接把解析好的 Filter 加入预设库。
  Future<void> add(Filter filter) async {
    final items = List<Filter>.from(await load());
    items.add(filter);
    await _write(items);
  }

  /// 用同一 id 的新内容替换已有条目（重复导入时修正旧数据用）。
  Future<void> replace(Filter filter) async {
    final items = List<Filter>.from(await load());
    final index = items.indexWhere((f) => f.id == filter.id);
    if (index < 0) return;
    items[index] = filter;
    await _write(items);
  }

  Future<void> remove(String id) async {
    final items = List<Filter>.from(await load());
    items.removeWhere((f) => f.id == id);
    await _write(items);
    // 删掉的预设不该在收藏里留一条死记录。
    final favorites = await loadFavorites();
    if (favorites.contains(id)) {
      await _writeFavorites(Set<String>.from(favorites)..remove(id));
    }
  }

  // ————————————————————————— 收藏 —————————————————————————

  /// 收藏的预设 id 集合。内置预设与自定义预设都可以收藏。
  Future<Set<String>> loadFavorites() async {
    final cached = _favoriteCache;
    if (cached != null) return cached;
    try {
      final file = File(await _favoritePath());
      if (!await file.exists()) return _favoriteCache = <String>{};
      final list = jsonDecode(await file.readAsString()) as List;
      return _favoriteCache = list.map((e) => e.toString()).toSet();
    } catch (_) {
      return _favoriteCache = <String>{};
    }
  }

  /// 同步读取已加载的收藏（未加载时为空集），供 build 使用。
  Set<String> get favorites => _favoriteCache ?? const <String>{};

  Future<void> _writeFavorites(Set<String> ids) async {
    final file = File(await _favoritePath());
    await file.writeAsString(
      const JsonEncoder.withIndent('  ').convert(ids.toList()),
    );
    _favoriteCache = ids;
  }

  /// 切换收藏状态，返回 true 表示本次为「收藏」。
  Future<bool> toggleFavorite(String id) async {
    final ids = Set<String>.from(await loadFavorites());
    final added = !ids.contains(id);
    if (added) {
      ids.add(id);
    } else {
      ids.remove(id);
    }
    await _writeFavorites(ids);
    return added;
  }

  Future<void> rename(String id, String name) async {
    final items = List<Filter>.from(await load());
    final index = items.indexWhere((f) => f.id == id);
    if (index < 0) return;
    final old = items[index];
    items[index] = Filter(
      id: old.id,
      name: name,
      group: old.group,
      adjustments: old.adjustments,
      lutId: old.lutId,
      // 改名不该顺手把预设自带的蒙版 / 曲线丢掉（XMP 预设靠它们生效）。
      masks: old.masks,
      curves: old.curves,
      fingerprint: old.fingerprint,
      builtin: false,
    );
    await _write(items);
  }

  /// 查找内容重复的预设：优先比内容指纹；老版本条目没有指纹时，
  /// 退回「同名 + 参数完全一致」判断（纯 LUT 预设参数全为零，不做猜测）。
  Future<Filter?> findDuplicate({
    required String? fingerprint,
    required String name,
    required Adjustments adjustments,
  }) async {
    final items = await load();
    final signature = jsonEncode(adjustments.toJson());
    final hasParams = signature != jsonEncode(Adjustments.zero.toJson());
    for (final f in items) {
      if (fingerprint != null && f.fingerprint != null) {
        if (f.fingerprint == fingerprint) return f;
        continue;
      }
      if (!hasParams || f.builtin) continue;
      if (f.name != name) continue;
      if (jsonEncode(f.adjustments.toJson()) == signature) return f;
    }
    return null;
  }
}
