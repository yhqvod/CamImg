import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/adjustments.dart';
import 'package:camimg/adjust/edit_doc.dart';
import 'package:camimg/adjust/filter.dart';
import 'package:camimg/adjust/module_preview.dart';
import 'package:camimg/adjust/portrait_groups.dart';
import 'package:camimg/services/file_picker_service.dart';
import 'package:camimg/services/preset_import.dart';
import 'package:camimg/widgets/color_panels.dart';
import 'package:camimg/widgets/lr_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 面板滑杆的「有效值」语义。
///
/// 以前的模型：XMP 滑块参数只是 `filterId + strength` 叠加层，不写进
/// `doc.adjustments`，于是套用预设后**只有「预设」和「蒙版」两个面板
/// 有变化**，基本 / 曲线 / 混色器 / 颜色分级 / 细节 / 效果 / 校准的滑杆
/// 停在手动值（通常全是 0）——用户看到的就是「预设没生效」。
///
/// 现在的模型（Lightroom 的行为）：面板显示与拖动都在有效值空间
/// （手动值 + 预设叠加），拖动滑杆 = 抓住眼睛看到的位置；写入时按
/// 「手动值 = 有效值 - 预设增量 × 强度」反算，叠加后精确落在拖到的
/// 位置上。
Filter _kirinoma() {
  final p = PresetImporter.parse(PickedFile(
      'KIRINOMA-1.xmp',
      Uint8List.fromList(utf8
          .encode(File('test/fixtures/kirinoma-1.xmp').readAsStringSync()))));
  return Filter(
    id: 'user_kirinoma',
    name: p.name,
    group: '导入',
    adjustments: p.doc.adjustments,
    masks: p.doc.masks,
    curves: p.doc.curves,
    builtin: false,
  );
}

/// 模拟「在预设面板点了一下 KIRINOMA-1」：叠加层就位、手动值全默认。
EditDoc _applied({double strength = 100}) =>
    EditDoc(filterId: 'user_kirinoma', strength: strength);

Adjustments _eff(EditDoc doc, Filter f) => panelAdjustments(doc, [f]);

