import 'dart:typed_data';

import 'exif_reader.dart';
import 'tiff_ifd.dart';

/// 要写进成品的拍摄参数。
///
/// 只保留「看图时会看」的那几项，不从源文件整段搬运 APP1——源图里的
/// 缩略图、MakerNote、GPS 都是按**原图**尺寸与朝向写的，搬到裁剪旋转后的
/// 成品上会变成错的（最典型的是 Orientation 让看图软件再转一次）。
class ExifMeta {
  final String? make;
  final String? model;
  final String? lens;
  final String? dateTime;
  final String? software;

  /// 作者（Artist）。发到网上时署名用。
  final String? artist;

  /// 版权信息（Copyright）。
  final String? copyright;

  final double? exposureTime;
  final double? fNumber;
  final double? focalLength;
  final double? exposureBias;
  final int? iso;

  /// 成品的实际像素尺寸（裁剪/缩放之后），写进 PixelXDimension/YDimension。
  final int pixelWidth;
  final int pixelHeight;

  const ExifMeta({
    this.make,
    this.model,
    this.lens,
    this.dateTime,
    this.software = 'CamImg',
    this.artist,
    this.copyright,
    this.exposureTime,
    this.fNumber,
    this.focalLength,
    this.exposureBias,
    this.iso,
    required this.pixelWidth,
    required this.pixelHeight,
  });

  /// 把读到的原始 EXIF 转成「成品要用的一份」。
  ///
  /// [width]/[height] 必须是**成品**尺寸，不是原图尺寸。
  /// [artist]/[copyright] 传 null 表示「沿用源图里的值」——用户在导出
  /// 面板里留空时不该把源图自带的版权抹掉。
  factory ExifMeta.fromExif(
    ExifData d, {
    required int width,
    required int height,
    String? artist,
    String? copyright,
  }) =>
      ExifMeta(
        make: d.make,
        model: d.model,
        lens: d.lens,
        dateTime: _normalizeDate(d.dateTimeOriginal),
        artist: artist ?? d.artist,
        copyright: copyright ?? d.copyright,
        exposureTime: d.exposureTime,
        fNumber: d.fNumber,
        focalLength: d.focalLength,
        exposureBias: d.exposureBias,
        iso: d.iso,
        pixelWidth: width,
        pixelHeight: height,
      );

  /// 全都空就没有必要写 APP1 段。
  ///
  /// 作者 / 版权也要算进来：源图本身没有拍摄信息（截图、社交平台存下来的
  /// 图）或者 EXIF 解析失败时，用户手填的版权就是**唯一**要写的东西，
  /// 漏掉它会让「填了版权却导不出来」变成静默 bug。
  bool get isEmpty =>
      [make, model, lens, dateTime, artist, copyright]
          .every((s) => s == null || s.isEmpty) &&
      exposureTime == null &&
      fNumber == null &&
      iso == null;

  /// EXIF 的日期格式固定是 `YYYY:MM:DD HH:MM:SS`。
  static String? _normalizeDate(String? raw) {
    final s = raw?.trim();
    if (s == null || s.isEmpty) return null;
    if (RegExp(r'^\d{4}:\d{2}:\d{2} \d{2}:\d{2}:\d{2}$').hasMatch(s)) {
      return s;
    }
    final t = DateTime.tryParse(s);
    if (t == null) return null;
    String two(int v) => v.toString().padLeft(2, '0');
    return '${t.year}:${two(t.month)}:${two(t.day)} '
        '${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
  }
}

/// 从零构造 EXIF（APP1 段）并塞进 JPEG。
///
/// 为什么不直接复制源文件的 APP1：
/// 1. 源图的 Orientation 可能是 6/8（相机竖拍），而成品已经转正，照搬会让
///    看图软件再转一次，看起来就是「导出后躺倒了」。
/// 2. 源图的 PixelXDimension/PixelYDimension 是原图尺寸，裁剪缩放后就不对了。
/// 3. 源图的 IFD1 缩略图是原图缩略图，和成品内容不符。
/// 所以这里只搬「相机 / 镜头 / 拍摄时间 / 曝光三要素 / 焦距 / 补偿」，
/// 其余一律重写。
class ExifWriter {
  ExifWriter._();

  /// APP1 段的长度字段是 16 位，整段最多 65535 字节。
  static const int _maxApp1 = 65535;

  /// 构造完整的 APP1 段（含 `FF E1` 标记与长度）。字段全空时返回 null。
  static Uint8List? buildApp1(ExifMeta meta) {
    if (meta.isEmpty) return null;
    final tiff = buildTiffBlock(meta);
    // FF E1（2）+ 长度字段（2）+ "Exif\0\0"（6）+ TIFF，别漏掉长度字段自己
    final total = 10 + tiff.length;
    if (total > _maxApp1) return null;
    final out = Uint8List(total);
    out[0] = 0xFF;
    out[1] = 0xE1;
    // 长度字段的值不含标记那 2 字节
    final declared = total - 2;
    out[2] = (declared >> 8) & 0xFF;
    out[3] = declared & 0xFF;
    // "Exif\0\0"
    out.setRange(4, 10, const [0x45, 0x78, 0x69, 0x66, 0x00, 0x00]);
    out.setRange(10, total, tiff);
    return out;
  }

