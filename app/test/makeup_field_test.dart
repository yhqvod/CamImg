import 'dart:ui' as ui;

import 'package:camimg/adjust/makeup_field.dart';
import 'package:flutter_test/flutter_test.dart';

import 'face_fixture.dart';

/// 妆区图的契约测试。
///
/// 这张图是**纯几何**，所以判据也必须是几何的：唇通道在唇心最高、在额头
/// 为零；眼影通道在睑缘之上最高、在颊为零；四个通道互不串位。
///
/// 最容易犯的错不是「画歪了」，而是**四个通道写反**：口红涂到眼睑上、
/// 腮红跑到下巴上。那种错在截图上看着像「调色有点怪」，很难一眼认出，
/// 所以这里逐通道取点钉死。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 取一张纹理在归一化坐标 (u,v) 处的 RGBA。
  Future<List<int>> at(ui.Image img, double u, double v) async {
    final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    final b = data!.buffer.asUint8List();
    final x = (u * img.width).floor().clamp(0, img.width - 1);
    final y = (v * img.height).floor().clamp(0, img.height - 1);
    final i = (y * img.width + x) * 4;
    return [b[i], b[i + 1], b[i + 2], b[i + 3]];
  }

  testWidgets('唇 / 眼影 / 腮红各在各的位置，互不串台', (tester) async {
    await tester.runAsync(() async {
      final f = syntheticFeatures();
      final field = await MakeupField.build(face: f);
      expect(field, isNotNull, reason: '一组完整的正脸特征应该能画出妆区');
      final img = field!.texture;
      expect(img.width, MakeupField.analysis);

      // 唇心（0.50, 0.535）：B 通道最高。
      final lip = await at(img, 0.50, 0.535);
      expect(lip[2], greaterThan(200), reason: '唇心的唇通道应该接近满值');

      // 上眼皮上方（睑缘 0.385 往上一点）：R 通道有值。
      final shade = await at(img, 0.40, 0.376);
      expect(shade[0], greaterThan(80), reason: '睑缘上方应该有眼影带');

      // 睑缘**以下**（0.394，瞳孔上半）必须一点都没有。
      //
      // 这条是 v1.3.32 的回归守卫：当时下沿写的是常数 -0.30 个眼高，
      // 而睑缘在 -1.0，于是整条色带的下半截落在眼球上——真机拉满眼影，
      // 虹膜上一片颜色。这个点在眼皮里侧，肉眼在缩略图上很难发现。
      final ball = await at(img, 0.40, 0.394);
      expect(ball[0], lessThan(12), reason: '眼影涂到眼白/虹膜上了');

      // 苹果肌（颊点在脸轮廓上，腮红要往脸中线收）：A 通道有值。
      //
      // 取样点**不能**用颊点本身（0.33）：234/454 那两个点在脸轮廓上、
      // 挨着耳前，把腮红放在那儿就是「红晕跑到脸边上、还偏高」。所以
      // 下面同时断言两件事——苹果肌有腮红，脸轮廓那一条**没有**。
      final apple = await at(img, 0.39, 0.46);
      expect(apple[3], greaterThan(120), reason: '苹果肌处应该有腮红区');
      final edge = await at(img, 0.325, 0.45);
      expect(edge[3], lessThan(60), reason: '腮红不许压到脸轮廓上');

      // 额头（0.50, 0.30）：四个通道全为零——妆区不该爬到额头上。
      final forehead = await at(img, 0.50, 0.30);
      expect(forehead.reduce((a, b) => a > b ? a : b), lessThan(20),
          reason: '额头不属于任何妆区');

      // 下巴（0.50, 0.60）：同样全零。
      final chin = await at(img, 0.50, 0.60);
      expect(chin.reduce((a, b) => a > b ? a : b), lessThan(20));
    });
  });

  testWidgets('没有可用人脸时返回 null，而不是一张全 0 图', (tester) async {
    await tester.runAsync(() async {
      // 退化特征：两只眼重合，眼距为 0。
      final f = syntheticFeatures(scale: 0.0);
      final field = await MakeupField.build(face: f);
      expect(field, isNull);
      expect(await MakeupField.build(face: null), isNull);
    });
  });

  testWidgets('唇通道跟着唇形走：嘴角外一点就掉到零', (tester) async {
    await tester.runAsync(() async {
      final field = await MakeupField.build(face: syntheticFeatures());
      final img = field!.texture;
      final lipCenter = await at(img, 0.50, 0.535);
      // 嘴角外 0.02（约 1/6 唇宽）：应该已经掉下来。
      final outside = await at(img, 0.575, 0.535);
      expect(lipCenter[2], greaterThan(150));
      expect(outside[2], lessThan(40),
          reason: '唇区必须在嘴角收住，否则口红会涂到嘴角外的皮肤上');
    });
  });
}
