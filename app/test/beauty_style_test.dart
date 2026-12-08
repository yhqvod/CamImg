import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/beauty_style.dart';
import 'package:flutter/material.dart' show Icons;
import 'package:flutter_test/flutter_test.dart';

/// 一键风格档的四条硬约束。
///
/// 这些东西全是**数据**，写错了编译器不会说话：一个拼错的键在
/// `AdjustSchema.byKey[k]!` 上会抛、但只有在用户点那一档时才抛；一个越界
/// 的值会被着色器钳住，表现为「点了没反应」；一个属于 body 组的键会让
/// 一档效果取决于照片里有没有拍到腿（身形参数没有人体锚点就是无效的）。
void main() {
  final schemaKeys = {for (final p in AdjustSchema.params) p.key};

  group('四档的骨架', () {
    test('四档，id 与标题都不重复', () {
      expect(beautyStyles.length, 4);
      expect({for (final s in beautyStyles) s.id}.length, 4);
      expect({for (final s in beautyStyles) s.title}.length, 4);
    });

    test('标题是两个字：四颗胶囊要在 360dp 上一行放得下', () {
      for (final s in beautyStyles) {
        // 两到三个字：新的四个词里三个是三字（原生肌 / 质感和 / 奶油肌），
        // 「写真」两字。三字胶囊在 360dp 上四颗一行仍然放得下（
        // AdaptiveChipRow 兜住换行），所以不是「必须两字」。
        expect(s.title.length, inInclusiveRange(2, 3),
            reason: '${s.id} 的标题「${s.title}」太长');
      }
    });

    test('每档都有一句说明，且至少动 7 项', () {
      for (final s in beautyStyles) {
        expect(s.tip.trim(), isNotEmpty, reason: '${s.id} 没有说明');
        // 少于 7 项就不配叫「一键」——用户自己拖也差不了几下。
        expect(s.count, greaterThanOrEqualTo(7), reason: '${s.id} 只有 ${s.count} 项');
      }
    });
  });

  group('键与值', () {
    test('每个键都存在于参数表', () {
      for (final s in beautyStyles) {
        for (final k in s.values.keys) {
          expect(schemaKeys.contains(k), isTrue,
              reason: '${s.id} 里的「$k」不在 AdjustSchema 里');
        }
      }
    });

    test('每个键都属于美颜组——一键风格只管脸', () {
      for (final s in beautyStyles) {
        for (final k in s.values.keys) {
          final p = AdjustSchema.byKey[k]!;
          // 身形（body）要人体锚点、环境（bgBlur 等）要分割掩码，都不在
          // 这一档的语义里；光线与颜色组更不该被一键改掉。
          expect(p.group, AdjustGroup.beauty, reason: '${s.id} 的「$k」在 ${p.group}');
        }
      }
    });

    test('值都在参数范围内', () {
      for (final s in beautyStyles) {
        for (final e in s.values.entries) {
          final p = AdjustSchema.byKey[e.key]!;
          expect(e.value, inInclusiveRange(p.min, p.max),
              reason: '${s.id} 的「${e.key}」= ${e.value}，范围 ${p.min}..${p.max}');
        }
      }
    });

    test('值不取极限：预设是「明显但不像修过」', () {
      for (final s in beautyStyles) {
        for (final e in s.values.entries) {
          final p = AdjustSchema.byKey[e.key]!;
          // 100 是演示用的极限值（真人脸上会假）。预设不许写满，也不许逼近——
          // 要留出用户自己往上推的空间。
          //
          // 上限 85 比几何类的直觉宽：颜色强度类（口红 / 腮红）的混合率还要
          // 乘一层选区与颜色判据，口红 amt=75 的实际覆盖只有五成，看上去才是
          // 「涂了一层」。几何类永远不会到这么高（最大的 sculpt 是 58）。
          expect(e.value, lessThan(p.max),
              reason: '${s.id} 的「${e.key}」写满了参数上限');
          expect(e.value, lessThanOrEqualTo(85),
              reason: '${s.id} 的「${e.key}」= ${e.value} 太接近极限');
          expect(e.value, greaterThanOrEqualTo(-15),
              reason: '${s.id} 的「${e.key}」= ${e.value} 太小');
        }
      }
    });

    test('不写默认值：只列真的会变的键', () {
      for (final s in beautyStyles) {
        for (final e in s.values.entries) {
          final p = AdjustSchema.byKey[e.key]!;
          expect(e.value, isNot(p.def),
              reason: '${s.id} 里的「${e.key}」写的就是默认值，白占一项计数');
        }
      }
    });
  });

  group('四档不是同一件事的四级强度', () {
    Set<String> keys(String id) => beautyStyleById(id)!.values.keys.toSet();

    test('原生肌不碰光影、不碰妆：连立体都不给', () {
      final k = keys('natural');
      expect(k.contains('sculpt'), isFalse);
      expect(k.contains('blush'), isFalse);
      expect(k.contains('lipTint'), isFalse);
      // 丰盈六项一项都不该有——那是「质感和」开始才有的事。
      for (final f in ['foreheadFull', 'eyeSocket', 'cheekFull', 'nasolabial', 'chinFull']) {
        expect(k.contains(f), isFalse, reason: '原生肌档不该有 $f');
      }
    });

    test('奶油肌靠「皮肤 + 阴影」而不是靠改轮廓：V 脸 / 大眼严格为 0', () {
      // 这一档原来是「立体」（只重排明暗、不动轮廓）。改成奶油肌之后
      // 允许一点点瘦脸（8）——奶油肌是「脸小一点、皮肤柔」，不是「换了个人」；
      // 但 V 脸 / 大眼 / 下颌这类**风格化**操作仍然一项都不许有。
      final k = keys('sculpt');
      for (final geo in ['bigEyes', 'vFace', 'jawSlim', 'chinLength']) {
        expect(k.contains(geo), isFalse, reason: '奶油肌档不该动 $geo');
      }
      // 而且要真的有「柔」和「浅」：磨皮、匀肤、丰盈都得在。
      expect(k.contains('skinSmooth'), isTrue);
      expect(k.contains('skinEven'), isTrue);
      expect(k.contains('foreheadFull'), isTrue);
      expect(k.contains('nasolabial'), isTrue);
    });

    test('写真必须带妆', () {
      final k = keys('glam');
      expect(k.contains('blush'), isTrue);
      expect(k.contains('lipTint'), isTrue);
      expect(k.contains('teethWhite'), isTrue);
    });

    test('写真的口红要够显：真机上 32 看不出唇色变化', () {
      final v = beautyStyleById('glam')!.values;
      // 口红着色器会压 8% 亮度，32 时唇部饱和度从 0.655 掉到 0.608
      // （净效果是「看起来没涂」）。50 以上才真的改得了唇色。
      expect(v['lipTint']!, greaterThanOrEqualTo(50));
    });

    test('奶油肌必须把阴影填平：四项丰盈一起开', () {
      // 这条与「立体」时代正好相反，是这一轮改的**核心**。
      //
      // 立体档当年禁止同时开丰盈，因为 `sculpt` 做的是「中轴提亮 + 两侧
      // 压暗」，丰盈在几乎同一片区域提亮，会把压暗抵掉——那时的目标是
      // 「对比更强」。奶油肌的目标是**「没有硬阴影」**，所以要的正是
      // 这件事：`sculpt` 压到 26（只留一点点中间调提亮），四项丰盈一起
      // 把脸颊、眼窝、下巴的凹陷填平。
      final k = keys('sculpt');
      for (final f in ['foreheadFull', 'eyeSocket', 'cheekFull', 'chinFull']) {
        expect(k.contains(f), isTrue, reason: '奶油肌缺了 $f，阴影填不平');
      }
      // 而且 sculpt 不能高：58 那种强对比会在下颌拉出硬边，与「奶」相反。
      expect(beautyStyleById('sculpt')!.values['sculpt']!, lessThanOrEqualTo(30),
          reason: '奶油肌的 sculpt 压不住，就变成「立体」了');
    });

    test('四档的键集合两两不同', () {
      final sets = [for (final s in beautyStyles) s.values.keys.toSet()];
      for (var i = 0; i < sets.length; i++) {
        for (var j = i + 1; j < sets.length; j++) {
          expect(sets[i], isNot(sets[j]), reason:
              '${beautyStyles[i].id} 与 ${beautyStyles[j].id} 改的是同一批键');
        }
      }
    });

    test('皮肤力度随档递增，奶油肌最柔', () {
      final smooth = {
        for (final s in beautyStyles) s.id: s.values['skinSmooth'],
      };
      // 四档都动磨皮（一键风格一点皮肤都不动就没意义）。
      for (final s in beautyStyles) {
        expect(s.values.containsKey('skinSmooth'), isTrue, reason: '${s.id} 没有磨皮');
      }
      expect(smooth['natural']! < smooth['refined']!, isTrue);
      expect(smooth['refined']! < smooth['glam']!, isTrue);
      // 奶油肌是四档里皮肤最柔的一档（50），与写真（54）只差一点：
      // 写真的「硬」来自轮廓与妆，不来自磨皮，所以两者不该拉太开。
      // 这一条与「立体」时代正好相反——那时要求它比质感和轻。
      expect(smooth['sculpt']! > smooth['refined']!, isTrue);
      expect(smooth['sculpt']! >= 46, isTrue, reason: '奶油肌磨皮不到 46，谈不上「柔」');
    });

    test('每一档都设了质感参数：名字说质感，参数里就必须有质感', () {
      // 这一组守的是「四档只调磨皮力度」那个坑：
      // 皮肤质感（回加多少高频）与明暗平整（压多少低频色块）才是
      // 「原生 / 通透 / 奶油」三种观感的分水岭。四档里任何一个漏了，
      // 点它就只是换了一个磨皮档位，名字与效果对不上。
      // 四档里任何一个漏了皮肤质感，点它就只是换了个磨皮力度，
      // 名字与效果对不上。摘掉任意一档，这条测试必须变红。
      for (final s in beautyStyles) {
        expect(s.values.containsKey('skinDetail'), isTrue,
            reason: '${s.id}（${s.title}）没设皮肤质感，磨完 Texture 全靠 default');
      }
      // 明暗平整：原生肌不写（默认 0，切档时靠「上一档写过、这档没写」
      // 自动复位），另外三档必须显式给出——它们是靠压低频来做「奶油」
      // 和「通透」的。摘掉其中任一档必须变红。
      for (final id in ['refined', 'sculpt', 'glam']) {
        final s = beautyStyleById(id)!;
        expect(s.values.containsKey('skinLevel'), isTrue,
            reason: '$id（${s.title}）没设明暗平整，低频色块没人压');
      }
      expect(beautyStyleById('natural')!.values.containsKey('skinLevel'), isFalse,
          reason: '原生肌不碰光影，写 skinLevel 既多余又违反「不写默认值」');
    });

    test('质感的数值方向符合各档语义', () {
      final detail = {for (final s in beautyStyles) s.id: s.values['skinDetail']!};
      final level = {for (final s in beautyStyles) s.id: s.values['skinLevel']};
      // 奶油肌 = 最细腻：唯一一个皮肤质感为负的档（高频压到最低）。
      expect(detail['sculpt']!, lessThan(0),
          reason: '奶油肌要「柔滑」，皮肤质感必须是负值（压高频）');
      for (final id in ['natural', 'refined', 'glam']) {
        expect(detail[id]!, greaterThan(0),
            reason: '$id 要保住皮肤纹理，皮肤质感必须是正值（回加高频）');
      }
      // 「质感和」的名字就是纹理留着：它的高频回加必须比原生肌更高。
      expect(detail['refined']!, greaterThan(detail['natural']!));
      // 奶油肌 = 阴影最浅：明暗平整必须是另外三档最高。
      // 原生肌没写这一项（默认 0），按 0 参与比较。
      for (final id in ['refined', 'glam']) {
        expect(level['sculpt']!, greaterThan(level[id]!),
            reason: '奶油肌的明暗平整必须高于 $id，否则「没有硬阴影」落不了地');
      }
      expect(level['natural'] ?? 0, lessThan(level['sculpt']!));
    });
  });

  group('辅助函数', () {
    test('beautyStyleKeys 是四档的并集', () {
      final union = <String>{};
      for (final s in beautyStyles) {
        union.addAll(s.values.keys);
      }
      expect(beautyStyleKeys, union);
    });

    test('styleApplicableKeys 会滤掉禁用项，且保持原顺序', () {
      final s = beautyStyleById('glam')!;
      final disabled = {'blush', 'lipTint'};
      final keys = styleApplicableKeys(s, disabled);
      expect(keys.contains('blush'), isFalse);
      expect(keys.contains('lipTint'), isFalse);
      expect(keys.length, s.count - 2);
      // 顺序就是表里的顺序：滑杆与写值都靠它，乱序会让「先复位后写入」
      // 的语义变得依赖 Map 的迭代序。
      expect(keys, [
        for (final k in s.values.keys)
          if (!disabled.contains(k)) k,
      ]);
    });

    test('beautyStyleById 找不到时返回 null，不抛', () {
      expect(beautyStyleById('nope'), isNull);
      expect(beautyStyleById('refined')!.title, '质感和');
    });

    test('styleValueFor 把越界值夹回范围', () {
      const fake = BeautyStyle(
        id: 'fake',
        title: '假',
        icon: Icons.face,
        tip: '',
        values: {'slimFace': 400, 'lipWidth': -900},
      );
      expect(styleValueFor(fake, 'slimFace'), 100);
      expect(styleValueFor(fake, 'lipWidth'), -100);
    });
  });
}
