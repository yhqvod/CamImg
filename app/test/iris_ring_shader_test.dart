import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 虹膜环的两个静态约束。
///
/// 这一条不是「代码风格」，是**真机上量出来的错**：虹膜环原来复用眼部
/// 几何的 `d`，而 `d.x` 除以眼半宽、`d.y` 除以眼半高，真人这两者相差
/// 2.4 倍。于是「环」其实是横着压扁的椭圆——横向越过虹膜压到眼白上，
/// 纵向爬过睑缘染到上眼皮。美瞳拉到 100 时，整只眼睛连眼皮被涂成一块
/// 蓝，中间那颗棕色虹膜反而原封不动（它正好落在环里）。
///
/// 正确做法只有一个：**先按画面宽高比把纵向折回像素尺度，再统一用
/// 眼半宽归一化**，虹膜才是圆的。谁都别再把它改回去。
void main() {
  final frag = File('shaders/adjust.frag').readAsStringSync();

  String slice(String from, String to) {
    final i = frag.indexOf(from);
    expect(i, greaterThan(0), reason: '找不到锚点：$from');
    final j = frag.indexOf(to, i);
    expect(j, greaterThan(i), reason: '找不到结束锚点：$to');
    return frag.substring(i, j);
  }

  group('虹膜环必须是圆的', () {
    test('纵向先乘画面宽高比，再统一除以眼半宽', () {
      final block = slice('// 虹膜环。', '虹膜矫正');
      // 缺了 `* ar` 就退回等比缩放 → 环被压扁 → 涂满全眼。
      expect(block.contains('* ar'), isTrue,
          reason: '虹膜环没做宽高比换算：纵向仍按眼半高缩放，环是扁的');
      expect(block.contains('/ ehw'), isTrue,
          reason: '虹膜环没有统一用眼半宽归一化，横向半径会跟着 ehh 漂');
      // 两个轴都除以同一个量才算「等方向」——出现 / ehw 与 / ehh 各一次
      // 就说明又绕回了各轴独立缩放。
      expect(block.contains('/ ehh'), isFalse,
          reason: '虹膜环里不该再出现 / ehh（两轴独立缩放＝椭圆）');
    });

    test('瞳孔不跟着换色，环的外沿收在虹膜边（约 0.385 个眼半宽）', () {
      final block = slice('float irisRing = ', '虹膜矫正');
      // 内沿留出瞳孔：否则整颗眼珠（含瞳仁）被涂成一个色块。
      expect(block.contains('smoothstep(0.13, 0.19, ri)'), isTrue,
          reason: '虹膜环的内沿没给瞳孔留洞');
      // 外沿必须落在实测的虹膜半径上（26px / 67.5px ≈ 0.385）。
      expect(block.contains('0.34, 0.40, ri)'), isTrue,
          reason: '虹膜环的外沿不在虹膜边缘，颜色会溢到眼白上');
    });

    test('美瞳与虹膜矫正都吃这一份环，不各算一份', () {
      // 两处都读 `ring`，而 ring 只能来自 irisRing 这一条定义。
      expect(frag.contains('float ring = irisRing;'), isTrue,
          reason: 'ring 不再指向 irisRing，说明有人在别处又定义了一份');
      final lens = slice('美瞳：虹膜环换色', '卧蚕：');
      expect(lens.contains('ring'), isTrue, reason: '美瞳没用虹膜环');
      final fix = slice('虹膜矫正：只转虹膜环的色相', '美瞳：虹膜环换色');
      expect(fix.contains('ring'), isTrue, reason: '虹膜矫正没用虹膜环');
    });
  });
}
