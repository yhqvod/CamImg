import 'package:flutter_test/flutter_test.dart';

import 'package:camimg/models/export_options.dart';
import 'package:camimg/services/export_meta_store.dart';
import 'package:camimg/services/lut_gc.dart';

void main() {
  group('导出元数据（作者 / 版权）', () {
    test('JSON 往返', () {
      const meta = ExportMeta(author: 'Evan Yang', copyright: '© 2026 Evan Yang');
      final back = ExportMeta.fromJson(meta.toJson());
      expect(back.author, 'Evan Yang');
      expect(back.copyright, '© 2026 Evan Yang');
    });

    test('旧文件缺字段 / 内容不是 Map 时读成空，不炸', () {
      expect(ExportMeta.fromJson(<String, dynamic>{}).author, '');
      expect(ExportMeta.fromJson(null).copyright, '');
      expect(ExportMeta.fromJson('坏了').isEmpty, isTrue);
    });

    test('isEmpty 只看去空白后是否有内容', () {
      expect(const ExportMeta().isEmpty, isTrue);
      expect(const ExportMeta(author: '  ').isEmpty, isTrue);
      expect(const ExportMeta(copyright: '© 2026').isEmpty, isFalse);
    });

    test('ExportOptions 把空串当「不写」，非空串 trim 后写', () {
      const empty = ExportOptions();
      expect(empty.authorOrNull, isNull);
      expect(empty.copyrightOrNull, isNull);

      const filled = ExportOptions(author: '  Evan  ', copyright: ' © 2026 ');
      expect(filled.authorOrNull, 'Evan');
      expect(filled.copyrightOrNull, '© 2026');
    });

    test('作者版权不改变导出格式相关行为', () {
      const o = ExportOptions(format: 'png', author: 'A');
      // PNG 仍旧不写 EXIF，作者也就无从写入——面板里会禁用输入框。
      expect(o.writesExif, isFalse);
      expect(o.authorOrNull, 'A');
    });
  });

  group('LUT 仓库用量', () {
    test('fraction 夹在 0..1，超限能被识别', () {
      const ok = LutUsage(
        count: 1,
        bytes: 48 * 1024 * 1024,
        maxBytes: 96 * 1024 * 1024,
        orphanCount: 0,
        orphanBytes: 0,
      );
      expect(ok.fraction, closeTo(0.5, 1e-9));
      expect(ok.overLimit, isFalse);
      expect(ok.hasOrphans, isFalse);

      const over = LutUsage(
        count: 99,
        bytes: 200 * 1024 * 1024,
        maxBytes: 96 * 1024 * 1024,
        orphanCount: 3,
        orphanBytes: 4096,
      );
      expect(over.fraction, 1.0);
      expect(over.overLimit, isTrue);
      expect(over.hasOrphans, isTrue);
    });

    test('体积文案按单位切换', () {
      expect(formatBytes(0), '0 B');
      expect(formatBytes(900), '900 B');
      expect(formatBytes(1024), '1 KB');
      expect(formatBytes(1536), '2 KB');
      expect(formatBytes(3 * 1024 * 1024), '3.0 MB');
      expect(formatBytes(2 * 1024 * 1024 * 1024), '2.0 GB');
    });
  });
}
