import 'dart:io';
import 'dart:typed_data';

import 'package:camimg/raw/exif_writer.dart';
import 'package:camimg/raw/tiff_writer.dart';
import 'package:flutter_test/flutter_test.dart';

/// 最小 TIFF 解析器：只够把测试产物读回来核对。
class _Tiff {
  final Uint8List bytes;
  final ByteData bd;

  _Tiff(this.bytes) : bd = bytes.buffer.asByteData(bytes.offsetInBytes, bytes.lengthInBytes);

  int get ifd0 => bd.getUint32(4, Endian.little);

  static const _typeSize = {1: 1, 2: 1, 3: 2, 4: 4, 5: 8, 10: 8};

  /// 读出一个 IFD 的全部条目：tag → 原始字节。
  Map<int, Uint8List> readIfd(int offset) {
    final n = bd.getUint16(offset, Endian.little);
    final out = <int, Uint8List>{};
    for (var i = 0; i < n; i++) {
      final p = offset + 2 + i * 12;
      final tag = bd.getUint16(p, Endian.little);
      final type = bd.getUint16(p + 2, Endian.little);
      final count = bd.getUint32(p + 4, Endian.little);
      final size = _typeSize[type]! * count;
      if (size <= 4) {
        out[tag] = Uint8List.fromList(
            bytes.sublist(p + 8, p + 8 + size));
      } else {
        final at = bd.getUint32(p + 8, Endian.little);
        out[tag] = Uint8List.fromList(bytes.sublist(at, at + size));
      }
    }
    return out;
  }

  List<int> longs(Uint8List data, int count) {
    final d = data.buffer.asByteData(data.offsetInBytes, data.lengthInBytes);
    return List<int>.generate(count, (i) => d.getUint32(i * 4, Endian.little));
  }

  List<int> shorts(Uint8List data, int count) {
    final d = data.buffer.asByteData(data.offsetInBytes, data.lengthInBytes);
    return List<int>.generate(count, (i) => d.getUint16(i * 2, Endian.little));
  }

  String ascii(Uint8List data) =>
      String.fromCharCodes(data.sublist(0, data.length - 1));
}

/// 造一张有颜色的测试图（RGB 三通道各不相同，方便验证通道顺序没串）。
Uint8List _image(int w, int h) {
  final data = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final o = (y * w + x) * 4;
      data[o] = (x * 7) % 256;
      data[o + 1] = (y * 11) % 256;
      data[o + 2] = (x + y) % 256;
      data[o + 3] = 255;
    }
  }
  return data;
}

