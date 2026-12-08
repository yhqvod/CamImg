import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camimg/export/color_space.dart';
import 'package:camimg/export/export_encoder.dart';
import 'package:camimg/raw/tiff_writer.dart';
import 'package:flutter_test/flutter_test.dart';

/// ICC 嵌入的正确性。
///
/// 这类字节级的东西光靠「导出成功、能打开」是验不出来的：profile 写错位置、
/// chunk 长度算错，看图软件大多默默忽略，用户只会觉得「导出的图偏色」。
/// 所以这里逐字段验：CRC 用公开的校验值、iCCP 解压后必须等于原 profile、
/// TIFF 的 tag 34675 必须原样出现。
void main() {
  group('CRC32', () {
    test('与公开校验值一致（"123456789" → 0xCBF43926）', () {
      expect(IccEmbed.crc32(ascii.encode('123456789')), 0xCBF43926);
    });

    test('空数据为 0', () {
      expect(IccEmbed.crc32(const []), 0);
    });
  });

  group('PNG 的 iCCP', () {
    /// 一个结构合法的极简 PNG：签名 + IHDR + IEND（不含像素数据）。
    Uint8List minimalPng() {
      final out = BytesBuilder()
        ..add([137, 80, 78, 71, 13, 10, 26, 10]);
      // IHDR：宽 1、高 1、8 位、灰度
      final ihdrData = Uint8List(13);
      final ihdrView = ByteData.sublistView(ihdrData)
        ..setUint32(0, 1)
        ..setUint32(4, 1);
      ihdrView.setUint8(8, 8); // 位深
      ihdrView.setUint8(9, 0); // 灰度
      final type = ascii.encode('IHDR');
      final crcIn = Uint8List(type.length + ihdrData.length)
        ..setRange(0, 4, type)
        ..setRange(4, 4 + ihdrData.length, ihdrData);
      out
        ..add(_u32(ihdrData.length))
        ..add(type)
        ..add(ihdrData)
        ..add(_u32(IccEmbed.crc32(crcIn)));
      // IEND
      final iend = ascii.encode('IEND');
      out
        ..add(_u32(0))
        ..add(iend)
        ..add(_u32(IccEmbed.crc32(iend)));
      return out.toBytes();
    }

    test('插在 IHDR 之后，且能解压读回原 profile', () {
      final png = minimalPng();
      final icc = ColorProfile.buildIcc(ExportColorSpace.displayP3);
      final out = IccEmbed.png(png, icc, 'Display P3');

      // 签名不变
      expect(out.sublist(0, 8), png.sublist(0, 8));
      // IHDR 仍在原位
      expect(String.fromCharCodes(out.sublist(12, 16)), 'IHDR');
      // IHDR 之后紧跟 iCCP
      expect(String.fromCharCodes(out.sublist(33 + 4, 33 + 8)), 'iCCP');

      final len = ByteData.sublistView(out).getUint32(33);
      final body = out.sublist(33 + 8, 33 + 8 + len);

      // 名字 + NUL + 压缩方法 + deflate 数据
      final nul = body.indexOf(0);
      expect(utf8.decode(body.sublist(0, nul)), 'Display P3');
      expect(body[nul + 1], 0, reason: '压缩方法应为 0（deflate）');
      final restored = ZLibCodec().decode(body.sublist(nul + 2));
      expect(Uint8List.fromList(restored), icc);
    });

    test('chunk 的 CRC 自己是正确的', () {
      final png = minimalPng();
      final icc = ColorProfile.buildIcc(ExportColorSpace.adobeRgb);
      final out = IccEmbed.png(png, icc, 'Adobe RGB (1998)');
      final len = ByteData.sublistView(out).getUint32(33);
      final typeAndData = out.sublist(33 + 4, 33 + 8 + len);
      final crc = ByteData.sublistView(out).getUint32(33 + 8 + len);
      expect(crc, IccEmbed.crc32(typeAndData));
    });

    test('不是 PNG 就原样返回，不乱改别人的文件', () {
      final junk = Uint8List.fromList(List.filled(64, 7));
      final out = IccEmbed.png(
          junk, ColorProfile.buildIcc(ExportColorSpace.srgb), 'sRGB');
      expect(identical(out, junk) || out.sublist(0, 64).every((b) => b == 7),
          isTrue);
    });
  });

  group('TIFF 的 ICC 标签', () {
    test('tag 34675 原样写进文件，且 EXIF ColorSpace 按是否 sRGB 区分', () {
      final rgba = Uint8List(16 * 4); // 4×4 像素
      for (var i = 0; i < rgba.length; i++) {
        rgba[i] = i % 256;
      }
      final p3 = ColorProfile.buildIcc(ExportColorSpace.displayP3);

      final withIcc = TiffWriter.build(
        rgba: rgba,
        width: 4,
        height: 4,
        icc: p3,
        iccIsSrgb: false,
      );
      // profile 的字节必须连续出现在文件里
      expect(_indexOf(withIcc, p3), greaterThan(0), reason: 'ICC 数据缺失');
      // 而且必须挂在规范规定的 tag 号上：34675（0x8773）。
      // 只搜字节是不够的——曾经把它写到 0xC68F，文件照样能打开，
      // 但任何色彩管理软件都不会读，导出等于没加 profile。
      final byTag = _iccByTag(withIcc);
      expect(byTag, isNotNull, reason: 'IFD0 里没有 0x8773');
      expect(byTag, p3);

      // 非 sRGB 时 EXIF ColorSpace 应为 65535（未校准）
      expect(_exifColorSpace(withIcc), 0xFFFF);

      final srgbIcc = ColorProfile.buildIcc(ExportColorSpace.srgb);
      final srgb = TiffWriter.build(
        rgba: rgba,
        width: 4,
        height: 4,
        icc: srgbIcc,
        iccIsSrgb: true,
      );
      expect(_exifColorSpace(srgb), 1);
    });

    test('不传 ICC 时不写 tag，行为与以前一致', () {
      final rgba = Uint8List(16 * 4);
      final bytes = TiffWriter.build(rgba: rgba, width: 4, height: 4);
      expect(_exifColorSpace(bytes), 0xFFFF);
      expect(bytes.length, lessThan(4096));
    });
  });
}

