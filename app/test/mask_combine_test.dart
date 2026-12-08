import 'dart:io';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/brush_mask.dart';
import 'package:camimg/adjust/edit_doc.dart';
import 'package:camimg/adjust/mask.dart';
import 'package:flutter_test/flutter_test.dart';

Mask _m(MaskCombine c, {bool enabled = true}) =>
    Mask.radial().copyWith(combine: c, enabled: enabled);

Mask _brushWithInk({
  MaskCombine combine = MaskCombine.add,
  bool enabled = true,
}) =>
    Mask.brush().copyWith(
      combine: combine,
      enabled: enabled,
      strokes: const [
        BrushStroke(points: [StrokePoint(0.3, 0.4), StrokePoint(0.7, 0.4)]),
      ],
    );

void main() {
  group('组合语义（着色器 combineMaskWeights 的规格）', () {
    test('全相加时权重原样返回，与旧版逐层叠加完全一致', () {
      final w = combineMaskWeights(
        [0.8, 0.5, 0.3, 1.0],
        List.filled(4, MaskCombine.add),
      );
      expect(w, [0.8, 0.5, 0.3, 1.0]);
    });

    test('相减：从组里扣掉自身权重，自身清零（不单独调色）', () {
      final w = combineMaskWeights(
        [0.9, 0.4, 0.0, 0.0],
        [MaskCombine.add, MaskCombine.subtract, MaskCombine.add, MaskCombine.add],
      );
      expect(w[0], closeTo(0.5, 1e-9));
      expect(w[1], 0.0);
      expect(w[2], 0.0);
    });

    test('相减不会把权重扣成负数', () {
      final w = combineMaskWeights(
        [0.2, 0.95, 0.0, 0.0],
        [MaskCombine.add, MaskCombine.subtract, MaskCombine.add, MaskCombine.add],
      );
      expect(w[0], 0.0);
      expect(w[0], greaterThanOrEqualTo(0.0));
    });

    test('相交：组权重乘自身权重，自身清零', () {
      final w = combineMaskWeights(
        [0.8, 0.5, 0.0, 0.0],
        [MaskCombine.add, MaskCombine.intersect, MaskCombine.add, MaskCombine.add],
      );
      expect(w[0], closeTo(0.4, 1e-9));
      expect(w[1], 0.0);
    });

    test('链式修正：A 减 B 再交 C，两次都作用在 A 上', () {
      final w = combineMaskWeights(
        [0.9, 0.2, 0.5, 0.0],
        [
          MaskCombine.add,
          MaskCombine.subtract,
          MaskCombine.intersect,
          MaskCombine.add,
        ],
      );
      // (0.9 - 0.2) * 0.5 = 0.35
      expect(w[0], closeTo(0.35, 1e-9));
      expect(w[1], 0.0);
      expect(w[2], 0.0);
      expect(w[3], 0.0);
    });

    test('两组互不干扰：A-B 与 C∩D 各自独立', () {
      final w = combineMaskWeights(
        [0.9, 0.2, 0.8, 0.5],
        [
          MaskCombine.add,
          MaskCombine.subtract,
          MaskCombine.add,
          MaskCombine.intersect,
        ],
      );
      expect(w[0], closeTo(0.7, 1e-9));
      expect(w[1], 0.0);
      expect(w[2], closeTo(0.4, 1e-9));
      expect(w[3], 0.0);
    });

    test('第一个蒙版的 combine 恒被忽略（sidecar 被手改也不会整组失效）', () {
      final w = combineMaskWeights(
        [0.7, 0.3, 0.0, 0.0],
        [MaskCombine.subtract, MaskCombine.subtract, MaskCombine.add, MaskCombine.add],
      );
      expect(w[0], closeTo(0.4, 1e-9));
    });

    test('四个修正型连续作用，不会把组指到已经清零的槽位', () {
      final w = combineMaskWeights(
        [1.0, 0.2, 0.3, 0.5],
        List.filled(4, MaskCombine.subtract),
      );
      expect(w[0], closeTo(0.0, 1e-9));
      expect(w[1], 0.0);
      expect(w[2], 0.0);
      expect(w[3], 0.0);
    });
  });

  group('有效序列紧凑化', () {
    test('停用蒙版不占槽位，后面的相减仍能命中正确的组', () {
      final masks = [
        _m(MaskCombine.add),
        _m(MaskCombine.add, enabled: false),
        _m(MaskCombine.subtract),
      ];
      final eff = effectiveMasks(masks, hasBrush: false);
      expect(eff.length, 2);
      expect(eff[0], same(masks[0]));
      expect(eff[1], same(masks[2]));
      expect(maskGroupTarget(eff, 1), 0);
    });

    test('没涂过的画笔无论有没有纹理都不占槽位', () {
      final masks = [
        _m(MaskCombine.add),
        Mask.brush(),
        _m(MaskCombine.subtract),
      ];
      expect(effectiveMasks(masks, hasBrush: false).length, 2);
      expect(effectiveMasks(masks, hasBrush: true).length, 2);
    });

    test('有墨但没生成权重纹理时画笔也被跳过', () {
      final masks = [_m(MaskCombine.add), _brushWithInk()];
      expect(effectiveMasks(masks, hasBrush: false).length, 1);
      expect(effectiveMasks(masks, hasBrush: true).length, 2);
    });

    test('紧凑后的组目标不会因为停用蒙版而错位', () {
      final masks = [
        _m(MaskCombine.add, enabled: false),
        _brushWithInk(),
        _m(MaskCombine.intersect),
      ];
      final eff = effectiveMasks(masks, hasBrush: true);
      expect(eff.length, 2);
      // 紧凑后画笔成了第 0 组，相交作用于它。
      expect(maskGroupTarget(eff, 1), 0);
    });

    test('maskGroupTarget 对相加 / 第 0 个都返回 -1', () {
      final eff = [_m(MaskCombine.add), _m(MaskCombine.add)];
      expect(maskGroupTarget(eff, 0), -1);
      expect(maskGroupTarget(eff, 1), -1);
      expect(maskGroupTarget(eff, 9), -1);
    });
  });

  group('组合方式的序列化与兼容', () {
    test('默认值不落盘，老 sidecar 读回来仍是相加', () {
      final json = _m(MaskCombine.add).toJson();
      expect(json.containsKey('combine'), isFalse);
      expect(Mask.fromJson(json).combine, MaskCombine.add);
    });

    test('相减 / 相交写入后能完整往返', () {
      for (final c in [MaskCombine.subtract, MaskCombine.intersect]) {
        final m = _m(c);
        final back = Mask.fromJson(m.toJson());
        expect(back.combine, c);
        expect(back == m, isTrue);
        expect(back.isModifier, isTrue);
      }
    });

    test('整个 EditDoc 带组合方式往返不变，且相等性包含它', () {
      final doc = EditDoc.zero.copyWith(masks: [
        _m(MaskCombine.add),
        _m(MaskCombine.subtract),
        _m(MaskCombine.add),
        _m(MaskCombine.intersect),
      ]);
      final back = EditDoc.fromJson(doc.toJson());
      expect(back.masks.map((m) => m.combine).toList(), [
        MaskCombine.add,
        MaskCombine.subtract,
        MaskCombine.add,
        MaskCombine.intersect,
      ]);
      expect(back == doc, isTrue);

      final changed = doc.copyWith(masks: [
        _m(MaskCombine.add),
        _m(MaskCombine.intersect),
        _m(MaskCombine.add),
        _m(MaskCombine.intersect),
      ]);
      expect(changed == doc, isFalse);
    });

    test('copyWith 换组合方式不影响其它字段', () {
      final m = Mask.radial().copyWith(
        cx: 0.7,
        adjust: const MaskAdjust(exposure: 1.2),
      );
      final next = m.copyWith(combine: MaskCombine.subtract);
      expect(next.combine, MaskCombine.subtract);
      expect(next.cx, 0.7);
      expect(next.adjust.exposure, 1.2);
      expect(next.type, MaskType.radial);
      expect(m.combine, MaskCombine.add);
    });
  });

  group('槽位布局', () {
    test('四个组合槽位连续、且不与既有槽位重叠', () {
      expect(AdjustSchema.combineFloat(0), 122);
      expect(AdjustSchema.combineFloat(3), 125);
      expect(AdjustSchema.combineBase,
          greaterThan(AdjustSchema.brushFlipYFloat));
      for (var i = 0; i < kMaxMasks; i++) {
        expect(AdjustSchema.combineFloat(i),
            greaterThan(AdjustSchema.maskBase(3) + AdjustSchema.maskStride - 1));
      }
    });

    test('shader 里四个 Combine uniform 的槽位注释与 Dart 一致', () {
      final src = File('shaders/adjust.frag').readAsStringSync();
      final hits = RegExp(r'uniform float uMask(\d)Combine;\s*//\s*(\d+)')
          .allMatches(src)
          .toList();
      expect(hits.length, kMaxMasks,
          reason: 'shader 里应有 4 个带槽位注释的 Combine uniform');
      for (final hit in hits) {
        final index = int.parse(hit.group(1)!);
        final slot = int.parse(hit.group(2)!);
        expect(slot, AdjustSchema.combineFloat(index),
            reason: 'uMask${index}Combine 的槽位与 Dart 不一致');
      }
      expect(src.contains('combineMaskWeights(w0, w1, w2, w3,'), isTrue);
    });
  });
}
