import 'dart:isolate';
import 'dart:math' as math;
import 'dart:typed_data';

/// 导出色彩空间。
///
/// 只在「导出」这一层做转换：预览始终按 sRGB 走（屏幕就是这个），
/// 导出时把像素按目标色域重新编码，并把 ICC 配置文件一起写进文件。
///
/// **只改像素不改 profile 是错的**：那样看图软件仍按 sRGB 解释这些数值，
/// 结果是一片偏色。反过来只写 profile 不改像素，则是「给 sRGB 数据贴上
/// P3 标签」，同样偏色。两件事必须同时做。
enum ExportColorSpace {
  srgb('sRGB', '网页与手机通用，最保险'),
  displayP3('P3', '苹果设备 / 新款显示器，色域更宽'),
  adobeRgb('Adobe RGB', '印刷与专业后期，绿青更宽');

  const ExportColorSpace(this.label, this.hint);

  /// 面板上的短标签。
  final String label;

  /// 一行说明，写在选中项下面。
  final String hint;

  bool get isSrgb => this == ExportColorSpace.srgb;

  _Profile get profile => switch (this) {
        ExportColorSpace.srgb => const _Profile(
            rx: 0.640,
            ry: 0.330,
            gx: 0.300,
            gy: 0.600,
            bx: 0.150,
            by: 0.060,
            wx: 0.3127,
            wy: 0.3290,
            gamma: 2.2,
            srgbCurve: true,
            iccName: 'sRGB IEC61966-2.1',
          ),
        ExportColorSpace.displayP3 => const _Profile(
            rx: 0.680,
            ry: 0.320,
            gx: 0.265,
            gy: 0.690,
            bx: 0.150,
            by: 0.060,
            wx: 0.3127,
            wy: 0.3290,
            gamma: 2.2,
            srgbCurve: true,
            iccName: 'Display P3',
          ),
        ExportColorSpace.adobeRgb => const _Profile(
            rx: 0.640,
            ry: 0.330,
            gx: 0.210,
            gy: 0.710,
            bx: 0.150,
            by: 0.060,
            wx: 0.3127,
            wy: 0.3290,
            gamma: 2.19921875, // 563/256，Adobe RGB (1998) 的规定值
            srgbCurve: false,
            iccName: 'Adobe RGB (1998)',
          ),
      };
}

class _Profile {
  const _Profile({
    required this.rx,
    required this.ry,
    required this.gx,
    required this.gy,
    required this.bx,
    required this.by,
    required this.wx,
    required this.wy,
    required this.gamma,
    required this.srgbCurve,
    required this.iccName,
  });

  final double rx, ry, gx, gy, bx, by, wx, wy, gamma;
  final bool srgbCurve;
  final String iccName;
}

/// 导出用的色域转换与 ICC 生成。
class ColorProfile {
  const ColorProfile._();

  // ——————————————————————————— 传递函数

  /// sRGB 解码：编码值（0..1）→ 线性光。
  static double srgbToLinear(double v) {
    if (v <= 0) return 0;
    if (v >= 1) return 1;
    return v <= 0.04045 ? v / 12.92 : math.pow((v + 0.055) / 1.055, 2.4) as double;
  }

  /// sRGB 编码：线性光 → 编码值（0..1）。
  static double linearToSrgb(double v) {
    if (v <= 0) return 0;
    if (v >= 1) return 1;
    return v <= 0.0031308
        ? v * 12.92
        : 1.055 * (math.pow(v, 1 / 2.4) as double) - 0.055;
  }

  static double _encode(double v, ExportColorSpace space) {
    if (v <= 0) return 0;
    if (v >= 1) return 1;
    final p = space.profile;
    if (p.srgbCurve) return linearToSrgb(v);
    return math.pow(v, 1 / p.gamma) as double;
  }

  // ——————————————————————————— 矩阵

  /// sRGB（D50 适应后）的 RGB→XYZ 矩阵。
  static List<double> get _srgbToXyzD50 => _d50Matrix(ExportColorSpace.srgb);

