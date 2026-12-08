import 'dart:io';
import 'dart:typed_data';

import '../models/photo.dart';

/// 一组重复照片。列表按修改时间倒序，第一条就是默认保留的那张。
class DuplicateGroup {
  const DuplicateGroup(this.photos);

  final List<Photo> photos;

  int get count => photos.length;

  int get bytesEach => photos.first.size;

  int get wastedBytes => bytesEach * (count - 1);

  Photo get keep => photos.first;

  List<Photo> get removable => photos.sublist(1);
}

/// 找重复照片：先按文件大小粗筛，再对首尾各 64KB 做 FNV-1a 指纹。
///
/// 不做全文件哈希：相机原图动辄 30–50MB，全量读一遍太慢；大小 + 首尾内容
/// 在「同一张照片被重复导入 / 连拍副本」这个场景下足够可靠，且只读 128KB。
class DuplicateFinder {
  const DuplicateFinder._();

  static const int _chunk = 64 * 1024;

  static Future<List<DuplicateGroup>> find(List<Photo> photos) async {
    final bySize = <int, List<Photo>>{};
    for (final p in photos) {
      if (p.size <= 0) continue;
      bySize.putIfAbsent(p.size, () => <Photo>[]).add(p);
    }

    final groups = <DuplicateGroup>[];
    for (final sameSize in bySize.values) {
      if (sameSize.length < 2) continue;

      final byHash = <int, List<Photo>>{};
      for (final p in sameSize) {
        final hash = await _fingerprint(p);
        if (hash == null) continue;
        byHash.putIfAbsent(hash, () => <Photo>[]).add(p);
      }

      for (final bucket in byHash.values) {
        if (bucket.length < 2) continue;
        bucket.sort((a, b) => b.modified.compareTo(a.modified));
        groups.add(DuplicateGroup(List<Photo>.unmodifiable(bucket)));
      }
    }

    groups.sort((a, b) => b.wastedBytes.compareTo(a.wastedBytes));
    return groups;
  }

  static Future<int?> _fingerprint(Photo photo) async {
    RandomAccessFile? raf;
    try {
      raf = await File(photo.path).open();
      final length = await raf.length();
      final head = await raf.read(length < _chunk ? length : _chunk);

      Uint8List? tail;
      if (length > _chunk * 2) {
        await raf.setPosition(length - _chunk);
        tail = await raf.read(_chunk);
      }

      final builder = BytesBuilder(copy: false)
        ..add(head)
        ..add(tail ?? Uint8List(0))
        ..add((ByteData(8)..setInt64(0, length)).buffer.asUint8List());

      return _fnv1a32(builder.takeBytes());
    } catch (_) {
      return null;
    } finally {
      await raf?.close();
    }
  }

  static int _fnv1a32(Uint8List data) {
    var hash = 0x811c9dc5;
    for (final byte in data) {
      hash ^= byte;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash;
  }
}
