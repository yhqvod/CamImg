import 'dart:typed_data';

import 'package:camimg/raw/exif_reader.dart';
import 'package:camimg/raw/exif_writer.dart';
import 'package:flutter_test/flutter_test.dart';

/// 最小可解析的 JPEG 外壳：SOI + 一段 APP0(JFIF) + SOS 数据 + EOI。
/// 真机导出的 JPEG 就是这个结构，插入 APP1 后必须还能被 ExifReader 读回。
Uint8List _jpegShell() {
  return Uint8List.fromList([
    0xFF, 0xD8, // SOI
    0xFF, 0xE0, 0x00, 0x10, // APP0 长度 16
    0x4A, 0x46, 0x49, 0x46, 0x00, // "JFIF\0"
    0x01, 0x01, 0x00, 0x00, 0x01, 0x00, 0x01, 0x00, 0x00,
    0xFF, 0xDA, 0x00, 0x02, // SOS（长度故意最小）
    0x11, 0x22, 0x33, 0x44, // 假装是熵编码数据
    0xFF, 0xD9, // EOI
  ]);
}

ExifMeta _meta({int w = 4096, int h = 2731}) => ExifMeta(
      make: 'SONY',
      model: 'ILCE-7M5',
      lens: 'FE 24-70mm F2.8 GM II',
      dateTime: '2026:11:11 09:12:33',
      exposureTime: 1 / 250,
      fNumber: 2.8,
      focalLength: 50,
      exposureBias: -0.3,
      iso: 400,
      pixelWidth: w,
      pixelHeight: h,
    );