void main() {
  test('TIFF 文件头合法：小端 + 魔数 42 + 指向 IFD0', () {
    final tiff = TiffWriter.build(
      rgba: _image(32, 16),
      width: 32,
      height: 16,
    );
    expect(tiff[0], 0x49); // 'I'
    expect(tiff[1], 0x49); // 'I'
    expect(tiff[2], 42);
    final bd = tiff.buffer.asByteData();
    expect(bd.getUint32(4, Endian.little), 8); // IFD0 在文件头之后
  });

  test('IFD0 里写对了尺寸 / 采样 / 压缩方式', () {
    final tiff = TiffWriter.build(rgba: _image(40, 20), width: 40, height: 20);
    final t = _Tiff(tiff);
    final ifd0 = t.readIfd(t.ifd0);

    expect(t.longs(ifd0[0x0100]!, 1)[0], 40); // ImageWidth
    expect(t.longs(ifd0[0x0101]!, 1)[0], 20); // ImageLength
    expect(t.shorts(ifd0[0x0102]!, 3), [8, 8, 8]); // BitsPerSample
    expect(t.shorts(ifd0[0x0103]!, 1)[0], 8); // Adobe Deflate
    expect(t.shorts(ifd0[0x0106]!, 1)[0], 2); // RGB
    expect(t.shorts(ifd0[0x0115]!, 1)[0], 3); // SamplesPerPixel
    expect(t.shorts(ifd0[0x011C]!, 1)[0], 1); // PlanarConfiguration = chunky
    expect(t.shorts(ifd0[0x0112]!, 1)[0], 1); // Orientation = 1
  });

  test('strip 偏移与长度自洽：解压后逐像素等于原始 RGB', () {
    const w = 70;
    const h = 300; // 高度跨过 stripRows(128)，逼出多条 strip
    final rgba = _image(w, h);
    final tiff = TiffWriter.build(rgba: rgba, width: w, height: h);
    final t = _Tiff(tiff);
    final ifd0 = t.readIfd(t.ifd0);

    final offsetList = t.longs(ifd0[0x0111]!, ifd0[0x0111]!.length ~/ 4);
    final countList = t.longs(ifd0[0x0117]!, ifd0[0x0117]!.length ~/ 4);
    expect(offsetList.length, countList.length);
    expect(offsetList.length, greaterThan(1)); // 确实切成了多条 strip

    // 偏移必须严格递增且不重叠
    for (var i = 1; i < offsetList.length; i++) {
      expect(offsetList[i],
          greaterThanOrEqualTo(offsetList[i - 1] + countList[i - 1]));
    }

    // 最后一条 strip 的末尾必须正好是文件尾（偏移回填没写歪）
    expect(offsetList.last + countList.last, tiff.length);

    // 逐 strip 解压，与原始像素逐字节比对
    final rowsPerStrip = t.longs(ifd0[0x0116]!, 1)[0];
    var y0 = 0;
    for (var s = 0; s < offsetList.length; s++) {
      final chunk = tiff.sublist(offsetList[s], offsetList[s] + countList[s]);
      final raw = ZLibDecoder().convert(chunk);
      final rows = (s == offsetList.length - 1) ? h - y0 : rowsPerStrip;
      expect(raw.length, rows * w * 3);
      for (var y = 0; y < rows; y++) {
        for (var x = 0; x < w; x++) {
          final src = ((y0 + y) * w + x) * 4;
          final dst = (y * w + x) * 3;
          expect(raw[dst], rgba[src], reason: 'R 通道 @($x,$y)');
          expect(raw[dst + 1], rgba[src + 1], reason: 'G 通道 @($x,$y)');
          expect(raw[dst + 2], rgba[src + 2], reason: 'B 通道 @($x,$y)');
        }
      }
      y0 += rows;
    }
    expect(y0, h);
  });

  test('EXIF 写进文件本体：IFD0 的指针指向 Exif 子 IFD', () {
    final meta = ExifMeta(
      make: 'SONY',
      model: 'ILCE-7M5',
      lens: 'FE 24-70mm F2.8 GM II',
      dateTime: '2026:11:12 10:20:30',
      exposureTime: 1 / 250,
      fNumber: 2.8,
      focalLength: 50,
      iso: 400,
      pixelWidth: 40,
      pixelHeight: 20,
    );
    final tiff = TiffWriter.build(
      rgba: _image(40, 20),
      width: 40,
      height: 20,
      exif: meta,
    );
    final t = _Tiff(tiff);
    final ifd0 = t.readIfd(t.ifd0);

    expect(t.ascii(ifd0[0x010F]!), 'SONY');
    expect(t.ascii(ifd0[0x0110]!), 'ILCE-7M5');
    expect(t.ascii(ifd0[0x0132]!), '2026:11:12 10:20:30');

    final exifOffset = t.longs(ifd0[0x8769]!, 1)[0];
    expect(exifOffset, greaterThan(0));
    final exif = t.readIfd(exifOffset);
    expect(t.shorts(exif[0x8827]!, 1)[0], 400); // ISO
    expect(t.longs(exif[0xA002]!, 1)[0], 40); // PixelXDimension
    expect(t.longs(exif[0xA003]!, 1)[0], 20); // PixelYDimension
    expect(t.ascii(exif[0xA434]!), 'FE 24-70mm F2.8 GM II');
  });

  test('像素数据长度不对时直接报错，不写半截文件', () {
    expect(
      () => TiffWriter.build(rgba: _image(10, 10), width: 20, height: 20),
      throwsArgumentError,
    );
  });

  test('16 位：BitsPerSample 写 16，像素按 ×257 展开且小端', () {
    const w = 8;
    const h = 4;
    final rgba = _image(w, h);
    final tiff = TiffWriter.build(
      rgba: rgba,
      width: w,
      height: h,
      bits: 16,
    );
    final t = _Tiff(tiff);
    final ifd0 = t.readIfd(t.ifd0);

    expect(t.shorts(ifd0[0x0102]!, 3), [16, 16, 16]);

    final off = t.longs(ifd0[0x0111]!, ifd0[0x0111]!.length ~/ 4).first;
    final cnt = t.longs(ifd0[0x0117]!, ifd0[0x0117]!.length ~/ 4).first;
    final raw = ZLibDecoder().convert(tiff.sublist(off, off + cnt));
    expect(raw.length, w * h * 3 * 2); // 每样本 2 字节

    // 取 (1,1)：R = 7、G = 11、B = 2
    // 7×257 = 1799 = 0x0707，小端两字节正好都是 07，改字节序就会对不上。
    final dst = (1 * w + 1) * 3 * 2;
    expect(raw[dst], 7);
    expect(raw[dst + 1], 7, reason: '高字节在前说明字节序写反了');
    expect(raw[dst + 2], 11);
    expect(raw[dst + 3], 11);
    expect(raw[dst + 4], 2);
    expect(raw[dst + 5], 2);
  });

  test('16 位与 8 位只是刻度不同：/257 之后逐像素还原', () {
    const w = 9;
    const h = 5;
    final rgba = _image(w, h);
    final t8 = _Tiff(TiffWriter.build(rgba: rgba, width: w, height: h));
    final t16 = _Tiff(TiffWriter.build(
        rgba: rgba, width: w, height: h, bits: 16));

    Uint8List strip8(_Tiff t) {
      final ifd = t.readIfd(t.ifd0);
      final off = t.longs(ifd[0x0111]!, ifd[0x0111]!.length ~/ 4).first;
      final cnt = t.longs(ifd[0x0117]!, ifd[0x0117]!.length ~/ 4).first;
      return Uint8List.fromList(
          ZLibDecoder().convert(t.bytes.sublist(off, off + cnt)));
    }

    final a = strip8(t8);
    final b = strip8(t16);
    expect(b.length, a.length * 2);
    for (var i = 0; i < a.length; i++) {
      final v = b[i * 2] | (b[i * 2 + 1] << 8);
      expect(v ~/ 257, a[i], reason: '第 $i 个样本');
      expect(v % 257, 0, reason: '第 $i 个样本不是精确刻度');
    }
  });

  test('位深只接受 8 / 16', () {
    expect(
      () => TiffWriter.build(
          rgba: _image(4, 4), width: 4, height: 4, bits: 12),
      throwsArgumentError,
    );
  });
}
