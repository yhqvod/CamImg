import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camimg/frame/frame_template.dart';
import 'package:camimg/frame/logo_store.dart';
import 'package:flutter_test/flutter_test.dart';

/// 品牌 logo 的落盘：只收真图片、只删自己目录里的文件。
void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('camimg_logos');
    FrameLogoStore.debugRootOverride = () async => root.path;
  });

  tearDown(() async {
    FrameLogoStore.debugRootOverride = null;
    if (await root.exists()) await root.delete(recursive: true);
  });

  testWidgets('真 PNG 才收，写进 brand_logos 且改名带时间戳', (tester) async {
    await tester.runAsync(() async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 64, 64),
        ui.Paint()..color = const ui.Color(0xFF336699),
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(64, 64);
      picture.dispose();
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();

      final path = await FrameLogoStore.instance
          .addFromBytes(png!.buffer.asUint8List(), name: 'my-logo.PNG');
      expect(path, startsWith('${root.path}/brand_logos/'));
      // 名字重写成语义化前缀 + 时间戳：换图即换名，绕开渲染层的路径缓存。
      expect(path.split('/').last, startsWith('logo_'));
      expect(path.endsWith('.png'), isTrue);
      expect(File(path).existsSync(), isTrue);

      // 不是图片的字节要在写盘之前就被挡下来。
      await expectLater(
        FrameLogoStore.instance.addFromBytes(Uint8List.fromList([1, 2, 3, 4])),
        throwsA(isA<Exception>()),
      );
      expect(
        Directory('${root.path}/brand_logos')
            .listSync()
            .whereType<File>()
            .length,
        1,
      );
    });
  });

  test('delete 只动自己目录里的文件', () async {
    final dir = Directory('${root.path}/brand_logos')..createSync(recursive: true);
    final mine = File('${dir.path}/logo_1.png')..writeAsBytesSync([1]);
    final outside = File('${root.path}/template.json')..writeAsBytesSync([1]);

    await FrameLogoStore.instance.delete(mine.path);
    await FrameLogoStore.instance.delete(outside.path);

    expect(mine.existsSync(), isFalse);
    // 模板引用的路径可能来自别的机器，绝不能顺手删。
    expect(outside.existsSync(), isTrue);
  });

  test('prune 只删没人引用的旧图', () async {
    final dir = Directory('${root.path}/brand_logos')..createSync(recursive: true);
    final used = File('${dir.path}/logo_100.png')..writeAsBytesSync([1]);
    final orphan = File('${dir.path}/logo_200.png')..writeAsBytesSync([1]);
    final orphan2 = File('${dir.path}/logo_300.png')..writeAsBytesSync([1]);

    final removed = await FrameLogoStore.instance.prune(keep: {used.path});

    expect(removed, 2);
    expect(used.existsSync(), isTrue, reason: '还在用的不能删');
    expect(orphan.existsSync(), isFalse);
    expect(orphan2.existsSync(), isFalse);
  });

  test('pathsIn 收全模板里的图片路径，没有图片的模板不贡献空串', () {
    const withImg = FrameTemplate(
      id: 'a',
      name: 'A',
      layers: [
        FrameLogoLayer(imagePath: '/x/brand_logos/logo_1.png'),
        FrameTextLayer(content: '文字'),
        FrameLogoLayer(),
      ],
    );
    const plain = FrameTemplate(id: 'b', name: 'B');
    final paths = FrameLogoStore.pathsIn([withImg, plain]);
    expect(paths, {'/x/brand_logos/logo_1.png'});
  });
}
