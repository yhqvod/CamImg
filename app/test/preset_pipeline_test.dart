import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/adjustments.dart';
import 'package:camimg/adjust/curve.dart';
import 'package:camimg/adjust/edit_doc.dart';
import 'package:camimg/adjust/filter.dart';
import 'package:camimg/adjust/module_preview.dart';
import 'package:camimg/services/file_picker_service.dart';
import 'package:camimg/services/preset_import.dart';
import 'package:flutter_test/flutter_test.dart';

/// 「套用 XMP 预设后，八个面板要全部生效」的端到端链路测试。
///
/// 这条链路一共有五段，任何一段断掉，用户看到的现象都是
/// 「只有曲线和蒙版有变化」：
///
/// 1. 解析：XMP 的 crs:* 属性 → `Filter.adjustments`（36 项非默认）
/// 2. 持久化：`Filter.toJson` / `fromJson` 一个参数都不能丢
/// 3. 叠加：`previewAdjustments` = 手动值 + 预设增量 × 强度
/// 4. 渲染：`AdjustShader.configure` 按 `floatIndexOf` 逐项写 uniform
/// 5. 面板：`panelAdjustments` 与渲染读同一份有效值
///
/// 第 4 段没法在单测里跑 GPU，所以用「槽位唯一性 + 覆盖范围」兜住
/// ——槽位撞车会让整组参数被另一个参数覆盖，现象正是某几个面板没反应。
ParsedPreset _parsed() => PresetImporter.parse(PickedFile('KIRINOMA-1.xmp',
    Uint8List.fromList(utf8
        .encode(File('test/fixtures/kirinoma-1.xmp').readAsStringSync()))));

Filter _kirinoma() {
  final p = _parsed();
  return Filter(
    id: 'user_kirinoma',
    name: p.name,
    group: '导入',
    adjustments: p.doc.adjustments,
    masks: p.doc.masks,
    curves: p.doc.curves,
    fingerprint: p.fingerprint,
    adjustVersion: PresetImporter.adjustVersion,
    builtin: false,
  );
}

/// 模拟「在预设面板点了一下」：只改 filterId，手动值保持默认。
EditDoc _applied({double strength = 100}) =>
    EditDoc(filterId: 'user_kirinoma', strength: strength);

/// 编辑页点预设时做的事：filterId + 强度，曲线和蒙版整组写进文档。
EditDoc _appliedDoc(Filter f, {double strength = 100}) => EditDoc(
      filterId: f.id,
      strength: strength,
      curves: f.curves,
      masks: f.masks,
    );

/// 渲染链路真正送进着色器的值（`edit_page.dart` 的 `_effective`）。
Adjustments _rendered(EditDoc doc, Filter f) => previewAdjustments(doc, [f]);