  /// 源 sRGB → 目标色域的转换矩阵。
  ///
  /// 推导：sRGB 编码值先线性化，乘 M_srgb 得到 XYZ(D50)，再乘 M_target
  /// 的逆回到目标 RGB。因为两个矩阵都已适应到同一个白点（D50），中间
  /// 不需要再做色适应。
  static List<double> conversionMatrix(ExportColorSpace space) {
    if (space.isSrgb) return _identity;
    final m = _d50Matrix(space);
    final inv = invert3(m);
    if (inv == null) return _identity;
    return multiply3(inv, _srgbToXyzD50);
  }

  static const List<double> _identity = [
    1, 0, 0, //
    0, 1, 0, //
    0, 0, 1, //
  ];

  /// D50 白点（ICC 的 PCS 白点）。
  static const List<double> d50 = [0.9642, 1.0, 0.8249];

  static List<double> _d50Matrix(ExportColorSpace space) {
    final p = space.profile;
    final r = _xyToXyz(p.rx, p.ry);
    final g = _xyToXyz(p.gx, p.gy);
    final b = _xyToXyz(p.bx, p.by);
    final w = _xyToXyz(p.wx, p.wy);
    // 原色矩阵（列向量是 R/G/B 的 XYZ）
    final prim = <double>[
      r[0], g[0], b[0], //
      r[1], g[1], b[1], //
      r[2], g[2], b[2], //
    ];
    final inv = invert3(prim);
    if (inv == null) return _identity;
    final s = multiplyVec3(inv, w);
    final m = <double>[
      prim[0] * s[0], prim[1] * s[1], prim[2] * s[2], //
      prim[3] * s[0], prim[4] * s[1], prim[5] * s[2], //
      prim[6] * s[0], prim[7] * s[1], prim[8] * s[2], //
    ];
    return adaptToD50(m, w);
  }

  static List<double> _xyToXyz(double x, double y) {
    if (y == 0) return const [0, 0, 0];
    return [x / y, 1.0, (1 - x - y) / y];
  }

  // Bradford 色适应
  static const List<double> _bradford = [
    0.8951, 0.2664, -0.1614, //
    -0.7502, 1.7135, 0.0367, //
    0.0389, -0.0685, 1.0296, //
  ];
  static const List<double> _bradfordInv = [
    0.9869929, -0.1470543, 0.1599627, //
    0.4323053, 0.5183603, 0.0492912, //
    -0.0085287, 0.0400428, 0.9684867, //
  ];

  /// 把「以 [white] 为白点」的 RGB→XYZ 矩阵适应到 D50。
  static List<double> adaptToD50(List<double> m, List<double> white) {
    final src = multiplyVec3(_bradford, white);
    final dst = multiplyVec3(_bradford, d50);
    final diag = <double>[
      dst[0] / src[0], 0, 0, //
      0, dst[1] / src[1], 0, //
      0, 0, dst[2] / src[2], //
    ];
    final adapt = multiply3(_bradfordInv, multiply3(diag, _bradford));
    return multiply3(adapt, m);
  }

  static List<double> multiplyVec3(List<double> m, List<double> v) => [
        m[0] * v[0] + m[1] * v[1] + m[2] * v[2],
        m[3] * v[0] + m[4] * v[1] + m[5] * v[2],
        m[6] * v[0] + m[7] * v[1] + m[8] * v[2],
      ];

  static List<double> multiply3(List<double> a, List<double> b) {
    final out = List<double>.filled(9, 0);
    for (var r = 0; r < 3; r++) {
      for (var c = 0; c < 3; c++) {
        var sum = 0.0;
        for (var k = 0; k < 3; k++) {
          sum += a[r * 3 + k] * b[k * 3 + c];
        }
        out[r * 3 + c] = sum;
      }
    }
    return out;
  }

  static List<double>? invert3(List<double> m) {
    final a = m[0], b = m[1], c = m[2];
    final d = m[3], e = m[4], f = m[5];
    final g = m[6], h = m[7], i = m[8];
    final det = a * (e * i - f * h) - b * (d * i - f * g) + c * (d * h - e * g);
    if (det.abs() < 1e-12) return null;
    final inv = 1 / det;
    return [
      (e * i - f * h) * inv, (c * h - b * i) * inv, (b * f - c * e) * inv, //
      (f * g - d * i) * inv, (a * i - c * g) * inv, (c * d - a * f) * inv, //
      (d * h - e * g) * inv, (b * g - a * h) * inv, (a * e - b * d) * inv, //
    ];
  }

