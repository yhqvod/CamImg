import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'exif_writer.dart';
import 'tiff_ifd.dart';

/// 生成无损 TIFF（内嵌 EXIF 拍摄信息）。
///
/// 与 JPEG 的差别：
/// - JPEG 走有损压缩 + APP1 段挂 EXIF；TIFF 直接把像素按 strip 存进文件，
///   EXIF 是文件本体的一部分（IFD0 + Exif 子 IFD），不需要额外拼接。
/// - 这里用 Adobe Deflate（zlib）压缩 strip，既保住「无损」，又不至于
///   一张 2400 万像素的照片写出 70MB 的裸数据。
///
/// 结构与 [ExifWriter] 共用一套 TIFF 原语（[TiffIfdBuilder]），
/// 不会出现「APP1 里偏移对、TIFF 里偏移错」的分叉。
class TiffWriter {
  TiffWriter._();

  /// 每条 strip 的行数。分成多条 strip 是为了能逐段压缩，内存峰值低。
  static const int stripRows = 128;

  /// Adobe Deflate（zlib）。
  static const int _compression = 8;

  /// RGB 三通道。位深见 [build] 的 [bits] 参数（8 / 16）。
  static const int _samplesPerPixel = 3;

  /// 写出完整 TIFF 文件。
  ///
  /// [rgba] 是 rawRgba 像素（每像素 4 字节），[width]/[height] 是它的尺寸。
  /// [exif] 为 null 时只写尺寸信息，不写拍摄参数。
  ///
  /// [bits] 只接受 8 或 16。**16 位是「8 位源升采样」**，不是真 16 位采样：
  /// 渲染管线（ui.Image + 片段着色器）内部就是 8 位 sRGB，拿不到更高精度。
  /// 写成 16 位容器的实际价值是——放大到 PS / Lightroom 里继续调时，
  /// 每一次中间计算都落在 65536 级而不是 256 级上，反复拉曲线不会先出现
  /// 台阶再被放大。所以按 ×257（v/255×65535 的精确整数形式）映射，
  /// 保证 8 位能表达的每个值在 16 位里都落在对应的刻度上，画质不增不减。
  static Uint8List build({
    required Uint8List rgba,
    required int width,
    required int height,
    ExifMeta? exif,
    int bits = 8,
    Uint8List? icc,
    bool iccIsSrgb = false,
  }) =>
      assemble(
        strips: compressStrips(
            rgba: rgba, width: width, height: height, bits: bits),
        width: width,
        height: height,
        exif: exif,
        bits: bits,
        icc: icc,
        iccIsSrgb: iccIsSrgb,
      );

  /// 第一段：把 RGBA 逐条压成 strip，返回压缩后的块。
  ///
  /// 与 [assemble] 分成两步，是为了让调用方在「已经拿到 strip、还没开始
  /// 拼文件」的空档**丢掉对 RGBA 大缓冲的引用**：33MP 的原图有 132MB，
  /// 它和最终文件同时驻留是导出峰值内存的主要来源。
  static List<Uint8List> compressStrips({
    required Uint8List rgba,
    required int width,
    required int height,
    int bits = 8,
  }) {
    _validate(rgba, width, height, bits);

    final wide = bits == 16;
    // 每条 strip 的行数按字节量折半，16 位时一行占两倍内存，128 行会翻倍。
    final rowsPerStrip = wide ? stripRows ~/ 2 : stripRows;
    final chunks = <Uint8List>[];
    for (var y0 = 0; y0 < height; y0 += rowsPerStrip) {
      final rows = math.min(rowsPerStrip, height - y0);
      final raw = Uint8List(
          rows * width * _samplesPerPixel * (wide ? 2 : 1));
      var o = 0;
      for (var y = y0; y < y0 + rows; y++) {
        var p = y * width * 4;
        for (var x = 0; x < width; x++) {
          if (wide) {
            // ×257：8 位满量程 255 → 16 位满量程 65535，中间值也严格成比例。
            // 小端写入，与文件头（II）一致。
            for (var ch = 0; ch < 3; ch++) {
              final v = rgba[p + ch] * 257;
              raw[o++] = v & 0xFF;
              raw[o++] = (v >> 8) & 0xFF;
            }
          } else {
            raw[o++] = rgba[p];
            raw[o++] = rgba[p + 1];
            raw[o++] = rgba[p + 2];
          }
          p += 4;
        }
      }
      final comp = ZLibEncoder(level: 6).convert(raw);
      chunks.add(comp is Uint8List ? comp : Uint8List.fromList(comp));
    }
    return chunks;
  }

