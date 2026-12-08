import 'dart:typed_data';

import 'package:camimg/export/color_space.dart';
import 'package:flutter_test/flutter_test.dart';

/// 色域转换矩阵与 ICC 配置文件的正确性。
///
/// 这里不放「看起来差不多」的断言：矩阵有标准值可比、白点必须不动、
/// ICC 的每个字段偏移都能按规范逐字节检查。导出的图交给别人打开时，
/// 这些数字错了就是一片偏色，肉眼在手机上未必看得出来。
void main() {
  group('矩阵', () {
    test('sRGB 的转换矩阵是单位矩阵（不该有任何偏移）', () {
      expect(ColorProfile.conversionMatrix(ExportColorSpace.srgb),
          [1, 0, 0, 0, 1, 0, 0, 0, 1]);
    });

    test('sRGB 不做转换，原样返回同一块字节', () {
      final src = Uint8List.fromList([12, 34, 56, 255]);
      expect(ColorProfile.convert(src, ExportColorSpace.srgb), same(src));
    });

    test('白点在 P3 与 Adobe RGB 下都保持不变', () {
      for (final cs in [ExportColorSpace.displayP3, ExportColorSpace.adobeRgb]) {
        final out = ColorProfile.convert(
            Uint8List.fromList([255, 255, 255, 255]), cs);
        // 白点转过去必须还是白（允许 1 级量化误差）
        expect(out[0], greaterThanOrEqualTo(254), reason: '$cs R');
        expect(out[1], greaterThanOrEqualTo(254), reason: '$cs G');
        expect(out[2], greaterThanOrEqualTo(254), reason: '$cs B');
      }
    });

    test('中性灰保持中性（三通道相等）', () {
      for (final cs in [ExportColorSpace.displayP3, ExportColorSpace.adobeRgb]) {
        final out =
            ColorProfile.convert(Uint8List.fromList([128, 128, 128, 255]), cs);
        expect((out[0] - out[1]).abs(), lessThanOrEqualTo(1), reason: '$cs');
        expect((out[1] - out[2]).abs(), lessThanOrEqualTo(1), reason: '$cs');
      }
    });
  });

  group('像素转换', () {
    test('sRGB 纯红转进 P3 后不再顶到 255（大色域里它没那么饱和）', () {
      final out =
          ColorProfile.convert(Uint8List.fromList([255, 0, 0, 255]),
              ExportColorSpace.displayP3);
      expect(out[0], lessThan(255));
      expect(out[0], greaterThan(180));
      expect(out[1], greaterThan(10), reason: 'P3 坐标下红里会混入少量绿');
    });

    test('alpha 不参与转换', () {
      final out = ColorProfile.convert(
          Uint8List.fromList([255, 0, 0, 77]), ExportColorSpace.displayP3);
      expect(out[3], 77);
    });

    test('整块像素都能转完，不越界不丢像素', () {
      final src = Uint8List(400 * 4);
      for (var i = 0; i < 400; i++) {
        src[i * 4] = i % 256;
        src[i * 4 + 1] = (i * 3) % 256;
        src[i * 4 + 2] = (i * 7) % 256;
        src[i * 4 + 3] = 255;
      }
      final out = ColorProfile.convert(src, ExportColorSpace.adobeRgb);
      expect(out.length, src.length);
      expect(out[399 * 4 + 3], 255);
    });

    test('转换是幂等的输入输出尺寸（不会因为 isolate 版本改变语义）', () async {
      final src = Uint8List.fromList([10, 200, 30, 255]);
      final a = ColorProfile.convert(src, ExportColorSpace.displayP3);
      final b = await ColorProfile.convertAsync(src, ExportColorSpace.displayP3);
      expect(a, b);
    });
  });

  group('ICC 配置文件', () {
    Uint8List build(ExportColorSpace cs) => ColorProfile.buildIcc(cs);

    test('三个空间都能生成，头部字段合规', () {
      for (final cs in ExportColorSpace.values) {
        final bytes = build(cs);
        final d = ByteData.sublistView(bytes);
        expect(d.getUint32(0, Endian.big), bytes.length, reason: '${cs.name} 长度');
        expect(String.fromCharCodes(bytes.sublist(36, 40)), 'acsp');
        expect(String.fromCharCodes(bytes.sublist(12, 16)), 'mntr');
        expect(String.fromCharCodes(bytes.sublist(16, 20)), 'RGB ');
        expect(String.fromCharCodes(bytes.sublist(20, 24)), 'XYZ ');
        // PCS 光源 D50
        expect(d.getInt32(68, Endian.big), closeTo(0.9642 * 65536, 2));
        expect(d.getInt32(72, Endian.big), closeTo(1.0 * 65536, 2));
        expect(d.getInt32(76, Endian.big), closeTo(0.8249 * 65536, 2));
      }
    });

    test('标签表九项齐全，且每个标签的区间都在文件内', () {
      for (final cs in ExportColorSpace.values) {
        final bytes = build(cs);
        final d = ByteData.sublistView(bytes);
        final count = d.getUint32(128, Endian.big);
        expect(count, 9, reason: '${cs.name} 标签数');

        final sigs = <String>{};
        for (var i = 0; i < count; i++) {
          final base = 132 + i * 12;
          sigs.add(String.fromCharCodes(bytes.sublist(base, base + 4)));
          final off = d.getUint32(base + 4, Endian.big);
          final size = d.getUint32(base + 8, Endian.big);
          expect(off + size, lessThanOrEqualTo(bytes.length),
              reason: '${cs.name} 第 $i 个标签越界');
          expect(off % 4, 0, reason: '${cs.name} 标签未按 4 字节对齐');
        }
        expect(sigs, {
          'desc',
          'cprt',
          'wtpt',
          'rXYZ',
          'gXYZ',
          'bXYZ',
          'rTRC',
          'gTRC',
          'bTRC',
        }, reason: '${cs.name} 标签签名');
      }
    });

    test('rTRC：sRGB/P3 是 1024 点采样表，Adobe RGB 是 gamma 563/256', () {
      final srgbTrc = _trcOf(build(ExportColorSpace.srgb));
      expect(srgbTrc.count, 1024);
      // 表里存的是「线性光」，首尾必须是 0 与 1
      expect(srgbTrc.first, 0);
      expect(srgbTrc.last, closeTo(65535, 1));

      final adobeTrc = _trcOf(build(ExportColorSpace.adobeRgb));
      expect(adobeTrc.count, 1);
      expect(adobeTrc.first, 563);
    });

    test('三原色列向量之和等于 D50 白点（矩阵构造正确的必要条件）', () {
      // 若矩阵按「原色 × 缩放因子」正确推导，R+G+B 三列相加必须还原白点。
      // 这一条不依赖内部实现细节，纯粹拿 ICC 里的字节验算。
      for (final cs in ExportColorSpace.values) {
        final bytes = build(cs);
        final r = _xyzValues(bytes, 'rXYZ');
        final g = _xyzValues(bytes, 'gXYZ');
        final b = _xyzValues(bytes, 'bXYZ');
        expect(r[0] + g[0] + b[0], closeTo(0.9642, 0.003), reason: '${cs.name} X');
        expect(r[1] + g[1] + b[1], closeTo(1.0, 0.003), reason: '${cs.name} Y');
        expect(r[2] + g[2] + b[2], closeTo(0.8249, 0.003), reason: '${cs.name} Z');
      }
    });

    test('与业界标准矩阵逐项一致（容差 0.003）', () {
      // 标准值取自 ICC / 各家公开的 sRGB-D50 与 Display P3-D50 矩阵。
      // 这一条是外部真值，不依赖本文件的推导路径。
      final srgb = build(ExportColorSpace.srgb);
      _expectXyz(srgb, 'rXYZ', [0.436041, 0.222485, 0.013920]);
      _expectXyz(srgb, 'gXYZ', [0.385113, 0.716905, 0.097067]);
      _expectXyz(srgb, 'bXYZ', [0.143046, 0.060610, 0.713913]);

      final p3 = build(ExportColorSpace.displayP3);
      _expectXyz(p3, 'rXYZ', [0.515117, 0.241187, -0.001049]);
      _expectXyz(p3, 'gXYZ', [0.291977, 0.692243, 0.041880]);
      _expectXyz(p3, 'bXYZ', [0.157103, 0.066570, 0.784416]);
    });
  });
}

