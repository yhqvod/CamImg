import 'dart:typed_data';

import '../adjust/cube_lut.dart';

/// Lightroom XMP 里 `<crs:Look>` 的还原结果。
///
/// 曾经这里只做一件事：判断「要不要在导入提示里写一行未导入」。真实情况是
/// Look 分三种，混在一起提示既不准确也帮不上忙：
/// ① `Stubbed="true"` —— 只是引用 Adobe 内置配置文件（Adobe Color 等），
///    文件里**没有表**，也没有额外效果，不该报「未导入」；
/// ② 内嵌明文查找表 —— 1D `LookTable` 或 3D `RGBTable`，能真的转成 3D LUT，
///    走 App 已有的 `lutId` 管线生效；
/// ③ 只有名字、没有表 —— 查本机 LUT 库里有没有同名 `.cube`，有就自动绑定，
///    没有就明确告诉用户「导入同名 .cube 后可生效」。
///
/// Adobe 还有一类 `crs:Table_<hash>` / `CompressedSettings` 私有压缩串，
/// 它是私有二进制编码（多用于笔触压缩），仓库里没有解码器，也不会被当成
/// 明文表误读——绝不伪造一个「看起来生效」的假效果。
class XmpLook {
  /// `crs:Name`，如 "Adobe Color" / "My Film Look"。
  final String name;

  /// `crs:Amount`，0..1。生成 LUT 时按它把表输出与恒等做混合。
  final double amount;

  /// 只是名字引用，无表无效果。
  final bool stubbed;

  /// 内嵌明文表转出来的 3D LUT；null 表示这个文件里没有可解析的表。
  final CubeLutData? table;

  /// 表里是否含 3D 数据（否则是逐通道 1D 表）。
  final bool is3d;

  /// 内嵌表的三元组数量，导入提示与测试会用到。
  final int tripleCount;

  const XmpLook({
    required this.name,
    required this.amount,
    required this.stubbed,
    required this.table,
    required this.is3d,
    required this.tripleCount,
  });

  static const none = XmpLook(
    name: '',
    amount: 1,
    stubbed: false,
    table: null,
    is3d: false,
    tripleCount: 0,
  );

  bool get hasTable => table != null;

  /// 需要去 LUT 库里按名字找同名 `.cube` 的用户自定义配置文件。
  bool get needsBinding =>
      name.isNotEmpty && !stubbed && table == null;

  bool get isEmpty => name.isEmpty;
}

class XmpLookParser {
  XmpLookParser._();

  /// 生成 LUT 的边长：1D 表用 17³，够细腻又不会让纹理过大。
  static const int default1dSize = 17;

  static XmpLook parse(String text) {
    final block = RegExp(r'<crs:Look>([\s\S]*?)</crs:Look>').firstMatch(text);
    if (block == null) {
      // 老版本预设只写一个 crs:CameraProfile 名字，没有 <crs:Look> 块。
      // Adobe 内置的两个标准配置文件没有额外效果，其余按「需按名绑定」处理。
      final pm =
          RegExp(r'crs:CameraProfile\s*=\s*"([^"]*)"').firstMatch(text);
      final p = pm?.group(1)?.trim() ?? '';
      if (p.isEmpty || p == 'Adobe Standard' || p == 'Adobe Color') {
        return XmpLook.none;
      }
      return XmpLook(
        name: p,
        amount: 1,
        stubbed: false,
        table: null,
        is3d: false,
        tripleCount: 0,
      );
    }
    final body = block.group(1)!;

    final attrs = <String, String>{};
    for (final m
        in RegExp(r'([A-Za-z0-9_:]+)\s*=\s*"([^"]*)"').allMatches(body)) {
      attrs.putIfAbsent(m.group(1)!, () => m.group(2)!);
    }
    final name = (attrs['crs:Name'] ?? '').trim();
    final stubbed = (attrs['crs:Stubbed'] ?? '').toLowerCase() == 'true';
    final amount = (double.tryParse(
                (attrs['crs:Amount'] ?? '1').trim().replaceAll(',', '.')) ??
            1)
        .clamp(0.0, 1.0);

    // 明文表只从元素**内容**里取数，避免把标签上的 Version="3" 之类也读进去。
    final lookTriples = _triples(_elementNumbers(text, 'LookTable'));
    final rgbTriples = _triples(_elementNumbers(text, 'RGBTable'));
    final triples = rgbTriples.length >= lookTriples.length
        ? rgbTriples
        : lookTriples;
    final is3d = rgbTriples.length >= lookTriples.length && triples.isNotEmpty;

    final table = triples.isEmpty
        ? null
        : _buildLut(triples, is3d, amount, name.isEmpty ? 'Look' : name);

    return XmpLook(
      name: name,
      amount: amount,
      stubbed: stubbed,
      table: table,
      is3d: is3d,
      tripleCount: triples.length,
    );
  }

