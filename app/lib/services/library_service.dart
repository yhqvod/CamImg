import 'dart:io';

import '../models/photo.dart';
import '../raw/raw_preview.dart';

/// 照片库扫描服务：递归扫描接收目录，识别 RAW/JPEG/PNG，返回照片列表。
class LibraryService {
  /// RAW 扩展名统一由 [RawPreview.extensions] 提供，避免「接收页收得进、
  /// 照片库扫不到」这种两处白名单不一致的坑。
  static Set<String> get _rawExts => RawPreview.extensions.toSet();

  /// 常规位图扩展名。**必须与原生 `FilesBridge.PHOTO_EXT` 逐项一致**：
  /// 原生侧按扩展名放行并把文件复制进接收目录，这里按扩展名扫描，
  /// 少一个就会出现「提示已导入 1 张，网格里却什么都没有」——
  /// 第 107 轮模拟器上 PNG 就是这么静默消失的（原生收 png，Dart 只认
  /// jpg/jpeg）。`import_formats_test` 直接读 Kotlin 源码比对两个集合。
  ///
  /// 叫 `commonExts` 而不是 `jpegExts`：这里装的是「非 RAW 的一切」，
  /// PNG 归进 [PhotoType.jpeg] 只是下游二分成「要解内嵌预览 / 直接解」，
  /// 不代表文件真是 JPEG。界面上的格式名另看 [photoFormatLabel]。
  static const Set<String> commonExts = {'.jpg', '.jpeg', '.png'};

  /// 扫描指定目录下的所有照片（按修改时间倒序）。
  Future<List<Photo>> scan(String dir) async {
    final d = Directory(dir);
    if (!await d.exists()) return [];

    final photos = <Photo>[];
    final rawExts = _rawExts; // 循环里只取一次，别对每张照片都重建集合
    await for (final e in d.list(recursive: true)) {
      if (e is! File) continue;
      final path = e.path;
      final dot = path.toLowerCase().lastIndexOf('.');
      if (dot < 0) continue;
      final ext = path.toLowerCase().substring(dot);

      if (!rawExts.contains(ext) && !commonExts.contains(ext)) continue;

      photos.add(Photo(
        path: path,
        type: rawExts.contains(ext) ? PhotoType.raw : PhotoType.jpeg,
        size: await e.length(),
        modified: await e.lastModified(),
      ));
    }

    photos.sort((a, b) => b.modified.compareTo(a.modified));
    return photos;
  }
}