  static void _validate(Uint8List rgba, int width, int height, int bits) {
    if (bits != 8 && bits != 16) {
      throw ArgumentError('TIFF 只支持 8 位或 16 位，收到 $bits');
    }
    if (width <= 0 || height <= 0) {
      throw ArgumentError('TIFF 尺寸无效：$width×$height');
    }
    final needed = width * height * 4;
    if (rgba.length < needed) {
      throw ArgumentError('像素数据不足：需要 $needed 字节，实际 ${rgba.length}');
    }
  }

  /// 第二段：把 strip 拼成完整 TIFF（文件头 + IFD + 像素）。
  ///
  /// **不再复制一遍 strip**：直接把 [strips] 逐块拷进输出缓冲，
  /// 省掉以前 `_concat` 那次全尺寸分配（16 位 33MP 约 200MB）。
  static Uint8List assemble({
    required List<Uint8List> strips,
    required int width,
    required int height,
    ExifMeta? exif,
    int bits = 8,
    Uint8List? icc,
    bool iccIsSrgb = false,
  }) {
    if (bits != 8 && bits != 16) {
      throw ArgumentError('TIFF 只支持 8 位或 16 位，收到 $bits');
    }
    if (width <= 0 || height <= 0) {
      throw ArgumentError('TIFF 尺寸无效：$width×$height');
    }
    final counts = [for (final s in strips) s.length];

    final meta = exif ??
        ExifMeta(pixelWidth: width, pixelHeight: height, software: 'CamImg');

    final wide = bits == 16;
    final rowsPerStrip = wide ? stripRows ~/ 2 : stripRows;

    final builder = TiffIfdBuilder();

    final ifd0 = <TiffTag>[
      ...ExifWriter.buildIfd0Tags(meta, withExifPointer: true),
      TiffTag.long(0x0100, width), // ImageWidth
      TiffTag.long(0x0101, height), // ImageLength
      TiffTag.shorts(0x0102, [bits, bits, bits]), // BitsPerSample
      TiffTag.short(0x0103, _compression), // Compression
      TiffTag.short(0x0106, 2), // PhotometricInterpretation = RGB
      // StripOffsets 的绝对偏移要等值池排完才知道，交给 builder 回填。
      // 注意 273=StripOffsets、279=StripByteCounts，TIFF 6.0 规范如此，
      // 写反了 libtiff 会把偏移表当成像素数据去解压，直接解不出来。
      TiffTag.longs(0x0111, List<int>.filled(counts.length, 0)),
      TiffTag.longs(0x0117, counts), // StripByteCounts
      TiffTag.long(0x0116, rowsPerStrip), // RowsPerStrip
      TiffTag.shorts(0x0115, const [_samplesPerPixel]), // SamplesPerPixel
      TiffTag.short(0x011C, 1), // PlanarConfiguration = chunky
      TiffTag.rational(0x011A, 72), // XResolution
      TiffTag.rational(0x011B, 72), // YResolution
      TiffTag.short(0x0128, 2), // ResolutionUnit = inch
    ];
    final exifTags = ExifWriter.buildExifIfdTags(meta);
    // EXIF 的 ColorSpace 只有两个合法值：1 = sRGB、65535 = 未校准。
    // 真正广色域的导出没有第三个选项，所以非 sRGB 一律写 65535，
    // 由 ICC profile（tag 34675）说明到底是什么空间。
    exifTags.add(TiffTag.short(0xA001, iccIsSrgb ? 1 : 0xFFFF));
    if (icc != null && icc.isNotEmpty) {
      // ICC Profile：TIFF/EP 规定 tag 34675 = 0x8773，类型 UNDEFINED。
      // 写成别的号（比如按 0xC68F 猜）文件仍能打开，但任何色彩管理软件
      // 都不会去读它——导出图看起来「没生效」，其实只是标签挂错了位置。
      ifd0.add(TiffTag(0x8773, 7, icc.length, icc));
    }

    ifd0.sort((a, b) => a.tag.compareTo(b.tag));
    exifTags.sort((a, b) => a.tag.compareTo(b.tag));

    // IFD0 必须在最前（文件头指向它），Exif 子 IFD 紧随其后。
    final ifd0Id = builder.addIfd(ifd0);
    final exifId = builder.addIfd(exifTags);
    builder.patchPointer(ifd0Id, 0x8769, exifId);

    final stripOffsets = ifd0.firstWhere((t) => t.tag == 0x0111);
    return builder.build(
      // 直接传分块，不先拼成一大块：那次拼接是导出峰值内存里最容易省掉
      // 的一份（16 位 33MP 约 200MB）。
      tailChunks: strips,
      tailOffsetsTag: stripOffsets,
      tailChunkLengths: counts,
    );
  }
}
