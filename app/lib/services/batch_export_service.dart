import 'dart:io';
import 'dart:typed_data';

import '../adjust/edit_renderer.dart';
import '../export/export_encoder.dart';
import '../frame/frame_export.dart';
import '../models/export_options.dart';
import '../models/photo.dart';
import '../raw/exif_reader.dart';
import '../raw/exif_writer.dart';
import 'edit_store.dart';
import 'export_pool.dart';
import 'gallery_service.dart';

class BatchExportProgress {
  final int done;
  final int total;
  final String current;
  final int failed;
  final List<String> errors;
  final bool cancelled;

  /// 从「点了开始导出」到现在用了多久。
  final Duration elapsed;

  /// 上一张（含合成与写盘）花了多久。
  final Duration last;

  /// 同时处理几张。1 表示串行；界面用它解释「为什么这次快了」。
  final int parallel;

  const BatchExportProgress({
    required this.done,
    required this.total,
    required this.current,
    required this.failed,
    required this.errors,
    this.cancelled = false,
    this.elapsed = Duration.zero,
    this.last = Duration.zero,
    this.parallel = 1,
  });

  double get fraction => total == 0 ? 1 : done / total;

  /// 平均一张的耗时。
  ///
  /// 直接拿 `elapsed / done` 而不是「滑动平均」：批量导出里每张的工作量
  /// 相近（同尺寸、同流程），平均值的抖动比想象中小；而滑动平均在头两张
  /// 会给出离谱的 ETA（第一张往往还要等引擎着色器编译）。
  Duration? get average => done <= 0 ? null : elapsed ~/ done;

  /// 预计还要多久。
  ///
  /// 前两张不给：第一张包含解码器与着色器的首次预热，按它推算会把 ETA
  /// 放大好几倍，用户盯着一个假的「还剩 8 分钟」比不显示更焦虑。
  Duration? get eta {
    if (done < 2 || done >= total) return null;
    final avg = average;
    if (avg == null || avg == Duration.zero) return null;
    return avg * (total - done);
  }
}

/// 批量导出：把选中的照片逐张烘焙成成品并写入系统相册。
///
/// 复用 [EditRenderer.render]，与缩略图 / 大图 / 编辑页共用同一条
/// 非破坏性渲染管线，保证「所见即所得」。逐张处理并及时释放 ui.Image，
/// 避免多张 33MP 图片同时驻留内存。
class BatchExportService {
  BatchExportService._();
  static final instance = BatchExportService._();

  final GalleryService _gallery = GalleryService();

  /// 默认并发数。**现在是 1（串行）——2 路实测更慢。**
  ///
  /// 2026-11-15 实测（模拟器，20 张 24MP + 复古票根，release 包）：
  /// 串行 9 分 9 秒（27.5 秒/张）；2 路 11 分 48 秒（35.4 秒/张）。
  ///
  /// 原因：Flutter 的栅格线程只有一条。两个 worker 的解码回填、`toImage`
  /// 栅格化、PNG 编码全排在同一条线程上，真正能重叠的只有原生侧 JPEG 重压
  /// 缩那一两秒；而两张 24MP 同时驻留（PSS 峰值约 430MB）带来的 GC 与纹理
  /// 换入换出，成本比省下的重叠更高。真机同理——栅格线程同样只有一条。
  ///
  /// 所以默认串行，并发留成导出面板里的手动开关（`parallelism` 参数）。
  /// 谁在真机上试出更快，改这一行即可。
  static int defaultParallelism(List<Photo> photos, ExportOptions options) => 1;

  static bool? _lowRam;

  /// 总内存小于 3.5GB 的机器不开并发（只在用户手动打开开关时才有意义）。
  ///
  /// 两张 24MP 同时在飞约 400–600MB，3GB 机很可能被系统直接杀掉，而用户
  /// 看到的是「导到一半 app 没了」。读 `/proc/meminfo` 在 Android 上永远
  /// 可读；读不到（iOS / 测试环境）按「内存够」处理——未知就宁快勿慢。
  static bool _lowMemoryDevice() {
    final cached = _lowRam;
    if (cached != null) return cached;
    var low = false;
    try {
      final info = File('/proc/meminfo').readAsStringSync();
      final m = RegExp(r'MemTotal:\s+(\d+)\s+kB').firstMatch(info);
      if (m != null) low = int.parse(m.group(1)!) < 3500 * 1024;
    } catch (_) {
      // 非 Android 平台没有这个文件，当作未知。
    }
    return _lowRam = low;
  }

