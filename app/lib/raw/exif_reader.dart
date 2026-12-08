import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

/// 从 JPEG / TIFF（含 ARW）中读取常用拍摄参数，用于「信息」面板。
///
/// [fields] 是给人看的中文标签；其余字段是**原始值**，不做本地化，
/// 供 [ExifWriter] 在导出时原样写回成品（见 `lib/raw/exif_writer.dart`）。
class ExifData {
  final Map<String, String> fields;
  final int? width;
  final int? height;

  final String? make;
  final String? model;
  final String? lens;
  final String? dateTimeOriginal;
  final String? software;

  /// 源图自带的作者 / 版权。导出时若用户没在面板里另填，就沿用这两个值。
  final String? artist;
  final String? copyright;

  final double? exposureTime;
  final double? fNumber;
  final double? focalLength;

  /// 135 画幅等效焦距（EXIF 0xA405）。手机和截幅机的真实焦距只有几毫米，
  /// 拿它判断「广角还是长焦」会差出两档，畸变估算必须用这个。
  final int? focal35;

  final double? exposureBias;
  final int? iso;

  const ExifData({
    this.fields = const {},
    this.width,
    this.height,
    this.make,
    this.model,
    this.lens,
    this.dateTimeOriginal,
    this.software,
    this.artist,
    this.copyright,
    this.exposureTime,
    this.fNumber,
    this.focalLength,
    this.focal35,
    this.exposureBias,
    this.iso,
  });

  bool get isEmpty => fields.isEmpty && width == null;

  /// 有没有值得写进成品的拍摄参数。
  bool get hasShootingInfo =>
      (make ?? model ?? lens ?? dateTimeOriginal) != null;
}

class _Entry {
  final int type;
  final int count;
  final int offset;
  const _Entry(this.type, this.count, this.offset);
}

class _Tiff {
  final Uint8List bytes;
  final int base;
  final bool little;
  late final ByteData bd;

  _Tiff(this.bytes, this.base, this.little) {
    bd = ByteData.sublistView(bytes);
  }

  int get length => bytes.length;

  int u16(int p) => bd.getUint16(p, little ? Endian.little : Endian.big);
  int u32(int p) => bd.getUint32(p, little ? Endian.little : Endian.big);
  int i32(int p) => bd.getInt32(p, little ? Endian.little : Endian.big);

  void parseIfd(int abs, Map<int, _Entry> out) {
    if (abs < 0 || abs + 2 > length) return;
    final n = u16(abs);
    if (n > 256) return;
    for (var i = 0; i < n; i++) {
      final e = abs + 2 + i * 12;
      if (e + 12 > length) break;
      final tag = u16(e);
      final type = u16(e + 2);
      final count = u32(e + 4);
      const sizes = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 7: 1, 9: 4, 10: 8};
      final size = (sizes[type] ?? 1) * count;
      if (size <= 0 || size > 1 << 20) continue;
      final valueOffset = size <= 4 ? e + 8 : base + u32(e + 8);
      if (valueOffset < 0 || valueOffset + size > length) continue;
      out[tag] = _Entry(type, count, valueOffset);
    }
  }

  String? ascii(_Entry? e) {
    if (e == null || e.type != 2) return null;
    final len = math.min(e.count, 256);
    final codes = <int>[];
    for (var i = 0; i < len; i++) {
      final c = bytes[e.offset + i];
      if (c == 0) break;
      codes.add(c);
    }
    // UTF-8 解码：纯 ASCII 内容（相机 / 镜头）结果不变，中文作者 / 版权
    // 才不会读成乱码。allowMalformed 兜住个别软件写坏的字节。
    return utf8.decode(codes, allowMalformed: true).trim();
  }

  int? number(_Entry? e) {
    if (e == null) return null;
    if (e.type == 3) return u16(e.offset);
    if (e.type == 4) return u32(e.offset);
    if (e.type == 1) return bytes[e.offset];
    return null;
  }

  double? rational(_Entry? e) {
    if (e == null || (e.type != 5 && e.type != 10)) return null;
    // type 10 是 SRATIONAL（带符号），曝光补偿经常是负值。
    // 按无符号读会把 -0.3 EV 变成 4.2e9 EV。
    final signed = e.type == 10;
    final n = signed ? i32(e.offset) : u32(e.offset);
    final den = signed ? i32(e.offset + 4) : u32(e.offset + 4);
    if (den == 0) return null;
    return n / den;
  }
}

class ExifReader {
  /// 只读文件头部（最多 512KB），避免把几十 MB 的 RAW 全部载入。
  static Future<ExifData> read(String path) async {
    try {
      final file = File(path);
      final length = await file.length();
      final take = math.min(length, 512 * 1024);
      final bytes = Uint8List(take);
      final raf = await file.open();
      await raf.readInto(bytes);
      await raf.close();
      return parse(bytes);
    } catch (_) {
      return const ExifData();
    }
  }

