import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/adjustments.dart';
import 'package:camimg/adjust/edit_doc.dart';
import 'package:camimg/adjust/filter.dart';
import 'package:camimg/adjust/mask.dart';
import 'package:camimg/services/file_picker_service.dart';
import 'package:camimg/services/preset_import.dart';
import 'package:flutter_test/flutter_test.dart';

/// KIRINOMA-1.xmp 是 Lightroom 18.3 导出的真实预设，里面有两个局部调整组：
/// ①「亮部柔光」= 明亮度范围蒙版 + 局部清晰度 -0.75；
/// ②「下方 - 暗」= 线性渐变 + 曝光 -0.16 / 阴影 -0.527873。
/// 之前所有 XMP 测试都用手写片段，把范围蒙版的真实写法漏掉了，所以
/// 「导入后没有亮度蒙版」一直没被测出来。这个样本就是用来钉死它的。
ParsedPreset _realPreset() => PresetImporter.parse(PickedFile(
      'KIRINOMA-1.xmp',
      Uint8List.fromList(
          utf8.encode(File('test/fixtures/kirinoma-1.xmp').readAsStringSync())),
    ));

void main() {
  group('明亮度范围蒙版（真实 KIRINOMA-1.xmp）', () {
    test('两个组分别落在亮度蒙版与线性渐变上，参数不串组', () {
      final p = _realPreset();
      expect(p.doc.masks, hasLength(2));

      final lum = p.doc.masks[0];
      expect(lum.type, MaskType.luminance);
      expect(lum.lumMin, closeTo(0.095519, 1e-6));
      expect(lum.lumMax, closeTo(1.0, 1e-6));
      expect(lum.lumFeather, closeTo(0.095519, 1e-6));
      expect(lum.adjust.clarity, closeTo(-75, 1e-6));
      expect(lum.adjust.exposure, 0);
      expect(lum.adjust.shadows, 0);

      final linear = p.doc.masks[1];
      expect(linear.type, MaskType.linear);
      expect(linear.adjust.clarity, 0);
      expect(linear.adjust.exposure, closeTo(-0.16, 1e-6));
      expect(linear.adjust.shadows, closeTo(-52.7873, 1e-4));
    });

    test('局部清晰度不为零时亮度蒙版才有可见效果', () {
      // XMP 里的 -0.75 是 -1..1 比例，必须放大成 -75；只解出几何、
      // 不映射 LocalClarity2012 的话，蒙版参数全是 0，看起来就是「没作用」。
      final lum = _realPreset().doc.masks.first;
      expect(lum.adjust.isDefault, isFalse);
      expect(lum.adjust.clarity.abs(), greaterThan(1));
    });

    test('序列化往返后亮度区间、过渡、局部清晰度都不丢', () {
      final p = _realPreset();
      final doc = EditDoc.zero.copyWith(masks: p.doc.masks);
      final back = EditDoc.fromJson(jsonDecode(jsonEncode(doc.toJson())) as Map);
      expect(back.masks, hasLength(2));
      expect(back.masks[0].type, MaskType.luminance);
      expect(back.masks[0].lumMin, closeTo(0.095519, 1e-6));
      expect(back.masks[0].lumMax, closeTo(1.0, 1e-6));
      expect(back.masks[0].lumFeather, closeTo(0.095519, 1e-6));
      expect(back.masks[0].adjust.clarity, closeTo(-75, 1e-6));
      expect(back.masks[1].type, MaskType.linear);
      expect(back.masks[1].adjust.shadows, closeTo(-52.7873, 1e-4));

      final filter = Filter(
        id: 'x',
        name: 'KIRINOMA - 1',
        group: '导入',
        adjustments: Adjustments.zero,
        masks: p.doc.masks,
      );
      final restored = Filter.fromJson(
          jsonDecode(jsonEncode(filter.toJson())) as Map);
      expect(restored.masks.first.type, MaskType.luminance);
      expect(restored.masks.first.adjust.clarity, closeTo(-75, 1e-6));
    });

    test('旧记录缺一个蒙版时重新导入会就地修复，不用先删', () {
      final p = _realPreset();
      final stale = Filter(
        id: 'x',
        name: 'KIRINOMA - 1',
        group: '导入',
        adjustments: p.doc.adjustments,
        masks: [p.doc.masks[1]], // 旧版本只解出了线性渐变
      );
      expect(PresetImporter.needsRepair(stale, p), isTrue);
      final fixed = Filter(
        id: 'x',
        name: 'KIRINOMA - 1',
        group: '导入',
        adjustments: p.doc.adjustments,
        masks: p.doc.masks,
        // 修好的记录必须连曲线一起补上，否则会被判成还需要修复。
        curves: p.doc.curves,
        adjustVersion: PresetImporter.adjustVersion,
      );
      expect(PresetImporter.needsRepair(fixed, p), isFalse);
    });
  });

  group('亮度范围的数据模型', () {
    test('Mask.luminance 的默认值与可读说明', () {
      final m = Mask.luminance();
      expect(m.isLuminance, isTrue);
      expect(m.lumLabel, '亮度 25%–75%');
      expect(m.labelAt(0), '亮度1');
      expect(m.lumFeather, 0.15);
    });

    test('只有亮度蒙版才把区间写进 JSON，其它类型不带冗余字段', () {
      final lum = Mask.luminance().toJson();
      expect(lum['lumMin'], 0.25);
      expect(lum['lumMax'], 0.75);
      expect(lum['lumFeather'], 0.15);
      expect(Mask.linear().toJson().containsKey('lumMin'), isFalse);
      expect(Mask.fromJson(lum).lumMin, 0.25);
    });

    test('copyWith 能单独改上下限与过渡，不碰几何字段', () {
      final m = Mask.luminance().copyWith(lumMin: 0.1, lumMax: 0.6);
      expect(m.lumMin, 0.1);
      expect(m.lumMax, 0.6);
      expect(m.lumFeather, 0.15);
      expect(m.cx, 0.5);
      expect(m.type, MaskType.luminance);
    });

    test('MaskAdjust.clarity 全程可用且与其它字段互不干扰', () {
      expect(MaskAdjust.keys, contains('clarity'));
      expect(MaskAdjust.labels['clarity'], '清晰度');
      final a = MaskAdjust.zero.withValue('clarity', -75);
      expect(a.get('clarity'), -75);
      expect(a.isDefault, isFalse);
      expect(a.copyWith(clarity: -100).clarity, -100);
      expect(MaskAdjust.fromJson(
              jsonDecode(jsonEncode(a.toJson())) as Map).clarity,
          -75);
      expect(a == MaskAdjust(clarity: -75), isTrue);
      expect(a == MaskAdjust.zero, isFalse);
    });

    test('亮度蒙版不需要画笔纹理，会进入 effectiveMasks', () {
      final masks = [Mask.luminance(), Mask.linear()];
      final out = effectiveMasks(masks, hasBrush: false);
      expect(out, hasLength(2));
      expect(out.first.type, MaskType.luminance);
    });
  });

  group('GLSL ↔ Dart uniform 槽位契约', () {
    test('按声明顺序累计 float 宽度，槽位注释与 Dart 常量逐个对齐', () {
      final src = File('shaders/adjust.frag').readAsStringSync();
      final clean = src
          .split('\n')
          .map((l) => l.replaceAll(RegExp(r'//.*'), ''))
          .join('\n');
      const width = {
        'float': 1,
        'vec2': 2,
        'vec3': 3,
        'vec4': 4,
        'mat2': 4,
        'mat3': 9,
        'mat4': 16,
      };
      var slot = 0;
      final actual = <String, int>{};
      for (final m in RegExp(
              r'uniform\s+(float|vec2|vec3|vec4|mat2|mat3|mat4)\s+(\w+)\s*;')
          .allMatches(clean)) {
        actual[m.group(2)!] = slot;
        slot += width[m.group(1)]!;
      }

      // 蒙版主槽位
      for (var i = 0; i < kMaxMasks; i++) {
        expect(actual['uMask${i}Mode'], AdjustSchema.maskBase(i),
            reason: 'uMask$i 主槽位');
        expect(actual['uMask${i}Combine'], AdjustSchema.combineFloat(i),
            reason: 'uMask$i 组合方式槽位');
        expect(actual['uMask${i}LumMin'], AdjustSchema.lumFloat(i),
            reason: 'uMask$i 亮度下限槽位');
        expect(actual['uMask${i}LumMax'], AdjustSchema.lumFloat(i) + 1,
            reason: 'uMask$i 亮度上限槽位');
        expect(actual['uMask${i}LumFeather'], AdjustSchema.lumFloat(i) + 2,
            reason: 'uMask$i 亮度过渡槽位');
        expect(actual['uMask${i}Clarity'], AdjustSchema.maskClarityFloat(i),
            reason: 'uMask$i 局部清晰度槽位');
      }
      expect(actual['uFlipY'], AdjustSchema.flipYFloat);
      expect(actual['uBrushFlipY'], AdjustSchema.brushFlipYFloat);
      // 尾段参数：着色器声明顺序必须和 AdjustSchema.params 尾部一致。
      const tailKeys = [
        'uGradeHueM', 'uGradeSatM', 'uGradeLumH', 'uGradeLumS',
        'uGrainFrequency',
        'uSharpenRadius', 'uSharpenDetail', 'uSharpenMasking',
        'uColorNoiseDetail', 'uColorNoiseSmooth',
        'uCalRedHue', 'uCalRedSat', 'uCalGreenHue', 'uCalGreenSat',
        'uCalBlueHue', 'uCalBlueSat', 'uCalShadowTint',
      ];
      for (var i = 0; i < tailKeys.length; i++) {
        expect(actual[tailKeys[i]], AdjustSchema.tailBase + i,
            reason: '${tailKeys[i]} 尾段槽位');
      }
      // 颜色范围蒙版：4 个蒙版 × 4 个量，全部追加在尾段之后。
      for (var i = 0; i < kMaxMasks; i++) {
        final base = AdjustSchema.colorFloat(i);
        expect(actual['uMask${i}HueLo'], base,
            reason: 'uMask$i 色相下限槽位');
        expect(actual['uMask${i}HueHi'], base + 1,
            reason: 'uMask$i 色相上限槽位');
        expect(actual['uMask${i}HueFeather'], base + 2,
            reason: 'uMask$i 色相过渡槽位');
        expect(actual['uMask${i}SatMin'], base + 3,
            reason: 'uMask$i 饱和度门槽位');
      }
      // 蒙版叠加预览：开关 1 个 + 染色 3 个（拆成 float，避免 vec3 按 vec4
      // 对齐把后面的镜头畸变顶偏一位）。
      expect(actual['uMaskPeek'], AdjustSchema.peekFloat);
      expect(actual['uMaskPeekR'], AdjustSchema.peekColorBase);
      expect(actual['uMaskPeekG'], AdjustSchema.peekColorBase + 1);
      expect(actual['uMaskPeekB'], AdjustSchema.peekColorBase + 2);
      // 第二批参数（镜头畸变）接在预览染色之后。
      expect(actual['uLensDistort'], AdjustSchema.floatIndexOf('lensDistort'));
      // 尾段之后的参数数量从 params 总数推，不写死数字：
      // 每加一个人像参数（或下一批）都要回来改硬编码，早晚改漏。
      // 最后还要加上几批非参数槽位：人脸锚点 4 个、身形锚点 14 个、
      // 面部位移场配置 5 个、分割掩码开关 1 个、眉妆几何 13 个、
      // 瑕疵图开关 1 个、牙齿掩码开关 1 个。它们不是参数，但同样占槽位——
      // 着色器末尾现在是「眉妆几何 + 瑕疵图开关 + 牙齿掩码开关」，所以
      // 总数取 toothFloat + 1。
      expect(
        slot,
        AdjustSchema.bodySideBase + AdjustSchema.bodySideCount,
        reason: 'GLSL 的 float 槽位总数',
      );
    });

    test('不用 vec3 / vec4 uniform：它们按 16 字节对齐，会把后面的槽位顶偏', () {
      final src = File('shaders/adjust.frag').readAsStringSync();
      final bad = RegExp(r'uniform\s+(vec3|vec4|mat[234])\s+\w+\s*;')
          .allMatches(src)
          .map((m) => m.group(2))
          .toList();
      // 需要三个分量时拆成 3 个 float（如 uMaskPeekR/G/B）。
      // 第一版用 vec3 存染色，结果紧跟其后的镜头畸变永远读到 0：
      // 界面上滑杆在动，画面纹丝不动，而且不报任何错。
      expect(bad, isEmpty, reason: '这些 uniform 会导致后续槽位错位：$bad');
    });

    test('带编号注释的 uniform 全部与实际槽位一致', () {
      final src = File('shaders/adjust.frag').readAsStringSync();
      final hits = RegExp(r'uniform float (\w+);\s*//\s*(\d+)')
          .allMatches(src)
          .toList();
      expect(hits.length, greaterThan(100));
      // 逐个核对由上面的累计测试保证；这里只确认所有新增 uniform 都带编号，
      // 免得以后有人插一行却忘了改注释、把后面全部顶偏。
      for (final key in const [
        'uMask0LumMin',
        'uMask0LumMax',
        'uMask0LumFeather',
        'uMask3LumFeather',
        'uMask0Clarity',
        'uMask3Clarity',
      ]) {
        expect(hits.any((h) => h.group(1) == key), isTrue,
            reason: '$key 缺少槽位注释');
      }
    });

    test('亮度范围取原图亮度，局部清晰度参与空间细节计算', () {
      final src = File('shaders/adjust.frag').readAsStringSync();
      expect(src.contains('float maskLuma = clamp(l0, 0.0, 1.0);'), isTrue);
      expect(src.contains('w = lumaWindow(srcLuma, lumLo, lumHi, lumF);'),
          isTrue);
      // 亮度上限到 1（亮部范围）时右侧没有过渡带，不能把纯白区削掉。
      expect(src.contains('float down = (hi > 0.999)'), isTrue);
      // 全局清晰度为 0 时，若局部清晰度不进 spatial，detailFar 恒为 0，
      // 「亮部柔光」就会静默失效。
      for (var i = 0; i < kMaxMasks; i++) {
        expect(src.contains('abs(uMask${i}Clarity)'), isTrue);
      }
      expect(src.contains('c += detailFar * (clarity / 100.0) * 1.5;'), isTrue);
    });
  });
}
