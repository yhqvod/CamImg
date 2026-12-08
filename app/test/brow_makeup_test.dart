import 'dart:io';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/adjustments.dart';
import 'package:flutter_test/flutter_test.dart';

/// 眉妆在**着色器**里的契约。
///
/// 眉妆是「按几何画颜料」的第一例：位置来自地标、形状来自三点插值、
/// 颜色来自原像素压暗。三件事任何一件写错都不会报错——面板照常有值，
/// 画面上只是「什么都没发生」或者「眉毛位置歪了」。所以逐条钉住。
void main() {
  final frag = File('shaders/adjust.frag').readAsStringSync();
  final code = frag
      .replaceAll(RegExp(r'//[^\n]*'), '')     // 去注释，只测真的代码
      .replaceAll(RegExp(r'"[^"]*"'), '');     // 去字符串

  group('默认值恒等', () {
    test('四项默认值都是 0：老照片一个像素都不动', () {
      for (final k in ['browTint', 'browArch', 'browWeight', 'browTone']) {
        expect(Adjustments.zero.get(k), 0, reason: '$k 的默认值不是 0');
        expect(AdjustSchema.byKey[k]!.def, 0);
      }
    });

    test('整段只有一个开关：眉影', () {
      // 如果给「眉峰」也加一个 `if (uBrowArch > 0.5)`，就会出现「眉影为 0、
      // 但有符号的眉峰把画面改了」这种反直觉的组合。四项共用一个门最省事，
      // 也最好解释：眉影是笔，另外三项是笔的参数。
      expect(code.contains('if (uBrowTint > 0.5 && uBrowOn > 0.5)'), isTrue);
      for (final u in ['uBrowArch', 'uBrowWeight', 'uBrowTone']) {
        expect(RegExp('if \\($u >').hasMatch(code), isFalse,
            reason: '$u 不该有独立的开关门');
      }
    });
  });

  group('位置', () {
    test('眉妆块落在 uFaceOn 门控里', () {
      final gate = code.indexOf('if (uFaceOn > 0.5) {');
      final block = code.indexOf('if (uBrowTint > 0.5 && uBrowOn > 0.5)');
      expect(gate, greaterThanOrEqualTo(0));
      expect(block, greaterThan(gate), reason: '眉妆块跑到人脸门控之外了');
      // 而且要在口红之前结束——脸上的作画顺序是「眉 → 颊 → 唇」。
      expect(block, lessThan(code.indexOf('if (uLipTint > 0.5)')));
    });

    test('三个点必须换成面部坐标再算，否则横构图会把色带拉成一条片', () {
      for (final u in [
        'uBrowLH', 'uBrowLA', 'uBrowLT',
        'uBrowRH', 'uBrowRA', 'uBrowRT',
      ]) {
        expect(code.contains('faceSpace(vec2(${u}x, ${u}y))'), isTrue,
            reason: '$u 没有过 faceSpace，画幅比例一变色带就会被拉扁');
      }
    });

    test('没有地标就不画（uBrowOn）', () {
      // 眉形猜不出位置：三点全落在 (0.5, 0.5) 时会画在脸正中间。
      expect(code.contains('uBrowOn'), isTrue);
    });
  });

  group('形状', () {
    test('过三点插值：拉格朗日系数 + 眉峰位置夹紧', () {
      expect(code.contains('float browBand(vec2 q, vec2 head, vec2 apex, vec2 tail'),
          isTrue);
      expect(code.contains('1.0 / (ms * (ms - 1.0))'), isTrue,
          reason: '缺少拉格朗日基函数的系数');
      // 眉峰取的是「眉毛最高那个点」，侧头时会落到端点上，不夹紧会炸成无穷大。
      expect(RegExp(r'clamp\(dot\(apex - head, ux\) / L, 0\.\d+, 0\.\d+\)')
          .hasMatch(code), isTrue);
    });

    test('眉峰幅度 0.10 倍眉长，线宽 0.088 倍且随滑杆 0.55 缩放', () {
      // 三个数字都是几何约定，不是随手写的：0.20 是「还能看出是同一条眉」
      // 的上限；0.078 是照真机量出来的（测试图眉毛厚 24px、眉长 115px，
      // 半线宽要 0.1 才盖得住，取 0.078 让羽化边压在毛上）；0.55 让粗细
      // 在 0.035~0.121 之间。
      expect(code.contains('uBrowArch / 100.0 * 0.10'), isTrue);
      expect(code.contains('0.088 * (1.0 + 0.55 * uBrowWeight / 100.0)'), isTrue);
    });

    test('中线必须实测眉脊，不能直接用上缘折线', () {
      // 这一条是 v1.3.23 真机第一次跑出来的错：地标是眉毛**上缘**，直接
      // 当中线，整条色带悬在眉毛顶上 10~15px，像一道眉笔划痕。
      expect(code.contains('vec2 browRidge(vec2 mid, float L)'), isTrue);
      expect(code.contains('lumaOf(texture(uImage'), isTrue,
          reason: '没有沿竖直方向采样，就测不出毛在哪');
      // 测到了就用实测值、测不到退回地标：两个都要有，缺一个就会在
      // 「没画眉 / 眉毛太淡」的照片上把颜料画到别处。
      expect(code.contains('float hasRidge = 1.0 - smoothstep(0.34, 0.46, ridge.y)'),
          isTrue);
      expect(code.contains('mix(mvLand, ridge.x * uy.y / L, hasRidge)'), isTrue,
          reason: '左右两条眉的 uy 方向相反，不乘 uy.y 会一条在毛上、一条在毛上边');
    });

    test('眉尾收细、两端收口：不能是等宽的方头条', () {
      expect(code.contains('mix(1.0, 0.52, smoothstep(0.40, 1.0, s))'), isTrue);
      expect(RegExp(r'float ends = smoothstep\(-0\.\d+, 0\.\d+, s\)')
          .hasMatch(code), isTrue);
    });

    test('竖直距离要按斜率折成垂直距离', () {
      // 眉尾翘起来那段如果直接用竖直距离，色带在那个方向会明显变厚，
      // 像眉尾肿了一块。
      expect(code.contains('sqrt(1.0 + slope * slope)'), isTrue);
    });
  });

  group('颜色', () {
    test('眉色是把原像素压暗，不是盖一个固定色', () {
      // 固定色在逆光照片上会比皮肤还亮，在暗调照片上又变成两块黑斑。
      expect(code.contains('c = mix(c, c * m + vec3(0.005)'), isTrue);
      expect(code.contains('uBrowTone / 100.0 * 0.5 + 0.5'), isTrue);
    });

    test('已有毛发吃满颜料、毛发之外的皮肤只给四成', () {
      // 四成是「变浓」和「贴了一条眉贴」的分界。低于三成，眉尾缺毛的那一截
      // 补不上（那正是用户点这一档的目的）；高于五成，色带边缘在皮肤上
      // 留下一圈均匀的褐色，看着像贴纸。
      expect(code.contains('float fill = mix(0.42, 1.0, hair);'), isTrue);
      final fill = RegExp(r'float fill = mix\(0\.(\d+), 1\.0, hair\);')
          .firstMatch(code);
      expect(fill, isNotNull, reason: 'fill 那行的形状变了，后面两条会失效');
      final low = int.parse(fill!.group(1)!) / 100;
      expect(low, greaterThan(0.28), reason: '毛外的填充太薄，断眉补不上');
      expect(low, lessThan(0.50), reason: '毛外的填充太厚，会变成一张眉贴');
    });

    test('判断「有没有毛」必须取四邻域平均，不能只看当前像素', () {
      // 眉毛变浓的本质是**毛之间的缝被填上**，而缝只有几像素宽。单点 lq
      // 落进缝里只会说「这里是皮肤」，于是断眉的空洞永远补不上色，反倒是
      // 毛外侧的皮肤被涂了一片。取四邻域（间距 ≈ 半线宽）一起看才是
      // 「这一带到底有没有毛」。
      expect(code.contains('near'), isTrue, reason: '没有邻域平均');
      // 五个点（自己 + 上下左右）取平均 = 乘 0.2。
      expect(code.contains(') * 0.2;'), isTrue,
          reason: '邻域平均的系数不是 1/5，会把整条眉涂暗或涂淡');
      expect(RegExp(r'= \(lq\b').hasMatch(code), isTrue,
          reason: '当前像素要一起算进去，否则毛心反而比毛边淡');
      // 间距必须挂在 fd 上：写死成画面比例的话，大脸小脸会测到不同的
      // 物理距离——大脸测到的是毛，小脸测到的是眉毛外面的皮肤。
      expect(code.contains('0.030 * fd'), isTrue,
          reason: '邻域间距没有跟着脸宽缩放');
    });

    test('毛发判据的门限按 gamma 编码值给', () {
      // lq 是 gamma 编码值：眉毛 0.15~0.25、皮肤 0.55 以上。门限压在
      // 0.10~0.36 之间，才既容得下眉毛的高光、又不会把皮肤算成毛。
      expect(code.contains('1.0 - smoothstep(0.10, 0.36, near)'), isTrue);
    });
  });

  test('不许出现整数取模：SkSL 会整段失效，而构建日志只有一行警告', () {
    expect(code.contains('%'), isFalse);
  });
}
