import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../services/sftp_service.dart';
import 'frame_template.dart';

/// 用户自带 logo 图片的落盘与清理。
///
/// 为什么一定要复制进应用私有目录：系统文件选择器给的是 `content://` 授权，
/// 只在当次进程/会话有效，重启后模板里引用的图片就全读不到了——而模板是
/// 要跨设备交换、要长期保存的东西。复制一份小的 PNG 成本极低（透明底 logo
/// 通常几十 KB），换来的是「模板存下来就一直在」。
///
/// 目录：`files/brand_logos/`。文件名带时间戳，换图即换名，天然避开渲染层
/// 按路径做的解码缓存。
class FrameLogoStore {
  FrameLogoStore._();
  static final instance = FrameLogoStore._();

  /// 测试注入的根目录（`files/`）；生产走 [SftpService] 的应用私有目录。
  static Future<String> Function()? debugRootOverride;

  Future<Directory> _root() async {
    String base;
    final override = debugRootOverride;
    if (override != null) {
      base = await override();
    } else {
      final incoming = await SftpService().getIncomingDir();
      if (incoming == null) throw StateError('无法获取应用目录');
      base = Directory(incoming).parent.path;
    }
    final dir = Directory('$base/brand_logos');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// 校验并保存一张图片，返回可以写进模板的绝对路径。
  ///
  /// 先解码一次再落盘：选出 .zip 或损坏的 PNG 时不至于存进去、之后每次
  /// 渲染才静默失败。
  Future<String> addFromBytes(Uint8List bytes, {String name = 'logo.png'}) async {
    if (bytes.isEmpty) throw const FormatException('文件是空的');
    final codec = await ui.instantiateImageCodec(bytes, targetWidth: 64);
    codec.dispose();

    final dir = await _root();
    final file = File(
      '${dir.path}/logo_${DateTime.now().millisecondsSinceEpoch}${_extension(name, bytes)}',
    );
    await file.writeAsBytes(bytes, flush: true);
    return file.path;
  }

  /// 删除自己目录里的图片；路径不在目录内（模板来自别的机器）一律不动。
  Future<void> delete(String path) async {
    try {
      final dir = await _root();
      if (!path.startsWith('${dir.path}/')) return;
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {
      // 删不掉不影响使用：模板只是少一个可清理的文件。
    }
  }

  /// 清掉没人再引用的旧图。
  ///
  /// 换一次 logo 就多一个文件，反复改模板能攒下几十张 PNG，而它们除了被
  /// 模板引用之外没有任何价值。`keep` 传**所有模板里还出现的路径**（含正在
  /// 编辑、还没保存的草稿），目录里不在其中的一律删。
  ///
  /// 只删没引用的，不设「最多留几张」的硬上限：删掉一张还在用的图，等于把
  /// 用户的模板弄坏，宁可目录大一点。返回删掉的文件数，方便测试与诊断。
  Future<int> prune({required Set<String> keep}) async {
    var removed = 0;
    try {
      final dir = await _root();
      final files = <File>[];
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.contains('/logo_')) files.add(entity);
      }
      for (final file in files) {
        if (keep.contains(file.path)) continue;
        try {
          await file.delete();
          removed++;
        } catch (_) {
          // 删不掉就留着，不影响使用。
        }
      }
    } catch (_) {
      // 目录读不到（首次运行 / 权限异常）时静默跳过。
    }
    return removed;
  }

  /// 一组模板里引用到的全部图片路径，直接喂给 [prune]。
  static Set<String> pathsIn(Iterable<FrameTemplate> templates) => {
        for (final t in templates)
          for (final layer in t.layers)
            if (layer is FrameLogoLayer && layer.hasImage) layer.imagePath!,
      };

  /// 按扩展名，认不出就按文件头兜底（PNG / JPEG）。
  static String _extension(String name, Uint8List bytes) {
    final lower = name.toLowerCase();
    for (final ext in const ['.png', '.jpg', '.jpeg', '.webp']) {
      if (lower.endsWith(ext)) return ext;
    }
    if (bytes.length > 8 && bytes[0] == 0x89 && bytes[1] == 0x50) return '.png';
    if (bytes.length > 3 && bytes[0] == 0xFF && bytes[1] == 0xD8) return '.jpg';
    return '.png';
  }
}
