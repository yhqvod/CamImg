import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

/// 「立体」从一条粗竖带改成按五官分区重打光的守卫。
///
/// 报的现象：拖「立体」只有额头到鼻梁一条宽白带，两颊一压就像戴面具，
/// 完全没有商业软件那种鼻梁挺、苹果肌鼓、下颌收的三维感。
///
/// 像素蛋糕 40_FaceStereo 的做法是两张贴脸模板：gg 画 T 区 / 鼻梁 /
/// 鼻尖 / 苹果肌 / 下巴的高光，yy 画眼窝 / 鼻侧 / 鼻底 / 下颌 / 脸颊外缘
/// 的阴影，再用脸部解析把范围锁住。这里不复用素材，只按同一套解剖位置
/// 生成连续权重——模板是刚性的，侧脸会错位；跟 fq/fd 走才会随脸缩放。
///
/// 测试分两层：
/// 1. 源码守卫钉住六个高光区、五个阴影区、三道门控和「加法高光 / 乘法
///    阴影」的写回方式。谁把某个区注释掉或改回宽轴带，必须变红。
/// 2. 从 shader 正则读出椭圆的圆心与半径，用纯 Dart 复算几个解剖采样点
///    的相对大小。常量写死在测试里没有意义——shader 改了位置测试照样绿。
void main() {
  final frag = File('shaders/adjust.frag').readAsStringSync();

  String codeOnly(String s) => s
      .split('\n')
      .where((l) => !l.trimLeft().startsWith('//'))
      .join('\n');

  String sculptBlock() {
    const from = 'if (uSculpt > 0.5) {';
    const to = '// 亮眼：';
    final i = frag.indexOf(from);
    if (i < 0) throw StateError('找不到立体块入口');
    final j = frag.indexOf(to, i);
    if (j < 0) throw StateError('找不到立体块出口');
    return codeOnly(frag.substring(i, j));
  }

  final block = sculptBlock();

  double smoothstep(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// 从 GLSL 里读出 `faceEllipse(fq, vec2(cx*fd, cy*fd), vec2(rx*fd, ry*fd))`。
  /// 正则带变量名，避免把别的块的椭圆误认成脸部光影。
  Map<String, List<double>> readEllipses() {
    final re = RegExp(
        r'\b(tip|colum|cheek|chin|noseSide|noseBase|socket|jawEdge|cheekEdge)\s*=\s*'
        r'(?:max\(\s*)?faceEllipse\(fq,\s*vec2\(\s*(-?[\d.]+)(?:\s*\*\s*fd)?,\s*'
        r'(-?[\d.]+)(?:\s*\*\s*fd)?\),\s*vec2\(\s*([\d.]+)(?:\s*\*\s*fd)?,\s*'
        r'([\d.]+)(?:\s*\*\s*fd)?\)');
    final out = <String, List<double>>{};
    for (final m in re.allMatches(block)) {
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
    return 1 - smoothstep(0.55, 1.0, d);
  }

  /// 椭圆表每行记的是左半边那一个（max 的第一个参数），所以采样正半边
  /// 时要把横坐标翻成负的；中心在 x=0 的鼻尖、下巴不受影响。
  double hiAt(double x, double y) {
    var v = 0.0;
    for (final k in ['tip', 'colum', 'cheek', 'chin']) {
      v = math.max(v, ellipse(el[k]!, -x.abs(), y));
    }
    return v;
  }

  double sdAt(double x, double y) {
    var v = 0.0;
    for (final k in ['noseSide', 'noseBase', 'socket', 'jawEdge']) {
      v = math.max(v, ellipse(el[k]!, -x.abs(), y));
    }
    final edge = el['cheekEdge']!;
    return math.max(v, ellipse(edge, -x.abs(), y) * 0.60);
  }

  group('源码守卫', () {
    test('六个高光区与五个阴影区都在，旧宽轴带已移除', () {
      for (final k in [
        'tzone', 'bridge', 'tip', 'colum', 'cheek', 'chin',
        'noseSide', 'noseBase', 'socket', 'jawEdge', 'cheekEdge',
      ]) {
        expect(block.contains('float $k '), isTrue, reason: '缺了光影区 $k');
      }
      expect(block.contains('float axis ='), isFalse,
          reason: '退回中轴提亮 = 又变成一条宽白带');
      expect(block.contains('float sides ='), isFalse,
          reason: '退回两侧压暗 = 两颊发灰');
    });

    test('鼻梁是细线：宽度 0.05..0.15 眼距，不越过鼻翼', () {
      final m = RegExp(r'float bridge = \(1\.0 - smoothstep\(([\d.]+), ([\d.]+), ax\)\)')
          .firstMatch(block);
      expect(m, isNotNull, reason: '鼻梁高光没有独立的细线门限');
      expect(double.parse(m!.group(1)!), lessThanOrEqualTo(0.08));
      expect(double.parse(m.group(2)!), lessThanOrEqualTo(0.18));
    });

    test('额头 T 区上宽下窄，收在眉心以上', () {
      final m = RegExp(r'float tw = mix\(([\d.]+), ([\d.]+),')
          .firstMatch(block);
      expect(m, isNotNull);
      expect(double.parse(m!.group(1)!), greaterThan(double.parse(m.group(2)!)),
          reason: 'T 区必须在额头宽、到眉心收窄');
    });

    test('三道门控都在：脸域、中间调高光、中间调阴影', () {
      expect(block.contains('float faceGate ='), isTrue);
      expect(block.contains('float hl = smoothstep(0.32, 0.55, lq)'), isTrue);
      expect(block.contains('float sh = smoothstep(0.20, 0.40, lq)'), isTrue);
      expect(block.contains('float gate = faceGate * sm * amt'), isTrue);
      expect(block.contains('uSegOn > 0.5 ? sk : max(sk, 0.30)'), isTrue,
          reason: '高光没有掩码兜底时鼻梁一点都提不亮');
      expect(block.contains('float smd = max(sk, 0.55)'), isTrue,
          reason: '阴影跟着 sk 走就只剩两三成力度，等于没压');
    });

    test('高光是加法、阴影是乘法，且都乘同一道连续门控', () {
      expect(block, contains('c += vec3(0.060, 0.057, 0.053) * (hi * hl * gate)'));
      final m = RegExp(r'c \*= 1\.0 - \(([\d.]+) \* sd \* sh \* faceGate \* smd \* amt\)')
          .firstMatch(block);
      expect(m, isNotNull, reason: '阴影必须乘回去，不能加法涂黑');
      expect(double.parse(m!.group(1)!), greaterThan(0.055),
          reason: '阴影幅度小于高光的力度，中就只有高光没有影');
    });
  });

  group('解剖位置（常量从 shader 读出）', () {
    test('11 组椭圆全部解析到，半径为正', () {
      expect(el.keys.toSet(), equals({
        'tip', 'colum', 'cheek', 'chin',
        'noseSide', 'noseBase', 'socket', 'jawEdge', 'cheekEdge',
      }));
      for (final e in el.entries) {
        expect(e.value[2], greaterThan(0), reason: '${e.key} 横半径为 0');
        expect(e.value[3], greaterThan(0), reason: '${e.key} 纵半径为 0');
      }
    });

    test('鼻梁两侧是阴影不是高光，鼻尖反过来', () {
      expect(sdAt(0.25, 0.34), greaterThan(0.9));
      expect(hiAt(0.25, 0.34), lessThan(0.2));
      expect(hiAt(0, 0.79), greaterThan(0.9));
      expect(sdAt(0, 0.79), lessThan(0.2));
    });

    test('鼻底阴影落在鼻小柱高光下方，两者不叠', () {
      expect(el['noseBase']![1], greaterThan(el['colum']![1]),
          reason: '鼻底阴影必须在鼻小柱高光下面，叠了鼻尖会发脏');
      expect(sdAt(0, el['noseBase']![1]), greaterThan(0.9));
      expect(hiAt(0, el['noseBase']![1]), lessThan(0.2));
    });

    test('苹果肌高光与脸颊外缘阴影分开，眼窝只压不提', () {
      expect(hiAt(0.72, 0.52), greaterThan(0.9));
      expect(sdAt(1.02, 0.60), greaterThan(0.5));
      expect(hiAt(-0.50, -0.28), lessThan(0.2));
      expect(sdAt(-0.50, -0.28), greaterThan(0.9));
    });

    test('下巴高光在下颌缘阴影内侧，脖子两样都不吃', () {
      expect(hiAt(0, 1.56), greaterThan(0.9));
      expect(sdAt(0.62, 1.72), greaterThan(0.9));
      expect(hiAt(0, 2.20), lessThan(0.01));
      expect(sdAt(0, 2.20), lessThan(0.01));
    });
  });
}