({int count, int first, int last}) _trcOf(Uint8List bytes) {
  final tag = _tagData(bytes, 'rTRC');
  final d = ByteData.sublistView(tag);
  final count = d.getUint32(8, Endian.big);
  final first = d.getUint16(12, Endian.big);
  final last = count > 1 ? d.getUint16(12 + (count - 1) * 2, Endian.big) : first;
  return (count: count, first: first, last: last);
}

Uint8List _tagData(Uint8List bytes, String sig) {
  final d = ByteData.sublistView(bytes);
  final count = d.getUint32(128, Endian.big);
  for (var i = 0; i < count; i++) {
    final base = 132 + i * 12;
    if (String.fromCharCodes(bytes.sublist(base, base + 4)) == sig) {
      final off = d.getUint32(base + 4, Endian.big);
      final size = d.getUint32(base + 8, Endian.big);
      return Uint8List.sublistView(bytes, off, off + size);
    }
  }
  fail('找不到标签 $sig');
}

/// 从 ICC 的 XYZ 标签里读出 X/Y/Z（s15Fixed16 → double）。
List<double> _xyzValues(Uint8List bytes, String sig) {
  final tag = _tagData(bytes, sig);
  final d = ByteData.sublistView(tag);
  return [
    d.getInt32(8, Endian.big) / 65536,
    d.getInt32(12, Endian.big) / 65536,
    d.getInt32(16, Endian.big) / 65536,
  ];
}

void _expectXyz(Uint8List icc, String sig, List<double> want) {
  final got = _xyzValues(icc, sig);
  for (var i = 0; i < 3; i++) {
    expect(got[i], closeTo(want[i], 0.003), reason: '$sig 第 $i 项');
  }
}