void main() {
  group('八个面板全部生效（不是只有曲线和蒙版）', () {
    test('真实 XMP：每一组参数都有非默认值', () {
      final eff = _rendered(_applied(), _kirinoma());
      const panels = {
        '基本（光线）': AdjustGroup.light,
        '颜色（白平衡 / 颜色分级）': AdjustGroup.color,
        '混色器': AdjustGroup.mix,
        '效果': AdjustGroup.effects,
        '细节': AdjustGroup.detail,
        '校准': AdjustGroup.calibration,
      };
      panels.forEach((name, group) {
        final changed = AdjustSchema.of(group)
            .where((p) => (eff.get(p.key) - p.def).abs() > 1e-6)
            .toList();
        expect(changed, isNotEmpty,
            reason: '$name 一个参数都没变 —— 这正是「只有曲线和蒙版有变化」的症状');
      });

      // 曲线与蒙版不在参数表里，套用预设时直接写进文档。
      final parsed = _parsed();
      expect(parsed.doc.curves.isDefault, isFalse, reason: '曲线没解析出来');
      expect(parsed.doc.masks, isNotEmpty, reason: '蒙版没解析出来');
    });

    test('八个模块条都能亮起编辑点（面板判据与实际值一致）', () {
      final f = _kirinoma();
      // 曲线 / 蒙版是套用时写进文档的，判据要拿真实的套用结果来测。
      final doc = _appliedDoc(f);
      final eff = _rendered(doc, f);
      // 编辑页给每个模块画编辑点用的就是「该组是否有非默认值」。
      for (final group in AdjustGroup.values) {
        final hasEdit = AdjustSchema.of(group)
            .any((p) => (eff.get(p.key) - p.def).abs() > 0.0001);
        // 光学这份预设没调、美颜与身形是后加的分组（XMP 里没有这两个），
        // 其余都必须亮。
        if (group == AdjustGroup.optics ||
            group == AdjustGroup.beauty ||
            group == AdjustGroup.body) {
          continue;
        }
        expect(hasEdit, isTrue, reason: '分组 ${group.name} 的圆点不会亮');
      }
      expect(doc.curves.isDefault, isFalse);
      expect(doc.masks.isNotEmpty, isTrue);
    });

    test('强度 0 时八组全部回到默认（强度滑杆真的管用）', () {
      final f = _kirinoma();
      final eff = _rendered(_applied(strength: 0), f);
      for (final group in AdjustGroup.values) {
        for (final p in AdjustSchema.of(group)) {
          expect(eff.get(p.key), closeTo(p.def, 1e-9), reason: p.key);
        }
      }
    });
  });

  group('渲染值与面板值始终一致', () {
    test('套用后逐项相等', () {
      final f = _kirinoma();
      final doc = _applied();
      final rendered = _rendered(doc, f);
      final panel = panelAdjustments(doc, [f]);
      for (final p in AdjustSchema.params) {
        expect(rendered.get(p.key), closeTo(panel.get(p.key), 1e-9),
            reason: '${p.key} 面板与渲染不一致 —— 画面和滑杆会各说各话');
      }
    });

    test('拖过滑杆之后仍然相等（写入的是反算后的手动值）', () {
      final f = _kirinoma();
      final doc = _applied(strength: 70);
      var panel = panelAdjustments(doc, [f]);
      // 用户把曝光从预设值拖到 0.5、把校准红原色色相拖到 -20。
      panel = panel.withValue('exposure', 0.5).withValue('calRedHue', -20);
      final next = doc.copyWith(adjustments: panelManual(doc, [f], panel));
      final rendered = _rendered(next, f);
      expect(rendered.get('exposure'), closeTo(0.5, 1e-9));
      expect(rendered.get('calRedHue'), closeTo(-20, 1e-9));
      for (final p in AdjustSchema.params) {
        expect(rendered.get(p.key),
            closeTo(panelAdjustments(next, [f]).get(p.key), 1e-9),
            reason: p.key);
      }
    });
  });

  group('存盘不丢参数（重启后仍然八面板生效）', () {
    test('Filter JSON 往返后每个参数都不变', () {
      final f = _kirinoma();
      final back =
          Filter.fromJson(jsonDecode(jsonEncode(f.toJson())) as Map);
      for (final p in AdjustSchema.params) {
        expect(back.adjustments.get(p.key), closeTo(f.adjustments.get(p.key), 1e-9),
            reason: '${p.key} 存盘后丢了');
      }
      expect(back.curves.isDefault, f.curves.isDefault);
      expect(back.masks.length, f.masks.length);
    });

    test('从存盘记录重新套用，渲染结果与原始预设一致', () {
      final f = _kirinoma();
      final back = Filter.fromJson(jsonDecode(jsonEncode(f.toJson())) as Map);
      final a = _rendered(_applied(), f);
      final b = _rendered(EditDoc(filterId: back.id, strength: 100), back);
      for (final p in AdjustSchema.params) {
        expect(b.get(p.key), closeTo(a.get(p.key), 1e-9), reason: p.key);
      }
    });
  });

  group('uniform 槽位（着色器最后一段）', () {
    test('每个参数的槽位唯一，不会互相覆盖', () {
      final seen = <int, String>{};
      for (final p in AdjustSchema.params) {
        final slot = AdjustSchema.floatIndexOf(p.key);
        expect(slot, greaterThanOrEqualTo(2), reason: '${p.key} 槽位越界');
        expect(seen.containsKey(slot), isFalse,
            reason: '${p.key} 与 ${seen[slot]} 抢同一个槽位 $slot —— 一个会被另一个覆盖');
        seen[slot] = p.key;
      }
    });

    test('前 51 项落 2..52，尾段全部 ≥ 142，中间留给 LUT / 蒙版', () {
      for (var i = 0; i < AdjustSchema.params.length; i++) {
        final slot = AdjustSchema.floatIndexOf(AdjustSchema.params[i].key);
        if (i < 51) {
          expect(slot, 2 + i, reason: AdjustSchema.params[i].key);
        } else {
          expect(slot, greaterThanOrEqualTo(AdjustSchema.tailBase),
              reason: AdjustSchema.params[i].key);
        }
      }
    });
  });

  group('旧库条目能修好', () {
    test('「只有曲线和蒙版、参数全 0」的旧记录判为需要修复', () {
      final parsed = _parsed();
      final broken = Filter(
        id: 'user_old',
        name: parsed.name,
        group: '导入',
        adjustments: Adjustments.zero, // 早期版本根本没解析滑块
        masks: parsed.doc.masks,
        curves: parsed.doc.curves,
        builtin: false,
      );
      expect(PresetImporter.needsRepair(broken, parsed), isTrue);
    });

    test('参数完整的记录不会被反复重导入', () {
      final parsed = _parsed();
      final good = _kirinoma();
      expect(PresetImporter.needsRepair(good, parsed), isFalse);
    });

    test('旧版解析器留下的记录（无版本号）即使参数看着齐全也重解析', () {
      final parsed = _parsed();
      // 模拟旧版本写盘的条目：没有 adjustVersion 字段。
      final legacy = Filter.fromJson({
        'id': 'user_legacy',
        'name': parsed.name,
        'group': '导入',
        'adjustments': parsed.doc.adjustments.toJson(),
        'masks': [for (final m in parsed.doc.masks) m.toJson()],
        'curves': parsed.doc.curves.toJson(),
        'fingerprint': parsed.fingerprint,
      });
      expect(legacy.adjustVersion, 0);
      expect(PresetImporter.needsRepair(legacy, parsed), isTrue);
    });

    test('用户自己删掉少数参数不会被判成半成品（不覆盖用户改动）', () {
      final parsed = _parsed();
      // 只保留 80% 的参数：不属于「整组没进来」，不该触发修复。
      final partial = Adjustments.zero.withValues({
        for (final p in AdjustSchema.params
            .where((p) => (parsed.doc.adjustments.get(p.key) - p.def).abs() > 0.0001)
            .take(29))
          p.key: parsed.doc.adjustments.get(p.key),
      });
      final edited = Filter(
        id: 'user_edited',
        name: parsed.name,
        group: '导入',
        adjustments: partial,
        masks: parsed.doc.masks,
        curves: parsed.doc.curves,
        // 用户在新版本里改过的记录带版本号；版本判定不该再触发修复，
        // 覆盖率判定也不该（只缺了少数几项，属于用户自己的删改）。
        adjustVersion: PresetImporter.adjustVersion,
        builtin: false,
      );
      expect(PresetImporter.needsRepair(edited, parsed), isFalse);
    });
  });

  group('重置预设要把曲线和蒙版一起清掉', () {
    test('刚套完预设：判为有残留（曲线 + 蒙版）', () {
      final f = _kirinoma();
      final r = presetResidue(_appliedDoc(f), [f]);
      expect(r.curves, isTrue, reason: '曲线是套用时写进文档的，重置要清');
      expect(r.masks, isTrue, reason: '蒙版同理');
      expect(r.any, isTrue);
    });

    test('原图状态：没有残留', () {
      final f = _kirinoma();
      final r = presetResidue(EditDoc.zero, [f]);
      expect(r.any, isFalse);
    });

    test('用户改过曲线后不再判为残留，避免误删他的改动', () {
      final f = _kirinoma();
      final doc = _appliedDoc(f).copyWith(curves: CurveSet.linear);
      final r = presetResidue(doc, [f]);
      expect(r.curves, isFalse);
      // 蒙版没动过，仍然算残留。
      expect(r.masks, isTrue);
    });

    test('用户删掉蒙版后不再判为蒙版残留', () {
      final f = _kirinoma();
      final doc = _appliedDoc(f).copyWith(clearMask: true);
      expect(presetResidue(doc, [f]).masks, isFalse);
    });

    test('重置结果：预设、曲线、蒙版三段一起清干净', () {
      final f = _kirinoma();
      final reset = presetResetDoc(_appliedDoc(f), [f]);
      expect(reset.filterId, 'none');
      expect(reset.lutId, isNull);
      expect(reset.curves.isDefault, isTrue, reason: '曲线要回到线性');
      expect(reset.masks, isEmpty, reason: '蒙版要清空');
      // 参数叠加层也随之失效：再次算有效值就是原图。
      final eff = _rendered(reset, f);
      for (final p in AdjustSchema.params) {
        expect(eff.get(p.key), closeTo(p.def, 1e-9), reason: p.key);
      }
    });

    test('重置不动用户自己改过的曲线', () {
      final f = _kirinoma();
      final edited = _appliedDoc(f).copyWith(curves: CurveSet.linear);
      final reset = presetResetDoc(edited, [f]);
      expect(reset.filterId, 'none');
      // 曲线本来就是用户改成的线性，重置不应该「恢复」成预设曲线。
      expect(reset.curves.isDefault, isTrue);
      // 蒙版没动过，仍然按残留清掉。
      expect(reset.masks, isEmpty);
    });
  });

  group('关掉任一组，只抹掉该组（眼睛语义）', () {
    test('逐组关眼睛：本组归默认，其它组保留预设值', () {
      final f = _kirinoma();
      final doc = _applied();
      final modules = {
        EditModule.light: AdjustGroup.light,
        EditModule.color: AdjustGroup.color,
        EditModule.effects: AdjustGroup.effects,
        EditModule.detail: AdjustGroup.detail,
        EditModule.calibration: AdjustGroup.calibration,
      };
      modules.forEach((module, group) {
        final preview = previewDocWithout(doc, {module}, [f]);
        final eff = _rendered(preview, f);
        for (final p in AdjustSchema.of(group)) {
          expect((eff.get(p.key) - p.def).abs(), lessThan(1e-6),
              reason: '关掉 ${module.name} 后 ${p.key} 还留着预设贡献');
        }
        // 取一个不属于该组、且预设确实调过的参数，确认没被连带抹掉。
        final other = AdjustSchema.params.firstWhere(
          (p) =>
              p.group != group &&
              (f.adjustments.get(p.key) - p.def).abs() > 1e-6,
        );
        expect((eff.get(other.key) - other.def).abs(), greaterThan(1e-6),
            reason: '关掉 ${module.name} 把 ${other.key} 也抹了');
      });
    });
  });
}
