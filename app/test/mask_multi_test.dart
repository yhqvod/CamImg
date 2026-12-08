import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/edit_doc.dart';
import 'package:camimg/adjust/mask.dart';
import 'package:flutter_test/flutter_test.dart';

Mask _linear({double cy = 0.3, double exposure = 0}) => Mask.linear().copyWith(
      cy: cy,
      adjust: MaskAdjust(exposure: exposure),
    );

Mask _radial({double cx = 0.5, double saturation = 0}) =>
    Mask.radial().copyWith(
      cx: cx,
      adjust: MaskAdjust(saturation: saturation),
    );

void main() {
  group('着色器槽位', () {
    // 这组断言是给「以后再加第 5 个蒙版」的人看的：蒙版 0 历史槽位固定在
    // 56，蒙版 1–3 紧接 uFlipY(72) 之后，每组 16 个、互不重叠。
    test('四个蒙版的槽位不重叠且与 shader 声明一致', () {
      expect(AdjustSchema.maskBase(0), 56);
      expect(AdjustSchema.maskBase(1), 73);
      expect(AdjustSchema.maskBase(2), 89);
      expect(AdjustSchema.maskBase(3), 105);
      expect(AdjustSchema.maskStride, 16);
      // 最后一组占到 105+15=120，正好是 uMask3Tint
      expect(AdjustSchema.maskBase(3) + AdjustSchema.maskStride - 1, 120);
      for (var i = 0; i < kMaxMasks; i++) {
        final start = AdjustSchema.maskBase(i);
        final end = start + AdjustSchema.maskStride;
        if (i == 0) {
          // 蒙版 0 与 uFlipY(72) 之间不能有缝：56..71 正好 16 个
          expect(end, AdjustSchema.flipYFloat);
        } else {
          expect(start, greaterThan(AdjustSchema.flipYFloat));
        }
      }
    });
  });

  group('多蒙版序列化', () {
    test('往返后数量、类型、几何与局部参数都不变', () {
      final doc = EditDoc.zero.copyWith(masks: [
        _linear(cy: 0.28, exposure: -1.4),
        _radial(cx: 0.62, saturation: 35),
      ]);
      final back = EditDoc.fromJson(doc.toJson());
      expect(back.masks.length, 2);
      expect(back.masks, doc.masks);
      expect(back.masks[0].type, MaskType.linear);
      expect(back.masks[0].adjust.exposure, -1.4);
      expect(back.masks[1].type, MaskType.radial);
      expect(back.masks[1].adjust.saturation, 35);
      expect(back == doc, isTrue);
    });

    test('老 sidecar 的单数 mask 能升级成列表', () {
      // 旧版本写的是 "mask": {...}，不是数组
      final legacy = {
        'adjustments': <String, dynamic>{},
        'curves': <String, dynamic>{},
        'crop': <String, dynamic>{},
        'filterId': 'none',
        'strength': 100,
        'mask': {
          'type': 'radial',
          'cx': 0.4,
          'cy': 0.7,
          'size': 0.33,
          'strength': 80,
          'adjust': {'exposure': 0.9},
        },
      };
      final doc = EditDoc.fromJson(legacy);
      expect(doc.masks.length, 1);
      expect(doc.hasMask, isTrue);
      expect(doc.masks.first.type, MaskType.radial);
      expect(doc.masks.first.cx, 0.4);
      expect(doc.masks.first.adjust.exposure, 0.9);
      // 新格式只写 masks，不再写单数 mask
      expect(doc.toJson().containsKey('mask'), isFalse);
      expect((doc.toJson()['masks'] as List).length, 1);
    });

    test('超过上限的部分被截断，不会悄悄多渲染一个', () {
      final many = List.generate(6, (i) => _radial(cx: i / 10));
      final doc = EditDoc.zero.copyWith(masks: many);
      expect(doc.masks.length, kMaxMasks);
      expect(doc.masks[3].cx, 0.3);
    });

    test('从 JSON 读入时也不会超过上限', () {
      final json = {
        'masks': List.generate(7, (i) => _radial(cx: i / 10).toJson()),
      };
      expect(EditDoc.fromJson(json).masks.length, kMaxMasks);
    });

    test('copyWith(mask:) 只替换第一个，其余保持', () {
      final doc = EditDoc.zero
          .copyWith(masks: [_linear(), _radial(cx: 0.8)]);
      final next = doc.copyWith(mask: _linear(cy: 0.9));
      expect(next.masks.length, 2);
      expect(next.masks[0].cy, 0.9);
      expect(next.masks[1].cx, 0.8);
    });

    test('空文档 copyWith(mask:) 相当于追加第一个', () {
      final doc = EditDoc.zero.copyWith(mask: _radial());
      expect(doc.masks.length, 1);
      expect(doc.hasMask, isTrue);
    });

    test('clearMask 清空全部，isDefault 随之为 true', () {
      final doc = EditDoc.zero
          .copyWith(masks: [_linear(), _radial()]);
      expect(doc.isDefault, isFalse);
      final cleared = doc.copyWith(clearMask: true);
      expect(cleared.masks, isEmpty);
      expect(cleared.mask, isNull);
      expect(cleared.isDefault, isTrue);
    });

    test('相等性看内容而不是列表引用', () {
      final a = EditDoc.zero.copyWith(masks: [_linear(), _radial()]);
      final b = EditDoc.zero.copyWith(masks: [_linear(), _radial()]);
      expect(a == b, isTrue);
      expect(a.hashCode, b.hashCode);
      final c = b.copyWith(masks: [_linear(), _radial(cx: 0.9)]);
      expect(a == c, isFalse);
      // 顺序不同也算不同：叠加顺序会影响结果
      final d = EditDoc.zero.copyWith(masks: [_radial(), _linear()]);
      expect(a == d, isFalse);
    });
  });
}
