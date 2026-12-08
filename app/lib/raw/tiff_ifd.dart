import 'dart:convert';
import 'dart:typed_data';

/// 一个 TIFF/EXIF 的 IFD 条目。
///
/// [data] 已经是最终取值字节（小端）；长度 > 4 时由 [TiffIfdBuilder]
/// 放进共享值池并回填偏移。
class TiffTag {
  final int tag;
  final int type;
  final int count;
  final Uint8List data;

  /// 值在文件中的绝对偏移（仅当 data.length > 4 时有意义）。
  int offset = 0;

  TiffTag(this.tag, this.type, this.count, this.data);

  /// ASCII（type 2），长度含结尾的 NUL。
  ///
  /// 虽然规范说 ASCII 是单字节，作者 / 版权这两项在中文环境下必然出现
  /// 非 Latin-1 字符。这里按 **UTF-8** 写（Adobe、iOS 相册、ExifTool 都
  /// 这么认），否则「杨弘」会被写成三个问号，用户还以为填写没生效。
  factory TiffTag.ascii(int tag, String value) {
    final bytes = utf8.encode(value);
    final data = Uint8List(bytes.length + 1)..setRange(0, bytes.length, bytes);
    return TiffTag(tag, 2, data.length, data);
  }

  factory TiffTag.short(int tag, int value) {
    final data = Uint8List(2);
    data.buffer.asByteData().setUint16(0, value & 0xFFFF, Endian.little);
    return TiffTag(tag, 3, 1, data);
  }

  factory TiffTag.long(int tag, int value) {
    final data = Uint8List(4);
    data.buffer.asByteData().setUint32(0, value, Endian.little);
    return TiffTag(tag, 4, 1, data);
  }

  /// 一组 SHORT / LONG（数组形式，count > 1 时进值池）。
  factory TiffTag.shorts(int tag, List<int> values) {
    final data = Uint8List(values.length * 2);
    final bd = data.buffer.asByteData();
    for (var i = 0; i < values.length; i++) {
      bd.setUint16(i * 2, values[i] & 0xFFFF, Endian.little);
    }
    return TiffTag(tag, 3, values.length, data);
  }

  factory TiffTag.longs(int tag, List<int> values) {
    final data = Uint8List(values.length * 4);
    final bd = data.buffer.asByteData();
    for (var i = 0; i < values.length; i++) {
      bd.setUint32(i * 4, values[i], Endian.little);
    }
    return TiffTag(tag, 4, values.length, data);
  }

  factory TiffTag.rational(int tag, double value) {
    final (n, d) = ratio(value);
    final data = Uint8List(8);
    final bd = data.buffer.asByteData();
    bd.setUint32(0, n, Endian.little);
    bd.setUint32(4, d, Endian.little);
    return TiffTag(tag, 5, 1, data);
  }

  factory TiffTag.sRational(int tag, double value) {
    final (n, d) = ratio(value.abs());
    final data = Uint8List(8);
    final bd = data.buffer.asByteData();
    bd.setInt32(0, value < 0 ? -n : n, Endian.little);
    bd.setInt32(4, d, Endian.little);
    return TiffTag(tag, 10, 1, data);
  }

  /// 小数 → 分数。快门优先写成 1/N（EXIF 惯例，看图软件也这么显示）。
  static (int, int) ratio(double v) {
    if (v <= 0) return (0, 1);
    if (v < 1) {
      final inv = 1 / v;
      final r = inv.roundToDouble();
      if ((inv - r).abs() < 1e-3 && r >= 1 && r < 1 << 31) {
        return (1, r.toInt());
      }
    }
    for (final den in const [1, 10, 100, 1000]) {
      final n = v * den;
      if ((n - v * den).abs() < 1e-4 && (n - n.roundToDouble()).abs() < 1e-4) {
        return (n.round(), den);
      }
    }
    return ((v * 10000).round(), 10000);
  }
}

/// TIFF 结构组装器：文件头 + 若干 IFD + 共享值池（+ 可选的像素数据尾巴）。
///
/// 抽出共用的原因：EXIF 的 APP1 段和 TIFF 文件本身都是「TIFF 结构」，
/// 两边各写一份的话，偏移回填、偶数对齐、指针 tag 这几处最容易写歪。
/// 这里保持与原 EXIF 写出完全一致的字节布局，APP1 与 TIFF 共用同一套原语。
class TiffIfdBuilder {
  final List<List<TiffTag>> _ifds = [];

  /// tag → 目标 IFD 序号（用于 Exif 子 IFD 指针这类 LONG tag）。
  final Map<TiffTag, int> _pointerTargets = {};