void main() {
  test('APP1 结构合法：FF E1 + 长度自洽 + Exif 标识', () {
    final app1 = ExifWriter.buildApp1(_meta())!;
    expect(app1[0], 0xFF);
    expect(app1[1], 0xE1);
    final declared = (app1[2] << 8) | app1[3];
    // 长度字段不含标记本身那 2 字节
    expect(declared, app1.length - 2);
    expect(app1.sublist(4, 10), [0x45, 0x78, 0x69, 0x66, 0x00, 0x00]);
    expect(String.fromCharCodes(app1.sublist(10, 12)), 'II'); // 小端
  });

  test('写进去的字段能被自己的读取器原样读回', () {
    final jpeg = ExifWriter.insertIntoJpeg(_jpegShell(), ExifWriter.buildApp1(_meta())!);
    final exif = ExifReader.parse(jpeg);

    expect(exif.make, 'SONY');
    expect(exif.model, 'ILCE-7M5');
    expect(exif.lens, 'FE 24-70mm F2.8 GM II');
    expect(exif.dateTimeOriginal, '2026:11:11 09:12:33');
    expect(exif.iso, 400);
    expect(exif.exposureTime, closeTo(1 / 250, 1e-6));
    expect(exif.fNumber, closeTo(2.8, 1e-6));
    expect(exif.focalLength, closeTo(50, 1e-6));
    // SRATIONAL 必须是负数，不能被当成无符号读成 4.2e9
    expect(exif.exposureBias, closeTo(-0.3, 1e-6));
    expect(exif.width, 4096);
    expect(exif.height, 2731);

    // 信息面板用的中文标签也要对得上
    expect(exif.fields['相机'], 'SONY ILCE-7M5');
    expect(exif.fields['快门'], '1/250 秒');
    expect(exif.fields['光圈'], 'f/2.8');
    expect(exif.fields['感光度'], 'ISO 400');
    expect(exif.fields['焦距'], '50 mm');
    expect(exif.fields['曝光补偿'], '-0.3 EV');
    expect(exif.fields['像素尺寸'], '4096 × 2731');
  });

  test('成品尺寸写的是输出尺寸，不是原图尺寸', () {
    final app1 = ExifWriter.buildApp1(_meta(w: 2048, h: 1365))!;
    final exif = ExifReader.parse(ExifWriter.insertIntoJpeg(_jpegShell(), app1));
    expect(exif.width, 2048);
    expect(exif.height, 1365);
    expect(exif.fields['像素尺寸'], '2048 × 1365');
  });

  test('重复插入不会留下两个 APP1（幂等）', () {
    final app1 = ExifWriter.buildApp1(_meta())!;
    final once = ExifWriter.insertIntoJpeg(_jpegShell(), app1);
    final twice = ExifWriter.insertIntoJpeg(once, app1);
    expect(twice.length, once.length);
    // 只应存在一处 "Exif\0\0"
    var count = 0;
    for (var i = 0; i + 5 < twice.length; i++) {
      if (twice[i] == 0x45 &&
          twice[i + 1] == 0x78 &&
          twice[i + 2] == 0x69 &&
          twice[i + 3] == 0x66 &&
          twice[i + 4] == 0x00) {
        count++;
      }
    }
    expect(count, 1);
    expect(ExifReader.parse(twice).iso, 400);
  });

  test('插在 SOI 之后、原有 APP0 之前，图像数据一字不改', () {
    final shell = _jpegShell();
    final app1 = ExifWriter.buildApp1(_meta())!;
    final out = ExifWriter.insertIntoJpeg(shell, app1);
    expect(out.sublist(0, 2 + app1.length), [0xFF, 0xD8, ...app1]);
    // SOI 之后剩下的部分应该和原文件（去掉 SOI）完全一致
    expect(out.sublist(2 + app1.length), shell.sublist(2));
  });

  test('Orientation 恒为 1：成品已转正，不能让看图软件再转一次', () {
    final app1 = ExifWriter.buildApp1(_meta())!;
    final exif = ExifReader.parse(ExifWriter.insertIntoJpeg(_jpegShell(), app1));
    // 读取器不暴露 Orientation，这里直接按 TIFF 布局查 tag 0x0112
    final tiff = app1.sublist(10);
    final bd = ByteData.sublistView(tiff);
    final ifd0 = bd.getUint32(4, Endian.little);
    final n = bd.getUint16(ifd0, Endian.little);
    int? orientation;
    for (var i = 0; i < n; i++) {
      final e = ifd0 + 2 + i * 12;
      if (bd.getUint16(e, Endian.little) == 0x0112) {
        orientation = bd.getUint16(e + 8, Endian.little);
      }
    }
    expect(orientation, 1);
    // 顺带确认整张图能正常读回，不是碰巧结构坏了
    expect(exif.fields['相机'], 'SONY ILCE-7M5');
  });

  test('没有拍摄参数时不写 APP1', () {
    expect(
      ExifWriter.buildApp1(const ExifMeta(pixelWidth: 100, pixelHeight: 100)),
      isNull,
    );
  });

  group('作者 / 版权（导出面板手填）', () {
    test('源图没有拍摄信息、只填了作者时仍要写 APP1', () {
      // 这是真机上出过的 bug：isEmpty 只看拍摄参数，导致「填了版权但
      // 导出文件里什么都没有」，还以为是面板没生效。
      const meta = ExifMeta(
        artist: 'Evan Yang',
        pixelWidth: 200,
        pixelHeight: 100,
      );
      expect(meta.isEmpty, isFalse);
      final app1 = ExifWriter.buildApp1(meta);
      expect(app1, isNotNull);
      final exif = ExifReader.parse(ExifWriter.insertIntoJpeg(_jpegShell(), app1!));
      expect(exif.artist, 'Evan Yang');
      expect(exif.copyright, isNull);
    });

    test('只填版权也能写进去', () {
      const meta = ExifMeta(
        copyright: 'Copyright 2026 Evan Yang',
        pixelWidth: 200,
        pixelHeight: 100,
      );
      final app1 = ExifWriter.buildApp1(meta)!;
      final exif = ExifReader.parse(ExifWriter.insertIntoJpeg(_jpegShell(), app1));
      expect(exif.copyright, 'Copyright 2026 Evan Yang');
      expect(exif.artist, isNull);
    });

    test('作者 / 版权与拍摄参数同时存在时都能读回', () {
      final meta = ExifMeta.fromExif(
        ExifData(make: 'SONY', model: 'ILCE-7M5', iso: 400),
        width: 100,
        height: 50,
        artist: 'Evan',
        copyright: '© 2026',
      );
      final exif = ExifReader.parse(
          ExifWriter.insertIntoJpeg(_jpegShell(), ExifWriter.buildApp1(meta)!));
      expect(exif.make, 'SONY');
      expect(exif.artist, 'Evan');
      expect(exif.copyright, '© 2026');
    });

    test('中文作者名按 UTF-8 写，读回不乱码', () {
      const meta = ExifMeta(
        artist: '杨弘',
        copyright: '© 2026 杨弘',
        pixelWidth: 10,
        pixelHeight: 10,
      );
      final exif = ExifReader.parse(
          ExifWriter.insertIntoJpeg(_jpegShell(), ExifWriter.buildApp1(meta)!));
      expect(exif.artist, '杨弘');
      expect(exif.copyright, '© 2026 杨弘');
    });
  });

  test('非 JPEG 输入原样返回', () {
    final png = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]);
    final app1 = ExifWriter.buildApp1(_meta())!;
    expect(ExifWriter.insertIntoJpeg(png, app1), png);
  });

  test('日期不是 EXIF 格式时归一化成 YYYY:MM:DD HH:MM:SS', () {
    final d = ExifData(dateTimeOriginal: '2026-11-11T09:12:33');
    final meta = ExifMeta.fromExif(d, width: 10, height: 10);
    expect(meta.dateTime, '2026:11:11 09:12:33');
    // 已经是 EXIF 格式就原样保留
    final d2 = ExifData(dateTimeOriginal: '2025:01:02 03:04:05');
    expect(
      ExifMeta.fromExif(d2, width: 10, height: 10).dateTime,
      '2025:01:02 03:04:05',
    );
  });
}