  Future<BatchExportProgress> run({
    required List<Photo> photos,
    required ExportOptions options,
    required void Function(BatchExportProgress) onProgress,
    required bool Function() isCancelled,
    int? parallelism,
  }) async {
    final errors = <String>[];
    var failed = 0;
    var done = 0;
    var cancelled = false;
    final total = photos.length;

    final wanted = parallelism ?? defaultParallelism(photos, options);
    var workers = wanted;
    if (workers > 1 && _lowMemoryDevice()) workers = 1;
    if (workers > total) workers = total;
    if (workers < 1) workers = 1;

    // 计时用 Stopwatch 而不是 DateTime：用户拖系统时间不影响。
    final watch = Stopwatch()..start();
    var lastMs = 0;

    // 正在处理中的文件名，供「当前」那行显示。并发时它可能有两个值，
    // 取最后加入的（屏幕上翻得最快的那个才是用户想看的）。
    final active = <String>[];

    void emit() {
      onProgress(BatchExportProgress(
        done: done,
        total: total,
        current: active.isEmpty ? '' : active.last,
        failed: failed,
        errors: List.unmodifiable(errors),
        cancelled: cancelled,
        elapsed: watch.elapsed,
        last: Duration(milliseconds: lastMs),
        parallel: workers,
      ));
    }

    if (total == 0) {
      return BatchExportProgress(
        done: 0,
        total: 0,
        current: '',
        failed: 0,
        errors: const [],
        elapsed: watch.elapsed,
        parallel: workers,
      );
    }

    await runPool(
      count: total,
      parallelism: workers,
      // 取消是「不再领新的」而非「掐断正在跑的」：渲染与写盘都没有中途
      // 放弃的接口，硬断会在相册里留下半个文件。
      shouldStop: () {
        if (cancelled) return true;
        if (isCancelled()) {
          cancelled = true;
          emit();
          return true;
        }
        return false;
      },
      work: (i) async {
        final photo = photos[i];
        active.add(photo.fileName);
        emit();
        final started = watch.elapsedMilliseconds;
        try {
          await _exportOne(photo, options);
        } catch (e) {
          failed++;
          errors.add('${photo.fileName}：$e');
        }
        lastMs = watch.elapsedMilliseconds - started;
        active.remove(photo.fileName);
        done++;
        emit();
      },
    );

    return BatchExportProgress(
      done: done,
      total: total,
      current: '',
      failed: failed,
      errors: List.unmodifiable(errors),
      cancelled: cancelled,
      elapsed: watch.elapsed,
      last: Duration(milliseconds: lastMs),
      parallel: workers,
    );
  }

  /// 单张：读 sidecar → 渲染 → 合成相框 → 编码 → 写相册。
  ///
  /// 并发跑的前提是它**没有共享可变状态**：着色器每次 `load()` 拿到独立
  /// 实例（uniform 不会互相覆盖），编码器是纯函数，原生落盘在平台线程上
  /// 自己排队。加新步骤时别在这里塞缓存。
  Future<void> _exportOne(Photo photo, ExportOptions options) async {
    final out = await _prepare(photo, options);
    await _gallery.saveToGallery(
      out.bytes,
      out.fileName,
      format: out.format,
      quality: out.quality,
      exif: out.app1,
      icc: out.icc,
    );
  }

  /// 分享用：渲染 → 编码 → 写进缓存目录，返回文件绝对路径。
  ///
  /// 与「导出到相册」走**同一条渲染与编码链路**（只是落点不同），
  /// 所以分享出去的那张和存进相册的那张一定一模一样。
  Future<String> shareOne(Photo photo, ExportOptions options) async {
    final out = await _prepare(photo, options);
    return _gallery.saveToCache(
      out.bytes,
      out.fileName,
      format: out.format,
      quality: out.quality,
      exif: out.app1,
      icc: out.icc,
    );
  }