Uint8List _u32(int v) {
  final b = Uint8List(4);
  ByteData.sublistView(b).setUint32(0, v, Endian.big);
  return b;
}

int _indexOf(List<int> haystack, List<int> needle) {
  outer:
  for (var i = 0; i + needle.length <= haystack.length; i++) {
    for (var j = 0; j < needle.length; j++) {
      if (haystack[i + j] != needle[j]) continue outer;
    }
    return i;
  }
  return -1;
}

/// 顺着 IFD0 的 0x8769 指针找到 Exif 子 IFD，读 0xA001。
int? _exifColorSpace(Uint8List tiff) {
  final d = ByteData.sublistView(tiff);
  final ifd0 = d.getUint32(4, Endian.little);
  int? exifIfd;
  final count = d.getUint16(ifd0, Endian.little);
  for (var i = 0; i < count; i++) {
    final base = ifd0 + 2 + i * 12;
    if (d.getUint16(base, Endian.little) == 0x8769) {
      exifIfd = d.getUint32(base + 8, Endian.little);
    }
  }
  if (exifIfd == null) return null;
  final n = d.getUint16(exifIfd, Endian.little);
  for (var i = 0; i < n; i++) {
    final base = exifIfd + 2 + i * 12;
    if (d.getUint16(base, Endian.little) == 0xA001) {
      return d.getUint16(base + 8, Endian.little);
    }
  }
  return null;
}

/// 按规范 tag 号（0x8773）从 IFD0 里取出 ICC 数据。
Uint8List? _iccByTag(Uint8List tiff) {
  final d = ByteData.sublistView(tiff);
  final ifd0 = d.getUint32(4, Endian.little);
  final count = d.getUint16(ifd0, Endian.little);
  for (var i = 0; i < count; i++) {
    final base = ifd0 + 2 + i * 12;
    if (d.getUint16(base, Endian.little) != 0x8773) continue;
    final n = d.getUint32(base + 4, Endian.little);
    final off = d.getUint32(base + 8, Endian.little);
    return Uint8List.sublistView(tiff, off, off + n);
  }
  return null;
}