  /// 组装 TIFF 块：文件头 + IFD0（含 Exif 子 IFD 指针）+ Exif 子 IFD + 值池。
  ///
  /// TIFF 文件本身也用这一份（见 `raw/tiff_writer.dart`），两边共用同一套
  /// 偏移回填原语，避免「APP1 里对、TIFF 里错」这种分叉。
  static Uint8List buildTiffBlock(ExifMeta m) {
    final builder = TiffIfdBuilder();

    final ifd0 = buildIfd0Tags(m, withExifPointer: true);
    final exif = buildExifIfdTags(m);

    ifd0.sort((a, b) => a.tag.compareTo(b.tag));
    exif.sort((a, b) => a.tag.compareTo(b.tag));

    // IFD0 必须在最前（文件头指向它），Exif 子 IFD 紧随其后。
    final ifd0Id = builder.addIfd(ifd0);
    final exifId = builder.addIfd(exif);
    builder.patchPointer(ifd0Id, 0x8769, exifId);
    return builder.build();
  }

  /// IFD0 的条目。
  ///
  /// [withExifPointer] 为 true 时带上 Exif 子 IFD 指针（0x8769），
  /// 其值由 [TiffIfdBuilder.patchPointer] 在组装时回填。
  static List<TiffTag> buildIfd0Tags(
    ExifMeta m, {
    bool withExifPointer = false,
  }) =>
      <TiffTag>[
        if (_has(m.make)) TiffTag.ascii(0x010F, m.make!),
        if (_has(m.model)) TiffTag.ascii(0x0110, m.model!),
        // 成品已经是正向的，Orientation 必须写 1，否则看图软件会再转一次。
        TiffTag.short(0x0112, 1),
        if (_has(m.software)) TiffTag.ascii(0x0131, m.software!),
        if (_has(m.dateTime)) TiffTag.ascii(0x0132, m.dateTime!),
        if (_has(m.artist)) TiffTag.ascii(0x013B, m.artist!),
        // Copyright (0x8298) 属于 IFD0 的基础字段，不是 Exif 子 IFD。
        // 之前误放进子 IFD，自己的读取器找 ifd0 读不到，Lightroom /
        // 系统相册也一并读不到——「填了版权却看不到」就是这么来的。
        if (_has(m.copyright)) TiffTag.ascii(0x8298, m.copyright!),
        if (withExifPointer) TiffTag.long(0x8769, 0),
      ];

  /// Exif 子 IFD 的条目（拍摄参数、版权等）。
  static List<TiffTag> buildExifIfdTags(ExifMeta m) => <TiffTag>[
        if (m.exposureTime != null && m.exposureTime! > 0)
          TiffTag.rational(0x829A, m.exposureTime!),
        if (m.fNumber != null && m.fNumber! > 0)
          TiffTag.rational(0x829D, m.fNumber!),
        if (m.iso != null && m.iso! > 0) TiffTag.short(0x8827, m.iso!),
        if (_has(m.dateTime)) TiffTag.ascii(0x9003, m.dateTime!),
        if (_has(m.dateTime)) TiffTag.ascii(0x9004, m.dateTime!),
        if (m.exposureBias != null) TiffTag.sRational(0x9204, m.exposureBias!),
        if (m.focalLength != null && m.focalLength! > 0)
          TiffTag.rational(0x920A, m.focalLength!),
        TiffTag.long(0xA002, m.pixelWidth),
        TiffTag.long(0xA003, m.pixelHeight),
        if (_has(m.lens)) TiffTag.ascii(0xA434, m.lens!),
      ];

  /// 把 APP1 段插到 SOI 之后；已有 Exif APP1 的先剔除，保证不重复。
  ///
  /// 输入不是 JPEG（没有 SOI）时原样返回。
  static Uint8List insertIntoJpeg(Uint8List jpeg, Uint8List app1) {
    if (jpeg.length < 2 || jpeg[0] != 0xFF || jpeg[1] != 0xD8) return jpeg;
    final cleaned = _stripExif(jpeg);
    final out = Uint8List(cleaned.length + app1.length);
    out[0] = 0xFF;
    out[1] = 0xD8;
    out.setRange(2, 2 + app1.length, app1);
    out.setRange(2 + app1.length, out.length, cleaned, 2);
    return out;
  }

  /// 去掉所有 `FF E1` + "Exif\0\0" 的段（只扫到 SOS 为止，后面是图像数据）。
  /// 没有可去的段时原样返回，避免白拷一遍几 MB。
  static Uint8List _stripExif(Uint8List jpeg) {
    final out = BytesBuilder(copy: false);
    out.add(Uint8List.fromList(const [0xFF, 0xD8]));
    var p = 2;
    var removed = false;
    while (p + 4 <= jpeg.length) {
      if (jpeg[p] != 0xFF) break; // 结构异常，剩下的整段接回去
      final marker = jpeg[p + 1];
      if (marker == 0xDA || marker == 0xD9) break; // SOS / EOI
      final int segLen;
      if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        segLen = 0; // 无长度字段的独立标记
      } else {
        final l = (jpeg[p + 2] << 8) | jpeg[p + 3];
        if (l < 2 || p + 2 + l > jpeg.length) break;
        segLen = l;
      }
      final isExif = marker == 0xE1 &&
          p + 9 < jpeg.length &&
          jpeg[p + 4] == 0x45 && // 'E'
          jpeg[p + 5] == 0x78 && // 'x'
          jpeg[p + 6] == 0x69 && // 'i'
          jpeg[p + 7] == 0x66 && // 'f'
          jpeg[p + 8] == 0x00 &&
          jpeg[p + 9] == 0x00;
      if (isExif) {
        removed = true;
      } else {
        out.add(Uint8List.sublistView(jpeg, p, p + 2 + segLen));
      }
      p += 2 + segLen;
    }
    if (!removed) return jpeg;
    out.add(Uint8List.sublistView(jpeg, p));
    return out.toBytes();
  }

  static bool _has(String? s) => s != null && s.trim().isNotEmpty;
}
