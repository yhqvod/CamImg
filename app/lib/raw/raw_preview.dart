import 'dart:io';
import 'dart:typed_data';

/// 一段内嵌预览：位置、长度与像素尺寸。
class RawPreviewSlice {
  const RawPreviewSlice({
    required this.offset,
    required this.length,
    required this.width,
    required this.height,
  });

  final int offset;
  final int length;
  final int width;
  final int height;

  @override
  String toString() => 'RawPreviewSlice($offset+$length, ${width}x$height)';
}

/// 各品牌 RAW 的内嵌 JPEG 预览提取器。
///
/// 为什么不再只认索尼：以前这里叫 `ArwPreviewExtractor`，只解析 ARW 的 TIFF
/// IFD。但接收页的白名单里本来就有 CR2/CR3/NEF/DNG/RAF/ORF/RW2——文件能传
/// 进来，照片库却扫不到，用户看到的是「传丢了」。这些格式里绝大多数仍是
/// TIFF 结构，剩下 CR3 是 ISO BMFF 容器，所以这里做两级：
///
/// 1. **TIFF IFD**：找 `JPEGInterchangeFormat`(0x0201) 与长度(0x0202)；
///    佳能、松下这类把预览放在 `StripOffsets`(0x0111)/`StripByteCounts`(0x0117)，
///    多段连续时合并成一段。
/// 2. **扫描兜底**：从文件里找 `FF D8 FF` 起点，按 JPEG 段结构一路走到 EOI，
///    再解析 SOF 拿宽高过滤掉缩略图与坏数据。CR3（非 TIFF）靠这条。
///
/// 全程用 `RandomAccessFile` 定点读，绝不把 40+ MB 的 RAW 整个读进内存。
class RawPreview {
  /// 支持的扩展名。与接收页白名单保持一致。
  static const List<String> extensions = [
    '.arw',
    '.cr2',
    '.cr3',
    '.nef',
    '.dng',
    '.raf',
    '.orf',
    '.rw2',
  ];

  static bool hasExtension(String path) {
    final dot = path.toLowerCase().lastIndexOf('.');
    if (dot < 0) return false;
    return extensions.contains(path.toLowerCase().substring(dot));
  }

  static const int _tagStripOffsets = 0x0111;
  static const int _tagStripByteCounts = 0x0117;
  static const int _tagJpegOffset = 0x0201;
  static const int _tagJpegLength = 0x0202;

  /// 小于这个尺寸的候选当缩略图/坏数据，不参与「全尺寸预览」评选。
  static const int _minPreviewSide = 96;

  /// 查找所有内嵌预览，按像素宽度升序返回。
  static Future<List<RawPreviewSlice>> findPreviews(File file) async {
    if (!await file.exists()) return const [];
    final raw = <({int offset, int length})>[];
    raw.addAll(await _viaIfd(file));

    // IFD 里只找到小图（或压根不是 TIFF，例如 CR3）时再扫一遍。
    var needScan = raw.isEmpty;
    if (!needScan) {
      final biggest = await _largestSide(file, raw);
      // 小于 1200 宽基本不可能是全尺寸预览：宁可多扫一次也不要给用户一张糊图。
      needScan = biggest < 1200;
    }
    if (needScan) {
      for (final c in await _viaScan(file)) {
        if (!raw.any((r) => r.offset == c.offset)) raw.add(c);
      }
    }

    final out = <RawPreviewSlice>[];
    for (final c in raw) {
      if (c.length <= 0) continue;
      final size = await _sizeOfSlice(file, c.offset, c.length);
      if (size == null) continue;
      if (size.width < _minPreviewSide || size.height < _minPreviewSide) continue;
      out.add(RawPreviewSlice(
        offset: c.offset,
        length: c.length,
        width: size.width,
        height: size.height,
      ));
    }
    out.sort((a, b) => a.width.compareTo(b.width));
    return out;
  }

  /// 中等预览（网格缩略图用）：取「倒数第二小」，只有一张时就用它。
  ///
  /// 沿用 ARW 时代的选法：ARW 有 160/1024/全尺寸三张，网格用 1024 那张，
  /// 比 160 清楚、比全尺寸快得多。单张预览的机型（NEF/DNG 常见）就只有它。
  static Future<Uint8List?> extractThumbnail(File file) async {
    final list = await findPreviews(file);
    if (list.isEmpty) return null;
    final pick = list.length >= 2 ? list[list.length - 2] : list.first;
    return readBytes(file, pick.offset, pick.length);
  }

  /// 全尺寸预览（大图查看 / 导出的源）。
  static Future<Uint8List?> extractFullSize(File file) async {
    final list = await findPreviews(file);
    if (list.isEmpty) return null;
    final pick = list.last;
    return readBytes(file, pick.offset, pick.length);
  }

  static Future<Uint8List> readBytes(File file, int offset, int length) async {
    final raf = await file.open();
    try {
      await raf.setPosition(offset);
      return await raf.read(length);
    } finally {
      await raf.close();
    }
  }

