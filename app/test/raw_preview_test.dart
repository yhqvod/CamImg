import 'dart:io';
import 'dart:typed_data';

import 'package:camimg/raw/raw_preview.dart';
import 'package:flutter_test/flutter_test.dart';

/// 各品牌 RAW 的内嵌预览提取。
///
/// 手上没有佳能/尼康/富士的真机样片，所以这里用**合成的容器**验证结构解析：
/// 按 TIFF 与 ISO BMFF 的字节布局拼出文件，里面塞一段结构合法的最小 JPEG
/// （只有段头，没有真实压缩数据——提取器只读头拿宽高，不解码像素）。
///
/// 这样能覆盖到的：IFD 的 JPEGInterchangeFormat、StripOffsets 多段合并、
/// 非 TIFF 容器的扫描兜底、缩略图与坏数据的过滤。覆盖不到的：各家真实
/// 文件里的怪癖（比如某些机型的私有 IFD 嵌套）。真机验证仍需要样片。
void main() {
  late Directory tmp;

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('rawpreview');
  });

  tearDown(() {
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  /// 结构合法但像素数据为空的最小 JPEG。
  ///
  /// 段顺序：SOI → APP1（填充）→ SOF0（宽高）→ SOS → 熵编码 → EOI。
  /// 熵编码区里刻意放 0xFF00 与 RST，验证扫描时不会把这些当成 EOI。
  /// [pad] 决定样本体积。扫描路径会滤掉 8 KB 以下的段（那多半是 EXIF
  /// 缩略图），所以默认撑到 9 KB 左右，跟真实 RAW 里的中预览一个数量级。
  Uint8List fakeJpeg(int width, int height, {int pad = 2200}) {
    final b = BytesBuilder();
    b.add([0xFF, 0xD8]); // SOI
    // APP1：长度 12 → 10 字节负载
    b.add([0xFF, 0xE1, 0x00, 0x0C, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]);
    // SOF0：长度 11，精度 8，高、宽，1 个分量
    b.add([
      0xFF, 0xC0, 0x00, 0x0B, 0x08,
      (height >> 8) & 0xFF, height & 0xFF,
      (width >> 8) & 0xFF, width & 0xFF,
      0x01, 0x01, 0x11, 0x00,
    ]);
    // SOS：长度 8
    b.add([0xFF, 0xDA, 0x00, 0x08, 0x01, 0x01, 0x00, 0x00, 0x3F, 0x00]);
    // 熵编码：填充里夹 0xFF00 与 RST2（都不能被当作 EOI）
    for (var i = 0; i < pad; i++) {
      b.add([0x10, 0xFF, 0x00, 0x20]);
    }
    b.add([0xFF, 0xD2]);
    b.add([0x30, 0x40]);
    b.add([0xFF, 0xD9]); // EOI
    return b.toBytes();
  }

  /// 极简 TIFF：头部 + 一个 IFD + 尾部追加的 JPEG。
  ///
  /// [entries] 是 (tag, value) 对，全部按 LONG 写。
  Uint8List fakeTiff(List<({int tag, int value})> entries, Uint8List payload) {
    final ifdOffset = 8;
    final ifdSize = 2 + entries.length * 12 + 4;
    final jpegOffset = ifdOffset + ifdSize;
    final data = Uint8List(jpegOffset + payload.length);
    final bd = ByteData.sublistView(data);
    data[0] = 0x49; // 'I'
    data[1] = 0x49;
    bd.setUint16(2, 42, Endian.little);
    bd.setUint32(4, ifdOffset, Endian.little);
    bd.setUint16(ifdOffset, entries.length, Endian.little);
    for (var i = 0; i < entries.length; i++) {
      final base = ifdOffset + 2 + i * 12;
      bd.setUint16(base, entries[i].tag, Endian.little);
      bd.setUint16(base + 2, 4, Endian.little); // LONG
      bd.setUint32(base + 4, 1, Endian.little);
      // strip 类的值要写成偏移，JPEG 类的也写成偏移，调用方自己算
      bd.setUint32(base + 8, entries[i].value, Endian.little);
    }
    bd.setUint32(ifdOffset + 2 + entries.length * 12, 0, Endian.little);
    data.setRange(jpegOffset, data.length, payload);
    return data;
  }

  File write(String name, Uint8List bytes) {
    final f = File('${tmp.path}/$name')..writeAsBytesSync(bytes);
    return f;
  }

  group('扩展名', () {
    test('八种 RAW 都认，大小写不敏感', () {
      for (final ext in RawPreview.extensions) {
        expect(RawPreview.hasExtension('X${ext.toUpperCase()}'), isTrue,
            reason: '$ext 应被识别');
      }
      expect(RawPreview.hasExtension('a.jpg'), isFalse);
      expect(RawPreview.hasExtension('noext'), isFalse);
    });
  });

  group('JPEG 头部解析', () {
    test('读出 SOF0 的宽高', () {
      final size = RawPreview.jpegSize(fakeJpeg(6000, 4000));
      expect(size?.width, 6000);
      expect(size?.height, 4000);
    });

    test('不是 JPEG 返回 null', () {
      expect(RawPreview.jpegSize(Uint8List.fromList([1, 2, 3, 4])), isNull);
    });

    test('熵编码里的 FFD9 之前有 FFD2 也不会被当成段边界', () {
      // 若能正确解析，说明扫描跳过了 RST。这里只验证不崩且能拿到尺寸。
      final size = RawPreview.jpegSize(fakeJpeg(1200, 800, pad: 20));
      expect(size?.width, 1200);
    });
  });

  group('TIFF IFD 路径', () {
    test('JPEGInterchangeFormat(0x0201/0x0202) 能定位到预览', () async {
      final jpeg = fakeJpeg(1024, 683);
      // 先算 IFD 大小：2 + 2*12 + 4 = 30，JPEG 从 38 开始
      final f = write(
        'a.nef',
        fakeTiff(
          [
            (tag: 0x0201, value: 38),
            (tag: 0x0202, value: jpeg.length),
          ],
          jpeg,
        ),
      );
      final list = await RawPreview.findPreviews(f);
      expect(list, hasLength(1));
      expect(list.first.width, 1024);
      expect(list.first.height, 683);
      expect(list.first.length, jpeg.length);
    });

    test('佳能那种 StripOffsets(0x0111/0x0117) 也能定位', () async {
      final jpeg = fakeJpeg(1500, 1000);
      final f = write(
        'b.cr2',
        fakeTiff(
          [
            (tag: 0x0111, value: 38),
            (tag: 0x0117, value: jpeg.length),
          ],
          jpeg,
        ),
      );
      final list = await RawPreview.findPreviews(f);
      expect(list, hasLength(1));
      expect(list.first.width, 1500);
    });

    test('全尺寸预览取最大的那张，缩略图取中间那张', () async {
      // 三张预览：160 / 1024 / 4000，按 TIFF 只登记第一张，
      // 另外两张靠扫描兜底补上（IFD 最大只有 160，触发兜底）。
      final small = fakeJpeg(160, 120, pad: 8);
      final mid = fakeJpeg(1024, 683);
      final big = fakeJpeg(4000, 2667, pad: 2400);
      final base = fakeTiff(
        [
          (tag: 0x0201, value: 38),
          (tag: 0x0202, value: small.length),
        ],
        small,
      );
      final f = write('c.arw', Uint8List.fromList([...base, ...mid, ...big]));

      final list = await RawPreview.findPreviews(f);
      expect(list.length, greaterThanOrEqualTo(3),
          reason: 'IFD 只登记了缩略图，其余两张应由扫描补上');
      expect(list.last.width, 4000);
      expect(list[list.length - 2].width, 1024);
    });
  });

  group('扫描兜底（非 TIFF 容器，例如 CR3）', () {
    test('ISO BMFF 头里的 JPEG 也能找到', () async {
      final jpeg = fakeJpeg(6000, 4000, pad: 2400);
      final head = <int>[
        0x00, 0x00, 0x00, 0x18, // box size
        0x66, 0x74, 0x79, 0x70, // 'ftyp'
        0x63, 0x72, 0x78, 0x20, // 'crx '
        0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0,
      ];
      final f = write(
        'd.cr3',
        Uint8List.fromList([...head, 0, 0, 0, 0, ...jpeg]),
      );
      final list = await RawPreview.findPreviews(f);
      expect(list, hasLength(1));
      expect(list.first.width, 6000);
      expect(list.first.height, 4000);
    });

    test('不含 JPEG 的文件返回空列表，不抛异常', () async {
      final f = write('e.rw2', Uint8List.fromList(List.filled(4096, 0x11)));
      expect(await RawPreview.findPreviews(f), isEmpty);
      expect(await RawPreview.extractFullSize(f), isNull);
    });

    test('文件不存在也不抛', () async {
      final f = File('${tmp.path}/missing.cr3');
      expect(await RawPreview.findPreviews(f), isEmpty);
    });
  });

  group('提取字节', () {
    test('extractFullSize 返回的字节能被解析出同样的宽高', () async {
      final jpeg = fakeJpeg(2400, 1600);
      final f = write(
        'f.dng',
        fakeTiff(
          [
            (tag: 0x0201, value: 38),
            (tag: 0x0202, value: jpeg.length),
          ],
          jpeg,
        ),
      );
      final bytes = await RawPreview.extractFullSize(f);
      expect(bytes, isNotNull);
      final size = RawPreview.jpegSize(bytes!);
      expect(size?.width, 2400);
    });
  });
}