  // ——————————————————————————— 像素转换

  /// 把 sRGB 的 RGBA 字节按目标色域重新编码（原地写进新数组）。
  ///
  /// 分辨率越大越慢，上层用 [convertAsync] 丢到 isolate 里。
  static Uint8List convert(Uint8List rgba, ExportColorSpace space) {
    if (space.isSrgb) return rgba;
    final m = conversionMatrix(space);

    // 解码表：sRGB 8 位 → 线性光
    final dec = List<double>.generate(256, (i) => srgbToLinear(i / 255));
    // 编码表：线性光 → 目标编码值（0..255 的浮点），线性插值省掉逐像素 pow
    const steps = 4096;
    final enc = List<double>.generate(
        steps + 1, (i) => _encode(i / steps, space) * 255);

    final out = Uint8List(rgba.length);
    double encOf(double v) {
      if (v <= 0) return 0;
      if (v >= 1) return 255;
      final x = v * steps;
      final i = x.toInt();
      if (i >= steps) return 255;
      final f = x - i;
      return enc[i] + (enc[i + 1] - enc[i]) * f;
    }

    for (var i = 0; i + 3 < rgba.length; i += 4) {
      final r = dec[rgba[i]];
      final g = dec[rgba[i + 1]];
      final b = dec[rgba[i + 2]];
      out[i] = encOf(m[0] * r + m[1] * g + m[2] * b).round().clamp(0, 255);
      out[i + 1] = encOf(m[3] * r + m[4] * g + m[5] * b).round().clamp(0, 255);
      out[i + 2] = encOf(m[6] * r + m[7] * g + m[8] * b).round().clamp(0, 255);
      out[i + 3] = rgba[i + 3]; // alpha 不参与色域转换
    }
    return out;
  }

  /// 在后台 isolate 里转换，避免大图导出时卡住界面。
  static Future<Uint8List> convertAsync(
      Uint8List rgba, ExportColorSpace space) async {
    if (space.isSrgb) return rgba;
    // 33MP 的 RGBA 有 132MB，用可转移对象避免整块复制。
    final box = TransferableTypedData.fromList([rgba]);
    final cs = space;
    return Isolate.run(() {
      final data = box.materialize().asUint8List();
      return convert(data, cs);
    });
  }

  // ——————————————————————————— ICC

