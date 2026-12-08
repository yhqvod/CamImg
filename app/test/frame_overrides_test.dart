import 'dart:io';

import 'package:camimg/frame/frame_export.dart';
import 'package:camimg/frame/frame_presets.dart';
import 'package:camimg/frame/frame_store.dart';
import 'package:camimg/frame/frame_template.dart';
import 'package:camimg/models/export_options.dart';
import 'package:flutter_test/flutter_test.dart';

/// 第六十一轮：批量里面逐张换模板 + 参数预设。
///
/// 两件事都「看起来简单、写错很难发现」：模板 id 的取值优先级错了只是导出的
/// 图风格不对；预设的覆盖规则错了会一口气攒出五条同名记录。
void main() {
  group('逐张模板的取值', () {
    test('没设过的照片走整批那个', () {
      const o = ExportOptions(frameTemplateId: 'ticket');
      expect(FrameExport.templateIdFor(o, '/a.jpg'), 'ticket');
    });

    test('设过的照片用自己的，与整批无关', () {
      const o = ExportOptions(
        frameTemplateId: 'ticket',
        frameOverrides: {'/b.jpg': 'polaroid'},
      );
      expect(FrameExport.templateIdFor(o, '/b.jpg'), 'polaroid');
      expect(FrameExport.templateIdFor(o, '/a.jpg'), 'ticket');
    });

    test('空串当作没设，别把整批顶成无模板', () {
      const o = ExportOptions(
        frameTemplateId: 'ticket',
        frameOverrides: {'/b.jpg': ''},
      );
      expect(FrameExport.templateIdFor(o, '/b.jpg'), 'ticket');
    });

    test('给空路径时不查表（单张导出没传路径）', () {
      const o = ExportOptions(
        frameTemplateId: 'ticket',
        frameOverrides: {'': 'polaroid'},
      );
      expect(FrameExport.templateIdFor(o, ''), 'ticket');
    });

    test('copyWith 能换掉整张表', () {
      const o = ExportOptions(frameOverrides: {'/a.jpg': 'x'});
      expect(o.copyWith(frameOverrides: {}).frameOverrides, isEmpty);
      // 不传时保留原表：批量面板改格式不该把逐张设置抹掉。
      expect(o.copyWith(quality: 80).frameOverrides, {'/a.jpg': 'x'});
    });
  });

  group('FramePrefs 里的逐张记录', () {
    test('JSON 往返', () {
      const prefs = FramePrefs(
        templateId: 'ticket',
        overrides: {'/a.jpg': 'polaroid', '/b.jpg': kNoFrameId},
      );
      final back = FramePrefs.fromJson(prefs.toJson());
      expect(back.templateId, 'ticket');
      expect(back.overrides, {'/a.jpg': 'polaroid', '/b.jpg': kNoFrameId});
    });

    test('空表不写进 JSON，老版本读到的还是老样子', () {
      final json = const FramePrefs().toJson();
      expect(json.containsKey('overrides'), isFalse);
      expect(FramePrefs.fromJson(json).overrides, isEmpty);
    });

    test('脏数据跳过，不炸整份偏好', () {
      final back = FramePrefs.fromJson({
        'templateId': 'ticket',
        'overrides': {'/a.jpg': 'polaroid', '': 'x', '/c.jpg': 3},
      });
      expect(back.overrides, {'/a.jpg': 'polaroid'});
    });

    test('mergeOverrides 是合并不是替换，空串表示删除', () {
      const prefs = FramePrefs(overrides: {'/a.jpg': 'polaroid', '/b.jpg': 'x'});
      final merged = prefs.mergeOverrides({'/b.jpg': '', '/c.jpg': 'y'});
      expect(merged, {'/a.jpg': 'polaroid', '/c.jpg': 'y'});
    });

    test('超过上限时丢最早的', () {
      const prefs = FramePrefs();
      final patch = {
        for (var i = 0; i < FramePrefs.maxOverrides + 5; i++) '/p$i.jpg': 't',
      };
      final merged = prefs.mergeOverrides(patch);
      expect(merged.length, FramePrefs.maxOverrides);
      expect(merged.containsKey('/p0.jpg'), isFalse);
      expect(merged.containsKey('/p${FramePrefs.maxOverrides + 4}.jpg'), isTrue);
    });
  });

  group('参数预设存储', () {
    late Directory root;

    setUp(() async {
      root = await Directory.systemTemp.createTemp('camimg_presets');
      FramePresetStore.debugRootOverride = () async => root.path;
    });

    tearDown(() async {
      FramePresetStore.debugRootOverride = null;
      if (await root.exists()) await root.delete(recursive: true);
    });

    test('存下来能读回来，参数一条不丢', () async {
      final preset = await FramePresetStore.instance.create(
        name: '票根·下宽',
        templateId: 'ticket',
        adjust: const FrameAdjust(
          matteScale: 1.2,
          padBottom: 0.15,
          textScale: 0.9,
          hidden: ['date'],
        ),
        custom: '深圳',
      );
      expect(preset.name, '票根·下宽');

      final all = await FramePresetStore.instance.all();
      expect(all, hasLength(1));
      expect(all.single.templateId, 'ticket');
      expect(all.single.adjust.padBottom, closeTo(0.15, 1e-9));
      expect(all.single.adjust.textScale, closeTo(0.9, 1e-9));
      expect(all.single.adjust.hidden, ['date']);
      expect(all.single.custom, '深圳');
    });

    test('同名覆盖而不是攒两条，位置和 id 不变', () async {
      final first = await FramePresetStore.instance.create(
        name: '常用',
        templateId: 'ticket',
        adjust: FrameAdjust.none,
      );
      await FramePresetStore.instance.create(
        name: '常用',
        templateId: 'polaroid',
        adjust: const FrameAdjust(matteScale: 1.4),
      );
      final all = await FramePresetStore.instance.all();
      expect(all, hasLength(1));
      expect(all.single.id, first.id);
      expect(all.single.templateId, 'polaroid');
      expect(all.single.adjust.matteScale, closeTo(1.4, 1e-9));
    });

    test('名字为空给个兜底名，不是空胶囊', () async {
      final p = await FramePresetStore.instance.create(
        name: '   ',
        templateId: 'ticket',
        adjust: FrameAdjust.none,
      );
      expect(p.name, '未命名预设');
    });

    test('删除之后读不到', () async {
      final p = await FramePresetStore.instance.create(
        name: '临时',
        templateId: 'ticket',
        adjust: FrameAdjust.none,
      );
      await FramePresetStore.instance.remove(p.id);
      expect(await FramePresetStore.instance.all(), isEmpty);
    });

    test('落盘的是文件不是内存：新实例也能读到', () async {
      await FramePresetStore.instance.create(
        name: '落盘',
        templateId: 'ticket',
        adjust: FrameAdjust.none,
      );
      final file = File('${root.path}/frame_presets.json');
      expect(file.existsSync(), isTrue);
      final text = file.readAsStringSync();
      expect(text.contains('落盘'), isTrue);
    });
  });
}
