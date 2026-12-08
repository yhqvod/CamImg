import 'dart:convert';
import 'dart:typed_data';

/// 一个 3D LUT（.cube）的展开数据。
///
/// 为了让 SkSL 用一次纹理采样就能取到任意 (r,g,b)，把立方体按蓝色切片
/// 横向拼成一张 2D 图：宽 = size*size，高 = size，
/// 像素坐标 x = b*size + r，y = g，像素值 = 映射后的 RGB。
class CubeLutData {
  final int size;
  final Uint8List rgba;
  final String title;

  const CubeLutData({required this.size, required this.rgba, this.title = ''});

  int get width => size * size;
  int get height => size;

  Map<String, dynamic> toJson() => {
        'size': size,
        'title': title,
        'data': base64Encode(rgba),
      };

  factory CubeLutData.fromJson(dynamic json) {
    final size = (json['size'] as num?)?.toInt() ?? 0;
    final bytes = base64Decode((json['data'] as String?) ?? '');
    if (size < 2 || bytes.length != size * size * size * 4) {
      throw const FormatException('LUT 数据长度不匹配');
    }
    return CubeLutData(
      size: size,
      rgba: Uint8List.fromList(bytes),
      title: (json['title'] as String?) ?? '',
    );
  }

  /// 解析 Adobe / Resolve 的 .cube 文本。
  ///
  /// 数据行按 r 变化最快、g 次之、b 最慢的标准顺序排列。
  static CubeLutData parse(Uint8List bytes, {String fallbackName = ''}) {
    final text = const Utf8Decoder().convert(bytes).replaceAll('\r', '\n');
    var size = 0;
    var title = '';
    var nonUnitDomain = false;
    final values = <double>[];

    for (final raw in const LineSplitter().convert(text)) {
      final line = raw.trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final upper = line.toUpperCase();

      if (upper.startsWith('TITLE')) {
        final m = RegExp(r'"([^"]*)"').firstMatch(line);
        title = m?.group(1) ?? '';
        continue;
      }
      if (upper.startsWith('LUT_3D_SIZE')) {
        size = int.tryParse(line.split(RegExp(r'\s+')).last) ?? 0;
        continue;
      }
      if (upper.startsWith('LUT_1D_SIZE')) {
        throw const FormatException('暂不支持 1D LUT，请提供 LUT_3D_SIZE 的 .cube 文件');
      }
      if (upper.startsWith('DOMAIN_MIN') || upper.startsWith('DOMAIN_MAX')) {
        final parts = line.split(RegExp(r'\s+'));
        for (final p in parts.skip(1)) {
          final v = double.tryParse(p);
          if (v == null) continue;
          final isMin = upper.startsWith('DOMAIN_MIN');
          if ((isMin && v.abs() > 0.0001) || (!isMin && (v - 1.0).abs() > 0.0001)) {
            nonUnitDomain = true;
          }
        }
        continue;
      }
      // 其余非空行应为三个浮点数
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length != 3) continue;
      final r = double.tryParse(parts[0]);
      final g = double.tryParse(parts[1]);
      final b = double.tryParse(parts[2]);
      if (r == null || g == null || b == null) continue;
      values.addAll([r, g, b]);
    }

    if (size < 2 || size > 65) {
      throw const FormatException('LUT_3D_SIZE 缺失或超出支持范围（2–65）');
    }
    final expected = size * size * size * 3;
    if (values.length != expected) {
      throw FormatException('数据行数不匹配：需要 ${expected ~/ 3} 行，实际 ${values.length ~/ 3} 行');
    }
    if (nonUnitDomain) {
      // 常见 .cube 都是 0–1 域；非标准域按 0–1 归一化处理，效果会有偏差。
      // 这里不抛错，交给 UI 提示。
    }

    final width = size * size;
    final rgba = Uint8List(width * size * 4);
    for (var i = 0; i < size * size * size; i++) {
      final r = i % size;
      final g = (i ~/ size) % size;
      final b = i ~/ (size * size);
      final x = b * size + r;
      final y = g;
      final out = (y * width + x) * 4;
      final src = i * 3;
      rgba[out] = _toByte(values[src]);
      rgba[out + 1] = _toByte(values[src + 1]);
      rgba[out + 2] = _toByte(values[src + 2]);
      rgba[out + 3] = 255;
    }
    return CubeLutData(
      size: size,
      rgba: rgba,
      title: title.isEmpty ? fallbackName : title,
    );
  }

  static int _toByte(double v) => (v.clamp(0.0, 1.0) * 255).round();

  /// 非 0–1 域的提示标记（解析时保留在 title 里供 UI 展示）。
  static bool hasNonUnitDomain(Uint8List bytes) {
    final text = const Utf8Decoder().convert(bytes);
    for (final line in const LineSplitter().convert(text)) {
      final upper = line.trim().toUpperCase();
      if (!upper.startsWith('DOMAIN_MIN') && !upper.startsWith('DOMAIN_MAX')) {
        continue;
      }
      for (final p in line.split(RegExp(r'\s+')).skip(1)) {
        final v = double.tryParse(p);
        if (v == null) continue;
        final isMin = upper.startsWith('DOMAIN_MIN');
        if ((isMin && v.abs() > 0.0001) || (!isMin && (v - 1.0).abs() > 0.0001)) {
          return true;
        }
      }
    }
    return false;
  }
}
