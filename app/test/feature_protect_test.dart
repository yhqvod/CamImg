import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

/// 「五官保护区」守卫（第 112 轮）。
///
/// 报的现象：磨皮一开，眼睛、眉毛、唇线、鼻孔跟着一起被抹平，出来像
/// 戴面具。查下来不是磨皮公式的问题——`zone` 已经给眼周/唇周降了力，
/// 但另外三项（明暗平整 / 匀肤 / 美白）只有 `skin` 一层颜色权重；有分割
/// 掩码时 `skinAt` 的下限被抬到 0.30，五官像素照样被当皮肤处理。
///
/// 测试分三层，全都不是「常量写死在测试里」的假守卫：
/// 1. 源码守卫钉住保护区只乘一次、且乘在四项美颜之前（防「算了没用」、
///    也防「只挂了磨皮一项」）；
/// 2. 椭圆参数从 shader 正则读出，再用纯 Dart 复算解剖采样点的保留率；
/// 3. 保护区必须比 `zone` 的眼周/唇周**小一圈**（防把眼袋法令纹一起护住）。
void main() {
  final frag = File('shaders/adjust.frag').readAsStringSync();

  String codeOnly(String s) => s
      .split('\n')
      .where((l) => !l.trimLeft().startsWith('//'))
      .join('\n');

  // 美颜块：从 beautyMax 那道门到「按分割掩码生效的区域效果」之前。
  String block() {
    const from = 'float beautyMax = max(max(uBeautyAuto,';
    const to = '// 0.62 按分割掩码生效的区域效果';
    final i = frag.indexOf(from);
    if (i < 0) throw StateError('找不到美颜块入口');
    final j = frag.indexOf(to, i);
    if (j < 0) throw StateError('找不到美颜块出口');
    return codeOnly(frag.substring(i, j));
  }

  final src = block();

  double smoothstep(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// 读 `faceEllipse(fq, vec2(cx*fd, cy*fd), vec2(rx*fd, ry*fd))`。
  /// 每行记的是左半边那一个（max 的第一个参数），采样取正半边靠 abs
  /// 落到镜像上——左右本来就是对称的。
  Map<String, List<double>> readEllipses() {
    final re = RegExp(
        r'\b(eyeCore|browCore|lipCore|nostrilCore|ez|lz)\s*=\s*'
        r'(?:max\(\s*)?faceEllipse\(fq,\s*vec2\(\s*(-?[\d.]+)(?:\s*\*\s*fd)?,\s*'
        r'(-?[\d.]+)(?:\s*\*\s*fd)?\),\s*vec2\(\s*([\d.]+)(?:\s*\*\s*fd)?,\s*'
        r'([\d.]+)(?:\s*\*\s*fd)?\)');
    final out = <String, List<double>>{};
    for (final m in re.allMatches(src)) {
      out[m.group(1)!] = [
        double.parse(m.group(2)!),
        double.parse(m.group(3)!),
        double.parse(m.group(4)!),
        double.parse(m.group(5)!),
      ];
    }
    return out;
  }

  final el = readEllipses();

  double ellipse(List<double> p, double x, double y) {
    final d = math.sqrt(math.pow((x - p[0]) / p[2], 2) +
        math.pow((y - p[1]) / p[3], 2));
    return 1.0 - smoothstep(0.55, 1.0, d);
  }

  /// 复算 `featureKeep = 1 - 0.88 * max(四组椭圆)`。
  /// 系数也从 shader 读，改强度时几何断言会跟着变，不会「一起绿」。
  /// 表里存的是每组的**左半边**那一个椭圆（max 的第一个参数），所以
  /// 正负半边都要算一遍——左右本来就是镜像对称的。
  double keepAt(double x, double y) {
    var f = 0.0;
    for (final k in ['eyeCore', 'browCore', 'lipCore', 'nostrilCore']) {
      final p = el[k]!;
      f = math.max(f, math.max(ellipse(p, x, y), ellipse(p, -x, y)));
    }
    final m = RegExp(r'featureKeep\s*=\s*1\.0\s*-\s*([\d.]+)\s*\*\s*feature')
        .firstMatch(src);
    if (m == null) throw StateError('找不到 featureKeep 赋值');
    return 1.0 - double.parse(m.group(1)!) * f;
  }

  test('四个五官区都在，且强度不是零', () {
    for (final k in ['eyeCore', 'browCore', 'lipCore', 'nostrilCore']) {
      expect(el.containsKey(k), isTrue, reason: '$k 椭圆被摘掉了');
    }
    expect(src, contains('float feature = max(max(eyeCore, browCore),'));
    final m = RegExp(r'featureKeep\s*=\s*1\.0\s*-\s*([\d.]+)\s*\*\s*feature')
        .firstMatch(src);
    expect(m, isNotNull);
    expect(double.parse(m!.group(1)!), greaterThan(0.70),
        reason: '系数太小，保护区等于没生效');
    expect(double.parse(m.group(1)!), lessThan(1.0),
        reason: '归零会留下没磨过的原图孤岛');
  });

  test('无锚点时恒为 1：老照片、无人脸的风景照行为不变', () {
    expect(src, contains('float featureKeep = 1.0;'));
    final decl = src.indexOf('float featureKeep = 1.0;');
    final gate = src.indexOf('if (uFaceOn > 0.5) {');
    final assign = src.indexOf('featureKeep = 1.0 -');
    expect(decl, lessThan(gate), reason: '默认值必须 declaration 在门控之前');
    expect(assign, greaterThan(gate),
        reason: '只允许在有人脸锚点时改它，否则风景照会被误伤');
  });

  test('一处乘下去，四项美颜全部在它之后', () {
    final mul = src.indexOf('skin *= featureKeep;');
    expect(mul, greaterThan(0), reason: '算了保护区却没乘到 skin 上');
    final uses = <String, int>{
      '磨皮': src.indexOf('clamp(amtDetail * skin * zone'),
      '明暗平整': src.indexOf('float lv = uSkinLevel / 100.0 * 0.85 * skin'),
      '匀肤': src.indexOf('float ce = clamp(amtEven * skin'),
      '美白': src.indexOf('float lift ='),
    };
    for (final e in uses.entries) {
      expect(e.value, greaterThan(0), reason: '${e.key} 使用点找不到');
      expect(e.value, greaterThan(mul),
          reason: '${e.key} 排在保护区之前，等于没被保护');
    }
    // 乘一次就够；乘两次会把五官压到 0.12²，同时也说明有人各挂一份。
    expect('skin *= featureKeep'.allMatches(src).length, 1);
  });

  test('五官本体几乎不处理，周围该磨的地方照磨', () {
    // 瞳孔 / 眉心 / 唇心 / 鼻孔：保护区中心，只剩 12% 处理力度。
    for (final p in [
      [0.52, 0.00],
      [0.56, -0.56],
      [0.00, 1.18],
      [0.20, 0.95],
    ]) {
      expect(keepAt(p[0], p[1]), lessThan(0.20),
          reason: '(${p[0]}, ${p[1]}) 是五官本体，不该被当皮肤处理');
    }
    // 脸颊 / 额头 / 下巴 / 鼻梁 / 鼻尖 / 眼窝：这些正是要磨、要打光的地方。
    for (final p in [
      [0.90, 0.50],
      [0.00, -1.10],
      [0.00, 1.70],
      [0.00, 0.30],
      [0.00, 0.79],
      [0.50, -0.28],
    ]) {
      expect(keepAt(p[0], p[1]), greaterThan(0.95),
          reason: '(${p[0]}, ${p[1]}) 被误护住了');
    }
  });

  test('保护区比 zone 的眼周/唇周小一圈，眼袋与法令纹仍可磨', () {
    for (final k in ['ez', 'lz']) {
      expect(el.containsKey(k), isTrue);
    }
    final eye = el['eyeCore']!;
    final zoneEye = el['ez']!;
    expect(eye[2], lessThan(zoneEye[2]));
    expect(eye[3], lessThan(zoneEye[3]));
    final lip = el['lipCore']!;
    final zoneLip = el['lz']!;
    expect(lip[2], lessThan(zoneLip[2]));
    expect(lip[3], lessThan(zoneLip[3]));

    expect(keepAt(0.52, 0.40), greaterThan(0.90), reason: '眼袋被护住了');
    expect(keepAt(0.45, 1.30), greaterThan(0.90), reason: '法令纹被护住了');
  });

  test('保护区跟着锚点走，不是刚性像素模板', () {
    for (final k in ['eyeCore', 'browCore', 'lipCore', 'nostrilCore']) {
      final i = src.indexOf('float $k =');
      expect(i, greaterThan(0), reason: '$k 定义找不到');
      final seg = src.substring(i, math.min(i + 300, src.length));
      expect('* fd'.allMatches(seg).length, greaterThanOrEqualTo(3),
          reason: '$k 的圆心/半径没乘 fd，换脸或换角度就会错位');
    }
  });
}
