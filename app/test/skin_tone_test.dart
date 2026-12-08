import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/portrait_groups.dart';
import 'package:camimg/adjust/skin_tone.dart';
import 'package:flutter_test/flutter_test.dart';

/// 肤色四档的**数据**契约。
///
/// 测的不是「哪个肤色好看」（那要看真机截图），而是几条一旦写错就会静默
/// 失效的性质：四档不是同一档的四级浓度、每档写满四个键、值落在参数范围
/// 内、键属于美颜组、只在皮肤美化那一格出现。
void main() {
  group('四档的骨架', () {
    test('四档、id 唯一、标题两字', () {
      expect(skinTones.length, 4);
      expect({for (final s in skinTones) s.id}.length, 4);
      for (final s in skinTones) {
        expect(s.title.length, 2, reason: '${s.id} 的标题超过两个字，360dp 上会换行');
        expect(s.tip.isNotEmpty, isTrue);
      }
    });

    test('每档都写满四个键，包括小值', () {
      // 切档能互相覆盖的前提：从「粉白」切到「自然」时，如果 skinWarm
      // 没被写回一个正值，自然档会带着粉白的冷调——用户看到的是
      // 「点自然没反应」。
      for (final s in skinTones) {
        expect(s.values.keys.toSet(), skinToneKeys,
            reason: '${s.id} 没有写满四个键，切档会残留上一档的值');
      }
      expect(skinToneKeys.length, 4);
    });
  });

  group('键与值', () {
    test('每个键都在 schema 里、属于美颜组', () {
      for (final k in skinToneKeys) {
        final p = AdjustSchema.byKey[k];
        expect(p, isNotNull, reason: '$k 不在参数表里');
        expect(p!.group, AdjustGroup.beauty, reason: '$k 不在美颜组');
      }
    });

    test('值都在参数范围内，且不取两端极限', () {
      for (final s in skinTones) {
        for (final e in s.values.entries) {
          final p = AdjustSchema.byKey[e.key]!;
          expect(e.value, greaterThanOrEqualTo(p.min),
              reason: '${s.id}.${e.key} 低于下限');
          expect(e.value, lessThanOrEqualTo(p.max),
              reason: '${s.id}.${e.key} 高于上限');
          expect(e.value.abs(), lessThan(p.max.abs()),
              reason: '${s.id}.${e.key} 取到了极限值');
        }
      }
    });

    test('四档不是同一档的四级浓度：四个维度两两不同', () {
      final seen = <String>{};
      for (final s in skinTones) {
        final k = [
          for (final key in (skinToneKeys.toList()..sort())) s.values[key],
        ].join('/');
        expect(seen.add(k), isTrue, reason: '${s.id} 与另一档的参数完全一样');
      }
      expect(seen.length, 4);
    });

    test('冷暖分成两头：粉白偏冷、暖白与健康偏暖，且幅度拉得开', () {
      final pink = skinToneById('porcelain')!;
      final warm = skinToneById('warmWhite')!;
      final healthy = skinToneById('healthy')!;
      // 色温滑杆在着色器里乘 0.060（R）/ -0.038（B），±10 只有 6 级色差，
      // 真机上读不出来。所以两头都必须越过 ±14。
      expect(pink.values['skinWarm']!, lessThanOrEqualTo(-14));
      expect(warm.values['skinWarm']!, greaterThanOrEqualTo(14));
      expect(healthy.values['skinWarm']!, greaterThanOrEqualTo(28));
    });

    test('美白跨度够大，但都没有推到极限', () {
      final whites = [for (final s in skinTones) s.values['skinWhiten']!];
      expect(whites.reduce((a, b) => a > b ? a : b), greaterThanOrEqualTo(30));
      expect(whites.reduce((a, b) => a < b ? a : b), lessThanOrEqualTo(8));
      // 不推到 60 以上：再往上眼白与牙齿会跟着泛白（皮肤权重在五官边界
      // 有软过渡），整张脸变成一片奶白。
      for (final v in whites) {
        expect(v, lessThan(60));
      }
    });

    test('另外三档都比自然档更「有颜色」', () {
      final natural = skinToneById('natural')!;
      // 只比**色温**。美白不能拿来比：健康档的美白是 6，比自然档的 20
      // 还低——它承诺的是「晒过的蜜色」，提亮过头就不蜜了。第一版断言
      // 拿美白一起比，健康档直接把它顶红。
      for (final s in skinTones) {
        if (s.id == 'natural') continue;
        expect(s.values['skinWarm']!.abs(),
            greaterThan(natural.values['skinWarm']!.abs()),
            reason: '${s.id} 的冷暖不比自然档明显，那一档就没有意义');
      }
      // 自然档也不能是「最亮的」：它只承诺清理，不承诺变白。
      final whiten = [for (final s in skinTones) s.values['skinWhiten']!];
      expect(natural.values['skinWhiten']!, lessThan(whiten.reduce(
          (a, b) => a > b ? a : b)));
    });
  });

  group('辅助函数', () {
    test('并集等于四档的键合集', () {
      final all = <String>{};
      for (final s in skinTones) {
        all.addAll(s.values.keys);
      }
      expect(skinToneKeys, all);
    });

    test('按 id 查找，找不到返回 null 而不是抛', () {
      expect(skinToneById('porcelain')!.title, '粉白');
      expect(skinToneById('不存在'), isNull);
    });

    test('匹配是按值算的：改一根滑杆就不亮', () {
      final pink = skinToneById('porcelain')!;
      final eff = <String, double>{
        for (final e in pink.values.entries) e.key: e.value,
      };
      expect(skinToneMatches(pink, (k) => eff[k] ?? 0), isTrue);

      // 推一下色温，这颗胶囊必须自己灭掉——否则它会一直宣称一个已经
      // 不成立的色感，比不亮更糟。
      eff['skinWarm'] = eff['skinWarm']! + 6;
      expect(skinToneMatches(pink, (k) => eff[k] ?? 0), isFalse);
    });

    test('容差是 0.5：整数档的浮点尾巴不该让胶囊自己灭掉', () {
      final natural = skinToneById('natural')!;
      final eff = <String, double>{
        for (final e in natural.values.entries) e.key: e.value + 0.3,
      };
      expect(skinToneMatches(natural, (k) => eff[k] ?? 0), isTrue);
    });
  });

  group('出现在哪一格', () {
    test('只在皮肤美化，别的格一颗都不许有', () {
      // 「跟随哪一格」这类错误看代码很难发现：眉形四档当年是四个二级页
      // 全常驻，一直没人察觉，直到用户说「切到眼影上面还挂着眉毛」。
      final hits = [
        for (final g in portraitGroups)
          if (showsSkinToneRow(g)) g.title,
      ];
      expect(hits, ['皮肤美化']);
    });

    test('皮肤美化这一格确实包含四档要写的全部键', () {
      final skin = portraitGroups.firstWhere((g) => g.title == '皮肤美化');
      expect(skin.keys.toSet().containsAll(skinToneKeys), isTrue);
    });
  });
}