  /// 取 `<crs:Tag>…</crs:Tag>` 内容里的所有浮点数。
  static List<double> _elementNumbers(String text, String tag) {
    final m = RegExp('<crs:$tag>([\\s\\S]*?)</crs:$tag>').firstMatch(text);
    if (m == null) return const [];
    final out = <double>[];
    for (final n
        in RegExp(r'-?\d+(?:\.\d+)?(?:[eE][-+]?\d+)?')
            .allMatches(m.group(1)!)) {
      final d = double.tryParse(n.group(0)!);
      if (d != null) out.add(d);
    }
    return out;
  }

  static List<List<double>> _triples(List<double> v) {
    final out = <List<double>>[];
    for (var i = 0; i + 2 < v.length; i += 3) {
      out.add([
        v[i].clamp(0.0, 1.0),
        v[i + 1].clamp(0.0, 1.0),
        v[i + 2].clamp(0.0, 1.0)
      ]);
    }
    return out;
  }

  /// 判断三元组数量是不是一个合法的立方数（2³..65³），是则按 3D 表解释。
  static int? _cubeSize(int n) {
    for (var s = 2; s <= 65; s++) {
      if (s * s * s == n) return s;
    }
    return null;
  }

  static CubeLutData? _buildLut(
    List<List<double>> triples,
    bool is3d,
    double amount,
    String title,
  ) {
    final n = triples.length;
    if (n < 2) return null;
    final cube = is3d ? _cubeSize(n) : null;
    // 声明成 3D 但个数不是立方数时，退回逐通道 1D 解释，别直接丢掉整张表。
    final size = cube ?? default1dSize;
    if (size > 65) return null;

    final rgba = Uint8List(size * size * size * 4);
    for (var b = 0; b < size; b++) {
      for (var g = 0; g < size; g++) {
        for (var r = 0; r < size; r++) {
          final ri = r / (size - 1);
          final gi = g / (size - 1);
          final bi = b / (size - 1);
          double outR;
          double outG;
          double outB;
          if (cube != null) {
            // .cube 顺序：r 变化最快、g 次之、b 最慢。
            final t = triples[b * cube * cube + g * cube + r];
            outR = t[0];
            outG = t[1];
            outB = t[2];
          } else {
            outR = _lerp(triples, 0, ri);
            outG = _lerp(triples, 1, gi);
            outB = _lerp(triples, 2, bi);
          }
          // crs:Amount 在这里烘焙进表：App 的 lutStrength 归预设强度滑块管，
          // 不能拿它再表达一次 Look 的混合量。
          final o = ((g * (size * size)) + (b * size + r)) * 4;
          rgba[o] = _byte(ri + (outR - ri) * amount);
          rgba[o + 1] = _byte(gi + (outG - gi) * amount);
          rgba[o + 2] = _byte(bi + (outB - bi) * amount);
          rgba[o + 3] = 255;
        }
      }
    }
    return CubeLutData(size: size, rgba: rgba, title: title);
  }

  static double _lerp(List<List<double>> t, int col, double x) {
    final pos = x.clamp(0.0, 1.0) * (t.length - 1);
    final i = pos.floor().clamp(0, t.length - 1);
    final j = (i + 1).clamp(0, t.length - 1);
    final f = pos - i;
    return t[i][col] * (1 - f) + t[j][col] * f;
  }

  static int _byte(double v) => (v * 255).round().clamp(0, 255);
}
