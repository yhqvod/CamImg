import 'dart:ui' show Offset;

import 'package:camimg/adjust/face_warp.dart';
import 'package:flutter_test/flutter_test.dart';

import 'face_fixture.dart';

/// 位移场**作用区几何**审计。
///
/// 方向测试（face_warp_test.dart）回答「往哪边变」。但真机上最刺眼的一类
/// 毛病是**位置**：大眼把鼻梁一起拉、瘦脸把头发一起推、挑眉把整片额头
/// 带上——方向全对、幅度也对，就是范围错。这一层专门量范围。
///
/// 支撑集的定义是**「位移量 ≥ 峰值 5% 的像素」**，不是「非零像素」：
/// 平滑衰减在椭圆边缘必然留一圈趋近 0 的极小值，按非零算每一项都会铺满
/// 整张脸，「范围对不对」就无从判断了。
void main() {
  final f = syntheticFeatures();
  final g = FaceWarpGeometry(f, aspect: 1.0);

  final faceTop = f.forehead.dy;
  final faceBottom = f.chin.dy;
  final faceLeft = f.cheekLeft.dx;
  final faceRight = f.cheekRight.dx;
  final faceW = faceRight - faceLeft;
  final faceH = faceBottom - faceTop;
  final browY = (f.browLeft.dy + f.browRight.dy) / 2;
  final eyeY = (f.eyeLeft.dy + f.eyeRight.dy) / 2;

  // 采样网格：脸框外扩 30%（头发与背景都在这个范围里，够抓泄漏）。
  const step = 0.0015;
  final xs = <double>[];
  for (var x = faceLeft - faceW * 0.30; x <= faceRight + faceW * 0.30; x += step) {
    xs.add(x);
  }
  final ys = <double>[];
  for (var y = faceTop - faceH * 0.30; y <= faceBottom + faceH * 0.30; y += step) {
    ys.add(y);
  }

  test('作用区几何', () {
    final rows = <String>[];
    final boxes = <String, SupportBox>{};

    for (final k in FaceWarpGeometry.keys) {
      var peak = 0.0;
      final mag = <List<double>>[];
      for (var j = 0; j < ys.length; j++) {
        final row = List<double>.filled(xs.length, 0);
        for (var i = 0; i < xs.length; i++) {
          final d = g.displace(
              Offset(xs[i], ys[j]), (key) => key == k ? 100.0 : 0);
          final m = d.distance;
          row[i] = m;
          if (m > peak) peak = m;
        }
        mag.add(row);
      }
      if (peak <= 0) {
        rows.add('${k.padRight(16)} 峰值 0（无作用）');
        continue;
      }
      final thr = peak * 0.05;
      var x0 = double.infinity, y0 = double.infinity;
      var x1 = -double.infinity, y1 = -double.infinity;
      for (var j = 0; j < ys.length; j++) {
        for (var i = 0; i < xs.length; i++) {
          if (mag[j][i] < thr) continue;
          if (xs[i] < x0) x0 = xs[i];
          if (xs[i] > x1) x1 = xs[i];
          if (ys[j] < y0) y0 = ys[j];
          if (ys[j] > y1) y1 = ys[j];
        }
      }
      if (x0 == double.infinity) {
        rows.add('${k.padRight(16)} 峰值 $peak 支撑为空');
        continue;
      }
      final b = SupportBox(x0, y0, x1, y1);
      boxes[k] = b;
      // 相对坐标：x 以脸宽为单位（0..1 即颧左到颧右），y 以脸高为单位。
      rows.add('${k.padRight(16)} peak=${peak.toStringAsFixed(4)}  '
          'x ${((b.x0 - faceLeft) / faceW).toStringAsFixed(2)}'
          '..${((b.x1 - faceLeft) / faceW).toStringAsFixed(2)}  '
          'y ${((b.y0 - faceTop) / faceH).toStringAsFixed(2)}'
          '..${((b.y1 - faceTop) / faceH).toStringAsFixed(2)}');
    }
    // ignore: avoid_print
    print('\n${rows.join('\n')}\n');

    // 1) 谁都不许跑到脸框外太远——美颜不该动头发与背景。0.25 个脸宽
    //    是「发际到鬓角」的余量。注意这个边界上的位移已经只剩峰值的 5%，
    //    高对比发丝仍能差出上百级，所以脸部整形类不能按 0.1 判。
    for (final k in boxes.keys) {
      // 双下巴是唯一的例外：它的作用区**本来就在下巴以下**（那正是它要
      // 处理的软组织），下面单独断言。把它一起判的话，要么这条通用规则
      // 得放宽到 0.2 脸高、连带放松所有人的下界，要么它就永远红。
      if (k == 'doubleChin') continue;
      final b = boxes[k]!;
      expect(b.x0, greaterThan(faceLeft - faceW * 0.25), reason: '$k 左沿压到头发/背景');
      expect(b.x1, lessThan(faceRight + faceW * 0.25), reason: '$k 右沿压到头发/背景');
      // 2) 谁都不许越到下巴以下（脖子阴影与衣领）。
      expect(b.y1, lessThan(faceBottom + faceH * 0.22), reason: '$k 越到下巴以下');
    }

    // 2b) 双下巴：必须**在下巴以下**（否则在推嘴唇），且不许顺着脖子
    //     一路压到锁骨。0.02 是采样网格 + 椭圆硬核的余量。
    final dc = boxes['doubleChin'];
    if (dc != null) {
      // 下巴尖本身可以跟着上提一点（收紧下巴本来就是它的一半效果），
      // 但只能到 0.05 脸高——嘴唇在 0.10 脸高以上，越过就说明椭圆
      // 铺到了人中。
      expect(dc.y0, greaterThan(faceBottom - faceH * 0.05),
          reason: 'doubleChin 越过下巴尖（会带动嘴唇）');
      expect(dc.y1, lessThan(faceBottom + faceH * 0.20),
          reason: 'doubleChin 越过脖子（会拉到锁骨/衣领）');
      expect(dc.x0, greaterThan(faceLeft - faceW * 0.05), reason: 'doubleChin 左端到鬓角');
      expect(dc.x1, lessThan(faceRight + faceW * 0.05), reason: 'doubleChin 右端到鬓角');
    }

    // 3) **五官类必须留在脸上**。眼睛、眉、鼻、唇的作用区都在脸内侧，
    //    越过颧线就是「拖眼睛把太阳穴的头发带走」——这一类按 0.10 判。
    const eyeKeys = [
      'bigEyes',
      'eyeHeight',
      'eyeWidth',
      'eyeTilt',
      'eyeInnerCorner',
      'eyeOuterCorner',
      'eyeUnderLid',
      'pupilSize',
      'eyePosition',
      'eyeDistance',
    ];
    for (final k in eyeKeys) {
      final b = boxes[k]!;
      expect(b.x0, greaterThan(faceLeft - faceW * 0.10), reason: '$k 左端越过颧线');
      expect(b.x1, lessThan(faceRight + faceW * 0.10), reason: '$k 右端越过颧线');
      // 眼部算子不许越过鼻底（越过就是「眼睛把鼻子/嘴带上」）。
      expect(b.y1, lessThan(f.noseTip.dy), reason: '$k 越过鼻底');
      // 也不许顶到眉毛：眉眼之间只有几毫米，一旦覆盖就变成「调眼睛
      // 把眉骨一起拽下来」。0.004 个画面高是采样网格的量化余量。
      expect(b.y0, greaterThan(browY - 0.004), reason: '$k 顶到眉毛');
    }

    const browKeys = [
      'browThick',
      'browDistance',
      'browTilt',
      'browHeight',
      'browLength',
    ];
    for (final k in browKeys) {
      final b = boxes[k]!;
      expect(b.x0, greaterThan(faceLeft - faceW * 0.20), reason: '$k 左端到太阳穴外');
      expect(b.x1, lessThan(faceRight + faceW * 0.20), reason: '$k 右端到太阳穴外');
      // 眉部算子不许盖到瞳孔：一旦铺到瞳孔就变成「挑眉时眼睛跟着歪」。
      expect(b.y1, lessThan(eyeY), reason: '$k 盖到瞳孔');
      // 也不许顶到发际线以上（那是额头算子的地盘）。
      expect(b.y0, greaterThan(faceTop - faceH * 0.10), reason: '$k 顶到发际线以上');
    }
    // 4) 额头算子不许把眉毛一起拉走。
    final forehead = boxes['foreheadHeight']!;
    expect(forehead.y1, lessThanOrEqualTo(browY + faceH * 0.05),
        reason: 'foreheadHeight 越过眉毛');

    // 5) 嘴部与人中不许越过鼻底以上。
    for (final k in ['lipThick', 'lipWidth', 'smile', 'philtrum']) {
      final b = boxes[k];
      if (b == null) continue;
      expect(b.y0, greaterThan(f.noseTip.dy), reason: '$k 越过鼻底到人中以上');
    }
  });
}

/// 支撑集包围盒。
class SupportBox {
  const SupportBox(this.x0, this.y0, this.x1, this.y1);
  final double x0, y0, x1, y1;
  @override
  String toString() => 'SupportBox($x0,$y0..$x1,$y1)';
}
