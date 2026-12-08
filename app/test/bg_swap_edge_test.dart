import 'dart:io';

import 'package:camimg/adjust/seg_mask.dart';
import 'package:flutter_test/flutter_test.dart';

/// 换背景在**过渡带**上的两件事：颜色从哪来、软化半径多大。
///
/// 两条都是真机上量出来的错，不是代码风格：
///
/// v1.3.40 装机（PLK110）后在蓝色招牌前的人像上把换背景拉到 100，头顶
/// 挂出一圈青蓝描边。量过渡带：纯绿底 (121,176,120)、黑发 (28,27,46)，
/// 正常混合的中点应当是 (75,102,83)、B−R 只 +8，实测均值 (103,144,134)、
/// **B−R = +31**。同一张图进证件照、裁切放大 3.35 倍，这圈就变成 10 个
/// 屏幕像素宽的蓝带。
///
/// 根因是 `mix(c, target, bgk)`：过渡带里的 `c` 本身已经是「前景·a +
/// 原背景·(1−a)」，再往新底色混一次，原背景按 (1−bgk) 整份留了下来。
/// 正确写法是先扣后补（加减式），见下面第一条断言。
void main() {
  final frag = File('shaders/adjust.frag').readAsStringSync();

  String slice(String from, String to) {
    final i = frag.indexOf(from);
    expect(i, greaterThan(0), reason: '找不到锚点：$from');
    final j = frag.indexOf(to, i);
    expect(j, greaterThan(i), reason: '找不到结束锚点：$to');
    return frag.substring(i, j);
  }

  /// 去掉整行注释再断言。
  ///
  /// 注释里故意引用了错误写法（`mix(c, target, bgk)` 这段历史），不剥掉
  /// 就会把自己写的说明当成代码命中。
  String codeOnly(String s) => s
      .split('\n')
      .where((l) => !l.trimLeft().startsWith('//'))
      .join('\n');

  group('换背景：先扣原背景，再补新底色', () {
    String block() => slice(
          'if (uBgSwap > 0.5 && segm.a > 0.002) {',
          '// 背景色相 / 背景明度',
        );

    test('合成用加减式，不是把原图直接往新底色混', () {
      final b = codeOnly(block());
      // mix(c, target, bgk) 在过渡带里等于「原背景 × (1-bgk) 留着」，
      // 原背景是蓝的就留一圈蓝。
      expect(b.contains('mix(c, target, bgk'), isFalse,
          reason: '换背景又退回 mix(c, target, ...)：原背景会留在过渡带里，'
              '蓝背景上就是一圈蓝描边');
      expect(b.contains('(target - bgOld)'), isTrue,
          reason: '没做「扣掉原背景、补上新底色」的加减式');
      expect(b.contains('c = c + (target - bgOld)'), isTrue,
          reason: '加减式的落点不对：必须是 c = c + (target - bgOld) * k');
    });

    test('bgOld 真的采到了邻居的背景色，不是把 c 当背景色', () {
      final b = codeOnly(block());
      // 只写 `vec3 bgOld = c;` 而不去采样，加减式就退化成 0，等于没修。
      expect(b.contains('normalize(gdir)'), isTrue,
          reason: '没有沿掩码梯度往外走，采不到「邻居的背景色」');
      expect(RegExp(r'vec3 bgN = texture\(uImage').hasMatch(b), isTrue,
          reason: 'bgN 没有从原图采样，加减式恒为 0');
      // 纯背景区梯度为 0，必须有兜底，否则 normalize(0) 会出 NaN。
      expect(b.contains('vec3 bgOld = c;'), isTrue,
          reason: '梯度为 0 时没有兜底，normalize(0) 会污染整片纯背景');
      expect(b.contains('length(gdir) > 0.02'), isTrue,
          reason: '没判梯度的模长就直接 normalize');
    });

    test('反解覆盖率这条路试过，是死路，别重试', () {
      final b = codeOnly(block());
      // v1.3.42 试过用像素自己反解覆盖率：
      //     a = ⟨orig − bg, fg − bg⟩ / |fg − bg|²
      // 真机结果：偏差 +20.9 → 12.8，但**头发上冒出黄绿色颗粒**——纯头发
      // 的灰在「黑→绿」线上投影出 0.28 的背景占比，与真正该换掉的蓝招牌
      // 像素（0.29）不可分，背景被硬塞进纯前景。比原来那圈蓝更难看。
      expect(b.contains('bgFrac'), isFalse,
          reason: '又把投影反解加回来了：深色前景会投影出虚高的背景占比，'
              '头发上会冒出背景色颗粒。真机验过一次，别重试');
      expect(b.contains('dot(orig - bgN'), isFalse,
          reason: '又在做三通道投影反解：这个场景里它与「灰头发」不可分');
    });

    test('纯背景区用自己当 bgOld，否则底色会浮出原背景的残影', () {
      final b = codeOnly(block());
      // 这条是 v1.3.41 第一次真机之外验证时抓到的：加减式在 bgk=1 处
      // 算 `c + (target - 邻居)`，邻居与原背景有渐变差时就不等于 target。
      // 模拟器实测纯绿底标准差从 0.2 涨到 8，整片底色发脏。
      //
      // 系数直接用 bgk，别改成 smoothstep：v1.3.42 试过
      // `smoothstep(0.55, 0.90, bgk)`，想让它更彻底地等于 target，真机
      // 反而把纯背景标准差从 1.11 推到 1.54——bgk 在 0.7~0.9 被打得比
      // 自身还小，更多地采了邻居。
      expect(b.contains('mix(bgN, c, bgk)'), isTrue,
          reason: '纯背景区没有退回 c：底色会叠上原背景的渐变残影');
      // 用 smoothstep 重映射这个系数只会让 0.7~0.9 段更脏（真机验过）。
      expect(b.contains('mix(bgN, c, smoothstep'), isFalse,
          reason: '又把混合系数 remap 了一遍：bgk 中段被压小，纯背景变脏');
    });
  });

  group('软化半径必须跟着 texSize 走', () {
    test('segSoftBg 里的除数就是 SegMask.texSize', () {
      // 写成 `1.0 / 384.0` 的后果：v1.3.40 把 texSize 提到 512 时软化半径
      // 从 1.6 个纹素缩到 1.2 个，边缘比设计值硬一档。屏幕像素上只差
      // 零点几，但那圈过渡本来就只有两三像素。
      final expectDiv = '1.0 / ${SegMask.texSize}.0';
      expect(frag.contains(expectDiv), isTrue,
          reason: 'segSoftBg 的软化半径没跟着 SegMask.texSize（现在 '
              '${SegMask.texSize}）走：找不到 `$expectDiv`');
      expect(frag.contains('1.0 / 384.0'), isFalse,
          reason: '还留着写死的 384：texSize 早已是 ${SegMask.texSize}');
      expect(frag.contains('1.0 / 96.0'), isFalse,
          reason: '还留着写死的 96：格数早已是 ${SegMask.size}');
    });

    test('半径是 1.6 个纹素，别放大成剪纸边', () {
      final i = frag.indexOf('float segSoftBg(vec2 uv) {');
      expect(i, greaterThan(0));
      final block = frag.substring(i, frag.indexOf('}', i));
      expect(block.contains('* 1.6'), isTrue,
          reason: '软化半径变了：放大到 3 以上头发丝会糊成一片剪纸边');
    });
  });
}
