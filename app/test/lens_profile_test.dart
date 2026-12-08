import 'package:camimg/adjust/lens_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('镜头畸变参考值', () {
    test('广角给桶形（负值），长焦给枕形（正值）', () {
      expect(LensProfile.suggest(focal35: 16)!.distort, lessThan(0));
      expect(LensProfile.suggest(focal35: 24)!.distort, lessThan(0));
      expect(LensProfile.suggest(focal35: 200)!.distort, greaterThan(0));
      // 50mm 附近应该几乎笔直
      expect(LensProfile.suggest(focal35: 50)!.distort.abs(), lessThan(6));
    });

    test('两档之间做线性插值，不是取整档', () {
      final a = LensProfile.suggest(focal35: 24)!.distort;
      final b = LensProfile.suggest(focal35: 28)!.distort;
      final mid = LensProfile.suggest(focal35: 26)!.distort;
      // 24mm 是 -33、28mm 是 -25，26mm 应落在两者之间（-29）。
      // 畸变值越靠近 0 越「直」，所以是 greaterThan 不是 lessThan。
      expect(mid, greaterThan(a));
      expect(mid, lessThan(b));
      expect(mid, closeTo((a + b) / 2, 0.01));
    });

    test('没有等效焦距时用真实焦距；手机主摄（<12mm）按 24mm 处理', () {
      // 手机主摄实际 5.7mm，直接查表会当成超广角给出 -55
      final phone = LensProfile.suggest(focalMm: 5.7)!;
      expect(phone.equivalentFocal, 24);
      expect(phone.distort, greaterThan(-40));

      // 单反镜头的真实焦距就是 135 等效（全幅）
      final full = LensProfile.suggest(focalMm: 35)!;
      expect(full.equivalentFocal, 35);
    });

    test('等效焦距优先于真实焦距', () {
      final p = LensProfile.suggest(focalMm: 5.7, focal35: 85)!;
      expect(p.equivalentFocal, 85);
      expect(p.distort, greaterThan(0));
    });

    test('超长焦夹在表尾，不会越界', () {
      final p = LensProfile.suggest(focal35: 800)!;
      expect(p.equivalentFocal, 200);
      expect(p.distort, LensProfile.table.last.distort);
    });

    test('连焦距都没有时返回 null，交给用户手动调', () {
      expect(LensProfile.suggest(), isNull);
      expect(LensProfile.suggest(focalMm: 0, focal35: 0), isNull);
    });

    test('参考值始终落在滑杆范围内', () {
      for (final f in [10, 14, 18, 24, 35, 50, 85, 135, 300, 600]) {
        final d = LensProfile.suggest(focal35: f)!.distort;
        expect(d, inInclusiveRange(-100, 100), reason: '$f mm');
      }
    });
  });
}
