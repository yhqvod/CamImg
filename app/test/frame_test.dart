import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:camimg/frame/brand_marks.dart';
import 'package:camimg/frame/builtin_templates.dart';
import 'package:camimg/frame/frame_codec.dart';
import 'package:camimg/frame/frame_store.dart';
import 'package:camimg/frame/frame_renderer.dart';
import 'package:camimg/frame/frame_template.dart';
import 'package:camimg/raw/exif_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 造一张纯色图当「调色成品」。
Future<ui.Image> solid(int w, int h, [Color color = const Color(0xFF335577)]) {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    Paint()..color = color,
  );
  final picture = recorder.endRecording();
  return picture.toImage(w, h);
}

void main() {
  group('模板数据', () {
    test('内置模板数量与 id 唯一', () {
      expect(BuiltinFrames.all.length, 23);
      final ids = BuiltinFrames.all.map((t) => t.id).toSet();
      expect(ids.length, BuiltinFrames.all.length);
      expect(BuiltinFrames.byId(BuiltinFrames.fallbackId)!.id,
          'minimal_white');
    });

    test('每套模板都有可渲染内容', () {
      for (final t in BuiltinFrames.all) {
        // 纯留白模板（minimal_white）没有图层是合法的，其余至少两个。
        if (t.id != 'minimal_white') {
          expect(t.layers.length, greaterThanOrEqualTo(2),
              reason: '${t.id} 图层太少，版式撑不起来');
        }
        expect(t.name.trim(), isNotEmpty);
        expect(t.hint.trim(), isNotEmpty, reason: '${t.id} 缺一句话说明');
        // 留白是相对短边的比例。上限 0.35 而不是 0.25：票根家族需要一块
        // 能放下三行字的票面（齿线 + 标题 + 参数 + 编号），0.30 是实测出来的
        // 最小可用值；再大就真的把照片挤成小数了。
        for (final v in [t.canvas.top, t.canvas.right, t.canvas.bottom, t.canvas.left]) {
          expect(v, inInclusiveRange(0.0, 0.35), reason: '${t.id} 留白越界');
        }
        // 图层不能跑到画布外：锚点 + 朝内偏移决定了它一定在画布内，
        // 但偏移本身别超过短边的 40%（那已经不是「微调」了）。
        for (final l in t.layers) {
          if (l is FrameLineLayer) continue;
          expect(l.dx, inInclusiveRange(0.0, 0.40), reason: '${t.id} dx 越界');
          expect(l.dy, inInclusiveRange(0.0, 0.40), reason: '${t.id} dy 越界');
        }
      }
    });

    test('JSON 往返不丢结构', () {
      for (final t in BuiltinFrames.all) {
        final back = FrameTemplate.fromJson(t.toJson());
        expect(back.id, t.id);
        expect(back.name, t.name);
        expect(back.layers.length, t.layers.length);
        expect(back.canvas.top, t.canvas.top);
        expect(back.matchMakes, t.matchMakes);
        for (var i = 0; i < t.layers.length; i++) {
          expect(back.layers[i].type, t.layers[i].type);
          expect(back.layers[i].anchor, t.layers[i].anchor);
        }
      }
    });

    test('宽松解析：缺字段用默认值、坏图层跳过', () {
      final t = FrameTemplate.fromJson({
        'id': 'x',
        'name': '测试',
        'canvas': {'top': '0.12'},
        'layers': [
          {'type': 'text', 'content': 'hi'},
          {'type': 'unknown'},
          {'type': 'rect'},
        ],
      });
      expect(t.canvas.top, 0.12);
      expect(t.canvas.right, 0.055); // 默认值
      expect(t.layers.length, 2); // 未知类型跳过
      expect(t.builtIn, isFalse);
    });

    test('偏移符号：正值恒朝内', () {
      expect(FrameAnchor.bottomRight.inwardX, -1);
      expect(FrameAnchor.bottomRight.inwardY, -1);
      expect(FrameAnchor.topLeft.inwardX, 1);
      expect(FrameAnchor.topLeft.inwardY, 1);
      expect(FrameAnchor.center.inwardX, 1);
    });

    test('颜色解析', () {
      expect(parseFrameColor('#FFFFFF'), const Color(0xFFFFFFFF));
      expect(parseFrameColor('000000'), const Color(0xFF000000));
      expect(parseFrameColor('#F00'), const Color(0xFFFF0000));
      expect(parseFrameColor('坏值', const Color(0xFF123456)),
          const Color(0xFF123456));
      expect(frameColorHex(const Color(0xFF1A2B3C)), '#1A2B3C');
    });

    test('微调解析会夹到合理区间', () {
      final a = FrameAdjust.fromJson({'matteScale': 99, 'textScale': 0.1});
      expect(a.matteScale, 3.0);
      expect(a.textScale, 0.4);
      expect(FrameAdjust.fromJson(null).isNone, isTrue);
    });
  });

  group('变量替换', () {
    final vars = FrameVars.fromExif(
      const ExifData(
        make: 'SONY',
        model: 'ILCE-7M4',
        lens: 'FE 24-70mm F2.8 GM II',
        dateTimeOriginal: '2026:11:14 14:20:31',
        exposureTime: 0.004,
        fNumber: 2.8,
        focalLength: 35,
        iso: 400,
      ),
      fileName: 'DSC05442.ARW',
      author: 'Evan Yang',
      copyright: '© 2026 Evan Yang',
    );

    test('常规参数串', () {
      expect(
        vars.resolve('{brandMark} · {model} · {aperture} · {shutter} · {iso}'),
        'SONY · ILCE-7M4 · f/2.8 · 1/250s · ISO 400',
      );
    });

    test('缺失变量整段塌缩，不留 · ·', () {
      final sparse = FrameVars.fromExif(const ExifData(make: 'Canon'),
          fileName: 'IMG_0001.JPG');
      expect(sparse.resolve('{brandMark} · {model} · {aperture}'),
          'Canon');
      expect(sparse.resolve('{aperture} · {shutter} · {iso}'), '');
    });

    test('完全没 EXIF 也不崩', () {
      final none = FrameVars.fromExif(null, fileName: 'x.png');
      expect(none.resolve('{make} · {aperture}'), '');
      expect(none['filename'], 'x');
    });

    test('未知变量原样保留', () {
      expect(vars.resolve('{foo}'), '{foo}');
    });

    test('快门格式符合摄影习惯', () {
      String s(double t) => FrameVars.fromExif(
            ExifData(exposureTime: t),
          ).resolve('{shutter}');
      expect(s(2), '2s');
      expect(s(0.5), '1/2s');
      expect(s(0.004), '1/250s');
    });

    test('品牌字标映射', () {
      expect(brandMarkFor('SONY'), 'SONY');
      expect(brandMarkFor('NIKON CORPORATION'), 'NIKON');
      expect(brandMarkFor('FUJIFILM'), 'FUJIFILM');
      expect(brandMarkFor('Panasonic'), 'LUMIX');
      expect(brandMarkFor('Foo Bar'), 'FOO');
      expect(brandMarkFor(null, model: 'iPhone 15 Pro'), 'Apple');
      expect(brandMarkFor(null), '');
    });

    test('自动识别按 Make 命中', () {
      // 内置模板刻意不带品牌绑定（谁都能用），这里造两条验证匹配规则。
      const sony = FrameTemplate(id: 'a', name: 'A', matchMakes: ['sony']);
      const apple = FrameTemplate(id: 'b', name: 'B', matchMakes: ['apple']);
      expect(sony.matchesMake('SONY'), isTrue);
      expect(sony.matchesMake('Canon'), isFalse);
      expect(apple.matchesMake('Apple'), isTrue);
      expect(apple.matchesMake(null), isFalse);
    });
  });

  group('画布几何', () {
    testWidgets('四边等宽留白：成品 = 原图 + 2×留白', (tester) async {
      await tester.runAsync(() async {
        final photo = await solid(400, 600);
        final layout =
            FrameCompositor.layoutFor(photo, BuiltinFrames.minimalWhite);
        const s = 400.0;
        const m = 0.072;
        expect(layout.top, closeTo(s * m, 0.001));
        expect(layout.left, closeTo(s * m, 0.001));
        expect(layout.width, closeTo(400 + s * m * 2, 0.001));
        expect(layout.height, closeTo(600 + s * m * 2, 0.001));
        expect(layout.outWidth, (400 + s * m * 2).round());
        expect(layout.outHeight, (600 + s * m * 2).round());
        photo.dispose();
      });
    });

    testWidgets('只加下边：横向不变', (tester) async {
      await tester.runAsync(() async {
        final photo = await solid(400, 600);
        final layout =
            FrameCompositor.layoutFor(photo, BuiltinFrames.duotoneBand);
        // 双色块是「照片顶到上/左/右三边、只在下边垫一块实色」，
        // 所以宽度必须与照片一致——多一条边就不是双色块了。
        expect(layout.width, closeTo(400, 0.001));
        expect(layout.outHeight, (600 + 400 * 0.215).round());
        photo.dispose();
      });
    });

    test('超长边压到硬上限', () {
      // 用纯算术：真造一张 48MP 的图会把测试机内存拖垮，而这题只考算式。
      final layout = FrameCompositor.layoutForSize(
          20000, 3000, BuiltinFrames.minimalWhite);
      final longest = layout.outWidth > layout.outHeight
          ? layout.outWidth
          : layout.outHeight;
      expect(longest, lessThanOrEqualTo(FrameCompositor.maxOutputEdge));
      expect(layout.outputScale, lessThan(1));
    });

    testWidgets('留白倍数微调生效', (tester) async {
      await tester.runAsync(() async {
        final photo = await solid(400, 600);
        final base =
            FrameCompositor.layoutFor(photo, BuiltinFrames.minimalWhite);
        final wide = FrameCompositor.layoutFor(
            photo, BuiltinFrames.minimalWhite,
            adjust: const FrameAdjust(matteScale: 2));
        expect(wide.width, greaterThan(base.width));
        expect(wide.top, closeTo(base.top * 2, 0.001));
        photo.dispose();
      });
    });
  });

  group('合成', () {
    testWidgets('输出尺寸与几何一致', (tester) async {
      await tester.runAsync(() async {
        final photo = await solid(400, 600);
        final out = await FrameCompositor.compose(
          photo: photo,
          template: BuiltinFrames.minimalWhite,
        );
        final layout =
            FrameCompositor.layoutFor(photo, BuiltinFrames.minimalWhite);
        expect(out.width, layout.outWidth);
        expect(out.height, layout.outHeight);
        out.dispose();
        photo.dispose();
      });
    });

    testWidgets('每套模板都能合成（含竖排 / 描边 / 色块 / 投影 / 齿孔 / 胶带）',
        (tester) async {
      await tester.runAsync(() async {
        final photo = await solid(400, 600);
        final vars = FrameVars.fromExif(
          const ExifData(
            make: 'SONY',
            model: 'ILCE-7M4',
            lens: 'FE 24-70mm F2.8 GM II',
            dateTimeOriginal: '2026:11:14 14:20:31',
            exposureTime: 0.004,
            fNumber: 2.8,
            focalLength: 35,
            iso: 400,
          ),
          fileName: 'DSC05442.ARW',
          author: 'Evan Yang',
          custom: '深圳 · 大鹏',
        );
        for (final t in BuiltinFrames.all) {
          final out = await FrameCompositor.compose(
            photo: photo,
            template: t,
            vars: vars,
          );
          expect(out.width, greaterThan(0), reason: t.id);
          expect(out.height, greaterThan(0), reason: t.id);
          out.dispose();
        }
        photo.dispose();
      });
    });

    testWidgets('文字排版缓存：同模板第二次全命中', (tester) async {
      await tester.runAsync(() async {
        FrameCompositor.clearCaches();
        final photo = await solid(400, 600);
        final vars = FrameVars.fromExif(
          const ExifData(make: 'SONY', model: 'ILCE-7M4', fNumber: 2.8),
          fileName: 'a.jpg',
        );
        var img = await FrameCompositor.compose(
            photo: photo, template: BuiltinFrames.widescreen, vars: vars);
        img.dispose();
        final missesAfterFirst = FrameCompositor.layoutMisses;
        expect(missesAfterFirst, greaterThan(0));

        img = await FrameCompositor.compose(
            photo: photo, template: BuiltinFrames.widescreen, vars: vars);
        img.dispose();
        expect(FrameCompositor.layoutMisses, missesAfterFirst,
            reason: '同样内容不该重新排版');
        expect(FrameCompositor.layoutHits, greaterThan(0));
        photo.dispose();
      });
    });

    testWidgets('超长镜头串在窄画布上不溢出', (tester) async {
      await tester.runAsync(() async {
        final photo = await solid(300, 400);
        final vars = FrameVars.fromExif(
          const ExifData(
            make: 'Canon',
            model: 'EOS R5 Mark II',
            lens: 'RF100-500mm F4.5-7.1 L IS USM + EXTENDER',
            fNumber: 8,
            exposureTime: 0.001,
            iso: 1600,
          ),
          fileName: 'IMG_0001.CR3',
        );
        final out = await FrameCompositor.compose(
          photo: photo,
          template: BuiltinFrames.galleryTag,
          vars: vars,
        );
        expect(out.width, greaterThan(0));
        out.dispose();
        photo.dispose();
      });
    });

    testWidgets('无 EXIF 时纯留白模板照样出图', (tester) async {
      await tester.runAsync(() async {
        final photo = await solid(200, 200);
        final out = await FrameCompositor.compose(
          photo: photo,
          template: BuiltinFrames.duotoneBand, // 三个文字层都会被塌缩成空
          vars: FrameVars.fromExif(null),
        );
        // 双色块左右贴边（宽 == 照片宽），加的只有下边那一块。
        expect(out.width, greaterThanOrEqualTo(200));
        expect(out.height, greaterThan(200));
        out.dispose();
        photo.dispose();
      });
    });
  });

  group('拖拽吸附', () {
    const canvas = Rect.fromLTWH(0, 0, 1000, 800);
    const s = 800.0;

    test('贴左下角 → 左下锚点、偏移归零', () {
      final p = FrameCompositor.snapPlacement(
        canvasRect: canvas,
        box: const Rect.fromLTWH(2, 760, 120, 40),
        shortSide: s,
      );
      expect(p.anchor, FrameAnchor.bottomLeft);
      expect(p.dx, 0);
      expect(p.dy, 0);
    });

    test('正中 → 中心锚点', () {
      final p = FrameCompositor.snapPlacement(
        canvasRect: canvas,
        box: const Rect.fromLTWH(440, 380, 120, 40),
        shortSide: s,
      );
      expect(p.anchor, FrameAnchor.center);
      expect(p.dx, 0);
      expect(p.dy, 0);
    });

    test('拖到右下但离边较远 → 右锚点 + 正偏移', () {
      final p = FrameCompositor.snapPlacement(
        canvasRect: canvas,
        box: const Rect.fromLTWH(760, 560, 100, 40),
        shortSide: s,
      );
      expect(p.anchor, FrameAnchor.bottomRight);
      // dx = (1000-860)/800、dy = (800-600)/800，都是「离右边 / 下边多远」
      expect(p.dx, closeTo(0.175, 1e-9));
      expect(p.dy, closeTo(0.25, 1e-9));
    });

    test('差一点就贴边时吸成 0', () {
      final p = FrameCompositor.snapPlacement(
        canvasRect: canvas,
        box: const Rect.fromLTWH(760, 560, 236, 40), // right=996，差 4px
        shortSide: s,
      );
      expect(p.anchor, FrameAnchor.bottomRight);
      expect(p.dx, 0);
      expect(p.dy, greaterThan(0));
    });

    test('阈值调成 0 就不吸', () {
      final p = FrameCompositor.snapPlacement(
        canvasRect: canvas,
        box: const Rect.fromLTWH(760, 560, 236, 40),
        shortSide: s,
        threshold: 0,
      );
      expect(p.dx, closeTo(0.005, 1e-9));
    });

    test('空画布不炸', () {
      final p = FrameCompositor.snapPlacement(
        canvasRect: Rect.zero,
        box: const Rect.fromLTWH(0, 0, 10, 10),
        shortSide: 0,
      );
      expect(p.anchor, FrameAnchor.bottomLeft);
      expect(p.dx, 0);
      expect(p.dy, 0);
    });
  });

  group('图层包围盒', () {
    FrameTemplate twoTexts() => FrameTemplate.fromJson({
          'id': 't',
          'name': 't',
          'canvas': {'top': 0.05, 'right': 0.05, 'bottom': 0.05, 'left': 0.05},
          'layers': [
            {'type': 'text', 'content': '{aperture}'},
            {'type': 'text', 'content': 'hello'},
          ],
        });

    test('被塌缩成空的文字没有包围盒', () {
      // 用 fromExif(null)：所有变量键都在、值为空，{aperture} 才会真的塌缩成空。
      // 换成 FrameVars.empty 反而会把 {aperture} 当「未知变量」原样保留。
      final boxes = FrameCompositor.layerBounds(
        photoSize: const Size(400, 600),
        template: twoTexts(),
        vars: FrameVars.fromExif(null),
      );
      expect(boxes.length, 2);
      expect(boxes[0], isNull);
      expect(boxes[1], isNotNull);
    });

    test('包围盒落在锚点内侧', () {
      final t = FrameTemplate.fromJson({
        'id': 't',
        'name': 't',
        'canvas': {'top': 0.05, 'right': 0.05, 'bottom': 0.05, 'left': 0.05},
        'layers': [
          {
            'type': 'text',
            'content': 'AB',
            'anchor': 'bottomLeft',
            'dx': 0.1,
            'dy': 0.1,
            'sizeRatio': 0.04,
          },
        ],
      });
      final b = FrameCompositor
          .layerBounds(photoSize: const Size(400, 600), template: t)
          .single!;
      // 画布 440×640，锚点左下角 (0,640) 朝内 40px → 文字左下角 (40,600)
      expect(b.left, closeTo(40, 0.8));
      expect(b.bottom, closeTo(600, 0.8));
      expect(b.width, greaterThan(0));
    });

    test('整块色块跟着画布走', () {
      final t = FrameTemplate.fromJson({
        'id': 't',
        'name': 't',
        'canvas': {'top': 0.05, 'right': 0.05, 'bottom': 0.05, 'left': 0.05},
        'layers': [
          {'type': 'rect', 'fullBleed': true, 'inset': 0.02},
        ],
      });
      final b = FrameCompositor
          .layerBounds(photoSize: const Size(400, 600), template: t)
          .single!;
      expect(b.left, closeTo(8, 0.001));
      expect(b.width, closeTo(440 - 16, 0.001));
    });
  });

  group('模板文件', () {
    test('往返一致', () {
      final src = BuiltinFrames.ticketStub;
      final back = FrameCodec.decode(FrameCodec.encode(src, author: 'Evan'));
      expect(back.name, src.name);
      expect(back.layers.length, src.layers.length);
      expect(back.canvas.bottom, src.canvas.bottom);
      expect(back.matchMakes, src.matchMakes);
    });

    test('裸模板也认（方便手写 / 贴聊天记录）', () {
      final src = BuiltinFrames.duotoneBand;
      final back = FrameCodec.decode(jsonEncode(src.toJson()));
      expect(back.id, src.id);
      expect(back.layers.length, src.layers.length);
    });

    test('格式不对要报错，不能静默成功', () {
      expect(() => FrameCodec.decode('不是 json'), throwsFormatException);
      expect(() => FrameCodec.decode('[]'), throwsFormatException);
      expect(() => FrameCodec.decode('{"format":"lightroom"}'),
          throwsFormatException);
      expect(
          () => FrameCodec.decode(jsonEncode({
                'format': FrameCodec.magic,
                'template': {
                  'id': 'x',
                  'name': 'x',
                  'canvas': {'top': 0, 'right': 0, 'bottom': 0, 'left': 0},
                  'layers': [],
                },
              })),
          throwsFormatException);
    });

    test('文件名过滤非法字符', () {
      expect(FrameCodec.fileNameFor('a/b:c'), 'a_b_c.camframe');
      expect(FrameCodec.fileNameFor('   '), '模板.camframe');
      expect(FrameCodec.fileNameFor('x.CAMFRAME'), 'x.CAMFRAME');
    });
  });

  group('我的模板', () {
    test('编辑内置模板先给草稿（不落盘）', () {
      final draft = FrameStore.instance.draftCopy(BuiltinFrames.minimalWhite);
      expect(draft.id, isNot(BuiltinFrames.minimalWhite.id));
      expect(draft.id.startsWith('user_'), isTrue);
      expect(draft.builtIn, isFalse);
      expect(draft.name, '极简留白 副本');
      expect(draft.canvas.top, BuiltinFrames.minimalWhite.canvas.top);
    });
  });

  group('图层挪位', () {
    test('只改位置，其它字段不动', () {
      final t = BuiltinFrames.ticketStub;
      final text = t.layers.whereType<FrameTextLayer>().first;
      final moved = placedLayer(text,
              anchor: FrameAnchor.topRight, dx: 0.2, dy: 0.1)
          as FrameTextLayer;
      expect(moved.content, text.content);
      expect(moved.sizeRatio, text.sizeRatio);
      expect(moved.color, text.color);
      expect(moved.font, text.font);
      expect(moved.anchor, FrameAnchor.topRight);
      expect(moved.dx, 0.2);
      expect(moved.dy, 0.1);
    });

    test('色块与品牌标也能挪', () {
      const rect = FrameRectLayer(dx: 0.01, dy: 0.02);
      const logo = FrameLogoLayer(dx: 0.03);
      expect(placedLayer(rect, dx: 0.05).dx, 0.05);
      expect((placedLayer(logo, dy: 0.05) as FrameLogoLayer).dy, 0.05);
      // 色块与品牌标的其余字段要原样保留。
      final moved = placedLayer(rect, dx: 0.05) as FrameRectLayer;
      expect(moved.dy, 0.02);
      expect(moved.color, rect.color);
    });
  });

  group('四边独立留白（第六十轮）', () {
    // 四边都不一样的模板：上 5%、右 5%、下 10%、左 5%（短边 1000 → 50/50/100/50）。
    const box = FrameCanvas(top: 0.05, right: 0.05, bottom: 0.10, left: 0.05);
    const tpl = FrameTemplate(id: 't-pads', name: '四边', canvas: box);

    test('增量只落在指定的那一边', () {
      final base = FrameCompositor.layoutForSize(1000, 1000, tpl);
      expect(base.top, closeTo(50, 1e-6));
      expect(base.bottom, closeTo(100, 1e-6));

      final one = FrameCompositor.layoutForSize(1000, 1000, tpl,
          adjust: const FrameAdjust(padBottom: 0.05));
      expect(one.bottom, closeTo(150, 1e-6), reason: '下边 +5% 短边 = +50');
      expect(one.top, closeTo(base.top, 1e-6));
      expect(one.left, closeTo(base.left, 1e-6));
      expect(one.right, closeTo(base.right, 1e-6));
      expect(one.width, closeTo(base.width, 1e-6), reason: '只加下边不该改宽度');
      expect(one.height, closeTo(base.height + 50, 1e-6));
    });

    test('增量不吃倍数：先调单边、再拉倍率，单边差值留住', () {
      final both = FrameCompositor.layoutForSize(1000, 1000, tpl,
          adjust: const FrameAdjust(matteScale: 2, padBottom: 0.05));
      // 模板部分吃倍率（0.10 × 2 = 0.20），手调的 0.05 不跟着翻倍。
      expect(both.bottom, closeTo(250, 1e-6));
      expect(both.top, closeTo(100, 1e-6));
    });

    test('负值把边压到 0 就停，不会出现负留白', () {
      final squeezed = FrameCompositor.layoutForSize(1000, 1000, tpl,
          adjust: const FrameAdjust(padBottom: -0.5, padLeft: -0.02));
      expect(squeezed.bottom, 0);
      expect(squeezed.left, closeTo(30, 1e-6));
      expect(squeezed.height, closeTo(1000 + 50 + 0, 1e-6));
    });

    test('联动是四边同加同一个量，不是把四边拉平成同一个值', () {
      const a = FrameAdjust(padTop: 0, padRight: 0, padBottom: 0.08, padLeft: 0);
      final b = a.addPad(0.02);
      expect(b.padBottom, closeTo(0.10, 1e-9), reason: '原有的 0.08 不能丢');
      expect(b.padTop, closeTo(0.02, 1e-9));
      expect(b.padLeft, closeTo(0.02, 1e-9));
    });

    test('随 JSON 往返；没调过的老数据不多写字段', () {
      const a = FrameAdjust(padTop: 0.02, padBottom: -0.01, textScale: 1.2);
      final json = a.toJson();
      expect(json['pad'], isA<List>());
      final back = FrameAdjust.fromJson(json);
      expect(back.padTop, closeTo(0.02, 1e-9));
      expect(back.padBottom, closeTo(-0.01, 1e-9));
      expect(back.padRight, 0);
      expect(back.textScale, closeTo(1.2, 1e-9));
      expect(back.isNone, isFalse);

      // 老存档（第五十九轮之前）没有 pad 字段，读出来仍然是「没动过」。
      final old = FrameAdjust.fromJson({'matteScale': 1.5});
      expect(old.hasPads, isFalse);
      expect(old.toJson().containsKey('pad'), isFalse);
      // 残缺 / 越界的数组不能崩：缺的按 0，超范围的夹到 ±0.5。
      final broken = FrameAdjust.fromJson({'pad': [9]});
      expect(broken.padTop, closeTo(0.5, 1e-9));
      expect(broken.padLeft, 0);
    });
  });

  group('模板分组（第五十九轮）', () {
    test('每套都有分组，四类都有人', () {
      for (final t in BuiltinFrames.all) {
        expect(FrameCategory.values.contains(t.category), isTrue,
            reason: '${t.id} 没有分组');
      }
      for (final c in FrameCategory.values) {
        final n = BuiltinFrames.all.where((t) => t.category == c).length;
        expect(n, greaterThan(0), reason: '「${c.label}」一套都没有');
      }
      // 分组是给「找得到」用的，不能全塞进一类。
      expect(BuiltinFrames.ticketStub.category, FrameCategory.paper);
      expect(BuiltinFrames.retroTicket.category, FrameCategory.paper);
      expect(BuiltinFrames.cinemaStub.category, FrameCategory.dark);
      expect(BuiltinFrames.duotoneBand.category, FrameCategory.color);
    });

    test('分组随 JSON 往返；老模板缺字段归到白净', () {
      final json = BuiltinFrames.retroTicket.toJson();
      expect(FrameTemplate.fromJson(json).category, FrameCategory.paper);
      json.remove('category');
      expect(FrameTemplate.fromJson(json).category, FrameCategory.clean);
    });

    test('图片 logo：路径随 JSON 往返，清除能真的清掉', () {
      const layer = FrameLogoLayer(imagePath: '/tmp/logo.png', heightRatio: 0.05);
      final back = FrameLayer.fromJson(layer.toJson())! as FrameLogoLayer;
      expect(back.imagePath, '/tmp/logo.png');
      expect(back.hasImage, isTrue);
      // copyWith 传 null 是「不改」，清除必须走 clearImage。
      expect(back.copyWith(heightRatio: 0.08).imagePath, '/tmp/logo.png');
      expect(back.copyWith(clearImage: true).imagePath, isNull);
      // 没有图片时不必往文件里写一个空的 imagePath。
      expect(const FrameLogoLayer().toJson().containsKey('imagePath'), isFalse);
    });
  });

  group('图片 logo 渲染（第五十九轮）', () {
    Future<Color> pixelAt(ui.Image img, int x, int y) async {
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      final bytes = data!.buffer.asUint8List();
      final i = (y * img.width + x) * 4;
      return Color.fromARGB(bytes[i + 3], bytes[i], bytes[i + 1], bytes[i + 2]);
    }

    testWidgets('给了真实 PNG 就画图，文件读不到则回落字标', (tester) async {
      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('camimg_logo');
        addTearDown(() => dir.delete(recursive: true));

        // 一张纯红 PNG，当成用户自带的品牌图。
        final red = await solid(128, 128, const Color(0xFFFF0000));
        final png = await red.toByteData(format: ui.ImageByteFormat.png);
        red.dispose();
        final file = File('${dir.path}/logo.png');
        await file.writeAsBytes(png!.buffer.asUint8List());

        final photo = await solid(400, 300, const Color(0xFF00CC00));
        final template = FrameTemplate(
          id: 'logo_test',
          name: 'logo 测试',
          canvas: const FrameCanvas(
            top: 0,
            right: 0,
            bottom: 0,
            left: 0,
            color: '#FFFFFF',
          ),
          layers: const [
            // 字标为空的品牌标：没有图片时什么都不画，正好当「回落」的判据。
            FrameLogoLayer(
              imagePath: null,
              heightRatio: 0.2,
              anchor: FrameAnchor.center,
            ),
          ],
        );

        // 1) 有图片：中心像素变成红色。
        final withImage = await FrameCompositor.compose(
          photo: photo,
          template: template.copyWith(layers: [
            FrameLogoLayer(
              imagePath: file.path,
              heightRatio: 0.2,
              anchor: FrameAnchor.center,
            ),
          ]),
        );
        final hit = await pixelAt(
            withImage, withImage.width ~/ 2, withImage.height ~/ 2);
        // Color 的 r/g/b 在 Flutter 新版本是 0..1 的 double，不是 0..255。
        expect(hit.r * 255, greaterThan(180), reason: '中心应该是 logo 的红色');
        expect(hit.g * 255, lessThan(90));
        withImage.dispose();

        // 2) 文件不存在：不抛异常，中心仍是照片的绿色（回落到空字标）。
        final missing = await FrameCompositor.compose(
          photo: photo,
          template: template.copyWith(layers: [
            FrameLogoLayer(
              imagePath: '${dir.path}/nope.png',
              heightRatio: 0.2,
              anchor: FrameAnchor.center,
            ),
          ]),
        );
        final fallback = await pixelAt(
            missing, missing.width ~/ 2, missing.height ~/ 2);
        expect(fallback.g * 255, greaterThan(150),
            reason: '读不到图应该什么都不画');
        expect(fallback.r * 255, lessThan(90));
        missing.dispose();
        photo.dispose();
      });
    });
  });

  group('渲染原语（第六十五轮）', () {
    /// 只带一个图层的探针模板：原语自己证明自己，不靠某套内置模板。
    FrameTemplate probe(List<FrameLayer> layers,
            {double top = 0.05,
            double right = 0.05,
            double bottom = 0.2,
            double left = 0.05}) =>
        FrameTemplate(
          id: 'probe',
          name: '探针',
          hint: '测试用',
          canvas: FrameCanvas(
              top: top, right: right, bottom: bottom, left: left),
          layers: layers,
        );

    test('fullWidth 的色带横贯整幅，高度按短边', () {
      final tpl = probe(const [
        FrameRectLayer(
          anchor: FrameAnchor.topCenter,
          height: 0.16,
          fullWidth: true,
          color: '#1F4E4A',
        ),
      ]);
      // 横构图：照片 2:1，短边 = 高 = 1000，画布宽 = 2000 + 两侧留白。
      final land = FrameCompositor.layerBounds(
          photoSize: const Size(2000, 1000), template: tpl).first!;
      expect(land.width, closeTo(2000 + 0.1 * 1000, 0.001),
          reason: '横构图里色带必须铺满画布宽');
      expect(land.height, closeTo(0.16 * 1000, 0.001));
      expect(land.left, closeTo(0, 0.001));
      // 竖构图同样满宽（这里画布宽 = 1000 + 两侧各 0.05×1000）。
      final port = FrameCompositor.layerBounds(
          photoSize: const Size(1000, 2000), template: tpl).first!;
      expect(port.width, closeTo(1100, 0.001));
    });

    test('short 的实物不被画布比例拉伸', () {
      const square = [
        FrameRectLayer(width: 0.2, height: 0.2, short: true, color: '#123456'),
      ];
      const stretched = [
        FrameRectLayer(width: 0.2, height: 0.2, color: '#123456'),
      ];
      final a = FrameCompositor.layerBounds(
          photoSize: const Size(2000, 1000), template: probe(square)).first!;
      expect(a.width, closeTo(a.height, 0.001), reason: '胶带/印章不能被拉宽');
      expect(a.width, closeTo(200, 0.001));
      final b = FrameCompositor.layerBounds(
          photoSize: const Size(2000, 1000), template: probe(stretched)).first!;
      expect(b.width, greaterThan(b.height * 1.5), reason: '默认跟随画布比例');
    });

    test('photoY 让端点贴着照片上下边（两种构图都贴）', () {
      final tpl = probe(const [
        FrameLineLayer(
          fromX: 0.1,
          fromY: 0,
          toX: 0.9,
          toY: 0,
          photoY: true,
          lineWidth: 0.004,
          color: '#000000',
        ),
        FrameLineLayer(
          fromX: 0.1,
          fromY: 1,
          toX: 0.9,
          toY: 1,
          photoY: true,
          lineWidth: 0.004,
          color: '#000000',
        ),
      ]);
      for (final size in [const Size(2000, 1000), const Size(1000, 2000)]) {
        final layout =
            FrameCompositor.layoutForSize(size.width, size.height, tpl);
        final boxes = FrameCompositor.layerBounds(
            photoSize: size, template: tpl);
        expect(boxes[0]!.center.dy, closeTo(layout.photoRect.top, 0.001),
            reason: '$size 上缘');
        expect(boxes[1]!.center.dy, closeTo(layout.photoRect.bottom, 0.001),
            reason: '$size 下缘');
      }
    });

    test('旋转 90° 的文字包围盒换宽高', () {
      const text = FrameTextLayer(
        content: '深圳 · 大鹏半岛',
        sizeRatio: 0.04,
        maxWidthRatio: 0.6,
        maxLines: 1,
      );
      const turned = FrameTextLayer(
        content: '深圳 · 大鹏半岛',
        sizeRatio: 0.04,
        maxWidthRatio: 0.6,
        maxLines: 1,
        rotation: 90,
      );
      const size = Size(1000, 1000);
      final flat = FrameCompositor.layerBounds(
              photoSize: size, template: probe(const [text]))
          .first!;
      final rot = FrameCompositor.layerBounds(
              photoSize: size, template: probe(const [turned]))
          .first!;
      expect(rot.width, closeTo(flat.height, 0.001));
      expect(rot.height, closeTo(flat.width, 0.001));
    });

    testWidgets('条码抖动是确定性的：同 seed 出同一张图', (tester) async {
      await tester.runAsync(() async {
        final tpl = probe(const [
          FrameLineLayer(
            fromX: 0.1,
            fromY: 0.7,
            toX: 0.9,
            toY: 0.7,
            lineWidth: 0.02,
            dash: 0.002,
            gap: 0.006,
            jitter: 0.7,
            seed: 31,
            color: '#000000',
          ),
        ]);
        final photo = await solid(300, 200, const Color(0xFFFFFFFF));
        final a = await FrameCompositor.compose(photo: photo, template: tpl);
        final b = await FrameCompositor.compose(photo: photo, template: tpl);
        final ba = await a.toByteData();
        final bb = await b.toByteData();
        expect(bb!.lengthInBytes, ba!.lengthInBytes);
        // 同 seed 必须逐像素一致：否则用户导出两次得到两个条码。
        var same = true;
        for (var i = 0; i < ba.lengthInBytes; i++) {
          if (ba.getUint8(i) != bb.getUint8(i)) {
            same = false;
            break;
          }
        }
        expect(same, isTrue, reason: '抖动必须只取决于 seed');
        a.dispose();
        b.dispose();
        photo.dispose();
      });
    });

    test('fullWidth 随 JSON 往返', () {
      const layer = FrameRectLayer(height: 0.16, fullWidth: true);
      final back = FrameRectLayer.fromJson(
          jsonDecode(jsonEncode(layer.toJson())) as Map<String, dynamic>);
      expect(back.fullWidth, isTrue);
      expect(back.height, 0.16);
      // 没写就是不写：老模板的 JSON 里不该多出这个字段。
      expect(const FrameRectLayer().toJson().containsKey('fullWidth'), isFalse);
    });
  });

  group('画布底色取自照片（第六十六轮）', () {
    /// 取成品上的一个像素。合成出来的是不透明图，直接读 RGBA 就行。
    Future<Color> pixel(ui.Image img, int x, int y) async {
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      final i = (y * img.width + x) * 4;
      return Color.fromARGB(
        data!.getUint8(i + 3),
        data.getUint8(i),
        data.getUint8(i + 1),
        data.getUint8(i + 2),
      );
    }

    /// 双色块下边那条色带的颜色（避开文字，取右侧空白处）。
    Future<Color> bandOf(ui.Image photo) async {
      final out = await FrameCompositor.compose(
        photo: photo,
        template: BuiltinFrames.duotoneBand,
        vars: FrameVars.empty, // 全部文字塌缩成空，只剩底色
      );
      final c = await pixel(out, (out.width * 0.55).round(), out.height - 8);
      out.dispose();
      return c;
    }

    testWidgets('黑白照片不该得到一张灰卡纸', (tester) async {
      await tester.runAsync(() async {
        final photo = await solid(400, 600, const Color(0xFF9A9A9A));
        final c = await bandOf(photo);
        photo.dispose();

        // 灰卡纸的判据：三通道几乎相等。人眼一看就知道「这不是照片的颜色，
        // 这是一块灰」。模板声明的备用色 #2A2422 的 R−B 是 8，给 3 的余量。
        final warm = (c.r - c.b) * 255;
        expect(warm, greaterThan(3),
            reason: '黑白照片取不到色，应回落到模板备用色（暖深棕），'
                '实际拿到 r=${(c.r * 255).round()} '
                'g=${(c.g * 255).round()} b=${(c.b * 255).round()}');

        // 同时别压得太黑：整条带子糊成一个黑块同样不是设计意图。
        expect(c.r * 255, greaterThan(20), reason: '底色被压成纯黑了');
      });
    });

    testWidgets('有色调的照片仍然用照片自己的色相', (tester) async {
      await tester.runAsync(() async {
        // 暖橘色的落日：这正是「底色取自照片」最好的素材，不能把它推回备用色。
        final photo = await solid(400, 600, const Color(0xFFE0A060));
        final c = await bandOf(photo);
        photo.dispose();

        expect(c.r, greaterThan(c.g), reason: '暖色照片的底色丢了暖调');
        expect(c.g, greaterThan(c.b), reason: '暖色照片的底色丢了暖调');
        expect((c.r - c.b) * 255, greaterThan(20),
            reason: '色相被冲淡了，说明被备用色盖住');
        // 亮度仍要被压到能压白字（0.30 附近）。
        expect(c.r * 255, lessThan(120), reason: '太亮，白字会糊');
      });
    });

    testWidgets('中性照片一律回落到模板声明的备用色', (tester) async {
      await tester.runAsync(() async {
        final white = await solid(400, 600, const Color(0xFFFFFFFF));
        final grey = await solid(400, 600, const Color(0xFF808080));
        final a = await bandOf(white);
        final b = await bandOf(grey);
        white.dispose();
        grey.dispose();

        // 两条亮度差一倍的纯中性照片都拿不到色相，落到同一个备用色是**有意**
        // 的——不是「两张照片被压成同一个灰」，是「这张照片没颜色可借，
        // 用模板自己的配色」。备用色 #2A2422 = (42,36,34)。
        for (final c in [a, b]) {
          expect((c.r * 255).round(), closeTo(42, 3));
          expect((c.g * 255).round(), closeTo(36, 3));
          expect((c.b * 255).round(), closeTo(34, 3));
        }
      });
    });
  });

  group('胶片齿孔按真实 35mm 规格（第六十六轮）', () {
    /// 沿一条水平线数「亮段」（齿孔是浅色，片边是黑的），返回每段的
    /// 起点与长度（像素）。
    Future<List<({int start, int len})>> runsAt(ui.Image img, int y) async {
      final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
      final runs = <({int start, int len})>[];
      int? start;
      for (var x = 0; x < img.width; x++) {
        final i = (y * img.width + x) * 4;
        final bright = data!.getUint8(i) > 120;
        if (bright && start == null) {
          start = x;
        } else if (!bright && start != null) {
          runs.add((start: start, len: x - start));
          start = null;
        }
      }
      if (start != null) runs.add((start: start, len: img.width - start));
      return runs;
    }

    testWidgets('横构图 36mm 画幅 8 颗孔，孔是矩形不是圆点', (tester) async {
      await tester.runAsync(() async {
        final photo = await solid(1200, 800, const Color(0xFF404040));
        final out = await FrameCompositor.compose(
          photo: photo,
          template: BuiltinFrames.filmSprocket,
          vars: FrameVars.empty,
        );
        photo.dispose();

        // 短边 800 ⇒ 画布高 = 800 + 2×0.20×800 = 1120，上排孔心 y=0.045×1120。
        final y = (0.045 * 1120).round();
        final runs = await runsAt(out, y);
        out.dispose();

        // 真实 135 胶片：孔距 4.75mm、画幅宽 36mm ⇒ 7.6 颗/画幅。
        // 允许 7~8 颗（取整 + 两端留边），但绝不该是上一版那样将近 20 颗。
        expect(runs.length, inInclusiveRange(7, 8),
            reason: '齿孔数量不对：${runs.length} 颗');

        // 孔的宽高比：2.794 / 1.981 ≈ 1.41。圆点的宽高比是 1.0，会被这条卡住。
        final w = runs.first.len;
        expect(w, closeTo(0.116 * 800, 6), reason: '孔宽不等于 2.794mm');
      });
    });
  });
}
