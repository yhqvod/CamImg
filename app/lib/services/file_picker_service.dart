import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import 'sftp_service.dart';

class PickedFile {
  final String name;
  final Uint8List bytes;
  const PickedFile(this.name, this.bytes);
}

/// 系统文件选择器 + 应用内预设目录扫描。
class FilesService {
  FilesService._();
  static final instance = FilesService._();

  static const MethodChannel _channel =
      MethodChannel('com.camimg.camimg/files');

  static const supportedExtensions = ['.camimg', '.json', '.xmp', '.cube'];

  /// 打开系统文件选择器；用户取消返回 null。
  Future<PickedFile?> pick() async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>('pickFile');
    if (result == null) return null;
    final name = (result['name'] as String?) ?? 'preset';
    final bytes = result['bytes'];
    if (bytes is! Uint8List) return null;
    return PickedFile(name, Uint8List.fromList(bytes));
  }

  /// 把预设文件写到用户选择的位置（系统「保存到」对话框）。
  Future<bool> save(String name, Uint8List bytes) async {
    final ok = await _channel.invokeMethod<bool>('saveFile', {
      'name': name,
      'bytes': bytes,
    });
    return ok == true;
  }

  /// 应用私有目录里的待导入文件：把文件放进 incoming/presets 即可批量导入。
  ///
  /// 相机 SFTP 推送也落在 incoming 下，但照片扫描只认 .arw/.jpg，
  /// 所以把预设放在子目录不会污染照片库。
  Future<Directory> localPresetDir() async {
    final incoming = await SftpService().getIncomingDir();
    if (incoming == null) throw StateError('无法获取应用目录');
    final dir = Directory('$incoming/presets');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  Future<List<PickedFile>> scanLocalPresets() async {
    final dir = await localPresetDir();
    final out = <PickedFile>[];
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final lower = entity.path.toLowerCase();
      if (!supportedExtensions.any(lower.endsWith)) continue;
      final stat = await entity.stat();
      if (stat.size > 32 * 1024 * 1024) continue;
      out.add(PickedFile(
        entity.uri.pathSegments.last,
        await entity.readAsBytes(),
      ));
    }
    out.sort((a, b) => a.name.compareTo(b.name));
    return out;
  }

  static bool isSupported(String name) {
    final lower = name.toLowerCase();
    return supportedExtensions.any(lower.endsWith);
  }
}
