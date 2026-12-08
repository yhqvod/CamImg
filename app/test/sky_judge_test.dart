import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 换天空的「这块像素像不像天」判据。
///
/// 报的现象：一张**没有天空**的室内/街景图，蓝色招牌被染成蓝紫。
/// 根因是判据只有「蓝」一条（b − r 够大），而招牌、霓虹灯箱、LED 屏
/// 全是蓝，颜色这一项根本分不开。
///
/// 这一份测两件事：
/// 1. **红蓝比守卫在代码里**，而且只乘在 `blue` 上——不能提到 `cand`
///    外面（白天空走 `pale` 分支，红蓝比接近 1，提到外面虽不影响它，
///    但以后谁改 `pale` 门限就会连带削掉阴天）。
/// 2. **守卫的门限真的能把天和人造蓝分开**。门限是从 shader 源码里
///    正则读出来的，再用它跑一组色样。写死一份 0.12/0.26 在测试里
///    没有意义：谁把 shader 改成 0.02/0.05，测试照样全绿。
///
/// 试过、**没用**的一条路（别再走）：沿竖直方向向上采样，要求「上方
/// 也像天」。天空在画面上方是一片连续的场，物体是孤岛——听起来很对，
/// 但招牌挂在墙面上时，它的上方 5~10% 画面高就是天空。量出来招牌的
/// 「向上连续度」0.98，与天空的 1.00 分不开。要救只能把采样路径拉到
/// 整个画面上端，那等于把「地平线以下的天空」全部判掉。
void main() {
  final frag = File('shaders/adjust.frag').readAsStringSync();

  /// 剥掉整行注释再匹配：注释里故意引用了被否掉的写法。
  String codeOnly(String s) => s
      .split('\n')
      .where((l) => !l.trimLeft().startsWith('//'))
      .join('\n');

  String skyBlock() {
    const from = 'if (uSkyAmt > 0.5 && skyBgW > 0.002) {';
    const to = '// 高度以眼距为单位';
    final i = frag.indexOf(from);
    expect(i, greaterThan(0), reason: '找不到换天空块的入口：$from');
    final j = frag.indexOf(to, i);
    expect(j, greaterThan(i), reason: '找不到换天空块的结束锚点：$to');
    return codeOnly(frag.substring(i, j));
  }

  double smoothstep(double a, double b, double x) {
    final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  double luma(double r, double g, double b) =>
      0.2126 * r + 0.7152 * g + 0.0722 * b;

  group('判据写在 shader 里', () {
    test('blue 乘了红蓝比', () {
      final b = skyBlock();
      expect(
        RegExp(r'blue \*= smoothstep\([\d.]+, [\d.]+, o\.r / max\(o\.g, [\d.]+\)\)')
            .hasMatch(b),
        isTrue,
        reason: '少了色相守卫：招牌蓝与天色在 b−r 上完全一样，'
            '不乘红蓝比就一定把招牌染成蓝紫',
      );
    });

    test('守卫只乘在 blue 上，没有提到 cand 外面', () {
      final b = skyBlock();
      // cand = clamp(max(blue, pale), 0, 1) —— 若把守卫写在这一行后面
      // （cand *= ...），阴天白天空会被一起削掉。
      expect(RegExp(r'(cand|pale)\s*\*=').hasMatch(b), isFalse,
          reason: '守卫乘到了 pale/cand 上：白天空的红蓝比接近 1，'
              '阴天会整片失效');
      // 顺序：先 blue，再守卫，再 cand。
      final iBlue = b.indexOf('float blue =');
      final iGuard = b.indexOf('blue *= smoothstep(');
      final iCand = b.indexOf('float cand =');
      expect(iBlue, greaterThanOrEqualTo(0));
      expect(iGuard, greaterThan(iBlue), reason: '守卫必须在 blue 之后');
      expect(iCand, greaterThan(iGuard), reason: '守卫必须在 cand 之前');
    });

    test('红绿比分母有防除零', () {
      final b = skyBlock();
      // 纯黑像素 o.g = 0，直接除会出 inf/NaN，整块像素变黑或变白。
      expect(b.contains('max(o.g, 0.004)'), isTrue,
          reason: 'o.g 可能为 0（纯黑），除法必须有下限');
    });

    test('天空权重仍然吃掩码：人身上的蓝衣服不该被换', () {
      // 红蓝比挡不住蓝衣服（60,110,190 的红蓝比 0.32），挡住它的是
      // 分割掩码。这条断言防止有人为了「让蓝衣也换」把 skyBgW 去掉。
      expect(RegExp(r'float wk = skyBgW \* cand \* high').hasMatch(frag),
          isTrue,
          reason: '总权重必须是 skyBgW（不是人）× cand（像天）× high（高度）');
    });
  });

  group('门限的数值契约', () {
    /// 从 shader 读出门限，与实现同源。
    late double bA, bB, gA, gB, kA, kB, pA, pB, sA, sB;

    setUpAll(() {
      final b = skyBlock();
      final mBlue = RegExp(r'float blue = smoothstep\(([\d.]+), ([\d.]+), o\.b - o\.r\)')
          .firstMatch(b);
      final mGuard = RegExp(
              r'blue \*= smoothstep\(([\d.]+), ([\d.]+), o\.r / max\(o\.g, [\d.]+\)\)')
          .firstMatch(b);
      final mBlueCh =
          RegExp(r'blue \*= smoothstep\(([\d.]+), ([\d.]+), o\.b\)').firstMatch(b);
      final mPale = RegExp(
              r'float pale = smoothstep\(([\d.]+), ([\d.]+), l0\)\s*\*\s*'
              r'\(1\.0 - smoothstep\(([\d.]+), ([\d.]+), osat\)\)')
          .firstMatch(b);
      expect(mBlue, isNotNull, reason: '没匹配到 blue 的门限');
      expect(mGuard, isNotNull, reason: '没匹配到色相守卫的门限');
      expect(mBlueCh, isNotNull, reason: '没匹配到蓝通道下限的门限');
      expect(mPale, isNotNull, reason: '没匹配到 pale 的门限');
      bA = double.parse(mBlue!.group(1)!);
      bB = double.parse(mBlue.group(2)!);
      gA = double.parse(mGuard!.group(1)!);
      gB = double.parse(mGuard.group(2)!);
      kA = double.parse(mBlueCh!.group(1)!);
      kB = double.parse(mBlueCh.group(2)!);
      pA = double.parse(mPale!.group(1)!);
      pB = double.parse(mPale.group(2)!);
      sA = double.parse(mPale.group(3)!);
      sB = double.parse(mPale.group(4)!);
    });

    /// 按 shader 的门限算「这块像素像不像天」。
    double candOf(double r8, double g8, double b8) {
      final r = r8 / 255.0, g = g8 / 255.0, b = b8 / 255.0;
      final l = luma(r, g, b);
      final mx = [r, g, b].reduce((x, y) => x > y ? x : y);
      final mn = [r, g, b].reduce((x, y) => x < y ? x : y);
      final sat = (mx - mn) / (mx > 0.004 ? mx : 0.004);
      var blue = smoothstep(bA, bB, b - r);
      blue *= smoothstep(gA, gB, r / (g > 0.004 ? g : 0.004));
      blue *= smoothstep(kA, kB, b);
      final pale = smoothstep(pA, pB, l) * (1.0 - smoothstep(sA, sB, sat));
      return blue > pale ? blue : pale;
    }

    test('天空样本必须全部通过', () {
      // 都是照片里量过的真天色：晴空的红蓝比 0.30~0.45，蓝调时刻 0.25，
      // 阴天接近 1。守卫若把门限抬过 0.25，蓝调时刻会整片漏掉。
      const skies = {
        '晴空顶': (74.0, 132.0, 222.0),
        '晴空': (100.0, 160.0, 230.0),
        '晴空偏深': (60.0, 120.0, 200.0),
        '蓝调时刻': (30.0, 60.0, 120.0),
        '阴天白': (196.0, 214.0, 232.0),
        '薄云': (220.0, 226.0, 236.0),
      };
      for (final e in skies.entries) {
        final v = candOf(e.value.$1, e.value.$2, e.value.$3);
        expect(v, greaterThan(0.85),
            reason: '${e.key} 被判成「不是天」（cand=${v.toStringAsFixed(2)}）：'
                '换天空对真实天空失效');
      }
    });

    test('人造蓝必须全部挡掉', () {
      const fakes = {
        '招牌蓝 (26,88,208)': (26.0, 88.0, 208.0),
        'LED 蓝 (20,60,220)': (20.0, 60.0, 220.0),
        '纯蓝 (0,90,255)': (0.0, 90.0, 255.0),
        '深蓝布 (12,40,120)': (12.0, 40.0, 120.0),
        '浅一号的招牌 (40,100,210)': (40.0, 100.0, 210.0),
        // 这张不是「蓝」而是「暗」：藏青外套的 b−r 也是 0.098，与晴空
        // 同量级。挡住它的是蓝通道的绝对亮度（0.27 vs 天色的 0.47+）。
        // 模拟器上实测过：少了这条，整件外套被刷成黄昏色（逐像素差 72）。
        '深藏青衣服 (45,52,70)': (45.0, 52.0, 70.0),
      };
      for (final e in fakes.entries) {
        final v = candOf(e.value.$1, e.value.$2, e.value.$3);
        expect(v, lessThan(0.25),
            reason: '${e.key} 仍被判成天（cand=${v.toStringAsFixed(2)}）：'
                '招牌会被染成蓝紫');
      }
    });

    test('中性墙地不该进来', () {
      const neutrals = {
        '灰墙 (150,148,145)': (150.0, 148.0, 145.0),
        '水泥地 (110,108,104)': (110.0, 108.0, 104.0),
        '沥青 (78,78,80)': (78.0, 78.0, 80.0),
      };
      for (final e in neutrals.entries) {
        final v = candOf(e.value.$1, e.value.$2, e.value.$3);
        expect(v, lessThan(0.05),
            reason: '${e.key} 被判成天（cand=${v.toStringAsFixed(2)}）');
      }
    });

    test('守卫只是「削」，不是「删」：蓝调时刻要留下大半', () {
      // 门限抬得太狠的代价是「换不干净」——天空留一圈原色。
      // 蓝调时刻的红绿比是 0.50，它必须还留 0.8 以上。
      final guard = smoothstep(gA, gB, 0.50);
      expect(guard, greaterThan(0.8),
          reason: '守卫门限 ($gA, $gB) 把蓝调时刻砍到了 '
              '${guard.toStringAsFixed(2)}：深蓝天空会只剩一圈浅色');
    });
  });
}
