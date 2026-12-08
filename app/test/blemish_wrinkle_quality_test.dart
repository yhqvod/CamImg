import 'dart:io';
import 'dart:ui' as ui;

import 'package:camimg/adjust/blemish.dart';
import 'package:flutter_test/flutter_test.dart';

import 'face_fixture.dart';

/// v1.3.53 祛除瑕疵 / 祛纹重做的守卫。
///
/// 这一批的失败模式不是「报错」，而是「看起来生效了、其实改在别处」：
/// 真机上祛痘拉满只动 2691 个像素、改的全是高光；法令纹拉满得到的是
/// 鼻翼两侧两团圆斑。所以这里一半测**落点**，一半用源码正则钉住施工
/// 公式——把修复摘掉，这些断言必须变红。
Future<ui.Image> _synth({
  List<(double, double, double, ui.Color)> dots = const [],
  List<(double, double, double, double, double, ui.Color)> lines = const [],
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  const n = 512.0;
  canvas.drawRect(const ui.Rect.fromLTWH(0, 0, n, n),
      ui.Paint()..color = const ui.Color.fromARGB(255, 219, 178, 153));
  for (final (x, y, r, col) in dots) {
    canvas.drawCircle(ui.Offset(x * n, y * n), r, ui.Paint()..color = col);
  }
  for (final (x0, y0, x1, y1, w, col) in lines) {
    canvas.drawLine(
      ui.Offset(x0 * n, y0 * n),
      ui.Offset(x1 * n, y1 * n),
      ui.Paint()
        ..color = col
        ..strokeWidth = w
        ..strokeCap = ui.StrokeCap.round,
    );
  }
  return recorder.endRecording().toImage(512, 512);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final face = syntheticFeatures();

  testWidgets('五官上不落点状瑕疵，脸颊那颗痘仍找得到', (tester) async {
    await tester.runAsync(() async {
      const pimple = ui.Color.fromARGB(255, 148, 112, 97);
      const dark = ui.Color.fromARGB(255, 78, 52, 44);
      final img = await _synth(
        dots: const [
          (0.36, 0.47, 6, pimple), // 脸颊：一颗真痘
          (0.40, 0.40, 5, dark), // 瞳孔 / 睫毛根
          (0.50, 0.47, 5, dark), // 鼻孔
        ],
        lines: const [
          (0.45, 0.535, 0.55, 0.535, 3, dark), // 唇缝
        ],
      );
      final field = await BlemishField.detect(image: img, face: face);
      expect(field, isNotNull);
      final points = field!.spots.where((s) => s.channel < 3).toList();
      expect(
          points
              .where((s) =>
                  (s.x - 0.36).abs() < 0.03 && (s.y - 0.47).abs() < 0.03)
              .length,
          greaterThan(0),
          reason: '脸颊的痘没找到——镂空把正常皮肤一起挖了');
      // 摘掉 feature 门控，这三处立刻会被 DoG 标成暗斑 → 断言变红。
      for (final (x, y) in const [
        (0.40, 0.40),
        (0.50, 0.47),
        (0.50, 0.535),
      ]) {
        expect(
            points.where((s) =>
                (s.x - x).abs() < 0.025 && (s.y - y).abs() < 0.025),
            isEmpty,
            reason: '($x, $y) 是五官，却在上面撒了点状瑕疵');
      }
    });
  });

  testWidgets('点状掩码只盖斑点本身，线状仍铺得比线宽', (tester) async {
    await tester.runAsync(() async {
      Future<ui.Image> tex(int channel, double radius) =>
          BlemishField.textureOf([
            BlemishSpot(
                x: 0.5,
                y: 0.5,
                radius: radius,
                strength: 1.0,
                channel: channel),
          ]);
      Future<int> at(ui.Image img, int dx, int ch) async {
        final d = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
        return d!.getUint8(
            (256 * BlemishField.texSize + 256 + dx) * 4 + ch);
      }

      final point = await tex(0, 4);
      final line = await tex(3, 4.5);
      expect(await at(point, 0, 0), greaterThan(0));
      // 旧写法 rad×1.35 / soft=rad×1.5+1.5：一颗半径 4 的痘铺到 9px
      // 之外，3000px 原图上就是接近 90px 的一枚补丁。
      expect(await at(point, 8, 0), 0,
          reason: '点状掩码越界了：旁边没问题的皮肤会被一起换掉');
      // 线状反过来必须够宽，双线性采样才不会把权重稀释到 0.1。
      expect(await at(line, 8, 3), greaterThan(0),
          reason: '线状掩码被一起收窄了，拖满滑杆会像没生效');
    });
  });

  group('施工层静态守卫（摘掉修复必须变红）', () {
    final frag = File('shaders/adjust.frag').readAsStringSync();
    // 旧公式在注释里被反复引用（解释「为什么不能这么写」），守卫必须
    // 只看真正的代码。
    final code = frag
        .split('\n')
        .map((l) => l.contains('//') ? l.substring(0, l.indexOf('//')) : l)
        .join('\n');
    final wrinkle = File('lib/adjust/wrinkle_field.dart').readAsStringSync();
    final blem = File('lib/adjust/blemish.dart').readAsStringSync();

    test('法令纹是斜带 + 只填凹陷，不再两团圆斑加灰', () {
      expect(code.contains('float band = 0.0;'), isTrue);
      expect(
          code.contains('float groove = smoothstep(0.004, 0.045, ddFill)'),
          isTrue);
      expect(code.contains('c += vec3(0.105'), isFalse,
          reason: '又回到「椭圆选区加灰」了');
      expect(code.contains('uNasolabial / 100.0 * band * skm * groove'),
          isTrue);
    });

    test('九项祛纹的提亮有绝对上限，且基准与参考同源', () {
      expect(code.contains('c += vec3(dd)'), isFalse,
          reason: '无上限的加灰会把暗线刷成白斑');
      // 上限 0.10（v1.3.54 从 0.070 抬上来）：真纹的凹陷常到 0.08~0.12，
      // 压在 0.070 等于给深纹打七折。**必须有上限**，否则纯黑像素能一次
      // 加 0.5，暗缝被刷成亮线。
      expect(code.contains('min(max(dd, 0.0), 0.10)'), isTrue);
      expect(code.contains('vec3 wlRaw = texture(uImage, tuv).rgb;'), isTrue,
          reason: '参考亮度必须取自原图，不能混用处理链中途的 lq2');
    });

    test('瑕疵施工不再搬别处像素', () {
      expect(code.contains('mix(c, up,'), isFalse);
      expect(code.contains('mix(c, dn,'), isFalse);
      expect(code.contains('float ratio = clamp(lr / lcRaw'), isTrue);
      expect(code.contains('ringAvg(tuv, dt * 1.8)'), isTrue);
    });

    test('纹路检测只认细线脊、挖五官、羽化只一遍', () {
      expect(wrinkle.contains('final ridge = Uint8List(count);'), isTrue);
      expect(wrinkle.contains('rel > 0.16'), isTrue,
          reason: '没有对比度上界：睫毛 / 鼻孔 / 唇缝会被当成最典型的纹');
      expect(wrinkle.contains('lipLineOnly: true'), isTrue);
      expect(wrinkle.contains('_blur4(out, n, 0.9);'), isTrue);
      expect(wrinkle.contains('for (var pass = 0; pass < 2; pass++)'),
          isFalse,
          reason: '两遍羽化会把压出来的线芯重新糊成团');
    });

    test('点状检测的五官门控与面积上限', () {
      expect(blem.contains('feature[idx] = BlemishField.holeMask'), isTrue);
      expect(blem.contains('final soft = isLine ?'), isTrue);
      expect(blem.contains('maxArea: 320'), isTrue);
    });
  });
}
