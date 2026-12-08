import 'package:flutter/services.dart';

import '../adjust/portrait_anchor.dart';

/// 「系统相册导入」与「系统分享」的桥。
///
/// 两件事都不引第三方插件，走 `MainActivity` 里那条已经存在的文件通道
/// （`com.camimg.camimg/files`）：
///
/// - 导入：系统相册多选（SAF）→ 复制进 app 私有目录 → 照片库下一次扫描就能看到；
/// - 分享：成品先写到 `cache/share/`，再交给 `FileProvider` 换成 content://，
///   系统分享面板里微信 / 朋友圈 / 隔空投送都能直接收到。
class MediaBridge {
  MediaBridge._();

  static const MethodChannel _channel =
      MethodChannel('com.camimg.camimg/files');

  /// 人像感知通道（MediaPipe）。与文件通道分开，免得一个通道里既有
  /// 「打开系统相册」又有「跑神经网络」，出问题时分不清是谁卡住。
  static const MethodChannel _perception =
      MethodChannel('com.camimg.camimg/perception');

  /// 打开系统相册多选并导入到 [dir]；用户取消返回 null。
  static Future<PhotoImportResult?> importPhotos(String dir) async {
    final raw = await _channel
        .invokeMethod<Map<dynamic, dynamic>>('importPhotos', {'dir': dir});
    if (raw == null) return null;
    final imported = <String>[];
    for (final e in (raw['imported'] as List?) ?? const []) {
      final m = e as Map;
      imported.add((m['name'] as String?) ?? '');
    }
    final skipped = <String>[];
    for (final e in (raw['skipped'] as List?) ?? const []) {
      skipped.add(e.toString());
    }
    return PhotoImportResult(
      imported,
      skipped,
      heifBlocked: (raw['heifBlocked'] as num?)?.toInt() ?? 0,
    );
  }

  /// 调起系统分享面板。返回 false 表示没调起来（文件不存在 / 没有可用应用）。
  static Future<bool> shareFile(String path, {String mime = 'image/jpeg'}) async {
    final ok = await _channel.invokeMethod<bool>(
      'shareFile',
      {'path': path, 'mime': mime},
    );
    return ok == true;
  }

  /// 分享用的临时目录（缓存内）。每次调用会清掉上一次留下的文件。
  static Future<String?> shareCacheDir() =>
      _channel.invokeMethod<String>('shareCacheDir');

  /// 人像感知：一次往返拿到人脸 478 点 + 身体 33 点 + 6 类分割。
  ///
  /// 三个模型串行跑，[rgba] 建议长边先缩到 480–640：480 已经足够让
  /// 478 点落在脸上（MediaPipe 内部本来就把脸裁出来放大），再大只是
  /// 白白多花时间。模拟器上 480 边长约 300–600 ms，真机 100–250 ms。
  ///
  /// 返回 null 表示**这张图里既没有人脸也没有人体**（或者上一次检测还
  /// 没跑完，原生侧会回 `BUSY`）。三种结果彼此独立：没有人脸仍可能有
  /// 身体点，没有身体仍可能有人脸——上层按需各取。
  ///
  /// [segRgba] 是**只给分割用的高分辨率图**（长边 1280）。人脸/身体点
  /// 继续读 [rgba]（长边 640），因为那两个模型本来就把目标裁出来放大；
  /// 分割模型固定输出 256，下采样前的细节越多，发丝与下颌线的边界越准。
  /// 不传时原生退回共用 [rgba]——老调用方和旧包都不受影响。
  static Future<PortraitAnchor?> detectPortrait(
    Uint8List rgba,
    int width,
    int height, {
    Uint8List? segRgba,
    int segW = 0,
    int segH = 0,
  }) async {
    try {
      final raw = await _perception.invokeMethod<Map<dynamic, dynamic>>(
        'detect',
        {
          'rgba': rgba,
          'width': width,
          'height': height,
          'segRgba':? segRgba,
          'segW':? (segRgba == null ? null : segW),
          'segH':? (segRgba == null ? null : segH),
        },
      );
      if (raw == null) return null;
      return PortraitAnchor.fromNative(raw);
    } on PlatformException {
      // BUSY：上一次没跑完。当作「这次没有结果」，让调用方保持原状，
      // 而不是把已有锚点清空——用户看到的是「点了重新识别，结果反而
      // 变回没识别」，比不响应更糟。
      return null;
    }
  }

  /// 放掉三个模型。离开编辑页时调，下次进来会重新装载（约 200 ms）。
  static Future<void> releasePerception() async {
    try {
      await _perception.invokeMethod<bool>('release');
    } on PlatformException {
      // 已经释放过 / 引擎已拆，都不需要处理。
    } catch (_) {
      // 通道不存在（旧包）时也不要让退出流程报错。
    }
  }
}

class PhotoImportResult {
  /// 成功复制进来的文件名（已按同名去重成 `名字-1.jpg`）。
  final List<String> imported;

  /// 跳过的文件名（不是相机格式 / 云端占位 0 字节 / 读取失败）。
  final List<String> skipped;

  /// 其中有多少个是「系统版本太低，解不了 HEIC」。
  ///
  /// 单独计数是为了把话说准：Android 8.x 上 HEIC 会被跳过，但把原因说成
  /// 「都不是相机格式」会把人指到完全错的方向（用户会以为 HEIC 不是原生
  /// 支持的格式，其实只是系统老了）。
  final int heifBlocked;

  const PhotoImportResult(
    this.imported,
    this.skipped, {
    this.heifBlocked = 0,
  });

  int get count => imported.length;

  /// 导入结束后给用户的一句话。
  ///
  /// 拆成纯函数是因为这里的措辞直接决定用户下一步：说「都不是相机格式」
  /// 而实际原因是系统版本太老，用户会跑去查格式，永远找不到答案。
  String toastMessage() {
    if (imported.isEmpty) {
      if (skipped.isEmpty) return '没有选中照片';
      if (heifBlocked > 0 && heifBlocked >= skipped.length) {
        return '这 ${skipped.length} 个 HEIC 需要 Android 9 以上才能导入';
      }
      if (heifBlocked > 0) {
        return '选中的 ${skipped.length} 个文件导不进来'
            '（其中 $heifBlocked 个 HEIC 需要 Android 9 以上）';
      }
      return '选中的 ${skipped.length} 个文件都不是相机格式';
    }
    if (skipped.isEmpty) return '已导入 ${imported.length} 张照片';
    if (heifBlocked > 0) {
      return '已导入 ${imported.length} 张，跳过 ${skipped.length} 个'
          '（$heifBlocked 个 HEIC 需要 Android 9 以上）';
    }
    return '已导入 ${imported.length} 张，跳过 ${skipped.length} 个'
        '（非相机格式或读取失败）';
  }
}
