import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camimg/film/film_catalog.dart';
import 'package:camimg/film/film_params.dart';
import 'package:camimg/film/film_settings.dart';
import 'package:camimg/film/film_worker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

/// 光谱引擎的**真渲染**回归。
///
/// 为什么不能写成普通单测：引擎是 aarch64 的 `libspektralab_engine.so`，
/// 桌面机加载不了，`flutter test` 连 `DynamicLibrary.open` 都过不去。所以
/// 这一组必须在设备上跑：
///
/// ```sh
/// flutter test integration_test/film_render_test.dart -d emulator-5554
/// ```
///
/// 判据的写法都遵守「摘掉修复必须变红」：不是"渲染出来就行"，而是**同一
/// 组参数必须给同一批像素**、**改一个参数画面必须动**、**没改就必须不动**。
void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  late FilmWorker worker;
  late FilmEngineInfo info;
  late FilmCatalog catalog;
  late FilmSettings base;
  late Uint8List cardRgba;
  late int cardW;
  late int cardH;

  /// 一张 96×96 的测试底片：左半肤色渐变、右半三块纯色、底部灰阶。
  /// 尺寸小是刻意的——回归测的是"改对了没有"，不是吞吐量。
  Future<ui.Image> testCard() async {
    const w = 240;
    const h = 240;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 120, 240),
      Paint()
        ..shader = ui.Gradient.linear(
          const Offset(0, 0),
          const Offset(120, 240),
          const [Color(0xFFF3D6C0), Color(0xFF6E4632)],
        ),
    );
    const cells = [
      (Color(0xFF6EA8D8), 0.0, 0.0),
      (Color(0xFF4F7A3A), 1.0, 0.0),
      (Color(0xFFC8352A), 0.0, 0.5),
    ];
    for (final (colour, cx, cy) in cells) {
      canvas.drawRect(
        Rect.fromLTWH(120 + cx * 60, cy * 160, 60, 80),
        Paint()..color = colour,
      );
    }
    for (var i = 0; i < 8; i++) {
      final v = (i * 36).clamp(0, 255);
      canvas.drawRect(
        Rect.fromLTWH(i * 30, 220, 30, 20),
        Paint()..color = Color.fromARGB(255, v, v, v),
      );
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(w, h);
    picture.dispose();
    return image;
  }

  Future<Uint8List> rgbaOf(ui.Image image) async {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return data!.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  /// 渲染世代号：worker 会丢掉比"最新已开始渲染"更小的 gen，所以测试里
  /// 的 gen 必须全局单调递增——写死 1,2,3 会让后一个用例拿到 null。
  var gen = 0;
  int nextGen() => ++gen;

  /// 两张同尺寸图的差异：均值、单通道最大值、以及"明显不同"的通道数。
  ///
  /// 判颗粒有没有重抽要看**计数**而不是均值：颗粒是高频小幅噪声，摊到
  /// 整幅的平均差也就 0.2 级，但会让上万个子通道差 6 级以上。
  ({double mean, int max, int big}) diffStats(Uint8List a, Uint8List b) {
    var sum = 0;
    var max = 0;
    var big = 0;
    for (var i = 0; i < a.length; i++) {
      if (i % 4 == 3) continue; // 跳过 alpha
      final d = (a[i] - b[i]).abs();
      sum += d;
      if (d > max) max = d;
      if (d >= 6) big++;
    }
    return (mean: sum / (a.length / 4 * 3), max: max, big: big);
  }

  /// 两张同尺寸图的平均绝对差（0..255）。用来判"变了没有、变得够不够"。
  double meanAbsDiff(Uint8List a, Uint8List b) {
    expect(a.length, b.length, reason: '尺寸不同，没法比');
    var sum = 0;
    for (var i = 0; i < a.length; i += 4) {
      sum += (a[i] - b[i]).abs() +
          (a[i + 1] - b[i + 1]).abs() +
          (a[i + 2] - b[i + 2]).abs();
    }
    return sum / (a.length / 4 * 3);
  }

  /// 一块矩形区域的平均亮度（0..255），用于判断"这块该亮还是该暗"。
  double lumaOf(Uint8List px, int w, int h, {int x0 = 0, int y0 = 0, int x1 = -1, int y1 = -1}) {
    final rx1 = x1 < 0 ? w : x1;
    final ry1 = y1 < 0 ? h : y1;
    var sum = 0.0;
    var n = 0;
    for (var y = y0; y < ry1; y++) {
      for (var x = x0; x < rx1; x++) {
        final i = (y * w + x) * 4;
        sum += 0.299 * px[i] + 0.587 * px[i + 1] + 0.114 * px[i + 2];
        n++;
      }
    }
    return n == 0 ? 0 : sum / n;
  }

  /// 画面区（片门）在渲染图里的像素矩形，取自引擎的 `spk_overscan_geometry`。
  ///
  /// **别用"中间 50%"这类比例去猜画面边界**：135 的片边在上下（齿孔），
  /// 120 的片边在左右（片宽 61 mm 而画面就要 56 mm），同一套比例在其中一种
  /// 画幅上必然把画面的一部分判成片边。引擎自己知道 gate 在哪，问它。
  ({double x0, double y0, double x1, double y1})? gateRect(
    String geoJson,
    int w,
    int h,
  ) {
    final m = jsonDecode(geoJson);
    if (m is! Map || m['valid'] != true) return null;
    final gates = m['gates'];
    if (gates is! List || gates.isEmpty) return null;
    final g = gates.first;
    if (g is! List) return null;
    final xs = <double>[];
    final ys = <double>[];
    for (var i = 0; i + 1 < g.length; i += 2) {
      xs.add((g[i] as num).toDouble() * w);
      ys.add((g[i + 1] as num).toDouble() * h);
    }
    return (
      x0: xs.reduce(math.min),
      y0: ys.reduce(math.min),
      x1: xs.reduce(math.max),
      y1: ys.reduce(math.max),
    );
  }

  /// 烧印相对基线的改动落在哪：片门内，还是片门外的片边。
  ///
  /// 判据不能只看"两张图不一样"——印在画面里和印在片边上当然不一样，但
  /// 「选了画面里、字却跑到片边」同样"不一样"，靠总 diff 计数根本分不出来，
  /// 必须看**位置**。阈值取 [minDelta]（三通道绝对差之和），浮点噪声到不了。
  ({int inside, int outside}) changeSplit(
    Uint8List px,
    Uint8List cleanBase,
    int w,
    int h, {
    required ({double x0, double y0, double x1, double y1}) gate,
    int minDelta = 10,
  }) {
    // 片门边界内缩 2 px：边缘那一圈是抗锯齿与半影，本来就在过渡带上。
    final gx0 = gate.x0 + 2, gx1 = gate.x1 - 2;
    final gy0 = gate.y0 + 2, gy1 = gate.y1 - 2;
    var inside = 0;
    var outside = 0;
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        final d = (px[i] - cleanBase[i]).abs() +
            (px[i + 1] - cleanBase[i + 1]).abs() +
            (px[i + 2] - cleanBase[i + 2]).abs();
        if (d < minDelta) continue;
        if (x > gx0 && x < gx1 && y > gy0 && y < gy1) {
          inside++;
        } else {
          outside++;
        }
      }
    }
    return (inside: inside, outside: outside);
  }

  setUpAll(() async {
    worker = await FilmWorker.start();
    info = await worker.init();
    catalog = await FilmCatalog.load();
    base = FilmSettings.fromSchema(info.schema);
    // 颗粒种子默认 0 = 每渲染一次抽一批新的。回归测的是"同参数同像素"，
    // 必须先把它钉住——这也是应用里 `FilmDeveloper` 的做法。
    base = base.withValue('grain_seed', 1);

    expect(info.schema.length, greaterThan(100), reason: 'schema 没读到');
    expect(catalog.stocks.length, 130);

    final card = await testCard();
    cardW = card.width;
    cardH = card.height;
    cardRgba = await rgbaOf(card);
    await worker.open(
      rgba: cardRgba,
      width: cardW,
      height: cardH,
      params: base.wire(catalog),
    );
    card.dispose();
  });

  tearDownAll(() async {
    await worker.dispose();
  });

  test('同会话内重复渲染一致；重开会话时种子决定能否复现', () async {
    // 颗粒是在**冲负片**那一步抽的（`Pipeline::draw_film_seed`），同一次
    // 会话里第二次渲染是"重印"，负片缓存直接复用，所以帧与帧必然一致；
    // 真正决定"预览和导出是不是同一张照片"的是**重开会话时种子变不变**。
    final first = await worker.render('preview', nextGen());
    final second = await worker.render('preview', nextGen());
    expect(first, isNotNull);
    expect(second, isNotNull);

    final same = diffStats(first!.pixels, second!.pixels);
    expect(same.mean, lessThan(0.5), reason: '同会话两帧均值差 ${same.mean}');
    expect(
      same.big,
      0,
      reason: '同会话两帧仍有 ${same.big} 个子通道差 6 级以上，负片缓存没生效',
    );

    // 重开会话，参数与种子都不变：必须复现同一张。
    await worker.open(
      rgba: cardRgba,
      width: cardW,
      height: cardH,
      params: base.wire(catalog),
    );
    final reopened = await worker.render('preview', nextGen());
    final repro = diffStats(first.pixels, reopened!.pixels);
    expect(
      repro.big,
      0,
      reason: '同参数同种子重开后有 ${repro.big} 个子通道差 6 级以上，'
          '说明种子没真正钉住批次（导出会和预览不是一张）',
    );

    // 对照：种子归 0 重开 → 另一批颗粒，必须出现大量差异。否则上面那条
    // 判据就是"怎么都过"。
    await worker.open(
      rgba: cardRgba,
      width: cardW,
      height: cardH,
      params: base.withValue('grain_seed', 0).wire(catalog),
    );
    final fresh = await worker.render('preview', nextGen());
    final reshuffled = diffStats(first.pixels, fresh!.pixels);
    // 颗粒是高频小幅噪声：摊到整幅的均值只有零点几级，所以这一条比的是
    // 均值，不是"差 6 级以上的像素数"。钉子不生效时两者会是同一个量级。
    // ignore: avoid_print
    print('FILM_SEED pinned=${repro.mean.toStringAsFixed(4)} '
        'reshuffled=${reshuffled.mean.toStringAsFixed(4)} '
        'big=${reshuffled.big}');
    expect(
      reshuffled.mean,
      greaterThan(repro.mean * 2),
      reason: '种子归 0 重开后的差异（${reshuffled.mean}）不到同种子的'
          '两倍（${repro.mean}）：要么 grain_seed 不生效，要么颗粒没画',
    );

    // 回到基准参数，后面的用例从同一个起点出发。
    await worker.open(
      rgba: cardRgba,
      width: cardW,
      height: cardH,
      params: base.wire(catalog),
    );
  });

  test('三档渲染的尺寸关系正确，且 live 不比 preview 大', () async {
    final live = await worker.render('live', nextGen());
    final preview = await worker.render('preview', nextGen());
    final full = await worker.render('full', nextGen());
    expect(live, isNotNull);
    expect(preview, isNotNull);
    expect(full, isNotNull);

    expect(full!.width, cardW, reason: 'full 档必须是这一帧的原始尺寸');
    expect(full.height, cardH);
    expect(
      live!.width <= preview!.width,
      isTrue,
      reason: 'live ${live.width} 比 preview ${preview.width} 大，分档反了',
    );
    expect(preview.width <= full.width, isTrue);
    // 8 位像素必须是不透明白：胶片模型里画面是不透明负片。
    expect(full.pixels[3], 255);
    expect(full.pixels.length, full.width * full.height * 4);
  });

  test('曝光补偿 +2 EV 必须变亮、-2 EV 必须变暗', () async {
    base = base.withValue('auto_exposure', false);

    base = base.withValue('exposure_compensation_ev', 2.0);
    await worker.setParams(base.wire(catalog));
    final bright = await worker.render('preview', nextGen());

    base = base.withValue('exposure_compensation_ev', -2.0);
    await worker.setParams(base.wire(catalog));
    final dark = await worker.render('preview', nextGen());

    final lBright = lumaOf(bright!.pixels, bright.width, bright.height);
    final lDark = lumaOf(dark!.pixels, dark.width, dark.height);
    expect(
      lBright,
      greaterThan(lDark + 6),
      reason: '+2EV 亮度 $lBright 没比 -2EV 亮度 $lDark 高，曝光链路有问题',
    );

    base = base.withValue('exposure_compensation_ev', 0.0);
  });

  test('换胶片画面必须变，而且变在"该变的地方"', () async {
    base = base.withFilm('kodak_portra_400', catalog);
    base = base.withValue('auto_exposure', true);
    await worker.setParams(base.wire(catalog));
    final portra = await worker.render('preview', nextGen());

    final velvia = base.withFilm('fujifilm_velvia_100', catalog);
    await worker.setParams(velvia.wire(catalog));
    final slide = await worker.render('preview', nextGen());

    final diff = meanAbsDiff(portra!.pixels, slide!.pixels);
    expect(diff, greaterThan(2.0), reason: 'Portra 与 Velvia 几乎一样（$diff），换片没生效');
    // 但也不能是"整幅乱掉"。Velvia 是反转片、走的是"直接扫描"而不是
    // 负片 + 相纸，两者差一个完整链路，实测平均差 ~98；超过 150 才是崩了。
    expect(diff, lessThan(150.0), reason: '换片后平均差 $diff，画面像是崩了');

    base = base.withFilm('kodak_portra_400', catalog);
    await worker.setParams(base.wire(catalog));
  });

  test('黑白胶片出的是灰：三个通道必须相等', () async {
    final mono = base
        .withFilm('kodak_tri_x_400', catalog)
        .withValue('auto_exposure', true);
    await worker.setParams(mono.wire(catalog));
    final frame = await worker.render('preview', nextGen());
    expect(frame, isNotNull);

    var maxSpread = 0;
    final px = frame!.pixels;
    for (var i = 0; i < px.length; i += 4) {
      final spread = [
        (px[i] - px[i + 1]).abs(),
        (px[i + 1] - px[i + 2]).abs(),
        (px[i] - px[i + 2]).abs(),
      ].reduce((a, b) => a > b ? a : b);
      if (spread > maxSpread) maxSpread = spread;
    }
    expect(
      maxSpread,
      lessThanOrEqualTo(2),
      reason: '黑白片的最大通道差是 $maxSpread，说明分色层没走黑白',
    );

    base = base.withFilm('kodak_portra_400', catalog);
    await worker.setParams(base.wire(catalog));
  });

  test('片边打开后画面尺寸变大（画幅比原图更宽/更高）', () async {
    final plain = await worker.render('preview', nextGen());
    // 引擎不替用户裁：画面长边÷短边必须已经等于片门的比例，否则
    // spk_render 直接报 "a 96 x 96 frame is not the 135 gate's shape"。
    final gate = gateAspect('135')!;
    final cropH = 1 / gate;
    final edge = base
        .withValue('overscan_active', true)
        .withValue('overscan_format', '135')
        .withValue('overscan_mode', 'strip')
        .withValues({
          'geometry_crop_x': 0.0,
          'geometry_crop_y': (1 - cropH) / 2,
          'geometry_crop_w': 1.0,
          'geometry_crop_h': cropH,
        });
    await worker.setParams(edge.wire(catalog));
    final withEdge = await worker.render('preview', nextGen());

    expect(withEdge, isNotNull);
    expect(
      withEdge!.width != plain!.width || withEdge.height != plain.height,
      isTrue,
      reason: '片边打开后尺寸没变（${withEdge.width}×${withEdge.height}），片边没画',
    );

    base = base.withValues({
      'overscan_active': false,
      'geometry_crop_x': 0.0,
      'geometry_crop_y': 0.0,
      'geometry_crop_w': 1.0,
      'geometry_crop_h': 1.0,
    });
    await worker.setParams(base.wire(catalog));
  });

  test('日期后背烧印的字会改变画面（且只改它附近）', () async {
    final clean = await worker.render('preview', nextGen());
    final stamped = base
        .withValue('date_imprint_active', true)
        .withValue('date_imprint_text', "'26 11 23")
        .withValue('date_imprint_corner', 'br')
        .withValue('date_imprint_size', 1.0);
    await worker.setParams(stamped.wire(catalog));
    final withDate = await worker.render('preview', nextGen());

    final diff = meanAbsDiff(clean!.pixels, withDate!.pixels);
    expect(diff, greaterThan(0.02), reason: '日期后背没有任何痕迹');
    expect(diff, lessThan(12.0), reason: '日期后背改了整幅图（$diff），不像是局部烧印');

    base = base.withValue('date_imprint_active', false);
    await worker.setParams(base.wire(catalog));
  });

  test('日期位置：印在画面里要落在画面内，印在片边上要落在片边', () async {
    final gate = gateAspect('135')!;
    final cropH = 1 / gate;
    final edgeOn = base.withValues({
      'overscan_active': true,
      'overscan_format': '135',
      'overscan_mode': 'strip',
      'geometry_crop_x': 0.0,
      'geometry_crop_y': (1 - cropH) / 2,
      'geometry_crop_w': 1.0,
      'geometry_crop_h': cropH,
    });
    await worker.setParams(edgeOn.wire(catalog));
    final clean = await worker.render('preview', nextGen());
    expect(clean, isNotNull);
    final geo = await worker.overscanGeometry();

    final stamped = edgeOn.withValues({
      'date_imprint_active': true,
      'date_imprint_text': "'26 11 23",
      'date_imprint_corner': 'br',
      'date_imprint_size': 1.0,
    });

    await worker.setParams(
      stamped.withValue('date_imprint_placement', 'frame').wire(catalog),
    );
    final inFrame = await worker.render('preview', nextGen());
    expect(inFrame, isNotNull);

    // 应答里能看出引擎认不认这个名字：`params` 里没有这个键就是"参数根本
    // 没送到"，跟"送到了但画出来一样"是两回事。
    final ack = await worker.setParams({
      'date_imprint_placement': 'rebate',
    });
    expect(ack, contains('rebate'), reason: '引擎没认下 date_imprint_placement');
    final onRebate = await worker.render('preview', nextGen());
    expect(onRebate, isNotNull);

    final w = inFrame!.width;
    final h = inFrame.height;
    final gateBox = gateRect(geo, w, h);
    expect(gateBox, isNotNull, reason: '引擎没给出片门位置：$geo');

    final f = changeSplit(inFrame.pixels, clean!.pixels, w, h, gate: gateBox!);
    final r = changeSplit(onRebate!.pixels, clean.pixels, w, h, gate: gateBox);
    // ignore: avoid_print
    print('FILM_PLACEMENT ${w}x$h gate=$gateBox '
        'frame in=${f.inside} out=${f.outside} '
        '| rebate in=${r.inside} out=${r.outside} | geo=$geo');

    expect(
      f.inside,
      greaterThan(200),
      reason: '印在画面里的日期几乎没留下痕迹（画面内 ${f.inside} / 片边 ${f.outside}）',
    );
    expect(
      r.inside + r.outside,
      greaterThan(60),
      reason: '印在片边上的日期没画出来（${r.inside + r.outside} 个像素）',
    );
    expect(
      f.inside,
      greaterThan(f.outside * 3),
      reason: '选了"印在画面里"，字却落在片边（画面内 ${f.inside} / 片边 ${f.outside}）',
    );
    expect(
      r.outside,
      greaterThan(r.inside * 2),
      reason: '选了"印在片边上"，字却落在画面里（画面内 ${r.inside} / 片边 ${r.outside}）',
    );

    base = base.withValues({
      'overscan_active': false,
      'date_imprint_active': false,
      'geometry_crop_x': 0.0,
      'geometry_crop_y': 0.0,
      'geometry_crop_w': 1.0,
      'geometry_crop_h': 1.0,
    });
    await worker.setParams(base.wire(catalog));
  });

  /// 120 的片边在**左右**，跟 135 正好垂直：片宽 61 mm 而画面跨片要 56 mm，
  /// 两侧只剩 2.5 mm；沿片方向（画面长边）的帧间间隙反而很窄。120 的片门
  /// 占了画布 95%，日期按默认 3 mm 内缩就贴在片门边缘上——判据得把字往
  /// 画面深处推，否则"画面内"和"片边"只差两三个像素。
  test('120 · 6×7 的日期也要落在用户选的位置', () async {
    final gate = gateAspect('120_6x7')!;
    final cropH = 1 / gate;
    final edgeOn = base.withValues({
      'overscan_active': true,
      'overscan_format': '120_6x7',
      'overscan_mode': 'strip',
      'geometry_crop_x': 0.0,
      'geometry_crop_y': (1 - cropH) / 2,
      'geometry_crop_w': 1.0,
      'geometry_crop_h': cropH,
    });
    await worker.setParams(edgeOn.wire(catalog));
    final clean = await worker.render('preview', nextGen());
    expect(clean, isNotNull);
    final geo = await worker.overscanGeometry();

    final stamped = edgeOn.withValues({
      'date_imprint_active': true,
      'date_imprint_text': "'26 11 23",
      'date_imprint_corner': 'br',
      'date_imprint_size': 1.0,
      'date_imprint_inset_x': 10.0,
      'date_imprint_inset_y': 10.0,
    });

    // 只发这一个键：排除"全量下发里别的字段把它盖回去"这条可能。
    await worker.setParams(stamped.wire(catalog));
    await worker.setParams({'date_imprint_placement': 'frame'});
    final inFrame = await worker.render('preview', nextGen());
    expect(inFrame, isNotNull);
    await worker.setParams({'date_imprint_placement': 'rebate'});
    final onRebate = await worker.render('preview', nextGen());
    expect(onRebate, isNotNull);

    final w = inFrame!.width;
    final h = inFrame.height;
    final gateBox = gateRect(geo, w, h);
    expect(gateBox, isNotNull, reason: '引擎没给出片门位置：$geo');

    final f = changeSplit(inFrame.pixels, clean!.pixels, w, h, gate: gateBox!);
    final r = changeSplit(onRebate!.pixels, clean.pixels, w, h, gate: gateBox);
    final between = diffStats(inFrame.pixels, onRebate.pixels).big;
    // ignore: avoid_print
    print('FILM_PLACEMENT_120 ${w}x$h gate=$gateBox '
        'frame in=${f.inside} out=${f.outside} '
        '| rebate in=${r.inside} out=${r.outside} | diff=$between');

    // 120 的规则和 135 不同：中画幅后背只把日期印在画面旁的片边上，
    // 引擎在 120 上根本不读 placement（overscan.cpp 的注释点名了
    // GA645/Contax 645/645AFD/Rollei 6008/GX680 都是这么印的）。
    // 所以这里要断言的不是"两个位置不同"，而是「怎么选都在片边」——
    // 界面那边对应地把位置/角落/内缩置灰并说明原因。
    expect(
      f.inside + f.outside,
      greaterThan(20),
      reason: '6×7 上开了日期后背却什么都没印',
    );
    expect(
      f.outside,
      greaterThan(f.inside),
      reason: '6×7 的日期应当印在画面旁的片边上（画面内 ${f.inside} / 片边 ${f.outside}）',
    );
    expect(
      between,
      0,
      reason: '120 上换日期位置竟然改变了画面（差异 $between 个通道）：'
          '引擎本来只印帧旁，若这里变了说明引擎行为改版了，界面置灰逻辑要跟着改',
    );

    base = base.withValues({
      'overscan_active': false,
      'date_imprint_active': false,
      'geometry_crop_x': 0.0,
      'geometry_crop_y': 0.0,
      'geometry_crop_w': 1.0,
      'geometry_crop_h': 1.0,
    });
    await worker.setParams(base.wire(catalog));
  });

  test('性能：三档耗时都记在合理区间', () async {
    final timings = <String, int>{};
    for (final tier in ['live', 'preview', 'full']) {
      final watch = Stopwatch()..start();
      final frame = await worker.render(tier, nextGen());
      watch.stop();
      expect(frame, isNotNull);
      timings[tier] = watch.elapsedMilliseconds;
      // 240×240 的底片，软件光栅化（模拟器）也不该超过 10 秒。
      expect(
        timings[tier]!,
        lessThan(10000),
        reason: '$tier 档耗时 ${timings[tier]} ms，太慢了',
      );
    }
    // 分档的尺寸关系由上一组用例守（live ≤ preview ≤ full）。这里不比较
    // 耗时先后：底片只有 96×96，三档都退化成同一尺寸，比出来只是噪声。
    // 打印出来便于人工核对（`flutter test` 会把 print 收进日志）。
    // ignore: avoid_print
    print('FILM_TIMING live=${timings['live']}ms '
        'preview=${timings['preview']}ms full=${timings['full']}ms');
  });
}
