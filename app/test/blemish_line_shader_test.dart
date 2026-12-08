import 'dart:io';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/portrait_groups.dart';
import 'package:camimg/adjust/portrait_items.dart';
import 'package:flutter_test/flutter_test.dart';

/// 线状祛瑕（红血丝 / 双眼皮贴）与祛红眼的**契约**。
///
/// 这一批的失败模式全是「不报错、只是长在别处」：
///
/// - 参数漏进 `portrait_groups` → 面板里根本找不到，代码再对也没用；
/// - 漏进图标表 → 按下标兜底，三个图标挤到相邻项上（不报错）；
/// - 祛红眼写在 `uFaceOn` 门控**外面** → 风景照里「像眼睛的色块」被去红；
/// - 磨皮分区忘了在没有锚点时留 `zone = 1` → 整脸磨皮被乘成 0。
///
/// 所以这里读源码断言位置关系，不测数值。
void main() {
  final frag = File('shaders/adjust.frag').readAsStringSync();

  group('面板与图标', () {
    test('三项都在「祛除瑕疵」这一格里', () {
      final g = portraitGroups.firstWhere((e) => e.title == '祛除瑕疵');
      expect(g.keys, contains('blemishVein'));
      expect(g.keys, contains('blemishTape'));
      expect(g.keys, contains('redEye'));
    });

    test('每一项都有图标（漏了会按下标兜底、挤到相邻项上）', () {
      for (final k in const ['blemishVein', 'blemishTape', 'redEye']) {
        expect(portraitItemIcons.containsKey(k), isTrue, reason: '$k 没有图标');
      }
    });

    test('三项都是 0..100 的单向滑杆，默认 0', () {
      for (final k in const ['blemishVein', 'blemishTape', 'redEye']) {
        final p = AdjustSchema.byKey[k]!;
        expect(p.min, 0, reason: k);
        expect(p.max, 100, reason: k);
        expect(p.def, 0, reason: '$k 默认不是 0：老照片会被改样');
      }
    });

    test('三项都有说明文案，且互不相同', () {
      final hints = <String?>{
        for (final k in const ['blemishVein', 'blemishTape', 'redEye'])
          AdjustSchema.byKey[k]!.hint,
      };
      expect(hints.length, 3, reason: '三项共用同一句提示，用户分不清');
      for (final h in hints) {
        expect(h ?? '', isNotEmpty);
      }
    });
  });

  group('着色器', () {
    /// 取某个 uniform 的声明槽位（按注释里的数字，注释由声明顺序算出）。
    int slotOf(String name) {
      final m = RegExp('uniform float $name;\\s*//\\s*(\\d+)').firstMatch(frag);
      expect(m, isNotNull, reason: '着色器里没有 $name');
      return int.parse(m!.group(1)!);
    }

    test('三个 uniform 紧接在瑕疵参数之后，槽位与参数表一致', () {
      expect(slotOf('uBlemishVein'),
          AdjustSchema.floatIndexOf('blemishVein'));
      expect(slotOf('uBlemishTape'),
          AdjustSchema.floatIndexOf('blemishTape'));
      expect(slotOf('uRedEye'), AdjustSchema.floatIndexOf('redEye'));
      // 三者连续：中间插进别的 uniform，后面全部错位且不报错。
      expect(slotOf('uBlemishTape'), slotOf('uBlemishVein') + 1);
      expect(slotOf('uRedEye'), slotOf('uBlemishTape') + 1);
    });

    test('祛红眼写在 uFaceOn 门控里，否则风景照的色块会被去红', () {
      final redEye = frag.indexOf('if (uRedEye > 0.5) {');
      expect(redEye, greaterThan(-1), reason: '着色器里没有祛红眼');
      // `if (uFaceOn > 0.5) {` 在文件里出现多次（位移场、五官、磨皮各有
      // 一段），所以不能只取第一处——必须找**把这段包住**的那一处。
      const marker = 'if (uFaceOn > 0.5) {';
      var at = frag.indexOf(marker);
      var inside = false;
      while (at >= 0 && at < redEye) {
        if (_encloses(frag, at, redEye)) {
          inside = true;
          break;
        }
        at = frag.indexOf(marker, at + 1);
      }
      expect(inside, isTrue, reason: '祛红眼不在任何一处 uFaceOn 门控里');
    });

    test('红血丝按 R/G 判，不按亮度判', () {
      final block = _blockOf(frag, 'if (wVein > 0.004) {');
      expect(block, isNotNull);
      // 血丝的特征是「红」，明暗和周围差不多（实测脸颊 R/G 1.30–1.47、
      // 血丝 1.6–1.9，而亮度几乎一样）。按亮度判会把整片阴影一起改色。
      expect(block!.contains('/ max(c.g'), isTrue,
          reason: '没有用 R/G 比值判红——用亮度判不出血丝');
      // 1.30–1.44：皮肤 R/G 在 1.30 上下，血丝混合像素 1.40–1.60。
      // 上界必须**贴着**下界——写成 1.30–1.55 时血丝像素只拿到 0.36 的
      // 权重（实测滑杆 97 只降 12%），收到 1.44 之后同一点拿到 0.86。
      expect(block.contains('smoothstep(1.30, 1.44'), isTrue,
          reason: '红度门限不是实测的那一档');
    });

    test('祛红血丝只削「多出来的红」，绝不把 R 换成 G', () {
      final block = _blockOf(frag, 'if (wVein > 0.004) {');
      expect(block, isNotNull);
      final code = _stripComments(block!);
      // 替换式写法 `c.r = mix(c.r, max(c.g,c.b) * 1.02, k)` 在 k→1 时把
      // R 压到 G 以下，再叠上给 G 的补偿 → R/G < 1：睫毛整片变绿、脸颊
      // 上的血丝变成一条灰线。实测 97 档就长这样。
      expect(code.contains('c.r = mix('), isFalse,
          reason: '还在做 R→G 的替换：k 接近 1 时 R 会掉到 G 以下（绿睫毛）');
      expect(code.contains('max(0.0, c.r - max(c.g, c.b) * 1.30)'), isTrue,
          reason: '没有用「削掉超出部分」的单调写法——它才不会越界');
      expect(code.contains('c.r -= excess'), isTrue);
    });

    test('祛红血丝有亮度下限：睫毛与眉丝不参与', () {
      final block = _blockOf(frag, 'if (wVein > 0.004) {');
      expect(block, isNotNull);
      final code = _stripComments(block!);
      // 检测侧已经把眼睑 / 眉毛整块挖掉了，这里是第二道保险：换一张
      // 锚点偏了的照片时，至少不会把睫毛染成绿色。
      expect(code.contains('smoothstep(0.16, 0.34, lumaOf(c))'), isTrue,
          reason: '没有亮度下限：睫毛只有 0.10–0.20 的亮度，会被整片去红');
      expect(code.contains('* lit'), isTrue, reason: '算了 lit 但没乘进 k');
    });

    test('祛痘不再搬别处像素：只把亮度拉回周围皮肤（v1.3.53）', () {
      final block = _blockOf(frag, 'if (uBlemishOn > 0.5) {');
      expect(block, isNotNull);
      final code = _stripComments(block!);
      // 旧写法把 8 方向里「最亮 / 最暗」的样本整块换进来：均匀皮肤上会
      // 挑到眼白与油点，mix 完就是一枚没毛孔的白补丁。真机取证：祛痘
      // 拉满只改 2691 个像素，改的全是高光，痘一颗没动。
      expect(code.contains('mix(c, up,'), isFalse,
          reason: '还在把「最亮邻域」整块换进来');
      expect(code.contains('mix(c, dn,'), isFalse,
          reason: '还在把「最暗邻域」整块换进来');
      expect(code.contains('float ratio = clamp(lr / lcRaw'), isTrue,
          reason: '没有按周围皮肤做亮度归一');
      expect(code.contains('ringAvg(tuv, dt * 1.8)'), isTrue,
          reason: '少了外环：单环落在另一颗痘上时参考值会被带偏');
      expect(code.contains('c *= mix(1.0, ratio'), isTrue,
          reason: '必须用乘法保住色相与毛孔纹理');
      expect(code.contains('float safe ='), isTrue,
          reason: '极暗（睫毛 / 鼻孔）与极亮（眼白 / 高光）没有保险门控');
      // 胶带仍要有自己的换色路径，别一起删掉。
      expect(code.contains('clamp(wTape, 0.0, 1.0)'), isTrue);
    });

    test('两类线状按 A 的两个半区分流，滑杆不串台', () {
      final block = _blockOf(frag, 'if (uBlemishOn > 0.5) {');
      expect(block, isNotNull);
      final code = _stripComments(block!);
      // 曾经两类共用一个 `smoothstep(0.40, 0.85, bm.a)`。真机实测：只在
      // 上眼皮贴胶带的照片上把「祛双眼皮贴」拖到 100，胶带一个像素没变，
      // 脸颊 13 块亮斑（红血丝通道的点）被压暗了——串台是肉眼可见的。
      expect(RegExp(r'float\s+wVein\s*=\s*smoothstep\(0\.40,\s*0\.85,\s*aVein\)')
          .hasMatch(code), isTrue, reason: '血丝没走自己的权重');
      expect(RegExp(r'float\s+wTape\s*=\s*smoothstep\(0\.40,\s*0\.85,\s*aTape\)')
          .hasMatch(code), isTrue, reason: '胶带没走自己的权重');
      // 解码必须落在两个半区上（死区 0.49–0.51，见 blemish.dart 的 dot）。
      expect(code.contains('bm.a / 0.49'), isTrue,
          reason: '血丝没有按下半区解码');
      expect(code.contains('(bm.a - 0.51) / 0.49'), isTrue,
          reason: '胶带没有按上半区解码');
      // 兜底：任何一个权重都不许直接乘 `bm.a`。
      expect(RegExp(r'w(Tape|Vein)\s*=[^;]*bm\.a').hasMatch(code), isFalse,
          reason: '还有权重直接乘 bm.a ——两类会共用同一份掩码');
    });

    test('磨皮分区在没有人脸时必须退回 1.0', () {
      // zone 的初值必须是 1：默认 0 时整脸磨皮乘成 0（「磨皮失效」），
      // 而且只在没检测到人脸的图上出错——最难复现的那一类。
      expect(RegExp(r'float zone = 1\.0;').hasMatch(frag), isTrue,
          reason: 'zone 的初值不是 1.0，没有锚点时磨皮会整片失效');
      expect(frag.contains('amtDetail * skin * zone'), isTrue,
          reason: '面积算出来了但没乘进磨皮');
      // 混合强度必须走 amtDetail 而不是裸的 amtSmooth：皮肤质感的负值
      // 要靠它把磨皮本身加重（见 adjust.frag 那一段的注释），直接写
      // amtSmooth 会让负值方向和 0 逐像素相同。
      expect(frag.contains('float amtDetail'), isTrue,
          reason: '皮肤质感的负值分支没了，负值方向又会变成没反应');
      // T 区加、眼周减：两个方向都要有，只加不减等于没分区。
      expect(frag.contains('1.0 + 0.30 * tz'), isTrue);
      expect(frag.contains('0.58 * ez'), isTrue);
    });
  });
}

