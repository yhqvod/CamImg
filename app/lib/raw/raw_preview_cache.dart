import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

/// ARW 内嵌 JPEG 预览的字节缓存。
///
/// 缩略图（~500KB）与全尺寸预览（~6MB）分别缓存；key 里带文件大小与
/// 修改时间，照片被重新导入时自动失效。带容量上限的 LRU，避免浏览
/// 大量 RAW 后把几十 MB 预览常驻内存。
///
/// `load` 会合并同一 key 的并发请求，PageView 预加载相邻页时只读一次文件。
class RawPreviewCache {
  RawPreviewCache._();
  static final instance = RawPreviewCache._();

  static const int maxBytes = 48 * 1024 * 1024;

  final LinkedHashMap<String, Uint8List> _cache = LinkedHashMap();
  final Map<String, Future<Uint8List>> _inflight = {};
  int _bytes = 0;

  /// clear() 会自增；在途 read 拿的是旧代次，回来后不许再写进新缓存。
  int _generation = 0;

  int hits = 0;
  int misses = 0;
  int evictions = 0;

  int get entryCount => _cache.length;
  int get cachedBytes => _bytes;

  static String key(String path, int fileSize, int modifiedMs, bool fullSize) =>
      '$path|$fileSize|$modifiedMs|${fullSize ? 'full' : 'thumb'}';

  /// 统一入口：命中直接返回，未命中执行 [read] 并写入缓存。
  Future<Uint8List> load(String key, Future<Uint8List> Function() read) {
    final cached = _peek(key);
    if (cached != null) {
      hits++;
      _log();
      return Future.value(cached);
    }
    final flying = _inflight[key];
    if (flying != null) return flying;

    misses++;
    final gen = _generation;
    final future = Future<Uint8List>.sync(read).then((bytes) {
      _inflight.remove(key);
      if (gen == _generation) {
        put(key, bytes);
        _log();
      }
      return bytes;
    }, onError: (Object error, StackTrace stack) {
      _inflight.remove(key);
      throw error;
    });
    _inflight[key] = future;
    return future;
  }

  Uint8List? _peek(String key) {
    final value = _cache.remove(key);
    if (value == null) return null;
    _cache[key] = value; // 移到 LRU 末尾
    return value;
  }

  void put(String key, Uint8List bytes) {
    final old = _cache.remove(key);
    if (old != null) _bytes -= old.length;
    _cache[key] = bytes;
    _bytes += bytes.length;
    while (_bytes > maxBytes && _cache.length > 1) {
      final victimKey = _cache.keys.first;
      final victim = _cache.remove(victimKey)!;
      _bytes -= victim.length;
      evictions++;
    }
  }

  void clear() {
    _generation++;
    _cache.clear();
    _inflight.clear();
    _bytes = 0;
  }

  void _log() {
    if (!kDebugMode) return;
    // ignore: avoid_print
    print('[RawPreviewCache] hits=$hits misses=$misses '
        'evict=$evictions entries=$entryCount bytes=${cachedBytes ~/ 1024}KB');
  }
}