  /// 加入一个 IFD，返回它的序号（第一个是 IFD0）。
  int addIfd(List<TiffTag> tags) {
    _ifds.add(tags);
    return _ifds.length - 1;
  }

  /// 把某个 IFD 里的 LONG tag 指向另一个 IFD（Exif 子 IFD 指针）。
  void patchPointer(int ifdId, int tag, int targetIfdId) {
    for (final t in _ifds[ifdId]) {
      if (t.tag == tag) {
        _pointerTargets[t] = targetIfdId;
        return;
      }
    }
  }

  /// 组装成字节。
  ///
  /// [tail] 紧接在值池之后（TIFF 的像素数据就这么挂在后面）。
  /// [tailOffsetsTag] 是记录各个 chunk 偏移的 LONG 数组 tag，
  /// [tailChunkLengths] 给出各 chunk 的字节长度；
  /// 组装时会把绝对偏移写回该 tag，于是 StripOffsets / StripByteCounts
  /// 这类「指向文件尾」的字段能自洽。
  Uint8List build({
    Uint8List? tail,
    /// 分块形式的尾部数据（像素 strip）。给了它就不用 [tail]：
    /// 直接逐块拷进输出缓冲，省掉「先把所有 strip 拼成一大块」那一次
    /// 全尺寸分配——33MP 16 位 TIFF 那一步要多吃 200MB。
    List<Uint8List>? tailChunks,
    TiffTag? tailOffsetsTag,
    List<int>? tailChunkLengths,
  }) {
    if (_ifds.isEmpty) return Uint8List(0);

    final ifd0Offset = 8;
    var cursor = ifd0Offset;
    final ifdOffsets = <int>[];
    for (final tags in _ifds) {
      ifdOffsets.add(cursor);
      cursor += 2 + 12 * tags.length + 4; // 末尾 4 字节是「下一个 IFD」指针
    }

    // 值池：超过 4 字节的值按 IFD 顺序排进去
    var pool = cursor;
    for (final tags in _ifds) {
      for (final t in tags) {
        if (t.data.length > 4) {
          if (pool.isOdd) pool++; // 偶数对齐
          t.offset = pool;
          pool += t.data.length;
        }
      }
    }
    if (pool.isOdd) pool++;

    // 像素数据起点 = 值池末尾；先把各 chunk 的绝对偏移写回 tag。
    if (tailOffsetsTag != null && tailChunkLengths != null) {
      final bd = tailOffsetsTag.data.buffer.asByteData();
      var at = pool;
      for (var i = 0; i < tailChunkLengths.length; i++) {
        bd.setUint32(i * 4, at, Endian.little);
        at += tailChunkLengths[i];
      }
    }

    var tailSize = tail?.length ?? 0;
    if (tailChunks != null) {
      tailSize = 0;
      for (final c in tailChunks) {
        tailSize += c.length;
      }
    }

    final total = pool + tailSize;
    final out = Uint8List(total);
    final bd = out.buffer.asByteData();
    out[0] = 0x49; // 'I'
    out[1] = 0x49; // 'I'
    bd.setUint16(2, 42, Endian.little);
    bd.setUint32(4, ifd0Offset, Endian.little);

    void writeIfd(int at, List<TiffTag> tags) {
      bd.setUint16(at, tags.length, Endian.little);
      var p = at + 2;
      for (final t in tags) {
        bd.setUint16(p, t.tag, Endian.little);
        bd.setUint16(p + 2, t.type, Endian.little);
        bd.setUint32(p + 4, t.count, Endian.little);
        final target = _pointerTargets[t];
        if (target != null) {
          // 指针 tag：值就是目标 IFD 的偏移，直接内联写 4 字节
          bd.setUint32(p + 8, ifdOffsets[target], Endian.little);
        } else if (t.data.length <= 4) {
          out.setRange(p + 8, p + 8 + t.data.length, t.data);
        } else {
          bd.setUint32(p + 8, t.offset, Endian.little);
          out.setRange(t.offset, t.offset + t.data.length, t.data);
        }
        p += 12;
      }
      bd.setUint32(p, 0, Endian.little); // 没有下一个 IFD
    }

    for (var i = 0; i < _ifds.length; i++) {
      writeIfd(ifdOffsets[i], _ifds[i]);
    }

    if (tailChunks != null) {
      var at = pool;
      for (final c in tailChunks) {
        out.setRange(at, at + c.length, c);
        at += c.length;
      }
    } else if (tail != null) {
      out.setRange(pool, pool + tail.length, tail);
    }
    return out;
  }
}