  // ---------------------------------------------------------------- IFD 路径

  static Future<List<({int offset, int length})>> _viaIfd(File file) async {
    final out = <({int offset, int length})>[];
    final raf = await file.open();
    try {
      final total = await raf.length();
      if (total < 8) return out;
      final head = await raf.read(8);
      final endian = head[0] == 0x49 /* 'I' */ ? Endian.little : Endian.big;
      final hd = ByteData.sublistView(head);
      if (hd.getUint16(2, endian) != 42) return out; // 不是 TIFF（CR3 走扫描）

      var ifd = hd.getUint32(4, endian);
      final visited = <int>{};
      var guard = 0;
      while (ifd >= 8 && ifd + 2 <= total && visited.add(ifd) && guard++ < 64) {
        await raf.setPosition(ifd);
        final cb = await raf.read(2);
        if (cb.length < 2) break;
        final count = ByteData.sublistView(cb).getUint16(0, endian);
        if (count == 0 || count > 2048) break;
        final eb = await raf.read(count * 12);
        if (eb.length < count * 12) break;
        final e = ByteData.sublistView(eb);

        int? jOff, jLen;
        int? soVal, soType, soCount;
        int? scVal, scType, scCount;
        for (var i = 0; i < count; i++) {
          final tag = e.getUint16(i * 12, endian);
          final type = e.getUint16(i * 12 + 2, endian);
          final n = e.getUint32(i * 12 + 4, endian);
          final val = e.getUint32(i * 12 + 8, endian);
          if (tag == _tagJpegOffset) {
            jOff = val;
          } else if (tag == _tagJpegLength) {
            jLen = val;
          } else if (tag == _tagStripOffsets) {
            soVal = val;
            soType = type;
            soCount = n;
          } else if (tag == _tagStripByteCounts) {
            scVal = val;
            scType = type;
            scCount = n;
          }
        }

        if (jOff != null && jLen != null && jLen > 0) {
          out.add((offset: jOff, length: jLen));
        } else if (soVal != null && scVal != null && soType != null) {
          final offs = await _readArray(raf, total, endian, soType, soCount ?? 1, soVal);
          final cnts = await _readArray(
              raf, total, endian, scType ?? 4, scCount ?? 1, scVal);
          if (offs.isNotEmpty && cnts.length == offs.length) {
            // 多段 strip 通常首尾相接，合并成一段正好就是完整的 JPEG。
            final sum = cnts.fold<int>(0, (a, b) => a + b);
            if (sum > 0) out.add((offset: offs.first, length: sum));
          }
        }

        final nb = await raf.read(4);
        if (nb.length < 4) break;
        ifd = ByteData.sublistView(nb).getUint32(0, endian);
      }
    } finally {
      await raf.close();
    }
    return out;
  }

  /// 读 TIFF 的 SHORT/LONG 数组。值不超过 4 字节时内联在 value 字段里。
  static Future<List<int>> _readArray(RandomAccessFile raf, int total,
      Endian endian, int type, int count, int valueOrOffset) async {
    final unit = type == 3 ? 2 : 4;
    final bytes = unit * count;
    if (bytes <= 0 || count > 65536) return const [];

    Uint8List buf;
    if (bytes <= 4) {
      final inline = Uint8List(4);
      ByteData.sublistView(inline).setUint32(0, valueOrOffset, endian);
      buf = inline;
    } else {
      if (valueOrOffset + bytes > total) return const [];
      final pos = await raf.position();
      await raf.setPosition(valueOrOffset);
      buf = await raf.read(bytes);
      await raf.setPosition(pos);
      if (buf.length < bytes) return const [];
    }
    final bd = ByteData.sublistView(buf);
    return [
      for (var i = 0; i < count; i++)
        unit == 2 ? bd.getUint16(i * 2, endian) : bd.getUint32(i * 4, endian),
    ];
  }

  static Future<int> _largestSide(
      File file, List<({int offset, int length})> cands) async {
    var best = 0;
    for (final c in cands) {
      final s = await _sizeOfSlice(file, c.offset, c.length);
      if (s == null) continue;
      if (s.width > best) best = s.width;
    }
    return best;
  }

  static Future<({int width, int height})?> _sizeOfSlice(
      File file, int offset, int length) async {
    final raf = await file.open();
    try {
      final total = await raf.length();
      if (offset <= 0 || offset + 4 > total) return null;
      await raf.setPosition(offset);
      final head = await raf.read(length < 262144 ? length : 262144);
      if (head.length < 4) return null;
      return jpegSize(head);
    } finally {
      await raf.close();
    }
  }

  // ---------------------------------------------------------------- 扫描路径

