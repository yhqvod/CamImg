import 'dart:convert';
import 'dart:io';

import 'package:camimg/frame/frame_template.dart';
import 'package:camimg/frame/frame_undo.dart';
import 'package:flutter_test/flutter_test.dart';

/// 第六十三轮：撤销栈跨会话。
///
/// 这件事的风险全在「恢复时拿到的是别人的历史」：同名同结构的一批照片、删
/// 掉一半的照片、模板被删掉的逐张设置。任何一条没过滤，用户按撤销就会看到
/// 版式莫名其妙跳一下，而代码里一点错都不会报。
void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('camimg_undo_');
    FrameUndoStore.debugRootOverride = () async => root.path;
    final file = File('${root.path}/frame_undo.json');
    if (await file.exists()) await file.delete();
  });

  tearDown(() async {
    FrameUndoStore.debugRootOverride = null;
    if (await root.exists()) await root.delete(recursive: true);
  });

  FrameUndoEntry entry({
    String globalId = 'ticket',
    String custom = '',
    int photoIndex = 0,
    bool batchView = true,
    Map<String, String> overrides = const {},
    double matteScale = 1,
  }) =>
      FrameUndoEntry(
        globalId: globalId,
        selectedId: globalId,
        adjust: FrameAdjust(matteScale: matteScale),
        custom: custom,
        overrides: overrides,
        batchView: batchView,
        photoIndex: photoIndex,
      );

  group('批次签名', () {
    test('同一批照片给同一个签名', () {
      final a = frameBatchSignature(['/1.jpg', '/2.jpg']);
      final b = frameBatchSignature(['/1.jpg', '/2.jpg']);
      expect(a, b);
      expect(a, startsWith('2-'));
    });

    test('顺序不同算不同批次（photoIndex 会对不上）', () {
      expect(
        frameBatchSignature(['/1.jpg', '/2.jpg']),
        isNot(frameBatchSignature(['/2.jpg', '/1.jpg'])),
      );
    });

    test('拼接歧义不会撞车', () {
      // 不加分隔符时 "ab"+"c" 与 "a"+"bc" 会被算成同一串。
      expect(
        frameBatchSignature(['ab', 'c']),
        isNot(frameBatchSignature(['a', 'bc'])),
      );
    });

    test('张数相同但内容不同也不会撞车', () {
      expect(
        frameBatchSignature(['/1.jpg', '/2.jpg']),
        isNot(frameBatchSignature(['/1.jpg', '/3.jpg'])),
      );
    });

    test('空批次有稳定签名', () {
      expect(frameBatchSignature(const []), '0-811c9dc5');
    });
  });

  group('落盘与读回', () {
    test('存进去什么读出来什么', () async {
      final sig = frameBatchSignature(['/1.jpg', '/2.jpg']);
      await FrameUndoStore.instance.save(sig, [
        entry(globalId: 'a', custom: 'SONY'),
        entry(globalId: 'b', matteScale: 1.12),
      ]);
      final back = await FrameUndoStore.instance.load(sig);
      expect(back, hasLength(2));
      expect(back[0].globalId, 'a');
      expect(back[0].custom, 'SONY');
      expect(back[1].globalId, 'b');
      expect(back[1].adjust.matteScale, closeTo(1.12, 1e-9));
    });

    test('逐张设置原样回来', () async {
      final sig = frameBatchSignature(['/1.jpg', '/2.jpg']);
      await FrameUndoStore.instance.save(sig, [
        entry(overrides: {'/2.jpg': 'polaroid'}, batchView: false, photoIndex: 1),
      ]);
      final back = await FrameUndoStore.instance.load(sig);
      expect(back.single.overrides['/2.jpg'], 'polaroid');
      expect(back.single.batchView, isFalse);
      expect(back.single.photoIndex, 1);
    });

    test('别批的栈不串味', () async {
      final a = frameBatchSignature(['/1.jpg']);
      final b = frameBatchSignature(['/9.jpg']);
      await FrameUndoStore.instance.save(a, [entry(globalId: 'mine')]);
      await FrameUndoStore.instance.save(b, [entry(globalId: 'other')]);
      expect((await FrameUndoStore.instance.load(a)).single.globalId, 'mine');
      expect((await FrameUndoStore.instance.load(b)).single.globalId, 'other');
    });

    test('整批覆盖写：后一次不会留着前一次的步数', () async {
      final sig = frameBatchSignature(['/1.jpg']);
      await FrameUndoStore.instance.save(sig, [
        entry(globalId: 'a'),
        entry(globalId: 'b'),
        entry(globalId: 'c'),
      ]);
      await FrameUndoStore.instance.save(sig, [entry(globalId: 'a')]);
      expect(await FrameUndoStore.instance.load(sig), hasLength(1));
    });

    test('撤销掉最后一步后，文件里也要少一条', () async {
      final sig = frameBatchSignature(['/1.jpg']);
      await FrameUndoStore.instance.save(sig, [entry(), entry()]);
      await FrameUndoStore.instance.save(sig, [entry()]);
      expect(await FrameUndoStore.instance.load(sig), hasLength(1));
    });

    test('超过每批上限只留最近的', () async {
      final sig = frameBatchSignature(['/1.jpg']);
      await FrameUndoStore.instance.save(sig, [
        for (var i = 0; i < 30; i++) entry(custom: 'n$i'),
      ]);
      final back = await FrameUndoStore.instance.load(sig);
      expect(back, hasLength(FrameUndoStore.maxPerBatch));
      // 留的是最近的那几条（栈顶在最后）。
      expect(back.last.custom, 'n29');
      expect(back.first.custom, 'n10');
    });

    test('批次太多时丢最久没动过的那批', () async {
      final sigs = <String>[];
      for (var i = 0; i < FrameUndoStore.maxBatches + 2; i++) {
        final sig = frameBatchSignature(['/$i.jpg']);
        sigs.add(sig);
        await FrameUndoStore.instance.save(sig, [entry(custom: 'b$i')]);
      }
      // 最早的两批被挤掉了。
      expect(await FrameUndoStore.instance.load(sigs[0]), isEmpty);
      expect(await FrameUndoStore.instance.load(sigs[1]), isEmpty);
      expect(
        await FrameUndoStore.instance.load(sigs.last),
        hasLength(1),
      );
    });

    test('空签名不写（调用方还没算出批次时不该落一坨垃圾）', () async {
      await FrameUndoStore.instance.save('', [entry()]);
      final file = File('${root.path}/frame_undo.json');
      expect(await file.exists(), isFalse);
    });

    test('文件坏了当作空栈，不影响使用', () async {
      final sig = frameBatchSignature(['/1.jpg']);
      await File('${root.path}/frame_undo.json')
          .writeAsString('{ 这不是 json');
      FrameUndoStore.debugRootOverride = () async => root.path; // 清缓存
      expect(await FrameUndoStore.instance.load(sig), isEmpty);
    });

    test('单条坏数据跳过，其余照读', () async {
      final sig = frameBatchSignature(['/1.jpg']);
      final good = entry(globalId: 'ok').copyWith(batch: sig).toJson();
      await File('${root.path}/frame_undo.json').writeAsString(jsonEncode({
        'version': 1,
        'entries': ['不是对象', good, 42],
      }));
      FrameUndoStore.debugRootOverride = () async => root.path;
      final back = await FrameUndoStore.instance.load(sig);
      expect(back, hasLength(1));
      expect(back.single.globalId, 'ok');
    });

    test('清空之后读回是空的', () async {
      final sig = frameBatchSignature(['/1.jpg']);
      await FrameUndoStore.instance.save(sig, [entry()]);
      await FrameUndoStore.instance.clear();
      expect(await FrameUndoStore.instance.load(sig), isEmpty);
    });
  });

  group('恢复时的过滤（页面侧逻辑的等价物）', () {
    test('认不出的模板 id 会被丢掉', () {
      const e = FrameUndoEntry(
        overrides: {'/1.jpg': 'deleted_tpl', '/2.jpg': 'kept'},
      );
      final ids = {'kept'};
      final mine = <String, String>{};
      e.overrides.forEach((path, id) {
        if (id == '__none__' || ids.contains(id)) mine[path] = id;
      });
      expect(mine.keys, ['/2.jpg']);
    });

    test('越界页码夹回合法区间', () {
      expect(5.clamp(0, 2), 2);
      expect((-1).clamp(0, 2), 0);
    });
  });
}