/// 从 `pos` 处的 `{` 开始，判断 `target` 是否在这对大括号内。
bool _encloses(String src, int openAt, int target) {
  var depth = 0;
  for (var i = openAt; i < src.length; i++) {
    final ch = src[i];
    if (ch == '{') depth++;
    if (ch == '}') {
      depth--;
      if (depth == 0) return target < i;
    }
    // 注释里的括号不算，否则一刀切会提前收尾。
    if (ch == '/' && i + 1 < src.length && src[i + 1] == '/') {
      final nl = src.indexOf('\n', i);
      if (nl < 0) break;
      i = nl;
    }
  }
  return false;
}

/// 从 `marker` 开始的一对大括号内的内容。
String? _blockOf(String src, String marker) {  final at = src.indexOf(marker);
  if (at < 0) return null;
  final open = src.indexOf('{', at);
  if (open < 0) return null;
  var depth = 0;
  for (var i = open; i < src.length; i++) {
    if (src[i] == '{') depth++;
    if (src[i] == '}') {
      depth--;
      if (depth == 0) return src.substring(open, i + 1);
    }
  }
  return null;
}

/// 去掉 `//` 行注释之后的代码。
///
/// 断言「不许出现某种写法」时必须先剥掉注释：注释里为了解释「为什么不能
/// 这么写」而引用了那段代码，直接 `contains` 会永远为真——测试照样绿，
/// 却什么都没守住。
String _stripComments(String src) {
  final out = StringBuffer();
  for (final line in src.split('\n')) {
    final at = line.indexOf('//');
    out.writeln(at < 0 ? line : line.substring(0, at));
  }
  return out.toString();
}
