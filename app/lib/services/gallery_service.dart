import 'dart:typed_data';

import 'package:flutter/services.dart';

/// 相册服务：把处理后的图片保存到系统相册（Android MediaStore）。
///
/// [format] 支持 png / jpeg / tiff：
/// - jpeg 由原生层用 Bitmap 按 [quality] 压缩，避免把体积巨大的 PNG 直接存进相册。
/// - png 原样落盘。
/// - tiff 原样落盘（Dart 侧已经写好 TIFF 本体，EXIF 在文件里）。
///
/// [exif] 是已经构造好的 APP1 段（见 `raw/exif_writer.dart`），原生层在
/// 压完 JPEG 后把它拼到 SOI 之后。PNG 与 TIFF 都会忽略它。
class GalleryService {
  static const MethodChannel _channel = MethodChannel('com.camimg.camimg/gallery');

  Future<void> saveToGallery(
    Uint8List bytes,
    String fileName, {
    String format = 'jpeg',
    int quality = 100,
    Uint8List? exif,
    Uint8List? icc,
  }) async {
    await _channel.invokeMethod('saveToGallery', {
      'bytes': bytes,
      'fileName': fileName,
      'format': format,
      'quality': quality,
      'exif': ?exif,
      // JPEG 由原生层重新压缩，ICC 只能在那边按 APP2 段插进去。
      'icc': ?icc,
    });
  }

  /// 编码后写到缓存目录（`cache/share/`），返回文件绝对路径。
  ///
  /// 分享专用：不在相册里留第二份，也不需要任何存储权限。
  Future<String> saveToCache(
    Uint8List bytes,
    String fileName, {
    String format = 'jpeg',
    int quality = 100,
    Uint8List? exif,
    Uint8List? icc,
  }) async {
    final path = await _channel.invokeMethod<String>('saveToCache', {
      'bytes': bytes,
      'fileName': fileName,
      'format': format,
      'quality': quality,
      'exif': ?exif,
      'icc': ?icc,
    });
    if (path == null || path.isEmpty) throw StateError('写出分享文件失败');
    return path;
  }
}
