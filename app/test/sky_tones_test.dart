import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/portrait_groups.dart';
import 'package:camimg/adjust/sky_tones.dart';
import 'package:flutter_test/flutter_test.dart';

/// 天色四档的**数据**契约。
///
/// 测的不是「哪个天色好看」（那要看截图），而是几条一错就静默失效的
/// 性质：每档写满三个键、`skyTone` 的取值必须落在着色器那三处 if 的
/// 区间里、只有「背景环境 · 天空」这一页出现。
void main() {
  group('四档的骨架', () {
    test('四档、id 唯一、标题两字', () {
      expect(skyTones.length, 4);
      expect({for (final s in skyTones) s.id}.length, 4);
      for (final s in skyTones) {
        expect(s.title.length, 2, reason: '${s.id} 的标题超过两个字，360dp 上会换行');
        expect(s.tip.isNotEmpty, isTrue);
      }
    });

    test('每档都写满三个键', () {
      // 切档能互相覆盖的前提：从「黄昏」切到「晴空」时如果 skyAmt 没被
      // 写回 85，而上一档是 0，用户看到的是「点晴空没反应」。
      for (final s in skyTones) {
        expect(s.values.keys.toSet(), skyToneKeys,
            reason: '${s.id} 没有写满三个键，切档会残留上一档的值');
      }
      expect(skyToneKeys.length, 3);
    });
  });

  group('键与值', () {
    test('每个键都在 schema 里、属于美颜组', () {
      for (final k in skyToneKeys) {
        final p = AdjustSchema.byKey[k];
        expect(p, isNotNull, reason: '$k 不在参数表里');
        expect(p!.group, AdjustGroup.beauty, reason: '$k 不在美颜组');
      }
    });

    test('值都在参数范围内；除 skyTone 外不取两端极限', () {
      for (final s in skyTones) {
        for (final e in s.values.entries) {
          final p = AdjustSchema.byKey[e.key]!;
          expect(e.value, greaterThanOrEqualTo(p.min),
              reason: '${s.id}.${e.key} 低于下限');
          expect(e.value, lessThanOrEqualTo(p.max),
              reason: '${s.id}.${e.key} 高于上限');
          // skyTone 是**档位编码**，100 是「第四档」而不是「强度拉满」，
          // 取到上限是正常的。其余两个是强度，拉到极限就没有余地了。
          if (e.key == 'skyTone') continue;
          expect(e.value.abs(), lessThan(p.max.abs()),
              reason: '${s.id}.${e.key} 取到了极限值');
        }
      }
    });

    test('四档两两不同', () {
      final seen = <String>{};
      for (final s in skyTones) {
        final k = [
          for (final key in (skyToneKeys.toList()..sort())) s.values[key],
        ].join('/');
        expect(seen.add(k), isTrue, reason: '${s.id} 与另一档的参数完全一样');
      }
      expect(seen.length, 4);
    });

    test('skyTone 的档位值必须落在着色器三段 if 的区间里', () {
      // 着色器里是：
      //   tone > 16.7 → 黄昏；> 50 → 阴天；> 83.3 → 夜空；否则晴空。
      // 档位值一动而这三处阈值没跟着改，表现是「点阴天出来黄昏」——
      // 画面照变、胶囊照亮，只有对着四张截图比对才发现。
      //
      // 第一档是闭区间左端（0 就是晴空），其余三档左开右闭。
      final bounds = [
        (-1.0, 16.7), // 晴空
        (16.7, 50.0), // 黄昏
        (50.0, 83.3), // 阴天
        (83.3, 100.0), // 夜空
      ];
      for (var i = 0; i < skyTones.length; i++) {
        final v = skyTones[i].values['skyTone']!;
        expect(v, greaterThan(bounds[i].$1),
            reason: '${skyTones[i].id} 的档位落进了上一档的区间');
        expect(v, lessThanOrEqualTo(bounds[i].$2),
            reason: '${skyTones[i].id} 的档位落进了下一档的区间');
      }
    });

    test('skyTone 必须是整数：滑杆是整数档', () {
      // 写成 33.3 会被四舍五入成 33，胶囊点完之后自己就不亮了
      // （匹配容差只有 0.5）。
      for (final s in skyTones) {
        final v = s.values['skyTone']!;
        expect(v, v.roundToDouble(), reason: '${s.id} 的 skyTone=$v 不是整数');
      }
    });

    test('强度都在 60 以上：点完必须看得见', () {
      for (final s in skyTones) {
        expect(s.values['skyAmt']!, greaterThanOrEqualTo(60),
            reason: '${s.id} 的强度太低，点下去像没反应');
        expect(s.values['skyAmt']!, lessThanOrEqualTo(95),
            reason: '${s.id} 的强度拉满，边缘（树梢/发丝）会露出旧天');
      }
    });

    test('浓度分档：阴天最淡、晴空最浓', () {
      final clear = skyToneById('clear')!;
      final overcast = skyToneById('overcast')!;
      final depths = [for (final s in skyTones) s.values['skyDepth']!];
      expect(clear.values['skyDepth']!, depths.reduce((a, b) => a > b ? a : b),
          reason: '晴空要最浓：天不蓝就看不出换过');
      expect(overcast.values['skyDepth']!,
          depths.reduce((a, b) => a < b ? a : b),
          reason: '阴天要最淡：灰天本来就没什么色');
    });
  });

  group('辅助函数', () {
    test('并集等于四档的键合集', () {
      final all = <String>{};
      for (final s in skyTones) {
        all.addAll(s.values.keys);
      }
      expect(skyToneKeys, all);
    });

    test('按 id 查找，找不到返回 null 而不是抛', () {
      expect(skyToneById('dusk')!.title, '黄昏');
      expect(skyToneById('不存在'), isNull);
    });

    test('匹配是按值算的：改一根滑杆就不亮', () {
      final dusk = skyToneById('dusk')!;
      final eff = <String, double>{
        for (final e in dusk.values.entries) e.key: e.value,
      };
      expect(skyToneMatches(dusk, (k) => eff[k] ?? 0), isTrue);

      eff['skyAmt'] = eff['skyAmt']! - 20;
      expect(skyToneMatches(dusk, (k) => eff[k] ?? 0), isFalse);
    });

    test('容差是 0.5：整数档的浮点尾巴不该让胶囊自己灭掉', () {
      final night = skyToneById('night')!;
      final eff = <String, double>{
        for (final e in night.values.entries) e.key: e.value + 0.3,
      };
      expect(skyToneMatches(night, (k) => eff[k] ?? 0), isTrue);
    });
  });

  group('出现在哪一页', () {
    test('只在「背景环境 · 天空」这一页，别的二级页一颗都不许有', () {
      // 「跟随哪一页」这类错误看代码很难发现：眉形四档当年是四个二级页
      // 全常驻，一直没人察觉，直到用户说「切到眼影上面还挂着眉毛」。
      final hits = <String>[];
      for (var t = 0; t < portraitGroups.length; t++) {
        final g = portraitGroups[t];
        if (!g.isNested) {
          if (showsSkyToneRow(portraitParams(t).map((p) => p.key))) {
            hits.add(g.title);
          }
          continue;
        }
        for (var s = 0; s < g.subs.length; s++) {
          if (showsSkyToneRow(
              portraitParams(t, sub: s).map((p) => p.key))) {
            hits.add('${g.title}·${g.subs[s].title}');
          }
        }
      }
      expect(hits, ['背景环境·天空']);
    });

    test('天空这一页确实包含三档要写的全部键', () {
      final t = portraitGroups.indexWhere((g) => g.title == '背景环境');
      expect(t, greaterThanOrEqualTo(0));
      final g = portraitGroups[t];
      final s = g.subs.indexWhere((x) => x.title == '天空');
      expect(s, greaterThanOrEqualTo(0), reason: '背景环境里没有「天空」二级页');
      final keys = portraitParams(t, sub: s).map((p) => p.key).toSet();
      expect(keys.containsAll(skyToneKeys), isTrue);
    });
  });
}
