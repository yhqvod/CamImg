import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camimg/adjust/blemish.dart';
import 'package:camimg/adjust/seg_mask.dart';
import 'package:flutter_test/flutter_test.dart';

import 'face_fixture.dart';

/// 瑕疵检测（祛痘 / 祛斑 / 祛油光）。
///
/// 这一层必须用**合成图**测，不能只测「函数不崩」：
///
/// - 检测的失败模式是「找到了不该找的」（把鼻影当痘、把头发丝当斑），
///   画面上看不出来——皮肤上多了一块被抹平的补丁，用户以为是磨皮糊了；
/// - 反过来「什么都没找到」也不会报错，只是滑杆拖到 100 没反应。
///
/// 所以这里造一张**已知有几颗痘**的脸：肤色底 + 几个暗点，断言既能找到
/// 它们、又不会在干净的区域乱标。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// 造一张「肤色底 + 若干圆点」的图。
  ///
  /// [dots] 里的坐标是画面归一化；点的颜色比肤色暗约 0.3，相当于一颗
  /// 偏红的痘（R/G = 1.32，比皮肤的 1.23 高）。
  ///
  /// [lines] 是细长的那一类：`(x0, y0, x1, y1, 线宽, 颜色)`。红血丝与
  /// 双眼皮贴都是这个形状，区别只在颜色偏红还是偏亮。
  Future<ui.Image> synth({
    List<(double, double, double)> dots = const [],
    List<(double, double, double, ui.Color)> colored =
        const [],
    List<(double, double, double)> brights = const [],
    List<(double, double, double, double, double, ui.Color)> lines = const [],
  }) {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    const n = 512.0;
    canvas.drawRect(
      const ui.Rect.fromLTWH(0, 0, n, n),
      ui.Paint()..color = const ui.Color.fromARGB(255, 219, 178, 153),
    );
    for (final (x, y, r, col) in colored) {
      canvas.drawCircle(
        ui.Offset(x * n, y * n),
        r,
        ui.Paint()..color = col,
      );
    }
    if (dots.isNotEmpty || brights.isNotEmpty) {
      for (final (x, y, r) in dots) {
        canvas.drawCircle(
          ui.Offset(x * n, y * n),
          r,
          ui.Paint()..color = const ui.Color.fromARGB(255, 148, 112, 97),
        );
      }
      for (final (x, y, r) in brights) {
        canvas.drawCircle(
          ui.Offset(x * n, y * n),
          r,
          ui.Paint()..color = const ui.Color.fromARGB(255, 252, 244, 232),
        );
      }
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
    final completer = Completer<ui.Image>();
    recorder.endRecording().toImage(512, 512).then(completer.complete);
    return completer.future;
  }

  /// 比肤色红、但亮度没差多少的一条：R/G = 1.63（皮肤 1.23）。
  const veinColor = ui.Color.fromARGB(255, 233, 143, 132);

  /// 比肤色亮、几乎无彩的一条：双眼皮贴的反光。
  const tapeColor = ui.Color.fromARGB(255, 252, 248, 244);

  final face = syntheticFeatures();

  testWidgets('找到脸颊上的暗点，且不在干净皮肤上乱标', (tester) async {
    await tester.runAsync(() async {
      // 脸框中心约 (0.5, 0.46)，脸颊落在 (0.44..0.56, 0.44..0.56)。
      final withSpots = await synth(dots: const [
        (0.47, 0.47, 6),
        (0.53, 0.50, 5),
        (0.50, 0.55, 7),
      ]);
      final field = await BlemishField.detect(image: withSpots, face: face);
      expect(field, isNotNull);
      final found = field!.spots.where((s) => s.channel != 2).toList();
      expect(found.length, greaterThanOrEqualTo(3),
          reason: '三颗痘至少要找到三处，实际 ${found.length} 处');

      // 位置对得上：每颗痘 0.02 画幅以内要有一处标记。
      for (final (x, y) in const [(0.47, 0.47), (0.53, 0.50), (0.50, 0.55)]) {
        final near = found.where((s) =>
            (s.x - x).abs() < 0.02 && (s.y - y).abs() < 0.02);
        expect(near, isNotEmpty, reason: '($x, $y) 附近没找到标记');
      }

      // 干净的脸：不许凭空造出斑点。阈值是自适应的（皮肤标准差 × 2），
      // 均匀肤色上的标准差接近 0，所以阈值会落到下限——这一条同时守住
      // 「阈值没被写成 0」。
      final clean = await synth();
      final empty = await BlemishField.detect(image: clean, face: face);
      expect(empty, isNotNull);
      expect(empty!.spots.length, lessThanOrEqualTo(2),
          reason: '干净皮肤上标出了 ${empty.spots.length} 处，阈值太松');
    });
  });

  testWidgets('亮点进 B 通道，暗点不进', (tester) async {
    await tester.runAsync(() async {
      // 放在**脸颊**上。旧坐标 (0.48, 0.50) 在这张假脸上正好夹在鼻底
      // 与人中之间，v1.3.53 的五官镂空会正确地把它排除——那不是该长
      // 汗珠的地方，测试点选错了不等于检测错了。
      const px = 0.36, py = 0.47;
      final img = await synth(brights: const [(px, py, 7)]);
      final field = await BlemishField.detect(image: img, face: face);
      expect(field, isNotNull);
      final shine = field!.spots.where((s) => s.channel == 2).toList();
      expect(shine, isNotEmpty, reason: '汗珠/油光没被分到亮斑通道');
      final dark = field.spots.where((s) => s.channel != 2).where(
          (s) => (s.x - px).abs() < 0.02 && (s.y - py).abs() < 0.02);
      expect(dark, isEmpty, reason: '亮点被当成了暗斑');
    });
  });

  testWidgets('红痘进 R 通道、褐色斑进 G 通道（分界是 B/G，不是 R/G）',
      (tester) async {
    await tester.runAsync(() async {
      // 旧判据只比 R/G，而雀斑的 R/G 比皮肤高一大截（实测 1.37 对 1.23），
      // 于是 216 处全被判成痘、G 通道恒空、「祛斑」拖到 100 零变化。
      // 真正分得开的是 B/G：黑色素吸收短波，褐色块的 B/G 明显低于皮肤；
      // 炎症痘的红是三通道一起抬，B/G 贴着本底。
      //
      // 合成色值（皮肤 219/178/153 → R/G 1.230、B/G 0.860）：
      // - 红痘 148/112/97 → R/G 1.321、B/G 0.866（比本底更红，不更褐）
      // - 褐斑 170/124/96 → R/G 1.371、B/G 0.774（R/G 比皮肤高，但明显褐）
      //
      // 这一条同时钉住两件事：红痘必须进 R；**R/G 更高也不能**把褐斑
      // 抢进 R——那正是上一版翻车的形状。
      final img = await synth(colored: const [
        (0.47, 0.47, 6, ui.Color.fromARGB(255, 148, 112, 97)),
        (0.53, 0.52, 6, ui.Color.fromARGB(255, 170, 124, 96)),
      ]);
      final field = await BlemishField.detect(image: img, face: face);
      expect(field, isNotNull);

      final pimple = field!.spots.where((s) =>
          s.channel == 0 &&
          (s.x - 0.47).abs() < 0.02 &&
          (s.y - 0.47).abs() < 0.02);
      expect(pimple, isNotEmpty, reason: '红痘没进祛痘通道');

      final spot = field.spots.where((s) =>
          s.channel == 1 &&
          (s.x - 0.53).abs() < 0.02 &&
          (s.y - 0.52).abs() < 0.02);
      expect(spot, isNotEmpty,
          reason: '褐色斑被判成了痘——G 通道空着，祛斑滑杆永远拖不动画面');
    });
  });

  testWidgets('没有脸就不检测', (tester) async {
    await tester.runAsync(() async {
      final img = await synth(dots: const [(0.5, 0.5, 6)]);
      expect(await BlemishField.detect(image: img, face: null), isNull);
    });
  });

  group('线状瑕疵（红血丝 / 双眼皮贴）', () {
    /// 线状的两类共用 A 通道，所以「找没找到」只能按 channel 分。
    testWidgets('斜着走过半张脸的一条红血丝能被找到', (tester) async {
      await tester.runAsync(() async {
        // 起点 (0.40,0.42)、终点 (0.58,0.56)：一条 45° 斜线，正是「按
        // 包围盒短边判细长」会漏掉的那种形状。
        final img = await synth(lines: const [
          (0.40, 0.42, 0.58, 0.56, 3, veinColor),
        ]);
        final field = await BlemishField.detect(image: img, face: face);
        expect(field, isNotNull);
        final veins = field!.spots.where((s) => s.channel == 3).toList();
        expect(veins, isNotEmpty, reason: '斜着的红血丝一条都没找到');

        // 撒点必须落在线上：中段 (0.49, 0.49) 附近要有点。
        final mid = veins.where((s) =>
            (s.x - 0.49).abs() < 0.05 && (s.y - 0.49).abs() < 0.05);
        expect(mid, isNotEmpty, reason: '找到的点不在血丝上');
        // 也不能散到半张脸外——撒点用的是连通域里的像素，跑出去就是
        // 「线的包围盒被当成了线」。
        for (final s in veins) {
          expect(s.x, inInclusiveRange(0.34, 0.64), reason: '撒点跑到线外了');
          expect(s.y, inInclusiveRange(0.36, 0.62));
        }
      });
    });

    testWidgets('上眼皮一条亮胶带进 4 号通道，不进亮斑通道', (tester) async {
      await tester.runAsync(() async {
        // 位置必须是**上眼皮**：亮线通道后来被限制在两条眼皮窄带里
        // （见 blemish.dart 的 tapeBands）——胶带只长在那儿，整张脸去找
        // 只会把发丝缝隙和背景亮边收进来。fixture 左眼睑缘 y 0.385，
        // 眼睛 x 0.347–0.453。
        final img = await synth(lines: const [
          (0.36, 0.378, 0.44, 0.378, 3, tapeColor),
        ]);
        final field = await BlemishField.detect(image: img, face: face);
        expect(field, isNotNull);
        final tapes = field!.spots.where((s) => s.channel == 4).toList();
        expect(tapes, isNotEmpty, reason: '双眼皮贴没被识别成线状');
        // 同一条亮线**不能**同时出现在 B 通道（那是圆形亮斑 = 汗珠）。
        // 上一轮那条「长宽比 > 3.2 丢弃」本来就把它挡掉了，这里钉死
        // 这个行为：两个通道都收，等于同一条线被处理两遍。
        final shineOnLine = field.spots.where((s) =>
            s.channel == 2 &&
            (s.x - 0.40).abs() < 0.05 &&
            (s.y - 0.378).abs() < 0.04);
        expect(shineOnLine, isEmpty, reason: '同一条亮线被亮斑通道也收了');
        // 也不能被「红血丝」那一路收走。白色胶带的红度（1.02）低于皮肤
        // 本底（1.23），它自己的红度响应在线上是负的、在外圈是正的，
        // 没有绝对红度门控时会在胶带两侧撒出一圈假血丝。
        final veinOnLine = field.spots.where((s) =>
            s.channel == 3 &&
            (s.x - 0.40).abs() < 0.06 &&
            (s.y - 0.378).abs() < 0.04);
        expect(veinOnLine, isEmpty, reason: '白胶带在红血丝通道里撒了点');
      });
    });

    testWidgets('干净的皮肤上不许凭空标出线状瑕疵', (tester) async {
      await tester.runAsync(() async {
        final img = await synth();
        final field = await BlemishField.detect(image: img, face: face);
        expect(field, isNotNull);
        final lines = field!.spots.where((s) => s.isLine).toList();
        expect(lines, isEmpty,
            reason: '均匀肤色上标出了 ${lines.length} 个线状点，阈值太松');
      });
    });

    testWidgets('深色发丝不会被认成红血丝', (tester) async {
      await tester.runAsync(() async {
        // 一缕暗红棕的头发：形状与血丝一模一样（细、长、偏红），
        // 区别只在「暗」与「不是皮肤」。真机上漏掉这两道门控时，
        // 一条红血丝都没拖，鬓角先被抽成了一条绿线。
        final img = await synth(lines: const [
          (0.40, 0.42, 0.58, 0.56, 3, ui.Color.fromARGB(255, 72, 45, 40)),
        ]);
        final field = await BlemishField.detect(image: img, face: face);
        expect(field, isNotNull);
        final veins = field!.spots.where((s) => s.channel == 3).toList();
        expect(veins, isEmpty,
            reason: '发丝被当成红血丝：${veins.length} 个点');
      });
    });

    testWidgets('唇缘那条线不会被认成红血丝', (tester) async {
      await tester.runAsync(() async {
        // 唇色的 R/G（1.57–1.93）与血丝完全重叠，而唇缘本身就是一条
        // 细线。嘴部椭圆挖掉之后，这条线不该再进红血丝通道——
        // 否则第一下拖滑杆就把嘴唇的红抽干，出来是一张绿嘴唇。
        // fixture 的嘴在 (0.50, 0.535)，唇宽 0.10、唇高 0.03。
        final img = await synth(lines: const [
          (0.45, 0.515, 0.55, 0.515, 2, ui.Color.fromARGB(255, 214, 120, 118)),
        ]);
        final field = await BlemishField.detect(image: img, face: face);
        expect(field, isNotNull);
        final onLip = field!.spots.where((s) =>
            s.channel == 3 &&
            (s.x - 0.50).abs() < 0.06 &&
            (s.y - 0.515).abs() < 0.02);
        expect(onLip, isEmpty, reason: '唇缘被当成了红血丝');
      });
    });

    testWidgets('撒点密度受控：一条线不该产生几百个点', (tester) async {
      await tester.runAsync(() async {
        final img = await synth(lines: const [
          (0.40, 0.42, 0.58, 0.56, 3, veinColor),
        ]);
        final field = await BlemishField.detect(image: img, face: face);
        final veins = field!.spots.where((s) => s.channel == 3).toList();
        // 线长约 90 px，间距 5 px → 十几个点。给到 40 是上限：再多说明
        // 「间距控制」失效（BFS 顺序在拐角来回跳时会堆成一坨）。
        expect(veins.length, lessThan(40),
            reason: '一条线撒了 ${veins.length} 个点');
        expect(veins.length, greaterThan(4), reason: '点太稀，纹理上会断成虚线');
      });
    });

    testWidgets('睫毛不会被认成红血丝（而同样是这条线，挪到脸颊就找得到）',
        (tester) async {
      await tester.runAsync(() async {
        // 睫毛是「细长 + 偏红 + 成缕」的，形状与血丝一模一样；浅棕色的
        // 睫毛连亮度都过关（luma 0.57，比 0.34 的门限高得多），所以
        // **只能靠把眼睛整块挖掉**来挡。第一版只靠亮度兜，真机上 97 档
        // 整片睫毛变成绿色——绿睫毛比不做还糟。
        //
        // 这条线特意取「除了位置没有任何理由被排除」的颜色：R/G 1.55、
        // 亮度 0.57、饱和度 0.40，三条肤色判据全过。
        const lash = ui.Color.fromARGB(255, 196, 126, 118);
        // fixture：左眼睑缘在 y 0.385–0.415，x 0.352–0.448。
        final onEye = await synth(lines: const [
          (0.35, 0.378, 0.45, 0.378, 3, lash),
        ]);
        final f1 = await BlemishField.detect(image: onEye, face: face);
        expect(f1, isNotNull);
        final lashHits = f1!.spots.where((s) =>
            s.isLine && (s.y - 0.378).abs() < 0.03 && (s.x - 0.4).abs() < 0.08);
        expect(lashHits, isEmpty,
            reason: '睫毛被当成了红血丝：${lashHits.length} 个点');

        // 反向验证：同一条线、同一个颜色，挪到脸颊上必须找得到。
        // 没有这一半，“挖掉整个画面”也能让上面那条断言通过。
        final onCheek = await synth(lines: const [
          (0.36, 0.47, 0.45, 0.47, 3, lash),
        ]);
        final f2 = await BlemishField.detect(image: onCheek, face: face);
        final cheekHits = f2!.spots.where((s) =>
            s.isLine && (s.y - 0.47).abs() < 0.03 && (s.x - 0.40).abs() < 0.08);
        expect(cheekHits, isNotEmpty,
            reason: '同一个颜色挪到脸颊上就找不到了，说明挖得过多');
      });
    });

    testWidgets('深色线旁边的亮晕不算胶带（判据是「比周围更没彩」）', (tester) async {
      await tester.runAsync(() async {
        // 任何深色细线（眉毛、睫毛、发丝）在这种检测里都会在**边缘**留下
        // 一圈「亮晕」：那是纯皮肤，只是邻域被线拉暗了。绝对饱和度门限
        // 挡不住它——亮晕的饱和度就是皮肤本身的 0.30，怎么写都在界内。
        // 真机上一放宽绝对门限，眉毛边上的亮脊立刻被当成胶带。
        //
        // 可靠的是相对判据：半透明胶带把下层肤色往白里推，比紧挨着的皮肤
        // 更没彩（实测比值 0.72）；而毛发的亮晕比值就是 1.0。
        //
        // 这条线放在**眼皮带上但不落在眉毛椭圆里**（y 0.372，eyelid 顶线
        // 0.385 之上），且颜色与肤色同饱和度（ratio 1.0）——除了「更没彩」
        // 这一道，别的门控都拦不住它。
        final img = await synth(lines: const [
          (0.34, 0.372, 0.46, 0.372, 6, ui.Color.fromARGB(255, 150, 120, 105)),
        ]);
        final field = await BlemishField.detect(image: img, face: face);
        expect(field, isNotNull);
        final tapeHits = field!.spots
            .where((s) => s.channel == 4 && (s.y - 0.372).abs() < 0.030);
        expect(tapeHits, isEmpty,
            reason: '深色线的亮晕被当成了胶带：${tapeHits.length} 个点');

        // 反向验证：同一条位置、同样粗细，换成**更没彩的亮**线必须找得到。
        // 没有这一半，「什么都不撒」也能让上面那条通过。
        final img2 = await synth(lines: const [
          (0.34, 0.372, 0.46, 0.372, 6, tapeColor),
        ]);
        final f2 = await BlemishField.detect(image: img2, face: face);
        final hit2 = f2!.spots
            .where((s) => s.channel == 4 && (s.y - 0.372).abs() < 0.030);
        expect(hit2, isNotEmpty, reason: '上眼皮一条亮胶带都没找到，检测瞎了');
      });
    });

    testWidgets('睫毛线上那道湿反光不算胶带（胶带贴在眼皮上，不在睫毛上）',
        (tester) async {
      await tester.runAsync(() async {
        // eyelid 顶线（fixture 的 lidTop）在 y 0.385，睫毛线就压在这条线上。
        // 那里的湿反光比胶带**更亮**（实测胶带响应峰值 0.19、睫毛线 0.41），
        // 两者在得分图上上下相连，会连成一块 30 px 厚的团——厚度判据
        // 「必须是细长条」于是把整团（包括胶带）一起丢掉，真机上拖到 100
        // 只把睫毛线压暗两小块、胶带一根没动。
        //
        // 所以亮线窄带在纵向上是**不对称**的：只取顶线以上。这条用例
        // 把「顶线以下」钉死，防止有人把它改回对称椭圆。
        final img = await synth(lines: const [
          (0.34, 0.410, 0.46, 0.410, 5, tapeColor),
        ]);
        final field = await BlemishField.detect(image: img, face: face);
        expect(field, isNotNull);
        final hits = field!.spots
            .where((s) => s.channel == 4 && (s.y - 0.410).abs() < 0.025);
        expect(hits, isEmpty,
            reason: '睫毛线以下的亮线被当成双眼皮贴：${hits.length} 个点。'
                '窄带改回对称椭圆就会这样——它会把胶带一起拖进「太厚」而整块丢掉');
      });
    });

    testWidgets('眉毛也不会被认成红血丝', (tester) async {
      await tester.runAsync(() async {
        // 眉丝比睫毛更粗更长，同样偏棕红。fixture 的眉毛在 y 0.36，
        // 从眉头 0.45 到眉尾 0.31。
        final img = await synth(lines: const [
          (0.32, 0.360, 0.44, 0.360, 4, ui.Color.fromARGB(255, 196, 126, 118)),
        ]);
        final field = await BlemishField.detect(image: img, face: face);
        expect(field, isNotNull);
        final hits = field!.spots.where((s) =>
            s.isLine && (s.y - 0.360).abs() < 0.03 && (s.x - 0.38).abs() < 0.09);
        expect(hits, isEmpty, reason: '眉毛被当成了红血丝：${hits.length} 个点');
      });
    });
    testWidgets('语义掩码说「头发」的地方一个线状点都不撒', (tester) async {
      await tester.runAsync(() async {
        // 头发和血丝在颜色上是分不开的（都是细长、偏红、亮度同档），
        // 唯一能分开它们的是语义分割。这条钉住「掩码优先于颜色」：
        // 同一张图、同一条红线，掩码说是头发就一个点都不许撒。
        const lash = ui.Color.fromARGB(255, 196, 126, 118);
        final img = await synth(lines: const [
          (0.36, 0.47, 0.45, 0.47, 3, lash),
        ]);
        final hair = Uint8List(SegMask.size * SegMask.size)..fillRange(
            0, SegMask.size * SegMask.size, 1); // 1 = 头发
        final onHair =
            await BlemishField.detect(image: img, face: face, segGrid: hair);
        expect(onHair, isNotNull);
        expect(onHair!.spots.where((s) => s.isLine), isEmpty,
            reason: '掩码说是头发，还是在上面撒了线状点');

        final skin = Uint8List(SegMask.size * SegMask.size)..fillRange(
            0, SegMask.size * SegMask.size, 3); // 3 = 面部皮肤
        final onSkin =
            await BlemishField.detect(image: img, face: face, segGrid: skin);
        expect(onSkin!.spots.where((s) => s.isLine), isNotEmpty,
            reason: '掩码说是皮肤反而一个都找不到——门控写反了');
      });
    });
  });

  group('序列化', () {
    test('往返之后位置 / 半径 / 强度 / 类别都不变', () {
      const spots = [
        BlemishSpot(x: 0.25, y: 0.75, radius: 4, strength: 0.8, channel: 0),
        BlemishSpot(x: 0.5, y: 0.5, radius: 12, strength: 0.4, channel: 1),
        BlemishSpot(x: 0.9, y: 0.1, radius: 2, strength: 0.95, channel: 2),
      ];
      final back = BlemishField.decode(BlemishField.encode(spots));
      expect(back.length, 3);
      for (var i = 0; i < 3; i++) {
        expect((back[i].x - spots[i].x).abs(), lessThan(0.005));
        expect((back[i].y - spots[i].y).abs(), lessThan(0.005));
        expect(back[i].radius, spots[i].radius);
        expect((back[i].strength - spots[i].strength).abs(), lessThan(0.01));
        expect(back[i].channel, spots[i].channel);
      }
    });

    test('线状的两类（3 / 4）也能存住', () {
      // 6 字节里的「类别」字段原来只允许 0..2，扩到 3 / 4 之后必须确认
      // 编码没有被 clamp 回去——被回去的表现是「重开编辑页，祛红血丝
      // 变成了祛痘」：数值还在，作用对象错了。
      const spots = [
        BlemishSpot(x: 0.3, y: 0.4, radius: 3, strength: 0.7, channel: 3),
        BlemishSpot(x: 0.6, y: 0.5, radius: 3, strength: 0.6, channel: 4),
      ];
      final back = BlemishField.decode(BlemishField.encode(spots));
      expect(back.length, 2);
      expect(back[0].channel, 3);
      expect(back[1].channel, 4);
      expect(back[0].isLine, isTrue);
      expect(back[1].isLine, isTrue);
    });

    test('空列表编码成空串，解码回来还是空', () {      expect(BlemishField.encode(const []), '');
      expect(BlemishField.decode(''), isEmpty);
      expect(BlemishField.decode(null), isEmpty);
    });

    test('坏数据不会抛异常，只交出空列表', () {
      // 一条坏记录只该让「祛痘」失效，不该让整张照片打不开。
      expect(BlemishField.decode('这不是base64'), isEmpty);
      expect(BlemishField.decode('AAAA'), isEmpty);
    });

    test('编码后足够小：60 个斑点不到 1 KB', () {
      final spots = [
        for (var i = 0; i < 60; i++)
          BlemishSpot(
            x: 0.3 + i * 0.005,
            y: 0.4 + i * 0.004,
            radius: 3.0 + (i % 7),
            strength: 0.7,
            channel: i % 3,
          ),
      ];
      final code = BlemishField.encode(spots);
      expect(code.length, lessThan(1024),
          reason: '一张人像的 sidecar 不该因为祛痘膨胀 ${code.length} 字节');
      expect(BlemishField.decode(code).length, 60);
    });
  });

  testWidgets('纹理按斑点列表重建：位置对得上、类别分开', (tester) async {
    await tester.runAsync(() async {
      const spots = [
        BlemishSpot(x: 0.25, y: 0.25, radius: 12, strength: 1.0, channel: 0),
        BlemishSpot(x: 0.75, y: 0.75, radius: 12, strength: 1.0, channel: 2),
      ];
      final tex = await BlemishField.textureOf(spots);
      expect(tex.width, BlemishField.texSize);
      final data = await tex.toByteData(format: ui.ImageByteFormat.rawRgba);
      final px = data!.buffer.asUint8List();
      final n = BlemishField.texSize;
      int at(int x, int y, int c) => px[(y * n + x) * 4 + c];
      // 第一个斑在 (0.25,0.25) 的 R 通道上，第二个在 (0.75,0.75) 的 B。
      expect(at((n * 0.25).round(), (n * 0.25).round(), 0),
          greaterThan(200));
      expect(at((n * 0.75).round(), (n * 0.75).round(), 2),
          greaterThan(200));
      // 交叉位置必须是干净的：这条守住「通道写串」。
      expect(at((n * 0.25).round(), (n * 0.25).round(), 2), lessThan(40));
      expect(at((n * 0.75).round(), (n * 0.75).round(), 0), lessThan(40));
    });
  });

  testWidgets('线状点写进 A 通道，且不污染 R/G/B', (tester) async {
    await tester.runAsync(() async {
      // A 通道原来是写死 255 的（只当占位）。改成像数据通道之后，最怕
      // 的是「预乘」：图上 a=0 的地方 RGB 会被乘成 0，整张祛痘图失效。
      // 这一条同时钉住两件事：A 有内容，RGB 在别处仍然是干净的 0。
      const spots = [
        BlemishSpot(x: 0.30, y: 0.70, radius: 4, strength: 0.9, channel: 3),
      ];
      final tex = await BlemishField.textureOf(spots);
      final data = await tex.toByteData(format: ui.ImageByteFormat.rawRgba);
      final px = data!.buffer.asUint8List();
      final n = BlemishField.texSize;
      int at(int x, int y, int c) => px[(y * n + x) * 4 + c];
      final cx = (n * 0.30).round(), cy = (n * 0.70).round();
      // 红血丝占 A 的**下半区**（0–0.49），所以 0.9 的强度落在 112 上下。
      expect(at(cx, cy, 3), greaterThan(80), reason: 'A 通道没写进去');
      expect(at(cx, cy, 3), lessThan(130),
          reason: '红血丝写进了 A 的上半区——会和双眼皮贴串台');
      expect(at(cx, cy, 0), lessThan(40), reason: '线状点漏进了祛痘通道');
      expect(at(cx, cy, 1), lessThan(40));
      expect(at(cx, cy, 2), lessThan(40));
      // 远离斑点的地方四个通道都该是 0（没有预乘、也没有残留）。
      expect(at((n * 0.75).round(), (n * 0.20).round(), 3), lessThan(8));
      expect(at((n * 0.75).round(), (n * 0.20).round(), 0), lessThan(8));
    });
  });

  testWidgets('两类线状各占 A 的一个半区，滑杆不会互相串台', (tester) async {
    await tester.runAsync(() async {
      // 两类共用一个通道时，「祛双眼皮贴」会把红血丝的点也按胶带处理。
      // 真机实测：只在两只上眼皮贴了胶带的照片上把「祛双眼皮贴」拖到
      // 100，胶带本身一个像素没变，脸颊与眼角的 13 块亮斑却被压暗了
      // ——那 13 块正是红血丝通道撒出来的点。
      const spots = [
        BlemishSpot(x: 0.25, y: 0.30, radius: 4, strength: 1.0, channel: 3),
        BlemishSpot(x: 0.75, y: 0.30, radius: 4, strength: 1.0, channel: 4),
      ];
      final tex = await BlemishField.textureOf(spots);
      final data = await tex.toByteData(format: ui.ImageByteFormat.rawRgba);
      final px = data!.buffer.asUint8List();
      final n = BlemishField.texSize;
      int a(int x, int y) => px[(y * n + x) * 4 + 3];
      final veinA = a((n * 0.25).round(), (n * 0.30).round());
      final tapeA = a((n * 0.75).round(), (n * 0.30).round());
      // 满强度的血丝 ≤ 0.49（第 125 级），满强度的胶带 ≥ 0.51（第 130 级）。
      expect(veinA, lessThanOrEqualTo(126),
          reason: '血丝跨过了 0.5 分界，会被当成胶带处理');
      expect(tapeA, greaterThanOrEqualTo(130),
          reason: '胶带落在 0.5 以下，会被当成血丝处理（削红）');
      expect(veinA, greaterThan(100), reason: '满强度血丝没写满下半区');
    });
  });
}
