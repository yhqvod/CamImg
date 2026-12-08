import 'package:camimg/widgets/curve_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 曲线最左右的两个端点不能再溢出编辑框。
///
/// 之前 0..1 直接映射到画布边缘，端点又画成半径 7 的空心环（细描边 8.2
/// 外沿），环的一半被 ClipRRect 切掉——用户看到的就是「端点溢出框外」。
/// 现在绘制区整体内缩，环完整落在框内。
void main() {
  group('曲线绘制区内缩', () {
    test('四边都内缩，端点环（外沿 8.2px）完整落在框内', () {
      const size = Size(320, 260);
      final r = curvePlotRect(size);
      // 端点环最大外沿 = 半径 7 + 描边 2.4 / 2 = 8.2。
      expect(r.left, greaterThanOrEqualTo(8.2));
      expect(r.top, greaterThanOrEqualTo(8.2));
      expect(size.width - r.right, greaterThanOrEqualTo(8.2));
      expect(size.height - r.bottom, greaterThanOrEqualTo(8.2));
    });

    test('内缩后的矩形仍然包住整个 0..1 空间', () {
      const size = Size(240, 180);
      final r = curvePlotRect(size);
      expect(r.width, greaterThan(0));
      expect(r.height, greaterThan(0));
      expect(r.left + r.width, lessThanOrEqualTo(size.width));
      expect(r.top + r.height, lessThanOrEqualTo(size.height));
    });

    test('极小的画布也不会算出负尺寸', () {
      final r = curvePlotRect(const Size(10, 10));
      expect(r.width, greaterThan(0));
      expect(r.height, greaterThan(0));
    });

    test('端点像素位置到边框仍有距离', () {
      const size = Size(300, 300);
      final r = curvePlotRect(size);
      // x = 0 的点落在 r.left，x = 1 的点落在 r.right。
      expect(r.left, greaterThan(0));
      expect(size.width - r.right, greaterThan(0));
    });
  });
}