  /// 生成 ICC v2 matrix/TRC 配置文件的字节。
  ///
  /// 不用外部 .icc 文件：一是省得打包二进制资源，二是这份字节可以
  /// 逐字段写测试（大小、签名、标签表偏移都能断言），比信任一个
  /// 来路不明的 profile 更稳。
  static Uint8List buildIcc(ExportColorSpace space) {
    final p = space.profile;
    final m = _d50Matrix(space);

    final desc = _descTag(p.iccName);
    final cprt = _textTag('No copyright, use freely');
    final wtpt = _xyzTag(d50[0], d50[1], d50[2]);
    final rxyz = _xyzTag(m[0], m[3], m[6]);
    final gxyz = _xyzTag(m[1], m[4], m[7]);
    final bxyz = _xyzTag(m[2], m[5], m[8]);
    final trc = _trcTag(p);

    final tags = <({String sig, Uint8List data})>[
      (sig: 'desc', data: desc),
      (sig: 'cprt', data: cprt),
      (sig: 'wtpt', data: wtpt),
      (sig: 'rXYZ', data: rxyz),
      (sig: 'gXYZ', data: gxyz),
      (sig: 'bXYZ', data: bxyz),
      (sig: 'rTRC', data: trc),
      (sig: 'gTRC', data: trc),
      (sig: 'bTRC', data: trc),
    ];

    final tableSize = 4 + tags.length * 12;
    var offset = 128 + tableSize;
    offset += (4 - offset % 4) % 4;

    final out = BytesBuilder();
    final header = Uint8List(128);
    final hb = ByteData.sublistView(header);
    hb.setUint32(8, 0x02100000, Endian.big); // v2.1
    _writeAscii(header, 12, 'mntr');
    _writeAscii(header, 16, 'RGB ');
    _writeAscii(header, 20, 'XYZ ');
    final now = DateTime.now();
    hb.setUint16(24, now.year, Endian.big);
    hb.setUint16(26, now.month, Endian.big);
    hb.setUint16(28, now.day, Endian.big);
    hb.setUint16(30, now.hour, Endian.big);
    hb.setUint16(32, now.minute, Endian.big);
    hb.setUint16(34, now.second, Endian.big);
    _writeAscii(header, 36, 'acsp');
    // PCS 光源固定 D50
    hb.setInt32(68, _s15(d50[0]), Endian.big);
    hb.setInt32(72, _s15(d50[1]), Endian.big);
    hb.setInt32(76, _s15(d50[2]), Endian.big);
    out.add(header);

    final table = Uint8List(tableSize);
    final tb = ByteData.sublistView(table);
    tb.setUint32(0, tags.length, Endian.big);
    final data = BytesBuilder();
    for (var i = 0; i < tags.length; i++) {
      final pos = 4 + i * 12;
      _writeAscii(table, pos, tags[i].sig);
      tb.setUint32(pos + 4, offset, Endian.big);
      tb.setUint32(pos + 8, tags[i].data.length, Endian.big);
      data.add(tags[i].data);
      final pad = (4 - tags[i].data.length % 4) % 4;
      if (pad > 0) data.add(Uint8List(pad));
      offset += tags[i].data.length + pad;
    }
    out.add(table);
    out.add(data.toBytes());

    final bytes = out.toBytes();
    ByteData.sublistView(bytes).setUint32(0, bytes.length, Endian.big);
    return bytes;
  }

  static void _writeAscii(Uint8List target, int offset, String s) {
    for (var i = 0; i < s.length && offset + i < target.length; i++) {
      target[offset + i] = s.codeUnitAt(i) & 0xFF;
    }
  }

  static int _s15(double v) => (v * 65536).round();

  static Uint8List _xyzTag(double x, double y, double z) {
    final b = Uint8List(20);
    final d = ByteData.sublistView(b);
    _writeAscii(b, 0, 'XYZ ');
    d.setInt32(8, _s15(x), Endian.big);
    d.setInt32(12, _s15(y), Endian.big);
    d.setInt32(16, _s15(z), Endian.big);
    return b;
  }

  static Uint8List _textTag(String s) {
    final bytes = <int>[...'text'.codeUnits, 0, 0, 0, 0];
    bytes.addAll(s.codeUnits);
    bytes.add(0);
    return Uint8List.fromList(bytes);
  }

  static Uint8List _descTag(String s) {
    final ascii = [...s.codeUnits, 0];
    final b = BytesBuilder();
    final head = Uint8List(12);
    _writeAscii(head, 0, 'desc');
    ByteData.sublistView(head).setUint32(8, ascii.length, Endian.big);
    b.add(head);
    b.add(ascii);
    // Unicode 语言码 + 计数（都用 0）+ ScriptCode 头
    b.add(Uint8List(4 + 4));
    b.add(Uint8List(2 + 1));
    b.add(Uint8List(67));
    return b.toBytes();
  }

  static Uint8List _trcTag(_Profile p) {
    if (!p.srgbCurve) {
      // count = 1 → 单值 gamma，存的是 gamma × 256
      final b = Uint8List(14);
      _writeAscii(b, 0, 'curv');
      final d = ByteData.sublistView(b);
      d.setUint32(8, 1, Endian.big);
      d.setUint16(12, (p.gamma * 256).round(), Endian.big);
      return b;
    }
    // sRGB 的分段曲线用 1024 点采样表表达
    const n = 1024;
    final b = Uint8List(12 + n * 2);
    _writeAscii(b, 0, 'curv');
    final d = ByteData.sublistView(b);
    d.setUint32(8, n, Endian.big);
    for (var i = 0; i < n; i++) {
      final v = srgbToLinear(i / (n - 1));
      d.setUint16(12 + i * 2, (v * 65535).round().clamp(0, 65535), Endian.big);
    }
    return b;
  }
}