  /// 渲染 + 编码，产物是一份「已经可以落盘」的字节。
  ///
  /// 落点（相册 / 缓存）由调用方决定，这一步不认识 MediaStore。
  Future<_Prepared> _prepare(Photo photo, ExportOptions options) async {
    final record = await EditStore.instance.load(photo.path);
    // 相框要用 EXIF 里的品牌与参数拼文字，即使不写回 EXIF 也得读一次。
    ExifData? exif;
    if (options.writesExif || options.frameEnabled) {
      exif = await ExifReader.read(photo.path);
    }
    var image = await EditRenderer.render(
      photo: photo,
      doc: record.doc,
      // 上限与「工作室存图库」共用同一个常量，别让两条路的清晰度上限漂开。
      maxDim: options.isOriginalSize
          ? FrameExport.exportSourceMaxDim
          : options.maxDim,
      fullRawPreview: true,
    );
    // 成品尺寸要在这里取——dispose 之后就没了，而 EXIF 里的
    // PixelXDimension/YDimension 必须是成品尺寸，不能照抄原图。
    // 加相框后尺寸会变大（多了留白），所以要在合成之后取。
    try {
      // 合成在色域转换之前：水印按 sRGB 画，随后整体转 P3。
      final framed = await FrameExport.composeFor(
        image,
        options,
        exif: exif,
        fileName: photo.fileName,
        // 逐张模板按路径查：这一张可能是「宝丽来」，下一张仍是整批的票根。
        photoPath: photo.path,
      );
      if (framed != null) {
        image.dispose();
        image = framed.image;
      }
      final outWidth = image.width;
      final outHeight = image.height;
      // 拍摄参数从源文件读（RAW 读的是内嵌预览的 IFD），按成品尺寸重写。
      ExifMeta? meta;
      if (options.writesExif && exif != null) {
        meta = ExifMeta.fromExif(exif,
            width: outWidth,
            height: outHeight,
            artist: options.authorOrNull,
            copyright: options.copyrightOrNull);
      }

      // 色域转换、ICC 嵌入、TIFF 组装都在 [ExportEncoder] 里，
      // 与单张导出走同一条路，避免两边产出不一样的文件。
      final encoded = await ExportEncoder.encode(image, options, meta: meta);
      Uint8List? app1;
      if (options.format == 'jpeg' && meta != null) {
        app1 = ExifWriter.buildApp1(meta);
      }
      return _Prepared(
        bytes: encoded.bytes,
        fileName: outputFileName(photo.fileName, options),
        format: options.format,
        quality: options.quality,
        app1: app1,
        icc: encoded.icc,
      );
    } finally {
      image.dispose();
    }
  }

  /// 输出文件名：去掉原始扩展名，拼上用户后缀与目标格式扩展名。
  static String outputFileName(String fileName, ExportOptions options) {
    final dot = fileName.lastIndexOf('.');
    final stem = dot > 0 ? fileName.substring(0, dot) : fileName;
    // 后缀是用户自由输入，直接拼进文件名再交给原生落盘。路径分隔符和
    // 控制字符会让文件写到 cache/share 之外（或被系统拒绝），这里统一
    // 收敛成安全字符集，不合法的替换成下划线。
    final safeSuffix = options.suffix.replaceAll(RegExp(r'[^A-Za-z0-9_\-\u4e00-\u9fa5]'), '_');
    return '$stem$safeSuffix.${options.extension}';
  }

}

/// 一张「已经渲染并编码好、只差落盘」的成品。
///
/// 相册导出与分享共用它——两条路的区别只有最后那一次写文件，
/// 前面任何一步要是分叉了，就会出现「存下来的带拍摄信息、发出去的不带」
/// 这种没人查得出来的偏差。
class _Prepared {
  final Uint8List bytes;
  final String fileName;
  final String format;
  final int quality;
  final Uint8List? app1;
  final Uint8List? icc;

  const _Prepared({
    required this.bytes,
    required this.fileName,
    required this.format,
    required this.quality,
    required this.app1,
    required this.icc,
  });
}