  static Future<List<({int offset, int length})>> _viaScan(File file) async {
    final out = <({int offset, int length})>[];
    final raf = await file.open();
    try {
      final total = await raf.length();
      const chunk = 4 << 20;
      final starts = <int>[];
      var pos = 0;
      var carry = Uint8List(0);
      while (pos < total && starts.length < 40) {
        await raf.setPosition(pos);
        final head = await raf.read(chunk);
        if (head.isEmpty) break;
        final data = carry.isEmpty
            ? head
            : Uint8List(carry.length + head.length)
              ..setRange(0, carry.length, carry)
              ..setRange(carry.length, carry.length + head.length, head);
        final base = pos - carry.length;
        for (var i = 0; i + 2 < data.length; i++) {
          if (data[i] == 0xFF && data[i + 1] == 0xD8 && data[i + 2] == 0xFF) {
            final abs = base + i;
            if (!starts.contains(abs)) starts.add(abs);
            if (starts.length >= 40) break;
          }
        }
        carry = data.sublist(data.length >= 2 ? data.length - 2 : 0);
        pos += head.length;
      }

      for (final s in starts) {
        final len = await _jpegLength(raf, s, total);
        if (len != null && len > 8192) out.add((offset: s, length: len));
      }
    } finally {
      await raf.close();
    }
    return out;
  }

  /// 从 [start] 处的 SOI 一路按段走到 EOI，返回总字节数。
  ///
  /// 不能简单「找第一个 FFD9」：APP1 里可能嵌着 EXIF 缩略图，它自带一个
  /// EOI，会在缩略图处就截断。所以按 marker 结构走，遇到 SOS 之后才进入
  /// 熵编码数据（那里 0xFF 只会被填充成 0xFF00，或后跟 RST 标记）。
  static Future<int?> _jpegLength(RandomAccessFile raf, int start, int total) async {
    if (start + 4 > total) return null;
    final soi = await _u16(raf, start, total);
    if (soi != 0xFFD8) return null;
    var p = start + 2;
    var guard = 0;
    while (p + 2 <= total && guard++ < 4096) {
      final word = await _u16(raf, p, total);
      if (word == null) return null;
      if ((word >> 8) != 0xFF) return null; // 段边界错乱
      final marker = word & 0xFF;
      if (marker == 0xFF) {
        p += 1;
        continue;
      }
      if (marker == 0xD9) return p + 2 - start; // EOI
      // 无长度字段的标记
      if (marker == 0xD8 || marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        p += 2;
        continue;
      }
      final len = await _u16(raf, p + 2, total);
      if (len == null || len < 2) return null;
      if (marker == 0xDA) {
        // SOS 之后是熵编码数据，扫到下一个真正的标记。
        final next = await _scanToNextMarker(raf, p + 2 + len, total);
        if (next == null) return null;
        p = next;
        continue;
      }
      p += 2 + len;
    }
    return null;
  }

  static Future<int?> _scanToNextMarker(
      RandomAccessFile raf, int from, int total) async {
    const block = 64 << 10;
    var pos = from;
    while (pos + 1 < total) {
      await raf.setPosition(pos);
      final buf = await raf.read(block);
      if (buf.length < 2) return null;
      for (var i = 0; i + 1 < buf.length; i++) {
        if (buf[i] != 0xFF) continue;
        final m = buf[i + 1];
        if (m == 0x00 || m == 0xFF || (m >= 0xD0 && m <= 0xD7)) continue;
        return pos + i;
      }
      // 回退一个字节，避免恰好断在 FF | xx 之间。
      pos += buf.length - 1;
    }
    return null;
  }

  static Future<int?> _u16(RandomAccessFile raf, int off, int total) async {
    if (off < 0 || off + 2 > total) return null;
    await raf.setPosition(off);
    final b = await raf.read(2);
    if (b.length < 2) return null;
    return (b[0] << 8) | b[1];
  }

  // ---------------------------------------------------------------- 纯函数

  /// 从 JPEG 头部读宽高（SOF0/1/2…）。给测试与上层校验用。
  static ({int width, int height})? jpegSize(Uint8List bytes) {
    if (bytes.length < 4 || bytes[0] != 0xFF || bytes[1] != 0xD8) return null;
    var i = 2;
    var guard = 0;
    while (i + 9 < bytes.length && guard++ < 4096) {
      if (bytes[i] != 0xFF) return null;
      final m = bytes[i + 1];
      if (m == 0xFF) {
        i++;
        continue;
      }
      if (m == 0xD8 || m == 0xD9 || (m >= 0xD0 && m <= 0xD7)) {
        i += 2;
        continue;
      }
      final len = (bytes[i + 2] << 8) | bytes[i + 3];
      if (len < 2) return null;
      final isSof = m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC;
      if (isSof) {
        if (i + 9 >= bytes.length) return null;
        final h = (bytes[i + 5] << 8) | bytes[i + 6];
        final w = (bytes[i + 7] << 8) | bytes[i + 8];
        if (w <= 0 || h <= 0) return null;
        return (width: w, height: h);
      }
      if (m == 0xDA) return null; // 进了熵编码还没找到 SOF，说明结构坏了
      i += 2 + len;
    }
    return null;
  }
}
