import 'dart:io';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/body_anchor.dart';
import 'package:camimg/adjust/body_groups.dart';
import 'package:camimg/adjust/edit_doc.dart';
import 'package:camimg/adjust/module_preview.dart';
import 'package:flutter_test/flutter_test.dart';

/// 造一个合规的锚点，测试里只改想改的那几个字段。
BodyAnchor anchor({
  String coverage = 'full',
  double cx = 0.5,
  double top = 0.05,
  double chin = 0.20,
  double shoulder = 0.26,
  double waist = 0.45,
  double hip = 0.56,
  double crotch = 0.60,
  double knee = 0.78,
  double bottom = 0.95,
  double headH = 0.15,
  double shHalf = 0.22,
  double waHalf = 0.16,
  double hipHalf = 0.20,
}) =>
    BodyAnchor(
      coverage: coverage,
      cx: cx,
      topY: top,
      chinY: chin,
      shoulderY: shoulder,
      waistY: waist,
      hipY: hip,
      crotchY: crotch,
      kneeY: knee,
      bottomY: bottom,
      headH: headH,
      headW: 0.12,
      shoulderHalf: shHalf,
      waistHalf: waHalf,
      hipHalf: hipHalf,
      conf: 0.8,
    );

void main() {
  group('身形的分类表', () {
    test('五个分类覆盖全部身形参数，不重不漏', () {
      final keys = <String>[
        for (final g in bodyGroups) ...g.keys,
      ];
      final all = AdjustSchema.of(AdjustGroup.body).map((p) => p.key).toList();
      // 集合相等：漏一个参数就没人能调它，重复一个会出两条一样的滑杆。
      expect(keys.toSet(), all.toSet());
      expect(keys.length, all.length);
      expect(all.length, 20);
    });

    test('分类顺序就是面板顺序，且每组都不空', () {
      expect(bodyGroups.map((g) => g.title).toList(),
          ['整体', '肩颈', '胸臀', '腰腿', '比例']);
      for (final g in bodyGroups) {
        expect(g.keys, isNotEmpty, reason: g.title);
      }
    });

    test('腿类参数只出现在标了 needsLegs 的组里', () {
      const legOnly = {
        'slimThigh',
        'slimShank',
        'lengthenLeg',
        'legThigh',
        'legShank',
      };
      for (final g in bodyGroups) {
        final hasLegKey = g.keys.any(legOnly.contains);
        // 反过来也要成立：标了 needsLegs 的组必须真的含腿类参数，
        // 否则半身照上会整组莫名置灰。
        expect(hasLegKey, g.needsLegs, reason: g.title);
      }
    });

    test('分组名与 AdjustGroup.body 的标题不冲突', () {
      expect(AdjustSchema.groupTitle(AdjustGroup.body), '身形');
    });
  });

  group('滑杆可用性', () {
    test('没有锚点时一项都不能用', () {
      for (final p in AdjustSchema.of(AdjustGroup.body)) {
        expect(bodyKeyEnabled(p.key, hasAnchor: false, hasLegs: false), isFalse,
            reason: p.key);
      }
    });

    test('半身照只有腿类不能用', () {
      expect(bodyKeyEnabled('slimWaist', hasAnchor: true, hasLegs: false),
          isTrue);
      expect(bodyKeyEnabled('smallHead', hasAnchor: true, hasLegs: false),
          isTrue);
      expect(bodyKeyEnabled('slimThigh', hasAnchor: true, hasLegs: false),
          isFalse);
      expect(bodyKeyEnabled('lengthenLeg', hasAnchor: true, hasLegs: false),
          isFalse);
    });

    test('全身照全部可用', () {
      for (final p in AdjustSchema.of(AdjustGroup.body)) {
        expect(bodyKeyEnabled(p.key, hasAnchor: true, hasLegs: true), isTrue,
            reason: p.key);
      }
    });
  });

  group('BodyAnchor 的判定', () {
    test('肩 → 腰 → 底 顺序不对就不算有效', () {
      expect(anchor().isValid, isTrue);
      // 腰线跑到肩线上方（穿蓬松衣服、手臂挡腰时原生侧会算成这样）：
      // 按它收腰会把胸收窄，一眼假，所以直接判无效。
      expect(anchor(waist: 0.22).isValid, isFalse);
      expect(anchor(waist: 1.2).isValid, isFalse);
      expect(anchor(shHalf: 0).isValid, isFalse);
      expect(anchor(coverage: 'none').isValid, isFalse);
    });

    test('腿：要 full + 有裆线 + 膝在裆下', () {
      expect(anchor().hasLegs, isTrue);
      expect(anchor(coverage: 'half').hasLegs, isFalse);
      expect(anchor(crotch: -1).hasLegs, isFalse);
      expect(anchor(knee: 0.5).hasLegs, isFalse);
      expect(anchor().isFull, isTrue);
    });

    test('没锚点 / 残表都解析成 null，而不是半份数据', () {
      expect(BodyAnchor.fromNative({'coverage': 'none'}), isNull);
      expect(BodyAnchor.fromNative({'coverage': 'full'}), isNull);
      final raw = anchor().toJson();
      final back = BodyAnchor.fromNative(raw);
      expect(back, anchor());
    });

    test('JSON 往返逐字段一致', () {
      final a = anchor();
      final back = BodyAnchor.fromJson(a.toJson());
      expect(back, a);
      expect(back!.hashCode, a.hashCode);
      // coverage 是 none 的残缺记录读回来必须是 null。
      expect(BodyAnchor.fromJson({'coverage': 'none'}), isNull);
      expect(BodyAnchor.fromJson(null), isNull);
    });
  });

  group('文档与渲染', () {
    test('EditDoc 往返保留身形锚点', () {
      final doc = EditDoc.zero.copyWith(body: anchor());
      expect(doc.body, isNotNull);
      final back = EditDoc.fromJson(doc.toJson());
      expect(back.body, doc.body);
      // 锚点不是「编辑」：一份只有锚点的文档仍然是默认文档。
      expect(doc.isDefault, isTrue);
    });

    test('自动检测结果只在文档没有锚点时补进去', () {
      final a = anchor();
      final empty = EditDoc.zero;
      expect(withDetectedBody(empty, a).body, a);

      // 文档里已有（用户推过身形参数后写进去的那份）→ 自动结果不许盖。
      final owned = empty.copyWith(body: anchor(waist: 0.50));
      expect(withDetectedBody(owned, a).body, owned.body);

      expect(withDetectedBody(empty, null).body, isNull);
    });

    test('裁掉身体之后锚点要能被清掉', () {
      final doc = EditDoc.zero.copyWith(body: anchor());
      expect(doc.copyWith(clearBody: true).body, isNull);
      // clearBody 没给的时候，传 null 表示「不变」，不是清空。
      expect(doc.copyWith(body: null).body, doc.body);
    });
  });

  group('着色器槽位契约', () {
    test('16 个身形参数与 GLSL 的 uniform 编号逐一对应', () {
      const pairs = {
        'uBodyAuto': 'bodyAuto',
        'uWaistLength': 'waistLength',
        'uSlimNeck': 'slimNeck',
        'uNeckLength': 'neckLength',
        'uSwanNeck': 'swanNeck',
        'uRightShoulder': 'rightShoulder',
        'uShoulderWidth': 'shoulderWidth',
        'uSmallHead': 'smallHead',
        'uSlimWaist': 'slimWaist',
        'uSlimArm': 'slimArm',
        'uSlimThigh': 'slimThigh',
        'uSlimShank': 'slimShank',
        'uLengthenLeg': 'lengthenLeg',
        'uLegThigh': 'legThigh',
        'uLegShank': 'legShank',
        'uHeighten': 'heighten',
      };
      final frag = File('shaders/adjust.frag').readAsStringSync();
      int slotOf(String uniform) {
        final m = RegExp('uniform\\s+float\\s+$uniform\\s*;\\s*//\\s*(\\d+)')
            .firstMatch(frag);
        expect(m, isNotNull, reason: '着色器里没有 $uniform');
        return int.parse(m!.group(1)!);
      }

      pairs.forEach((uniform, key) {
        expect(slotOf(uniform), AdjustSchema.floatIndexOf(key),
            reason: '$uniform 与 $key 的槽位对不上');
      });
    });

    test('14 个身形锚点紧跟在人脸锚点之后', () {
      final frag = File('shaders/adjust.frag').readAsStringSync();
      int slotOf(String uniform) {
        final m = RegExp('uniform\\s+float\\s+$uniform\\s*;\\s*//\\s*(\\d+)')
            .firstMatch(frag);
        expect(m, isNotNull, reason: '着色器里没有 $uniform');
        return int.parse(m!.group(1)!);
      }

      const pairs = {
        'uBodyCx': AdjustSchema.bodyCxAt,
        'uBodyTop': AdjustSchema.bodyTopAt,
        'uBodyChin': AdjustSchema.bodyChinAt,
        'uBodyShoulder': AdjustSchema.bodyShoulderAt,
        'uBodyWaist': AdjustSchema.bodyWaistAt,
        'uBodyHip': AdjustSchema.bodyHipAt,
        'uBodyCrotch': AdjustSchema.bodyCrotchAt,
        'uBodyKnee': AdjustSchema.bodyKneeAt,
        'uBodyBottom': AdjustSchema.bodyBottomAt,
        'uBodyHeadH': AdjustSchema.bodyHeadAt,
        'uBodyShHalf': AdjustSchema.bodyShoulderHalfAt,
        'uBodyWaHalf': AdjustSchema.bodyWaistHalfAt,
        'uBodyHipHalf': AdjustSchema.bodyHipHalfAt,
        'uBodyCov': AdjustSchema.bodyCoverageAt,
      };
      pairs.forEach((uniform, at) {
        expect(slotOf(uniform), AdjustSchema.bodyBase + at, reason: uniform);
      });

      // 身形锚点必须整块排在 face 之后，不能插进人脸那四格。
      expect(AdjustSchema.bodyBase, AdjustSchema.faceBase + 4);
    });
  });
}