void main() {
  group('套用预设后面板显示有效值', () {
    test('八大面板的参数都出现在有效值里，不再只有预设和蒙版变化', () {
      final f = _kirinoma();
      final eff = _eff(_applied(), f);
      // 基本
      expect(eff.get('exposure'), closeTo(1.45, 1e-6));
      expect(eff.get('highlights'), closeTo(-41, 1e-6));
      // 细节 / 效果
      expect(eff.get('sharpen'), closeTo(100, 1e-6));
      expect(eff.get('grain'), closeTo(10, 1e-6));
      // 混色器
      expect(eff.get('hslGreenS'), closeTo(-77, 1e-6));
      // 校准（用户截图里那组值）
      expect(eff.get('calGreenHue'), closeTo(80, 1e-6));
      expect(eff.get('calRedHue'), closeTo(30, 1e-6));
      expect(eff.get('calBlueSat'), closeTo(-15, 1e-6));
      // 手动值仍是默认（叠加层不改文档），但面板看到的是预设值。
      expect(_applied().adjustments.isDefault, isTrue);
    });

    test('没有预设时有效值就是手动值（旧行为不变）', () {
      final doc = EditDoc(
          adjustments: Adjustments.zero.withValue('exposure', 1.2));
      expect(_eff(doc, _kirinoma()).get('exposure'), closeTo(1.2, 1e-9));
    });

    test('强度按比例缩放：50% 时预设只贡献一半', () {
      final f = _kirinoma();
      expect(_eff(_applied(strength: 50), f).get('exposure'),
          closeTo(0.725, 1e-9));
    });
  });

  group('拖动滑杆 = 抓住看到的位置', () {
    test('拖到哪个有效值，叠加后就落在哪个有效值', () {
      final f = _kirinoma();
      final doc = _applied();
      // 曝光从预设的 1.45 拖到 2.0。
      final dragged = _eff(doc, f).withValue('exposure', 2.0);
      final next = doc.copyWith(adjustments: panelManual(doc, [f], dragged));
      expect(_eff(next, f).get('exposure'), closeTo(2.0, 1e-9));
    });

    test('强度 50% 时拖动仍然精确', () {
      final f = _kirinoma();
      final doc = _applied(strength: 50);
      final dragged = _eff(doc, f).withValue('calGreenHue', 60);
      final next = doc.copyWith(adjustments: panelManual(doc, [f], dragged));
      expect(_eff(next, f).get('calGreenHue'), closeTo(60, 1e-9));
    });

    test('全部 53 个参数批量改完再叠加，往返不变', () {
      final f = _kirinoma();
      final doc = _applied();
      var eff = _eff(doc, f);
      for (final p in AdjustSchema.params) {
        eff = eff.withValue(p.key, p.def + 7);
      }
      final back = doc.copyWith(adjustments: panelManual(doc, [f], eff));
      final round = _eff(back, f);
      for (final p in AdjustSchema.params) {
        expect(round.get(p.key), closeTo(p.def + 7, 1e-9), reason: p.key);
      }
    });

    test('拖到默认值：手动值吸收预设增量，叠加后回到默认', () {
      final f = _kirinoma();
      final doc = _applied();
      final dragged = _eff(doc, f).withValue('exposure', 0);
      final next = doc.copyWith(adjustments: panelManual(doc, [f], dragged));
      expect(_eff(next, f).get('exposure'), closeTo(0, 1e-9));
    });

    test('强度归零后有效值就是手动值，反算是恒等', () {
      final f = _kirinoma();
      final doc = _applied(strength: 0);
      final eff = _eff(doc, f).withValue('exposure', 1.0);
      expect(panelManual(doc, [f], eff).get('exposure'), closeTo(1.0, 1e-9));
    });
  });

  group('重置与眼睛在有效值空间工作', () {
    test('重置光线：有效值归默认，其它组保留预设值', () {
      final f = _kirinoma();
      final doc = _applied();
      final a = doc.adjustments.flattenGroup(
          f.adjustments, doc.strength / 100, AdjustGroup.light);
      final eff = _eff(doc.copyWith(adjustments: a), f);
      expect(eff.get('exposure'), 0);
      expect(eff.get('contrast'), 0);
      // 校准 / 混色不动。
      expect(eff.get('calGreenHue'), closeTo(80, 1e-6));
      expect(eff.get('hslGreenS'), closeTo(-77, 1e-6));
    });

    test('眼睛关掉校准：预设对校准的贡献被抹掉', () {
      final f = _kirinoma();
      final doc = _applied();
      final p = previewDocWithout(doc, {EditModule.calibration}, [f]);
      final eff = _eff(p, f);
      expect(eff.get('calGreenHue'), 0);
      expect(eff.get('calRedHue'), 0);
      // 基本 / 混色不受影响。
      expect(eff.get('exposure'), closeTo(1.45, 1e-6));
      expect(eff.get('hslGreenS'), closeTo(-77, 1e-6));
    });

    // 人像面板的「重置」清的是**当前可见的那几项**（标题实时写着
    // 「面部 · 眼睛 · 4 项」）。用整组去清会把刚调好的鼻唇一起扔掉，
    // 曾经还真反过来：判「是不是身形」的条件写错，点重置什么都不变。
    test('flattenKeys：只清指定参数，同组其它参数原样保留', () {
      final doc = _applied().copyWith(
        adjustments: Adjustments.zero
            .withValue('bigEyes', 100)
            .withValue('smile', 60)
            .withValue('exposure', 1.5),
      );
      final a = doc.adjustments.flattenKeys(Adjustments.zero, 1, const [
        'bigEyes',
        'eyeDistance',
        'brightEyes',
        'darkCircle',
      ]);
      expect(a.get('bigEyes'), 0, reason: '眼皮底下的项该归零');
      expect(a.get('eyeDistance'), 0);
      // 同属「面部」，但属于鼻唇那一层——不该被眼睛的重置带走。
      expect(a.get('smile'), 60);
      // 跨分组更不该动。
      expect(a.get('exposure'), 1.5);
    });

    test('flattenKeys：套着预设时抹掉的是预设贡献，不是硬置 0', () {
      final preset =
          Adjustments.zero.withValue('bigEyes', 40).withValue('smile', 30);
      // 按**标题**找分类，不按下标：v1.3.24 重排过分类表，原来写死的
      // `portraitParams(1, sub: 1)` 从「面部 · 眼睛」变成了「皮肤美化」，
      // 取到的是一批不相干的键，断言还照样"通过"到一半。
      final eye = portraitGroups.indexWhere((g) => g.title == '眼部美化');
      final keys = [for (final p in portraitParams(eye)) p.key];
      expect(keys.contains('bigEyes'), isTrue);
      // 手动值全 0 时有效值 = 预设增量 × 强度，眼睛那层能读到 40。
      expect(Adjustments.zero.blend(preset, 1).get('bigEyes'), 40);

      final manual = Adjustments.zero.flattenKeys(preset, 1, keys);
      final eff = manual.blend(preset, 1);
      expect(eff.get('bigEyes'), 0, reason: '有效值该回到默认，不是停在预设值');
      // 鼻唇那层不在本次重置范围，预设贡献照旧。
      expect(eff.get('smile'), 30);
    });
  });

  group('渐变滑杆定义（Lightroom 配色）', () {
    test('色温 / 色调 / 校准 7 条 / 混色器 24 条全部带渐变', () {
      for (final key in ['temperature', 'tint']) {
        expect(AdjustSchema.byKey[key]!.gradient, isNotNull, reason: key);
      }
      for (final key in [
        'calShadowTint',
        'calRedHue',
        'calRedSat',
        'calGreenHue',
        'calGreenSat',
        'calBlueHue',
        'calBlueSat',
      ]) {
        final g = AdjustSchema.byKey[key]!.gradient;
        expect(g, isNotNull, reason: key);
        expect(g!.length, greaterThanOrEqualTo(2), reason: key);
      }
      var hsl = 0;
      for (final p in AdjustSchema.of(AdjustGroup.mix)) {
        if (p.gradient != null) hsl++;
      }
      expect(hsl, 24, reason: '8 色带 × 色相/饱和度/明亮度');
    });

    test('阴影色调方向与 Lightroom 一致：负偏绿、正偏洋红', () {
      expect(AdjustSchema.byKey['calShadowTint']!.hint, '负偏绿 / 正偏洋红');
      final g = AdjustSchema.byKey['calShadowTint']!.gradient!;
      // 轨道左端 = 负向极端（绿）、右端 = 正向极端（洋红），
      // 与用户截图里 LR 的轨道方向一致。
      expect(g.first.g, greaterThan(g.first.b), reason: '左端是绿');
      expect(g.last.b, greaterThan(g.last.g), reason: '右端是洋红');
    });
  });

  group('校准面板 UI', () {
    testWidgets('四组七条渐变滑杆，组名与子标签齐全', (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CalibrationPanel(
            adjustments: _eff(_applied(), _kirinoma()),
            onChanged: (_) {},
            onFeedback: (_) {},
            onCommit: () {},
          ),
        ),
      ));
      // 组名竖排在左（截图排法），文字里带换行。
      for (final name in ['阴影', '红原色', '绿原色', '蓝原色']) {
        expect(find.text(name.split('').join('\n')), findsOneWidget,
            reason: name);
      }
      // 色相 ×3 + 饱和度 ×3 + 色调 ×1。
      expect(find.text('色相'), findsNWidgets(3));
      expect(find.text('饱和度'), findsNWidgets(3));
      expect(find.text('色调'), findsOneWidget);
      expect(find.byType(LrSlider), findsNWidgets(7));
      // 预设值落在滑杆上：红原色色相 +30、绿原色色相 +80。
      expect(find.text('+30'), findsOneWidget);
      expect(find.text('+80'), findsOneWidget);
    });

    testWidgets('拖动红原色色相：新布局下手势仍能到达轨道', (tester) async {
      // labelAbove 布局把标签挪到轨道上方，轨道仍是唯一手势区。
      // 这里只验证手势能进来、回调值落在量程内——「面板显示的是预设值」
      // 由上一个用例的 '+30' 文本断言钉住（LrSlider 是位置式滑杆，
      // 触摸即把值设到触摸点，拖动的绝对值和空间无关）。
      Adjustments? changed;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: CalibrationPanel(
            adjustments: _eff(_applied(), _kirinoma()),
            onChanged: (a) => changed = a,
            onFeedback: (_) {},
            onCommit: () {},
          ),
        ),
      ));
      // 第 2 条滑杆 = 红原色 色相（第 1 条是阴影 色调）。
      await tester.drag(find.byType(LrSlider).at(1), const Offset(40, 0));
      // 双击识别器的 40ms 计数倒计时需要冲掉，否则测试框架报挂起计时器。
      await tester.pump(const Duration(milliseconds: 50));
      expect(changed, isNotNull);
      expect(changed!.get('calRedHue'), inInclusiveRange(-100, 100));
    });
  });
}
