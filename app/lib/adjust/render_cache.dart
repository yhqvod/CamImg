import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// 一次烘焙结果的所有权句柄。
///
/// [RenderCache] 持有 ui.Image 的生命周期；组件只借用，dispose 时必须
/// 调用 [RenderCache.release]，不能直接 image.dispose()（其它组件可能还在用）。
class RenderHandle {
  RenderHandle._(this.key, this.image);

  final String key;
  final ui.Image image;
  bool _released = false;
}

class _CacheEntry {
  _CacheEntry(this.image, this.bytes, this.lastUsed);

  final ui.Image image;
  final int bytes;
  int lastUsed;
  int refs = 1;
}

/// 烘焙结果缓存（照片库缩略图 / 大图预览共用）。
///
/// key = 照片 + 尺寸 + RAW 预览级别 + 编辑文档指纹 + 自定义预设版本，
/// 因此：
/// - 撤销 / 跳历史 / 一键还原后切回旧状态，可以零成本命中旧结果；
/// - 网格滚动、PageView 左右滑回来不再重复跑 GPU 着色器；
/// - 编辑参数变化会产生新 key，旧结果保留到容量淘汰，供撤销复用。
///
/// 并发安全：同一 key 同时被多个组件请求时只烘焙一次（inflight 合并）。
/// 淘汰安全：只淘汰 refs == 0 的条目，正在显示的图永远不会被 dispose。
class RenderCache {
  RenderCache._();
  static final instance = RenderCache._();

  /// 缓存的 GPU/CPU 像素总量上限（按 RGBA 估算）。
  static const int maxBytes = 96 * 1024 * 1024;

  final Map<String, _CacheEntry> _entries = {};
  final Map<String, Future<RenderHandle>> _inflight = {};
  int _bytes = 0;
  int _clock = 0;

  // 可观测统计，debug 构建会定期打到 logcat，用于验收缓存是否真的生效。
  int hits = 0;
  int misses = 0;
  int bakes = 0;
  int evictions = 0;

  int get entryCount => _entries.length;
  int get cachedBytes => _bytes;

  /// 取一张图；命中则直接复用，未命中才执行 [bake]。
  Future<RenderHandle> acquire(
    String key,
    Future<ui.Image> Function() bake,
  ) {
    final hit = _entries[key];
    if (hit != null) {
      hit.refs++;
      hit.lastUsed = ++_clock;
      hits++;
      _log();
      return Future.value(RenderHandle._(key, hit.image));
    }

    final flying = _inflight[key];
    if (flying != null) {
      // 与已在烘焙的请求共享同一个结果，避免多个缩略图并发重复渲染。
      return flying.then((h) {
        final entry = _entries[key];
        if (entry != null) {
          entry.refs++;
          entry.lastUsed = ++_clock;
        }
        hits++;
        _log();
        return RenderHandle._(key, h.image);
      });
    }

    misses++;
    final future = Future<ui.Image>.sync(bake).then((img) {
      bakes++;
      _inflight.remove(key);
      final bytes = img.width * img.height * 4;
      _entries[key] = _CacheEntry(img, bytes, ++_clock);
      _bytes += bytes;
      _evictIfNeeded();
      _log();
      return RenderHandle._(key, img);
    }, onError: (Object error, StackTrace stack) {
      _inflight.remove(key);
      throw error;
    });
    _inflight[key] = future;
    return future;
  }

  /// 归还句柄；引用计数归零后条目仍保留在缓存中，直到容量触发淘汰。
  void release(RenderHandle handle) {
    if (handle._released) return;
    handle._released = true;
    final entry = _entries[handle.key];
    if (entry == null) return;
    if (entry.refs > 0) entry.refs--;
    _evictIfNeeded();
  }

  void _evictIfNeeded() {
    while (_bytes > maxBytes) {
      String? victimKey;
      _CacheEntry? victim;
      for (final item in _entries.entries) {
        if (item.value.refs > 0) continue;
        if (victim == null || item.value.lastUsed < victim.lastUsed) {
          victim = item.value;
          victimKey = item.key;
        }
      }
      // 全部都在使用中，宁可暂时超配额也不能 dispose 正在显示的图。
      if (victimKey == null || victim == null) break;
      _entries.remove(victimKey);
      _bytes -= victim.bytes;
      victim.image.dispose();
      evictions++;
    }
  }

  /// 照片被删除 / 重新导入时调用，清掉该照片不再使用的缓存条目。
  void invalidatePhoto(String photoPath) {
    final prefix = '$photoPath|';
    final keys = _entries.keys
        .where((k) => k.startsWith(prefix) && _entries[k]!.refs == 0)
        .toList();
    for (final key in keys) {
      final entry = _entries.remove(key)!;
      _bytes -= entry.bytes;
      entry.image.dispose();
    }
  }

  void _log() {
    if (!kDebugMode) return;
    // 用 print 而不是 debugPrint：后者在高频调用时会被节流合并，统计不全。
    // ignore: avoid_print
    print('[RenderCache] hits=$hits misses=$misses bakes=$bakes '
        'evict=$evictions entries=$entryCount bytes=${cachedBytes ~/ 1024}KB');
  }
}
