import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camimg/frame/frame_results.dart';
import 'package:flutter_test/flutter_test.dart';

/// 相框成品集：只验证「记录与预览图是否真的落盘、删得干净、超限会裁」。
///
/// 不碰系统相册——相册是原生 MediaStore 的事，这一层只负责应用内的索引。
void main() {
  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('camimg_results');
    FrameResultStore.debugRootOverride = () async => root.path;
    FrameResultStore.instance.resetCache();
  });

  tearDown(() async {
    FrameResultStore.debugRootOverride = null;
    FrameResultStore.instance.resetCache();
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<FrameResultRecord> addOne({String name = 'DSC0001'}) =>
      FrameResultStore.instance.add(
        // 预览图字节在存储层是黑盒，不解码，只验文件是否被写下去。
        previewPng: Uint8List.fromList([1, 2, 3]),
        sourceName: name,
        templateName: '票根',
        galleryName: '${name}_frame.jpg',
        width: 1200,
        height: 900,
        bytes: 0,
      );

  test('存一条：索引与预览都落盘，列表按时间倒序', () async {
    final a = await addOne(name: 'A');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final b = await addOne(name: 'B');

    final list = await FrameResultStore.instance.all();
    expect(list.map((r) => r.sourceName), ['B', 'A']);

    final index = File('${root.path}/frame_results.json');
    expect(await index.exists(), isTrue);
    final json = jsonDecode(await index.readAsString()) as Map;
    expect((json['items'] as List).length, 2);

    for (final r in [a, b]) {
      final path = await FrameResultStore.instance.previewPath(r);
      expect(File(path).existsSync(), isTrue, reason: '缺预览图 ${r.id}');
    }
  });

  test('删一条：记录和预览一起清掉，另一条不动', () async {
    final a = await addOne(name: 'A');
    await Future<void>.delayed(const Duration(milliseconds: 5));
    final b = await addOne(name: 'B');

    await FrameResultStore.instance.remove(a.id);

    final list = await FrameResultStore.instance.all();
    expect(list.length, 1);
    expect(list.first.id, b.id);
    expect(File(await FrameResultStore.instance.previewPath(a)).existsSync(),
        isFalse);
    expect(File(await FrameResultStore.instance.previewPath(b)).existsSync(),
        isTrue);
  });

  test('超过上限自动丢最老的一条', () async {
    final limit = FrameResultStore.maxRecords;
    for (var i = 0; i <= limit; i++) {
      await FrameResultStore.instance.add(
        previewPng: Uint8List.fromList([i]),
        sourceName: 'S$i',
        templateName: '票根',
        galleryName: 'g$i.jpg',
        width: 1,
        height: 1,
        bytes: 0,
      );
    }
    final list = await FrameResultStore.instance.all();
    expect(list.length, limit);
    expect(list.any((r) => r.sourceName == 'S0'), isFalse,
        reason: '最老的一条应该被裁掉');
  });

  test('索引文件坏了不至于让整页打不开', () async {
    await File('${root.path}/frame_results.json').writeAsString('{ not json');
    expect(await FrameResultStore.instance.all(), isEmpty);
  });
}
