import 'dart:io';

/// 照片类型。
enum PhotoType { jpeg, raw }

/// 接收到的照片元数据。
class Photo {
  final String path;
  final PhotoType type;
  final int size;
  final DateTime modified;

  const Photo({
    required this.path,
    required this.type,
    required this.size,
    required this.modified,
  });

  bool get isRaw => type == PhotoType.raw;

  /// 给界面用的格式名。
  ///
  /// PNG 在扫描时被归进 [PhotoType.jpeg]，那只是下游二分成「要不要解
  /// 内嵌预览」——PNG 和 JPEG 一样直接 `readAsBytes` 交给解码器，
  /// 不需要 RAW 那条路。但显示上不能因此把 PNG 写成 JPEG：用户导入的
  /// 截图、透明底素材都是 PNG，信息面板写错格式会让人以为文件被转码了。
  String get formatLabel {
    if (isRaw) return 'RAW';
    final lower = path.toLowerCase();
    final dot = lower.lastIndexOf('.');
    final ext = dot < 0 ? '' : lower.substring(dot);
    return ext == '.png' ? 'PNG' : 'JPEG';
  }

  String get fileName => path.split(Platform.pathSeparator).last;
}
