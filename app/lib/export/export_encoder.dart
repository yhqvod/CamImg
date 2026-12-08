import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../models/export_options.dart';
import '../raw/exif_writer.dart';
import '../raw/tiff_writer.dart';
import 'color_space.dart';

/// 编码结果。
class EncodedExport {
  const EncodedExport({required this.bytes, required this.icc});

  /// 交给原生层落盘的字节：PNG / TIFF 的完整文件，JPEG 用的是中间 PNG。
  final Uint8List bytes;

  /// 要嵌进文件的 ICC 配置文件。
  ///
  /// PNG 在 Dart 侧已经写进 iCCP chunk；JPEG 由原生层重新压缩，所以
  /// 这段字节要跟着传过去，由原生按 APP2 段插入。
  final Uint8List icc;
}

/// 导出编码器：单张与批量导出共用。
///
/// 以前这两条路径各写一遍「渲染 → 编码 → 落盘」，改一处忘一处很容易让
/// 批量导出和单张导出产出不一样的文件。现在只在这里决定「像素怎么转、
/// profile 怎么写」，调用方只管准备 [ui.Image] 和 EXIF。
class ExportEncoder {
  const ExportEncoder._();

  /// 把渲染好的图编码成目标格式。
  ///
  /// [meta] 只在 TIFF 时用到（EXIF 直接写进文件本体）。
  static Future<EncodedExport> encode(
    ui.Image image,
    ExportOptions options, {
    ExifMeta? meta,
  }) async {
    final space = options.colorSpace;
    final icc = ColorProfile.buildIcc(space);

    if (options.isTiff) {
      var raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (raw == null) throw StateError('像素读取失败');
      var pixels =
          raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
      if (options.needsColorConversion) {
        pixels = await ColorProfile.convertAsync(pixels, space);
      }
      // 分两段走：先把像素压成 strip，再丢掉对**整个 RGBA 缓冲**的引用。
      // 33MP 的 RGBA 是 132MB，它和最终文件同时驻留就是导出峰值内存的
      // 主要来源；拼文件那一步完全不需要原始像素。
      final strips = TiffWriter.compressStrips(
        rgba: pixels,
        width: image.width,
        height: image.height,
        bits: options.tiffBits,
      );
      raw = null; // ignore: unused_local_variable
      pixels = Uint8List(0);
      final tiff = TiffWriter.assemble(
        strips: strips,
        width: image.width,
        height: image.height,
        exif: meta,
        bits: options.tiffBits,
        icc: icc,
        iccIsSrgb: space.isSrgb,
      );
      return EncodedExport(bytes: tiff, icc: icc);
    }

    var png = options.needsColorConversion
        ? await _convertedPng(image, space)
        : await _pngOf(image);

    // PNG 自己就能带 profile，直接写 iCCP；JPEG 交给原生插 APP2。
    if (options.format == 'png') {
      png = IccEmbed.png(png, icc, space.profile.iccName);
    }
    return EncodedExport(bytes: png, icc: icc);
  }

  static Future<Uint8List> _pngOf(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('PNG 编码失败');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  /// 转色域后重新编码成 PNG：先把像素改掉，再让引擎按新像素出图。
  static Future<Uint8List> _convertedPng(
      ui.Image image, ExportColorSpace space) async {
    final raw = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (raw == null) throw StateError('像素读取失败');
    final src = raw.buffer.asUint8List(raw.offsetInBytes, raw.lengthInBytes);
    final converted = await ColorProfile.convertAsync(src, space);
    final rebuilt =
        await imageFromRgba(converted, image.width, image.height);
    try {
      return await _pngOf(rebuilt);
    } finally {
      rebuilt.dispose();
    }
  }

  /// 用原始 RGBA 字节造一张图（重新编码时用）。
  static Future<ui.Image> imageFromRgba(
      Uint8List rgba, int width, int height) async {
    final buffer = await ui.ImmutableBuffer.fromUint8List(rgba);
    final desc = ui.ImageDescriptor.raw(
      buffer,
      width: width,
      height: height,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final codec = await desc.instantiateCodec();
    try {
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec.dispose();
      desc.dispose();
    }
  }
}

/// PNG 的 iCCP chunk 写入。
class IccEmbed {
  const IccEmbed._();

  static const List<int> _signature = [137, 80, 78, 71, 13, 10, 26, 10];

  /// 在 IHDR 之后插入 iCCP chunk。
  ///
  /// 顺序有讲究：PNG 规范要求 iCCP 出现在 IDAT 之前，放 IHDR 紧跟的位置
  /// 是所有解析器都接受的做法。
  static Uint8List png(Uint8List pngBytes, Uint8List icc, String name) {
    if (pngBytes.length < 33) return pngBytes;
    for (var i = 0; i < 8; i++) {
      if (pngBytes[i] != _signature[i]) return pngBytes;
    }
    const insertAt = 33; // 8 签名 + 4 长度 + 4 类型 + 13 数据 + 4 CRC

    final compressed = ZLibCodec(level: 6).encode(icc);
    final body = BytesBuilder()
      ..add(latin1.encode(name))
      ..addByte(0) // profile 名结束
      ..addByte(0) // 压缩方法：0 = deflate
      ..add(compressed);
    final data = body.toBytes();

    final type = ascii.encode('iCCP');
    final crcInput = Uint8List(type.length + data.length)
      ..setRange(0, type.length, type)
      ..setRange(type.length, type.length + data.length, data);

    final chunk = BytesBuilder()
      ..add(_u32(data.length))
      ..add(type)
      ..add(data)
      ..add(_u32(crc32(crcInput)));

    return (BytesBuilder()
          ..add(Uint8List.sublistView(pngBytes, 0, insertAt))
          ..add(chunk.toBytes())
          ..add(Uint8List.sublistView(pngBytes, insertAt)))
        .toBytes();
  }

  static Uint8List _u32(int v) {
    final b = Uint8List(4);
    ByteData.sublistView(b).setUint32(0, v, Endian.big);
    return b;
  }

  static final List<int> _crcTable = List<int>.generate(256, (n) {
    var c = n;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? 0xEDB88320 ^ (c >>> 1) : c >>> 1;
    }
    return c;
  });

  static int crc32(List<int> data) {
    var c = 0xFFFFFFFF;
    for (final b in data) {
      c = _crcTable[(c ^ b) & 0xFF] ^ (c >>> 8);
    }
    return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }
}
