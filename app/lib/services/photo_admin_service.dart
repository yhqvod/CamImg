import 'dart:io';

import 'edit_store.dart';
import 'sftp_service.dart';

/// 一张被移入废纸篓的照片，以及撤销还原所需的全部信息。
class TrashedPhoto {
  final String originalPath;
  final String trashPath;
  final String originalSidecar;
  final String? trashSidecar;

  const TrashedPhoto({
    required this.originalPath,
    required this.trashPath,
    required this.originalSidecar,
    this.trashSidecar,
  });
}

/// 照片库文件管理：删除到应用内废纸篓、撤销还原、过期自动清理。
///
/// 刻意不做物理删除：任何「删除」都只是把照片与它的 sidecar 一起移到
/// `files/trash/`，保留 [retention] 时间后由 [purgeExpired] 清掉，
/// 期间随时可以 restore 回来。这样误删不会造成不可逆的数据丢失。
class PhotoAdminService {
  PhotoAdminService._();
  static final instance = PhotoAdminService._();

  /// 废纸篓保留时长。
  static const Duration retention = Duration(hours: 24);

  Future<Directory> _trashDir() async {
    final incoming = await SftpService().getIncomingDir();
    if (incoming == null) throw StateError('无法获取应用目录');
    final dir = Directory('${Directory(incoming).parent.path}/trash');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 把一批照片移入废纸篓，返回实际移动成功的条目（失败或文件已不存在的会被跳过）。
  Future<List<TrashedPhoto>> trash(List<String> paths) async {
    if (paths.isEmpty) return const [];
    final dir = await _trashDir();
    final stamp = DateTime.now().millisecondsSinceEpoch;
    final moved = <TrashedPhoto>[];
    var seq = 0;

    for (final path in paths) {
      final file = File(path);
      if (!await file.exists()) continue;

      final name = path.split('/').last;
      final target = '${dir.path}/${stamp}_${seq++}_$name';
      try {
        await file.rename(target);
      } catch (_) {
        continue;
      }

      // sidecar 跟着走，撤销时连编辑记录与星级一起恢复。
      final sidecarPath = EditStore.instance.sidecarPath(path);
      String? trashedSidecar;
      final sidecar = File(sidecarPath);
      if (await sidecar.exists()) {
        trashedSidecar = '$target.camimg.json';
        try {
          await sidecar.rename(trashedSidecar);
        } catch (_) {
          trashedSidecar = null;
        }
      }
      EditStore.instance.invalidate(path);

      moved.add(TrashedPhoto(
        originalPath: path,
        trashPath: target,
        originalSidecar: sidecarPath,
        trashSidecar: trashedSidecar,
      ));
    }
    return moved;
  }

  /// 撤销删除：把废纸篓里的文件搬回原路径，返回成功还原的条数。
  Future<int> restore(List<TrashedPhoto> items) async {
    var ok = 0;
    for (final item in items) {
      final src = File(item.trashPath);
      if (!await src.exists()) continue;

      // 同名的照片又传回来了，退化成 `名字-restored-N.ext`，不覆盖新文件。
      final target = await _freePath(item.originalPath);
      try {
        await src.rename(target);
      } catch (_) {
        continue;
      }

      final sidecar = item.trashSidecar;
      if (sidecar != null) {
        final f = File(sidecar);
        if (await f.exists()) {
          try {
            await f.rename(EditStore.instance.sidecarPath(target));
          } catch (_) {}
        }
      }
      EditStore.instance.invalidate(target);
      ok++;
    }
    return ok;
  }

  /// 清理废纸篓中超过保留期的文件，返回清理数量。
  Future<int> purgeExpired() async {
    final dir = await _trashDir();
    final now = DateTime.now();
    var removed = 0;
    await for (final e in dir.list()) {
      if (e is! File) continue;
      try {
        final stat = await e.stat();
        if (now.difference(stat.modified) < retention) continue;
        await e.delete();
        removed++;
      } catch (_) {}
    }
    return removed;
  }

  Future<String> _freePath(String path) async {
    if (!await File(path).exists()) return path;
    final dot = path.lastIndexOf('.');
    final stem = dot > 0 ? path.substring(0, dot) : path;
    final ext = dot > 0 ? path.substring(dot) : '';
    var n = 1;
    while (await File('$stem-restored-$n$ext').exists()) {
      n++;
    }
    return '$stem-restored-$n$ext';
  }
}
