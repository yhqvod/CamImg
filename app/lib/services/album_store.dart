import 'dart:convert';
import 'dart:io';

import '../models/album.dart';
import 'sftp_service.dart';

/// 相册持久化：`files/albums.json`（与 user_presets.json 同目录）。
class AlbumStore {
  AlbumStore._();
  static final instance = AlbumStore._();

  List<Album>? _cache;

  Future<String> _filePath() async {
    final dir = await SftpService().getIncomingDir();
    if (dir == null) throw StateError('无法获取应用目录');
    return '${Directory(dir).parent.path}/albums.json';
  }

  Future<List<Album>> load() async {
    final cached = _cache;
    if (cached != null) return List.unmodifiable(cached);

    final file = File(await _filePath());
    if (!await file.exists()) {
      _cache = [];
      return const [];
    }
    try {
      final raw = jsonDecode(await file.readAsString());
      final list = (raw as List)
          .map((e) => Album.fromJson(e as Map))
          .toList(growable: false);
      _cache = list;
      return List.unmodifiable(list);
    } catch (_) {
      _cache = [];
      return const [];
    }
  }

  Future<void> _write(List<Album> albums) async {
    _cache = List<Album>.from(albums);
    final file = File(await _filePath());
    await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(albums.map((a) => a.toJson()).toList()));
  }

  Future<Album> create(String name) async {
    final items = List<Album>.from(await load());
    final album = Album(
      id: 'alb_${DateTime.now().microsecondsSinceEpoch}',
      name: name.trim().isEmpty ? '未命名相册' : name.trim(),
      createdAt: DateTime.now(),
    );
    items.add(album);
    await _write(items);
    return album;
  }

  /// 按固定 id 取相册，没有就建一个。
  ///
  /// 「按相机自动建工程」要能重复运行而不产生重复相册，所以不能走 [create]
  /// （那个每次都生成新 id）。
  Future<({Album album, bool created})> ensure(String id, String name) async {
    final items = List<Album>.from(await load());
    final i = items.indexWhere((a) => a.id == id);
    if (i >= 0) return (album: items[i], created: false);
    final album = Album(id: id, name: name, createdAt: DateTime.now());
    items.add(album);
    await _write(items);
    return (album: album, created: true);
  }

  Future<void> rename(String id, String name) async {
    final items = List<Album>.from(await load());
    final i = items.indexWhere((a) => a.id == id);
    if (i < 0) return;
    items[i] = items[i].copyWith(name: name.trim());
    await _write(items);
  }

  Future<void> remove(String id) async {
    final items = List<Album>.from(await load());
    items.removeWhere((a) => a.id == id);
    await _write(items);
  }

  /// 设置相册封面；path 为 null 表示清除，回到「用第一张」。
  Future<void> setCover(String id, String? path) async {
    final items = List<Album>.from(await load());
    final i = items.indexWhere((a) => a.id == id);
    if (i < 0) return;
    items[i] = items[i].copyWith(clearCover: path == null, coverPath: path);
    await _write(items);
  }

  /// 拖拽排序：把第 [oldIndex] 个挪到 [newIndex]。
  ///
  /// 这里用「移除后再插入」的**目标索引**语义（Flutter 的
  /// `onReorderItem` 已经替调用方把索引调整过），不要再用旧
  /// `onReorder` 那套「先减一」的写法，两套混用会差一位。
  Future<void> moveTo(int oldIndex, int newIndex) async {
    final items = List<Album>.from(await load());
    final next = movedTo(items, oldIndex, newIndex);
    if (_sameOrder(items, next)) return;
    await _write(next);
  }

  /// 纯逻辑，便于单测：越界直接原样返回。
  static List<Album> movedTo(List<Album> albums, int oldIndex, int newIndex) {
    final items = List<Album>.from(albums);
    if (oldIndex < 0 || oldIndex >= items.length) return items;
    final target = newIndex.clamp(0, items.length - 1);
    if (target == oldIndex) return items;
    final album = items.removeAt(oldIndex);
    items.insert(target, album);
    return items;
  }

  /// 调整相册在菜单里的顺序：-1 上移、+1 下移，越界直接忽略。
  Future<void> move(String id, int delta) async {
    final items = List<Album>.from(await load());
    final next = reordered(items, id, delta);
    if (_sameOrder(items, next)) return;
    await _write(next);
  }

  /// 纯逻辑，便于单测：找不到或越界都原样返回。
  static List<Album> reordered(List<Album> albums, String id, int delta) {
    final items = List<Album>.from(albums);
    final i = items.indexWhere((a) => a.id == id);
    if (i < 0) return items;
    final j = i + delta;
    if (j < 0 || j >= items.length) return items;
    final album = items.removeAt(i);
    items.insert(j, album);
    return items;
  }

  static bool _sameOrder(List<Album> a, List<Album> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id) return false;
    }
    return true;
  }

  Future<Album?> byId(String id) async {
    final items = await load();
    for (final a in items) {
      if (a.id == id) return a;
    }
    return null;
  }

  /// 把照片加入相册，返回真正新增的张数（已在相册内的会跳过）。
  Future<int> addPhotos(String id, List<String> paths) async {
    final items = List<Album>.from(await load());
    final i = items.indexWhere((a) => a.id == id);
    if (i < 0) return 0;
    final album = items[i];
    final existing = album.photoPaths.toSet();
    final fresh = <String>[];
    for (final p in paths) {
      if (existing.add(p)) fresh.add(p);
    }
    if (fresh.isEmpty) return 0;
    items[i] = album.copyWith(photoPaths: [...album.photoPaths, ...fresh]);
    await _write(items);
    return fresh.length;
  }

  /// 从所有相册里移除这些照片（照片被删除时调用）。
  Future<void> removePhotos(List<String> paths) async {
    if (paths.isEmpty) return;
    final items = List<Album>.from(await load());
    final drop = paths.toSet();
    var changed = false;
    for (var i = 0; i < items.length; i++) {
      final album = items[i];
      final kept =
          album.photoPaths.where((p) => !drop.contains(p)).toList(growable: false);
      if (kept.length != album.photoPaths.length) {
        items[i] = album.copyWith(photoPaths: kept);
        changed = true;
      }
    }
    if (changed) await _write(items);
  }

  /// 照片属于哪些相册（用于大图页显示归属）。
  Future<List<Album>> albumsOf(String path) async {
    final items = await load();
    return items.where((a) => a.contains(path)).toList(growable: false);
  }
}