  static ExifData parse(Uint8List bytes) {
    if (bytes.length < 16) return const ExifData();
    int tiffStart = -1;
    int? jpegWidth, jpegHeight;

    final isTiff = (bytes[0] == 0x49 && bytes[1] == 0x49) ||
        (bytes[0] == 0x4D && bytes[1] == 0x4D);
    if (isTiff) {
      tiffStart = 0;
    } else if (bytes[0] == 0xFF && bytes[1] == 0xD8) {
      var p = 2;
      while (p + 4 < bytes.length) {
        if (bytes[p] != 0xFF) {
          p++;
          continue;
        }
        while (p < bytes.length && bytes[p] == 0xFF) {
          p++;
        }
        if (p >= bytes.length) break;
        final marker = bytes[p];
        if (marker == 0xD9 || marker == 0xDA) break;
        if (p + 2 >= bytes.length) break;
        final segLen = (bytes[p + 1] << 8) | bytes[p + 2];
        if (segLen < 2 || p + 2 + segLen > bytes.length) break;
        if ((marker == 0xC0 || marker == 0xC1 || marker == 0xC2) &&
            p + 8 < bytes.length) {
          jpegHeight = (bytes[p + 4] << 8) | bytes[p + 5];
          jpegWidth = (bytes[p + 6] << 8) | bytes[p + 7];
        }
        // APP1 结构：FF E1 [2 字节长度] "Exif\0\0" [TIFF 头]
        // p 指向 marker，长度占 p+1/p+2，payload 从 p+3 开始。
        if (marker == 0xE1 && p + 9 < bytes.length) {
          const exif = [0x45, 0x78, 0x69, 0x66, 0x00, 0x00];
          var match = true;
          for (var i = 0; i < exif.length; i++) {
            if (bytes[p + 3 + i] != exif[i]) {
              match = false;
              break;
            }
          }
          if (match) {
            tiffStart = p + 9;
            break;
          }
        }
        p += 1 + segLen;
      }
    }
    if (tiffStart < 0) {
      return ExifData(width: jpegWidth, height: jpegHeight);
    }

    try {
      final little = bytes[tiffStart] == 0x49;
      final t = _Tiff(bytes, tiffStart, little);
      final ifd0 = <int, _Entry>{};
      t.parseIfd(tiffStart + t.u32(tiffStart + 4), ifd0);

      final exif = <int, _Entry>{};
      final pointer = ifd0[0x8769];
      if (pointer != null) {
        t.parseIfd(tiffStart + t.u32(pointer.offset), exif);
      }

      final fields = <String, String>{};
      void put(String key, String? value) {
        if (value != null && value.trim().isNotEmpty) fields[key] = value.trim();
      }

      final make = t.ascii(ifd0[0x010F]);
      final model = t.ascii(ifd0[0x0110]);
      final lens = t.ascii(exif[0xA434]);
      final dateTimeOriginal =
          t.ascii(exif[0x9003]) ?? t.ascii(ifd0[0x0132]);
      final software = t.ascii(ifd0[0x0131]);
      final artist = t.ascii(ifd0[0x013B]);
      final copyright = t.ascii(ifd0[0x8298]);
      put('相机', [make, model].where((s) => s != null && s.isNotEmpty).join(' '));
      put('镜头', lens);
      put('拍摄时间', dateTimeOriginal);
      put('软件', software);
      put('作者', artist);
      put('版权', copyright);

      final exp = t.rational(exif[0x829A]);
      if (exp != null && exp > 0) {
        put('快门', exp >= 1
            ? '${exp.toStringAsFixed(1)} 秒'
            : '1/${(1 / exp).round()} 秒');
      }
      final fnum = t.rational(exif[0x829D]);
      if (fnum != null && fnum > 0) put('光圈', 'f/${fnum.toStringAsFixed(1)}');
      final iso = t.number(exif[0x8827]);
      if (iso != null) put('感光度', 'ISO $iso');
      final focal = t.rational(exif[0x920A]);
      if (focal != null && focal > 0) {
        put('焦距', '${focal.toStringAsFixed(0)} mm');
      }
      final focal35 = t.number(exif[0xA405]);
      if (focal35 != null && focal35 > 0 && focal35 != focal?.round()) {
        put('等效焦距', '$focal35 mm');
      }
      final exposureBias = t.rational(exif[0x9204]);
      if (exposureBias != null && exposureBias.abs() > 0.01) {
        put('曝光补偿', '${exposureBias > 0 ? "+" : ""}${exposureBias.toStringAsFixed(1)} EV');
      }

      final width = t.number(exif[0xA002]) ??
          t.number(ifd0[0x0100]) ??
          jpegWidth;
      final height = t.number(exif[0xA003]) ??
          t.number(ifd0[0x0101]) ??
          jpegHeight;
      if (width != null && height != null) {
        put('像素尺寸', '$width × $height');
      }
      return ExifData(
        fields: fields,
        width: width,
        height: height,
        make: make,
        model: model,
        lens: lens,
        dateTimeOriginal: dateTimeOriginal,
        software: software,
        artist: artist,
        copyright: copyright,
        exposureTime: exp,
        fNumber: fnum,
        focalLength: focal,
        focal35: focal35,
        exposureBias: exposureBias,
        iso: iso,
      );
    } catch (_) {
      return ExifData(width: jpegWidth, height: jpegHeight);
    }
  }
}
