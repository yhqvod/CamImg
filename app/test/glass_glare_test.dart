import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/portrait_groups.dart';

/// 眼镜反光（v1.3.36）。
///
/// 这一项**没有检测结果可用**：镜片反光是一大块连续的白，面积上千、
/// 长宽比接近 1，进不了瑕疵图。所以判据全在着色器里：两枚镜片椭圆 ×
/// 「很亮且几乎无彩」。这带来两个只有在离线才抓得到的风险：
///
/// 1. **白门开得太低**：眼白 luma 0.55–0.78，门槛落到 0.62 就把整片眼白
///    算进来，压完是一双死眼。这类错误在真机上「看着像磨皮重了」，
///    极难回溯到某一个门限。
/// 2. **镜片椭圆画错位置**：上沿顶到眉毛就是把眉压暗、下沿落到苹果肌就是
///    一块青。方向对、数值不对，全量测试照样绿。
///
/// 所以这里把椭圆参数**当着色器源码解析**再按解剖位置断言，而不是把数值
/// 抄一份到测试里——抄一份的话，改源码时测试不会红。
void main() {
  final src = File('shaders/adjust.frag').readAsStringSync();

  /// 截出「眼镜反光」那一段（从 `if (uGlassGlare > 0.5)` 到下一条注释块）。
  String block() {
    final start = src.indexOf('if (uGlassGlare > 0.5)');
    expect(start, greaterThan(0), reason: '找不到眼镜反光那一段');
    final end = src.indexOf('// 下颌线：沿下颌缘的一条暗带', start);
    expect(end, greaterThan(start), reason: '这一段的下一条注释变了，截取范围要跟着改');
    return src.substring(start, end);
  }

  group('参数与分组', () {
    test('glassGlare 在参数表里，范围 0..100、默认 0', () {
      final p = AdjustSchema.byKey['glassGlare'];
      expect(p, isNotNull);
      expect(p!.min, 0);
      expect(p.max, 100);
      expect(p.def, 0);
      // 默认 0 = 恒等变换：老照片重开不会突然被削掉一层白。
      expect(AdjustSchema.floatIndexOf('glassGlare'), 328);
    });

    test('排在「祛除瑕疵」里、紧跟祛红眼', () {
      final g = portraitGroups.firstWhere((g) => g.title == '祛除瑕疵');
      expect(g.keys, contains('glassGlare'));
      final i = g.keys.indexOf('glassGlare');
      expect(g.keys[i - 1], 'redEye',
          reason: '两者都是「眼睛那一块」，摆一起用户才找得到');
    });

    test('不靠瑕疵图也能拖：它不在检测依赖的键里', () {
      // 判据全在着色器里（椭圆 + 颜色）。如果它被算进「需要检测结果」的
      // 那一组，没有痘的干净照片上这一项会被置灰——而戴眼镜的人恰恰
      // 多半皮肤是干净的，等于把功能锁掉了。
      final bm = File('lib/pages/edit_page.dart').readAsStringSync();
      final m = RegExp(r'_blemishKeys = \{([\s\S]*?)\};').firstMatch(bm);
      expect(m, isNotNull);
      expect(m!.group(1), isNot(contains('glassGlare')));
    });
  });

  group('软肩：眼白不许被压灰，反光必须压下去', () {
    test('超出量的软门 0.10–0.22：眼白（超出 0.14）拿不到三成', () {
      // 这一项第一版写成「亮度阈值 + 压平」：阈值的软边落在镜片上，反光
      // 外沿只压掉一半，收出来是一枚蛋壳。改成「按超出本底多少」压之后，
      // 软门的起点就是眼白与反光的分界线——眼白比本底高 0.10–0.16，
      // 反光中心高 0.30–0.40。
      final m = RegExp(r'float drive = smoothstep\(([\d.]+), ([\d.]+), over\);')
          .firstMatch(src);
      expect(m, isNotNull, reason: 'drive 的写法变了，这条断言要跟着改');
      final lo = double.parse(m!.group(1)!);
      final hi = double.parse(m.group(2)!);
      expect(lo, greaterThanOrEqualTo(0.08),
          reason: '软门起点低于 0.08，眼白就会被当成反光一起压');
      expect(hi, lessThanOrEqualTo(0.34), reason: '终点太高时反光中心也拿不满');
      expect(_smoothstep(lo, hi, 0.14), lessThan(0.30),
          reason: '眼白比本底高 0.14 上下（实测 luma 0.65–0.78、本底 0.55）');
      expect(_smoothstep(lo, hi, 0.36), greaterThan(0.95),
          reason: '打爆的反光比本底高 0.3–0.4，必须拿满');
    });

    test('压缩系数 0.85：压掉大部分超出量，但不压成一块死的皮', () {
      // 必须是**减法**形式。写成 `base + over * (1 - f*k)` 时，over = 0
      // （所有比本底暗的像素）会算出 newL = base，再 `c *= newL/lc` 就是
      // 把暗部提到本底——倍数十几倍，整片镜片炸成橙蓝条纹（第三版实测）。
      final m = RegExp(r'float newL = lc - over \* \(([\d.]+) \* k\);')
          .firstMatch(src);
      expect(m, isNotNull, reason: '软肩的写法变了，这条断言要跟着改');
      expect(src, contains('c *= newL / max(lc, 1e-3);'));
      expect(src, isNot(contains('float newL = base + over')));
      final f = double.parse(m!.group(1)!);
      expect(f, greaterThanOrEqualTo(0.60), reason: '压得太轻 = 反光还在');
      expect(f, lessThanOrEqualTo(0.92), reason: '压满 = 一片没有毛孔的死区');
    });

    test('绝对亮度下限 ≥ 0.70：正常皮肤高光一格都不许动', () {
      // 只按「比本底亮多少」压会把整张脸压出**锐化感**：深色雀斑不动、
      // 亮皮肤变暗，相对反差反而拉大（第七版模拟器上，一张没戴眼镜的
      // 照片左颊全是白点）。所以再加一道绝对下限——只碰接近溢出的像素。
      // 实测这张脸最亮的皮肤 0.72、眼白 0.78，反光 0.95 以上。
      final m = RegExp(r'float blown = smoothstep\(([\d.]+), ([\d.]+), lc\);')
          .firstMatch(src);
      expect(m, isNotNull, reason: 'blown 的写法变了，这条断言要跟着改');
      final lo = double.parse(m!.group(1)!);
      final hi = double.parse(m.group(2)!);
      expect(lo, greaterThanOrEqualTo(0.70),
          reason: '下限落到 0.70 以下就会开始压皮肤高光');
      expect(_smoothstep(lo, hi, 0.69), lessThan(0.02));
      expect(_smoothstep(lo, hi, 0.95), greaterThan(0.90));
    });

    test('饱和像素不动：脸颊高光与镜片反光只能靠色相分开', () {
      // 实测脸颊高光 luma 0.856 / chroma 0.267，镜片反光 luma 0.99 /
      // chroma 0.02。两者亮度都在软门里，只有 saturation 分得开。
      final m = RegExp(
        r'float sk2 = 1\.0 - smoothstep\(([\d.]+), ([\d.]+), chromaOf\(c\)\);',
      ).firstMatch(src);
      expect(m, isNotNull);
      final c0 = double.parse(m!.group(1)!);
      expect(c0, greaterThanOrEqualTo(0.12),
          reason: '起点太低会把偏红的皮肤高光一起压，脸上一块块发灰');
      expect(1 - _smoothstep(c0, double.parse(m.group(2)!), 0.27), lessThan(0.10));
      expect(1 - _smoothstep(c0, double.parse(m.group(2)!), 0.02), greaterThan(0.95));
    });

    test('整段只在镜片窗口里生效，且落在地标门内', () {
      final b = block();
      expect(b.indexOf('lensWin'), lessThan(b.indexOf('smoothstep(0.10, 0.22, over)')),
          reason: '顺序必须是「先圈镜片、再算亮度」');
      // 整段必须落在 `if (uFaceOn > 0.5)` 的花括号里：没有地标就没有
      // 「镜片在哪」，拖滑杆应当零变化，而不是按画面中心瞎猜一对椭圆。
      expect(_insideFaceGate(src, src.indexOf('if (uGlassGlare > 0.5)')), isTrue,
          reason: '没有地标时这段必须整段关掉');
    });
  });

  group('镜片椭圆的解剖位置', () {
    /// 按着色器里的参数重算椭圆权重（与 faceEllipse 同一公式）。
    late List<List<double>> ell;
    setUpAll(() {
      final b = block();
      // faceEllipse(fq, vec2(±cx * fd, cy * fd), vec2(rx * fd, ry * fd))
      final re = RegExp(
        r'lensWin\(fq, vec2\(\s*(-?[\d.]+) \* fd,\s*(-?[\d.]+) \* fd\s*\),\s*'
        r'vec2\(\s*([\d.]+) \* fd,\s*([\d.]+) \* fd\s*\)\)',
        multiLine: true,
      );
      ell = [
        for (final m in re.allMatches(b))
          [for (var i = 1; i <= 4; i++) double.parse(m.group(i)!)],
      ];
      expect(ell.length, 2, reason: '两枚镜片');
    });

    /// lensWin 的收边区间，当着色器源码读——写死一份的话，改源码测试不会红。
    late List<double> edge;
    setUpAll(() {
      final m = RegExp(r'float lensWin[\s\S]{0,400}?smoothstep\(([\d.]+), ([\d.]+), length\(d\)\)')
          .firstMatch(src);
      expect(m, isNotNull, reason: 'lensWin 的写法变了，这条断言要跟着改');
      edge = [double.parse(m!.group(1)!), double.parse(m.group(2)!)];
      expect(edge[0], lessThan(edge[1]));
    });

    double wAt(double x, double y) {
      var w = 0.0;
      for (final e in ell) {
        final dx = (x - e[0]) / e[2];
        final dy = (y - e[1]) / e[3];
        final t = math.sqrt(dx * dx + dy * dy);
        var s = ((t - edge[0]) / (edge[1] - edge[0])).clamp(0.0, 1.0);
        final v = 1.0 - s * s * (3.0 - 2.0 * s);
        if (v > w) w = v;
      }
      return w;
    }

    test('盖住两只眼睛（眼中心在 ±0.50 眼距，权重接近 1）', () {
      expect(wAt(-0.50, 0.0), greaterThan(0.9));
      expect(wAt(0.50, 0.0), greaterThan(0.9));
    });

    test('够不到眉毛：眉在眼上方 0.55 眼距以外', () {
      // 眉一被压暗就是「把眉毛擦掉了一半」，比反光本身更显眼。
      expect(wAt(0.50, -0.62), lessThan(0.05));
      expect(wAt(-0.50, -0.62), lessThan(0.05));
    });

    test('落不到苹果肌：下沿在 +0.42 眼距以内', () {
      expect(wAt(0.50, 0.55), lessThan(0.05));
      expect(wAt(-0.50, 0.55), lessThan(0.05));
    });

    test('窗口边界落在反光外面：0.60×0.38 的镜片外沿权重仍是 1', () {
      // 这是上一版「蛋壳」的根因：窗口边界压在反光上，反光被压一半、
      // 外面那一圈还是白的，收出来是一枚亮环。窗口必须比镜片大。
      expect(wAt(0.55 + 0.60, 0.0), greaterThan(0.95));
      expect(wAt(0.55 - 0.60, 0.0), greaterThan(0.95));
      expect(wAt(0.55, -0.05 - 0.38), greaterThan(0.95));
      expect(wAt(0.55, -0.05 + 0.38), greaterThan(0.95));
    });

    test('左右对称', () {
      for (final y in [0.0, -0.2, 0.2]) {
        expect(wAt(-0.5, y), closeTo(wAt(0.5, y), 1e-9));
      }
    });
  });
}

/// `idx` 是否落在某个 `if (uFaceOn > 0.5) { ... }` 的花括号内。
///
/// 不做正则式的「出现过没有」——同一句话在文件里出现两次（皮肤一段、
/// 五官一段），只有后一段才包住镜片椭圆。
bool _insideFaceGate(String src, int idx) {
  const open = 'if (uFaceOn > 0.5) {';
  var from = 0;
  while (true) {
    final at = src.indexOf(open, from);
    if (at < 0) return false;
    var depth = 0;
    for (var i = at; i < src.length; i++) {
      final ch = src[i];
      if (ch == '{') depth++;
      if (ch == '}') {
        depth--;
        if (depth == 0) {
          if (idx > at && idx < i) return true;
          break;
        }
      }
    }
    from = at + open.length;
  }
}

/// GLSL 的 smoothstep。
double _smoothstep(double a, double b, double x) {
  final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
  return t * t * (3.0 - 2.0 * t);
}
