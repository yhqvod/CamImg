import 'dart:ui' as ui;

import 'package:camimg/adjust/adjustments.dart';
import 'package:camimg/adjust/crop.dart';
import 'package:camimg/adjust/curve.dart';
import 'package:camimg/adjust/edit_doc.dart';
import 'package:camimg/adjust/filter.dart';
import 'package:camimg/adjust/mask.dart';
import 'package:camimg/adjust/module_preview.dart';
import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/widgets/eye_toggle.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 面板眼睛按钮：点按是持久开关，长按是临时对比，且**只改预览文档**。
/// 这里同时钉住「哪些参数归哪个面板」的映射，免得以后新增参数时漏配。
void main() {
  EditDoc fullDoc() {
    final a = Adjustments.zero
        .withValue('exposure', 1.2) // light
        .withValue('contrast', 40) // light
        .withValue('temperature', 30) // color
        .withValue('gradeHueH', 200) // color
        .withValue('hslRedH', 25) // mix
        .withValue('texture', 45) // effects
        .withValue('sharpen', 60) // detail
        .withValue('chromatic', 70); // optics
    return EditDoc(
      adjustments: a,
      curves: CurveSet.linear.withChannel(
        0,
        const ToneCurve([
          ui.Offset(0, 0),
          ui.Offset(0.25, 0.34),
          ui.Offset(0.5, 0.62),
          ui.Offset(0.75, 0.84),
          ui.Offset(1, 1),
        ]),
      ),
      crop: const CropSpec(angle: 12),
      filterId: BuiltinFilters.all[1].id, // '标准'：对比度 +6
      strength: 80,
      lutId: 'cube-1',
      lutStrength: 60,
      masks: [Mask.linear()],
    );
  }

  group('长按临时反转', () {
    test('没有 peek 时就是点按留下的集合', () {
      final off = <EditModule>{EditModule.light};
      expect(effectiveHidden(off, null), same(off));
    });

    test('原本显示 → 按住临时隐藏，松手恢复', () {
      final off = <EditModule>{};
      expect(effectiveHidden(off, EditModule.light), {EditModule.light});
      expect(effectiveHidden(off, null), isEmpty);
    });

    test('原本已隐藏 → 按住临时显示，松手仍隐藏', () {
      final off = <EditModule>{EditModule.light};
      expect(effectiveHidden(off, EditModule.light), isEmpty);
      expect(effectiveHidden(off, null), {EditModule.light});
    });

    test('peek 不污染其它面板，也不改原集合', () {
      final off = <EditModule>{EditModule.color};
      final r = effectiveHidden(off, EditModule.light);
      expect(r, {EditModule.color, EditModule.light});
      expect(off, {EditModule.color});
    });
  });

  test('除历史记录外每个面板都有眼睛', () {
    for (final m in EditModule.values) {
      expect(hasEyeToggle(m), m != EditModule.history, reason: m.name);
    }
  });

  group('预览文档抹平规则', () {
    test('没有关掉的面板时原样返回同一个对象', () {
      final doc = fullDoc();
      expect(previewDocWithout(doc, const {}), same(doc));
    });

    test('纯函数：原始文档一字不改', () {
      final doc = fullDoc();
      final before = doc.toJson().toString();
      previewDocWithout(doc, {...EditModule.values});
      expect(doc.toJson().toString(), before);
      expect(doc.adjustments.get('exposure'), 1.2);
      expect(doc.masks, hasLength(1));
      expect(doc.lutId, 'cube-1');
    });

    test('光线只清光线组（连预设对光线的贡献一起抹掉）', () {
      // 套着「标准」预设（对比度 +6、强度 80%）时，只清手动值会让预设的
      // +4.8 留下来——眼睛按了没反应。现在连预设增量一起减：手动值 =
      // 默认 - 预设增量 × 强度，叠加后恰好归零。
      final p = previewDocWithout(fullDoc(), {EditModule.light});
      final eff = previewAdjustments(p, const []);
      expect(eff.get('exposure'), 0);
      expect(eff.get('contrast'), 0);
      // 其它组不受影响。
      expect(eff.get('temperature'), 30);
      expect(eff.get('texture'), 45);
    });

    test('颜色同时清白平衡、分级与混色', () {
      final p = previewDocWithout(fullDoc(), {EditModule.color});
      expect(p.adjustments.get('temperature'), 0);
      expect(p.adjustments.get('gradeHueH'), 0);
      expect(p.adjustments.get('hslRedH'), 0);
      expect(p.adjustments.get('exposure'), 1.2);
    });

    for (final entry in <(EditModule, String)>[
      (EditModule.effects, 'texture'),
      (EditModule.detail, 'sharpen'),
      (EditModule.optics, 'chromatic'),
    ]) {
      test('${entry.$1.name} 只清自己那组', () {
        final p = previewDocWithout(fullDoc(), {entry.$1});
        expect(p.adjustments.get(entry.$2), 0);
        expect(p.adjustments.get('exposure'), 1.2);
      });
    }

    test('预设清掉风格叠加与 3D LUT，但保留手动参数', () {
      final p = previewDocWithout(fullDoc(), {EditModule.presets});
      expect(p.filterId, 'none');
      expect(p.lutId, isNull);
      expect(p.strength, 100);
      expect(p.lutStrength, 100);
      expect(p.adjustments.get('exposure'), 1.2);
      expect(p.masks, hasLength(1));
    });

    test('曲线 / 蒙版 / 裁剪各自归零', () {
      final doc = fullDoc();
      expect(previewDocWithout(doc, {EditModule.curve}).curves.isDefault, isTrue);
      expect(previewDocWithout(doc, {EditModule.mask}).masks, isEmpty);
      expect(
          previewDocWithout(doc, {EditModule.crop}).crop.isIdentity, isTrue);
    });

    test('全部关掉等价于原图（只剩各参数默认值）', () {
      final p = previewDocWithout(fullDoc(), {...EditModule.values});
      expect(p.adjustments.isDefault, isTrue);
      expect(p.curves.isDefault, isTrue);
      expect(p.crop.isIdentity, isTrue);
      expect(p.filterId, 'none');
      expect(p.lutId, isNull);
      expect(p.masks, isEmpty);
      expect(p.isDefault, isTrue);
    });
  });

  group('送进着色器的调整量', () {
    test('显示预设时叠加风格参数，关掉后只剩手动值', () {
      final doc = fullDoc();
      final withFilter = previewAdjustments(doc, const []);
      final withoutFilter = previewAdjustments(
          previewDocWithout(doc, {EditModule.presets}), const []);
      // 手动对比度 40，预设 +6 按强度 80% 叠加 → 44.8。
      expect(withFilter.get('contrast'), closeTo(44.8, 1e-6));
      expect(withoutFilter.get('contrast'), closeTo(40, 1e-6));
      expect(withoutFilter.get('exposure'), closeTo(1.2, 1e-6));
    });

    test('只关光线：预设对光线的贡献也一起归零', () {
      final doc = fullDoc();
      // 手动对比度 40 + 预设 +6 × 强度 80% = 44.8；关掉光线眼睛后
      // 整组回到 0（旧版只清手动值，留下 4.8，眼睛形同虚设）。
      final p = previewAdjustments(
          previewDocWithout(doc, {EditModule.light}), const []);
      expect(p.get('contrast'), 0);
      final both = previewAdjustments(
          previewDocWithout(doc, {EditModule.light, EditModule.presets}),
          const []);
      expect(both.get('contrast'), 0);
    });
  });

  group('按钮手势', () {
    final theme = AppThemes.all.first.forBrightness(Brightness.dark);

    Widget host({
      required bool hidden,
      required ValueChanged<bool> onToggle,
      required ValueChanged<bool> onPeek,
    }) =>
        MaterialApp(
          home: Scaffold(
            body: Center(
              child: EyeToggleButton(
                hidden: hidden,
                edited: true,
                panelName: '光线',
                theme: theme,
                onToggle: onToggle,
                onPeek: onPeek,
              ),
            ),
          ),
        );

    testWidgets('点按报出目标状态，图标跟着开合',
        (WidgetTester tester) async {
      var hidden = false;
      final toggles = <bool>[];
      await tester.pumpWidget(host(
        hidden: hidden,
        onToggle: (v) {
          hidden = v;
          toggles.add(v);
        },
        onPeek: (_) {},
      ));
      expect(find.byIcon(Icons.visibility_outlined), findsOneWidget);
      await tester.tap(find.byType(EyeToggleButton));
      await tester.pump();
      expect(toggles, [true]);
      await tester.pumpWidget(host(
        hidden: hidden,
        onToggle: (v) {
          hidden = v;
          toggles.add(v);
        },
        onPeek: (_) {},
      ));
      expect(find.byIcon(Icons.visibility_off_outlined), findsOneWidget);
    });

    testWidgets('长按只做临时反转，松手不会顺手把开关翻过去',
        (WidgetTester tester) async {
      final toggles = <bool>[];
      final peeks = <bool>[];
      await tester.pumpWidget(host(
        hidden: false,
        onToggle: toggles.add,
        onPeek: peeks.add,
      ));
      final gesture = await tester.startGesture(
          tester.getCenter(find.byType(EyeToggleButton)));
      await tester.pump(const Duration(milliseconds: 600));
      expect(peeks, [true], reason: '按住应触发临时对比');
      await gesture.up();
      await tester.pump();
      expect(peeks, [true, false], reason: '松手应恢复');
      expect(toggles, isEmpty, reason: '长按不能触发点按');
    });
  });
}
