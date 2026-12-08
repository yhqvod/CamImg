import 'dart:typed_data';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/body_groups.dart';
import 'package:camimg/adjust/brow_shape.dart';
import 'package:camimg/adjust/edit_doc.dart';
import 'package:camimg/adjust/face_anchor.dart';
import 'package:camimg/adjust/face_features.dart';
import 'package:camimg/adjust/face_warp.dart';
import 'package:camimg/adjust/module_preview.dart';
import 'package:camimg/adjust/portrait_groups.dart';
import 'package:camimg/adjust/portrait_items.dart';
import 'package:camimg/adjust/seg_mask.dart';
import 'package:flutter_test/flutter_test.dart';

import 'face_fixture.dart';

/// 人像工作区的**结构**测试。
///
/// 守的是四件事：
/// 1. 分类表必须把所有美颜参数各覆盖一次——漏一项就等于那一项从界面上
///    消失，而 Dart 不会报错；
/// 2. 底部模块栏里不能再出现「美颜」；
/// 3. 自动检测到的锚点只能作为预览/导出的补充，不许改写文档；
/// 4. 面部重塑那十一项只有一个来源（位移场），别把置灰规则写反。
void main() {
  group('人像分类表', () {
    test('十四个分类，按「要解决什么问题」排', () {
      // v1.3.24 换了分法：原来按**部位**（皮肤 / 面部 / 妆容 / 身形 / 环境），
      // 现在按**任务**（祛瑕疵 / 祛纹 / 肤色 / 面部重塑 …）。
      //
      // 分法的差别不在名字，而在读界面的成本：任务名是用户脑子里现成的词
      // （「我有痘」→ 祛除瑕疵），部位名要用户先做一次映射（「痘算皮肤还是
      // 面部？」）。像素蛋糕那一类 App 用人像工作的人都是这套词。
      expect(
        portraitGroups.map((g) => g.title).toList(),
        [
          '人像预设',
          '皮肤美化',
          '祛除瑕疵',
          '祛纹',
          '丰盈提拉',
          '面部重塑',
          '眼部美化',
          '眉形',
          '美妆',
          '祛妆',
          '牙齿美化',
          '表情管理',
          '身体塑形',
          '背景环境',
        ],
      );
    });

    test('人像预设是特殊格：不列参数，也不是二级分类', () {
      // 它给的是四档「一次性」的配方，不是一个可以逐项拖的问题。
      // 如果按 isNested 处理，subTabs 会退化成 bodyGroups（那是身形的），
      // 面板上就会出现在「人像预设」里选中「腰腿」这种荒谬状态。
      final p = portraitGroups[portraitPresetTab];
      expect(p.isPreset, isTrue);
      expect(p.isNested, isFalse);
      expect(p.keys, isEmpty);
      expect(p.subTabs, isEmpty);
      expect(portraitParams(portraitPresetTab), isEmpty);
    });

    test('二级结构只有四处：面部重塑 / 美妆 / 身体塑形 / 背景环境', () {
      // 美妆与背景环境是在补全那批里变成二级的：美妆 18 项、背景环境 13 项，
      // 平铺一格要横滑四次才能看到口红。判断依据仍然是**数据**（keys 为空
      // 且非预设），不是标题——标题是文案。
      const nestedTitles = {'面部重塑', '美妆', '身体塑形', '背景环境'};
      for (final g in portraitGroups) {
        final nested = nestedTitles.contains(g.title);
        expect(g.isNested, nested, reason: '${g.title} 的嵌套标记不对');
        if (nested) {
          expect(g.keys, isEmpty, reason: '${g.title} 自己不该再列参数');
          expect(g.subTabs, isNotEmpty, reason: '${g.title} 缺少二级分类');
        } else if (!g.isPreset) {
          expect(g.keys, isNotEmpty, reason: '${g.title} 没有参数');
        }
      }
    });

    test('眉形四档只画在「眉妆」那一页', () {
      // v1.3.32 之前判据是「这一格是不是美妆」，于是切到眼影 / 眼线 /
      // 口红时，顶上那四颗「原眉 平眉 挑眉 柳叶」照样常驻——当前页在改
      // 眼睛，眼睛上方一直挂着四个眉毛选项，用户会以为这一页也在改眉。
      //
      // 现在的判据是数据：哪一页含四档要写的键（browTint / browArch /
      // browWeight / browTone），四档才画在哪一页。
      final makeup = portraitGroups.firstWhere((g) => g.title == '美妆');
      final flags = <String, bool>{
        for (var i = 0; i < makeup.subTabs.length; i++)
          makeup.subTabs[i].title: showsBrowShapeRow(makeup, i),
      };
      expect(flags, {
        '眉妆': true,
        '眼妆': false,
        '唇颊': false,
        '特效': false,
      });
      // 非二级页一律不画：眉形格那五根是几何滑杆，不是这四档。
      final shape = portraitGroups.firstWhere((g) => g.title == '眉形');
      expect(showsBrowShapeRow(shape, 0), isFalse);

      // 数据前提：四档要写的键必须都在眉妆页里，别的页一个都不许有。
      final browPage = makeup.subTabs.firstWhere((s) => s.title == '眉妆');
      expect(browPage.keys.toSet().containsAll(browShapeKeys), isTrue,
          reason: '眉妆页缺四档要写的键：点了会有字段被静默丢掉');
      for (final s in makeup.subTabs.where((s) => s.title != '眉妆')) {
        expect(s.keys.any(browShapeKeys.contains), isFalse,
            reason: '${s.title} 混进了眉妆键：四档会跟着它常驻');
      }
    });

    test('面部重塑三层：脸型 / 鼻子 / 嘴唇，共 26 项', () {
      // 分层依据仍是「从上到下」：先整张脸，再鼻子（脸的中央），再嘴。
      // 眼睛与眉毛各自成了分类——它们是脸上最常被单独讨论的两处，
      // 混进「面部重塑」会让这一格变成四十项，项行要横滑三屏。
      final face = portraitGroups.firstWhere((g) => g.title == '面部重塑');
      expect(
        face.subTabs.map((s) => s.title).toList(),
        ['脸型', '鼻子', '嘴唇'],
      );
      // 每层至少两项：一项一层的二级分类不如直接摊平。
      for (final s in face.subTabs) {
        expect(s.keys.length, greaterThanOrEqualTo(2), reason: '${s.title} 只有一项');
      }
      // v1.3.34 从 24 变 26：脸型补了「双下巴」与「下颌线」——两者都在
      // 下颌那一圈，和原来那十一项同属「改骨相」。
      expect([for (final s in face.subTabs) ...s.keys].length, 26);
      // 微笑从「嘴唇」移到了「表情管理」：它改的是嘴角弧度这件事本身，
      // 和唇厚唇峰不是一类操作。
      expect(
        face.subTabs.expand((s) => s.keys).contains('smile'),
        isFalse,
        reason: '微笑属于表情管理',
      );
    });

    test('身体塑形用 usesBodyGroups 取二级，不靠标题', () {
      final body = portraitGroups[portraitBodyTab];
      expect(body.usesBodyGroups, isTrue);
      final inBody = {for (final g in bodyGroups) ...g.keys};
      final schema = AdjustSchema.of(AdjustGroup.body).map((p) => p.key).toSet();
      expect(inBody, schema, reason: '身形分组与参数表不一致');
      // 四个二级分类合起来就是全部 16 项，不重不漏。
      final all = [for (final g in bodyGroups) ...g.keys];
      expect(all.toSet().length, all.length);
      // 二级分类从 bodyGroups 现转，标题顺序必须一致。
      expect(
        body.subTabs.map((s) => s.title).toList(),
        bodyGroups.map((g) => g.title).toList(),
      );
      // 别的分类都不许打开这个开关。
      for (final g in portraitGroups) {
        if (g.title == '身体塑形') continue;
        expect(g.usesBodyGroups, isFalse, reason: '${g.title} 不该取身形分组');
      }
    });

    test('恰好覆盖 adjust.beauty 的全部参数，不重不漏', () {
      // 参数表的顺序就是槽位顺序，分类只负责「界面上怎么摆」。
      // 身体塑形是二级分类，它的参数属于 AdjustGroup.body，不参与这里的比对。
      final beauty =
          AdjustSchema.of(AdjustGroup.beauty).map((p) => p.key).toSet();
      final inGroups = <String>[
        for (final g in portraitGroups)
          if (!g.isNested && !g.isPreset) ...g.keys,
        for (final g in portraitGroups)
          if (g.isNested && g.title != '身体塑形')
            for (final s in g.subTabs) ...s.keys,
      ];

      expect(inGroups.toSet().length, inGroups.length, reason: '有参数被分到两个分类里');
      expect(inGroups.toSet(), beauty, reason: '分类表与参数表不一致');
      expect(inGroups.length, beauty.length);
    });

    test('每个键都能在 schema 里查到（名字打错会静默丢一行）', () {
      for (final g in portraitGroups) {
        for (final k in g.keys) {
          expect(AdjustSchema.byKey.containsKey(k), isTrue, reason: '未知参数键：$k');
        }
        for (final s in g.subTabs) {
          for (final k in s.keys) {
            expect(AdjustSchema.byKey.containsKey(k), isTrue, reason: '未知参数键：$k');
          }
        }
      }
    });

    test('参数标签两两不同（项行里出现两个同名项就说不清了）', () {
      // v1.3.34 踩过：新加的「下颌线」与既有的 `jawSlim` 同名，项行里
      // 一前一后两个「下颌线」，用户不知道点哪个；测试脚本也一样——
      // 拖前一个（位移场收窄），量出来的是「脸变窄、头发被搬走」，
      // 而新参数一个像素都没动，还以为是算法没生效。
      final seen = <String, String>{};
      for (final p in AdjustSchema.params) {
        final prev = seen[p.label];
        expect(prev, isNull,
            reason: '「${p.label}」被 $prev 和 ${p.key} 同时使用');
        seen[p.label] = p.key;
      }
    });

    test('每个键都有图标（项行没有图标会退化成一行小字）', () {
      // 回退到 Icons.tune 不会崩，但那一格就变成了「一个旋钮」——
      // 用户看不出那是什么。这条守着「加了参数别忘了配图标」。
      final missing = <String>[];
      for (final g in portraitGroups) {
        for (final k in g.keys) {
          if (!portraitItemIcons.containsKey(k)) missing.add(k);
        }
        for (final s in g.subTabs) {
          for (final k in s.keys) {
            if (!portraitItemIcons.containsKey(k)) missing.add(k);
          }
        }
      }
      for (final g in bodyGroups) {
        for (final k in g.keys) {
          if (!portraitItemIcons.containsKey(k)) missing.add(k);
        }
      }
      expect(missing, isEmpty, reason: '这些键没有图标：$missing');
    });

    test('皮肤美化不含任何需要人脸锚点的参数', () {
      // 没有锚点时五官项整组被 uFaceOn 门控，放进「皮肤美化」页会变成
      // 「推了没反应」——那正是上一版被判成 bug 的体验。
      final needsFace = {
        for (final k in FaceWarpGeometry.keys) k,
        'brightEyes',
        'darkCircle',
        'teethWhite',
        'blush',
        'sculpt',
        'lipTint',
        'lipHue',
        ...browShapeKeys,
      };
      final skin = portraitGroups.firstWhere((g) => g.title == '皮肤美化');
      for (final k in skin.keys) {
        expect(needsFace.contains(k), isFalse, reason: '$k 需要人脸，不该在皮肤美化');
      }
    });

    test('portraitParams 的顺序与 keys 一致', () {
      for (var i = 0; i < portraitGroups.length; i++) {
        final g = portraitGroups[i];
        if (g.isPreset) {
          expect(portraitParams(i), isEmpty);
          continue;
        }
        if (g.isNested) {
          if (g.subTabs.isEmpty) continue;
          for (var s = 0; s < g.subTabs.length; s++) {
            expect(
              portraitParams(i, sub: s).map((p) => p.key).toList(),
              g.subTabs[s].keys,
              reason: '${g.title} 第 $s 段取错了参数',
            );
          }
        } else {
          expect(
            portraitParams(i).map((p) => p.key).toList(),
            g.keys,
          );
        }
      }
    });

    test('二级下标越界时钳到最后一层，不是崩', () {
      // 切换一级分类时下标会归零，但万一有人从别处塞进一个大数
      // （比如以后加/删了一层），界面该退到最后一层而不是抛异常。
      for (var i = 0; i < portraitGroups.length; i++) {
        if (!portraitGroups[i].isNested) continue;
        expect(() => portraitParams(i, sub: 99), returnsNormally);
        expect(
          portraitParams(i, sub: 99).map((p) => p.key).toList(),
          portraitGroups[i].subTabs.last.keys,
        );
      }
    });

    test('位移场专属参数不包含有解析式降级的两项', () {
      // 瘦脸 / 大眼在没有地标时还能走着色器里的解析式实现，所以它们
      // 不该被置灰；其余十一项没有地标就真的算不出来。
      expect(portraitFieldOnlyKeys.contains('slimFace'), isFalse);
      expect(portraitFieldOnlyKeys.contains('bigEyes'), isFalse);
      expect(portraitFieldOnlyKeys.length, FaceWarpGeometry.keys.length - 2);
      // 而且它们必须都在「走位移场」的那几格里——否则置灰规则会落到
      // 没人看的分类上（比如把它们分进「皮肤美化」，那里整组不置灰，
      // 表现就是「拖了没反应」）。
      //
      // 走位移场的格子有五格：面部重塑 / 眼部美化 / 眉形 / 丰盈提拉 /
      // 表情管理。`cheekbone` 与 `smile` 也在 FaceWarpGeometry 里（前者
      // 跟着位移场一起烘，后者改嘴角弧度），所以不能只查前三格。
      final geoKeys = <String>{
        for (final t in portraitGroups.firstWhere((g) => g.title == '面部重塑').subTabs)
          ...t.keys,
        ...portraitGroups.firstWhere((g) => g.title == '眼部美化').keys,
        ...portraitGroups.firstWhere((g) => g.title == '眉形').keys,
        ...portraitGroups.firstWhere((g) => g.title == '丰盈提拉').keys,
        ...portraitGroups.firstWhere((g) => g.title == '表情管理').keys,
      };
      expect(geoKeys.containsAll(portraitFieldOnlyKeys), isTrue);
    });
  });

  group('底部模块栏', () {
    test('不再包含美颜（人像已独立成自己的入口）', () {
      expect(moduleBarItems.contains(EditModule.beauty), isFalse);
    });

    test('其余模块一个不少，顺序不变', () {
      final expected = EditModule.values.where((m) => m != EditModule.beauty);
      expect(moduleBarItems, expected.toList());
    });
  });

  group('AI 检测结果的注入', () {
    const anchor = FaceAnchor(x: 0.52, y: 0.38, eye: 0.13);

    test('文档里没有锚点时补上', () {
      final out = withDetectedFace(EditDoc.zero, anchor);
      expect(out.face, anchor);
    });

    test('文档里已有锚点时以文档为准', () {
      const manual = FaceAnchor(x: 0.2, y: 0.2, eye: 0.08, manual: true);
      final doc = EditDoc.zero.copyWith(face: manual);
      final out = withDetectedFace(doc, anchor);
      expect(out.face, manual);
    });

    test('没有检测结果时原样返回', () {
      expect(withDetectedFace(EditDoc.zero, null), EditDoc.zero);
    });

    test('不改动传入的文档（纯函数）', () {
      final doc = EditDoc.zero;
      withDetectedFace(doc, anchor);
      expect(doc.face, isNull);
    });

    test('地标与锚点各自独立注入', () {
      // 老照片可能存了锚点却没有地标（1.3.16 之前记的），这时应该补上地标，
      // 否则那些照片的面部重塑永远只能走降级路径。
      final doc = EditDoc.zero.copyWith(face: anchor);
      final ff = syntheticFeatures();
      final out = withDetectedFace(doc, anchor, ff);
      expect(out.face, anchor);
      expect(out.faceFeatures, ff);

      // 反过来：有地标没锚点时，两个都该补上。
      final out2 = withDetectedFace(EditDoc.zero, anchor, ff);
      expect(out2.face, anchor);
      expect(out2.faceFeatures, ff);

      // 文档里已有地标时不许被自动结果盖掉。
      final doc2 = EditDoc.zero.copyWith(faceFeatures: ff);
      final other = syntheticFeatures(shift: 0.02);
      final out3 = withDetectedFace(doc2, anchor, other);
      expect(out3.faceFeatures, ff);
    });
  });

  group('地标的持久化', () {
    test('JSON 往返后逐点一致', () {
      final ff = syntheticFeatures();
      final back = FaceFeatures.fromJson(ff.toJson());
      expect(back, ff);
      // 序列化长度必须等于点数：少一个点就是某个算子读到别人的坐标，
      // 表现是「一拖眉长，眼睛跟着动」。
      expect((back.toJson()['p'] as List).length, FaceFeatures.pointCount * 2);
    });

    test('旧的 22 点文档读得回来，眼角与眉端按瞳距推算', () {
      // v1.3.17/18 存的记录只有 22 个点。升级之后**不能整条作废**——
      // 用户之前存的人像编辑会全部失效。缺的八个点按瞳距推：眼宽 ≈ 0.48
      // 个瞳距，眉长 ≈ 0.70 个瞳距，比例取自真人正脸。
      final ff = syntheticFeatures();
      final full = ff.toJson()['p'] as List;
      final legacy = <dynamic>[
        ...full.take(22 * 2),
      ];
      final back = FaceFeatures.fromJson({'v': 1, 'p': legacy});
      expect(back.eyeLeft, ff.eyeLeft);
      expect(back.isValid, isTrue);
      // 内眼角在眼中心**靠中轴**的一侧，外眼角在外侧。
      expect(back.eyeInnerLeft.dx, greaterThan(back.eyeLeft.dx));
      expect(back.eyeOuterLeft.dx, lessThan(back.eyeLeft.dx));
      expect(back.eyeInnerRight.dx, lessThan(back.eyeRight.dx));
      expect(back.eyeOuterRight.dx, greaterThan(back.eyeRight.dx));
      // 眉头靠中轴、眉尾在外侧，且眉尾离眉峰更远。
      expect(back.browHeadLeft.dx, greaterThan(back.browTailLeft.dx));
      expect((back.browTailLeft.dx - back.browLeft.dx).abs(),
          greaterThan((back.browHeadLeft.dx - back.browLeft.dx).abs()));
    });

    test('点数不够的文档仍然当坏数据', () {
      expect(
        () => FaceFeatures.fromJson({
          'v': 1,
          'p': [for (var i = 0; i < 21 * 2; i++) 0.1],
        }),
        throwsFormatException,
      );
    });

    test('文档里能存能读', () {
      final ff = syntheticFeatures();
      final doc = EditDoc.zero.copyWith(faceFeatures: ff);
      final back = EditDoc.fromJson(doc.toJson());
      expect(back.faceFeatures, ff);
    });

    test('没有地标的老文档读回来是 null，不抛异常', () {
      final doc = EditDoc.fromJson({'adjustments': <String, double>{}});
      expect(doc.faceFeatures, isNull);
    });

    test('坏掉的地标只丢自己，不影响整份文档', () {
      // 半截 JSON、字段缺失都算坏。整份读不出来等于用户打不开这张照片。
      final doc = EditDoc.fromJson({
        'adjustments': {'exposure': 0.5},
        'ff': {'v': 1, 'p': [0.1, 0.2]},
      });
      expect(doc.faceFeatures, isNull);
      expect(doc.adjustments.get('exposure'), 0.5);
    });

    test('分割掩码能存能读，且压缩进 sidecar 后不超过 2 KB', () {
      // 掩码跟着文档走，是为了「相框页 / 批量导出」这两个没有相机通道的
      // 渲染路径也能复现「只磨脸」。存不下就等于这三项在成品里失效。
      final grid = Uint8List(SegMask.size * SegMask.size);
      final s = SegMask.size;
      for (var y = 0; y < s; y++) {
        for (var x = 0; x < s; x++) {
          grid[y * s + x] = y < s ~/ 3 ? 0 : (y < s * 2 ~/ 3 ? 3 : 4);
        }
      }
      final doc = EditDoc.zero.copyWith(segGrid: grid);
      final json = doc.toJson();
      expect((json['sg'] as String).length, lessThan(2048));
      final back = EditDoc.fromJson(json);
      expect(back.segGrid, isNotNull);
      expect(back.segGrid!.length, grid.length);
      for (var i = 0; i < grid.length; i++) {
        expect(back.segGrid![i], grid[i]);
      }
    });

    test('坏掩码只丢自己，不影响整份文档', () {
      final doc = EditDoc.fromJson({
        'adjustments': {'exposure': 0.4},
        'sg': 'AAAA',
      });
      expect(doc.segGrid, isNull);
      expect(doc.adjustments.get('exposure'), 0.4);
    });

    test('signature 对画幅比敏感（换画幅必须重烘位移场）', () {
      final ff = syntheticFeatures();
      expect(ff.signature(1.5), isNot(ff.signature(0.75)));
    });
  });
}
