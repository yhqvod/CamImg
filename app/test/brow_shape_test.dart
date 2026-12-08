import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/brow_shape.dart';
import 'package:flutter_test/flutter_test.dart';

/// 眉形四档的**数据**契约。
///
/// 这里测的不是「值好不好看」（那要靠真机截图），而是几条一旦写错就会
/// 静默失效的性质：档与档不是同一个形状的四级浓度、每档写满四个键、
/// 值必须落在参数范围里、键必须真的存在于 schema 且属于美颜组。
void main() {
  group('四档的骨架', () {
    test('四档、id 唯一、标题两字', () {
      expect(browShapes.length, 4);
      expect({for (final s in browShapes) s.id}.length, 4);
      for (final s in browShapes) {
        expect(s.title.length, 2, reason: '${s.id} 的标题超过两个字，360dp 上会换行');
        expect(s.tip.isNotEmpty, isTrue);
      }
    });

    test('每档都写满四个键，包括值为 0 的', () {
      // 这一条是四档能互相覆盖的前提：从「柳叶」切到「原眉」，如果
      // browTone 没被写回 0，原眉会带着柳叶的冷灰眉色——用户看到的是
      // 「点原眉没反应」。
      for (final s in browShapes) {
        expect(s.values.keys.toSet(), browShapeKeys,
            reason: '${s.id} 没有写满四个键，切档会残留上一档的值');
      }
      expect(browShapeKeys.length, 4);
    });
  });

  group('键与值', () {
    test('每个键都在 schema 里、属于美颜组', () {
      for (final k in browShapeKeys) {
        final p = AdjustSchema.byKey[k];
        expect(p, isNotNull, reason: '$k 不在参数表里');
        expect(p!.group, AdjustGroup.beauty, reason: '$k 不在美颜组');
      }
    });

    test('值都在参数范围内，且不取两端极限', () {
      for (final s in browShapes) {
        for (final e in s.values.entries) {
          final p = AdjustSchema.byKey[e.key]!;
          expect(e.value, greaterThanOrEqualTo(p.min),
              reason: '${s.id}.${e.key} 低于下限');
          expect(e.value, lessThanOrEqualTo(p.max),
              reason: '${s.id}.${e.key} 高于上限');
          // 极限值只适合「演示」，真人脸上会假；而且拉到最满之后用户
          // 没有往上推的余地。
          expect(e.value.abs(), lessThan(p.max.abs()),
              reason: '${s.id}.${e.key} 取到了极限值');
        }
      }
    });

    test('眉影必须够显：低于 40 在真机上看不出变化', () {
      // 眉妆的混合率是 `w × fill × amt × 0.90`，amt=0.4 时实际覆盖只有
      // 两成上下——那和「没点」差不多。这一条和上镜档的口红 75 同一个道理。
      for (final s in browShapes) {
        expect(s.values['browTint']!, greaterThanOrEqualTo(40),
            reason: '${s.id} 的眉影太轻，看起来像没生效');
      }
    });

    test('原眉最轻：另外三档要靠浓度把走势撑起来', () {
      // 原眉只承诺「补浓」，轻一点更像自己的眉；平眉 / 挑眉 / 柳叶承诺的是
      // 走势，色带不够浓时那 15px 的峰值差在整脸尺度上根本读不出来。
      // 反过来也不能全都推到 100：眉间的皮肤会被压成一片深色。
      final native = browShapeById('native')!;
      for (final s in browShapes) {
        if (s.id == 'native') continue;
        expect(s.values['browTint']!, greaterThan(native.values['browTint']!),
            reason: '${s.id} 的眉影不比原眉重，走势根本看不出来');
        expect(s.values['browTint']!, greaterThanOrEqualTo(60),
            reason: '${s.id} 的眉影偏轻，走势会被稀释');
      }
    });
  });

  group('四档不是同一个形状的四级浓度', () {
    test('眉峰与线宽的组合两两不同', () {
      final seen = <String>{};
      for (final s in browShapes) {
        final k = '${s.values['browArch']}/${s.values['browWeight']}';
        expect(seen.add(k), isTrue, reason: '${s.id} 与另一档的形状参数完全一样');
      }
      expect(seen.length, 4);
    });

    test('平眉压低眉峰、挑眉抬起眉峰，且幅度拉得开', () {
      final flat = browShapeById('flat')!;
      final arch = browShapeById('arch')!;
      expect(flat.values['browArch']!, lessThan(-60));
      expect(arch.values['browArch']!, greaterThan(60));
      // 两侧都要越过 ±0.06 倍眉长（着色器里 arch 直接乘 0.10），否则两条眉
      // 的差别只有两三个像素；但也**不许超过 0.10**——那是颜料的上限，
      // 再高色带就出了毛，变成额头上的一片灰。
      expect(flat.values['browArch']! / 100 * 0.10, lessThan(-0.06));
      expect(arch.values['browArch']! / 100 * 0.10, greaterThan(0.06));
      for (final s in browShapes) {
        expect((s.values['browArch']! / 100 * 0.10).abs(), lessThanOrEqualTo(0.10),
            reason: '${s.id} 的眉峰超出颜料能覆盖的范围');
      }
    });

    test('原眉不动走势：眉峰与线宽都是 0', () {
      final native = browShapeById('native')!;
      expect(native.values['browArch'], 0);
      expect(native.values['browWeight'], 0);
      expect(native.values['browTone'], 0);
    });

    test('柳叶是唯一收细的，而且收得明显', () {
      final willow = browShapeById('willow')!;
      expect(willow.values['browWeight']!, lessThan(-30));
      for (final s in browShapes) {
        if (s.id == 'willow') continue;
        expect(s.values['browWeight']!, greaterThan(-30),
            reason: '${s.id} 也收细了，柳叶就不独特');
      }
      // 柳叶的弯是弧度不是折角：眉峰只能轻抬，抬到挑眉那个量级就变味了。
      expect(willow.values['browArch']!, lessThan(60));
    });

    test('眉色分冷暖：至少一档偏冷、一档偏暖，且都不过界', () {
      final tones = [for (final s in browShapes) s.values['browTone']!];
      expect(tones.any((v) => v < 0), isTrue, reason: '没有一档是冷灰');
      expect(tones.any((v) => v > 0), isTrue, reason: '没有一档是暖棕');
      // 眉色是乘在原像素上的比例（暖棕 0.47/0.37/0.31、冷灰 0.50/0.50/0.50），
      // 推到 ±100 相当于 R 通道压到 0.35 或 0.62，已经不像眉毛了。
      for (final v in tones) {
        expect(v.abs(), lessThanOrEqualTo(20));
      }
    });
  });

  group('辅助函数', () {
    test('并集等于四档的键合集', () {
      final expectKeys = <String>{};
      for (final s in browShapes) {
        expectKeys.addAll(s.values.keys);
      }
      expect(browShapeKeys, expectKeys);
    });
    test('按 id 找不到返回 null，不抛', () {
      expect(browShapeById('nope'), isNull);
      expect(browShapeById('willow')?.title, '柳叶');
    });

    test('取值会被夹回参数范围', () {
      final s = browShapes.first;
      for (final k in browShapeKeys) {
        final v = browShapeValueFor(s, k);
        final p = AdjustSchema.byKey[k]!;
        expect(v, inInclusiveRange(p.min, p.max));
      }
      expect(browShapeValueFor(s, 'browArch'), s.values['browArch']);
    });
  });

  group('「现在就是这一档」', () {
    /// 造一份「等于某一档」的取值函数。
    double Function(String) of(BrowShape s) => (k) => s.values[k] ?? 0;

    test('值全等才算，四档各自只认自己', () {
      for (final s in browShapes) {
        for (final other in browShapes) {
          expect(browShapeMatches(other, of(s)), other.id == s.id,
              reason: '拿 ${s.id} 的值去比 ${other.id}，结果不对');
        }
      }
    });

    test('差一档就不亮：推一下滑杆，胶囊要自己灭', () {
      // 胶囊亮着说「现在就是柳叶」，用户再把眉峰推一格，这句话就不成立了。
      // 判据必须是值，不能是「上次点了谁」——否则它会一直宣称一个假的形状。
      final willow = browShapeById('willow')!;
      final touched = {...willow.values, 'browArch': willow.values['browArch']! + 1};
      expect(browShapeMatches(willow, (k) => touched[k]!), isFalse);
      // 0.4 的浮点尾巴仍算同一档：滑杆是整数档，1e-6 那种严判会让胶囊
      // 点完自己不亮。
      final near = {...willow.values, 'browTint': willow.values['browTint']! + 0.4};
      expect(browShapeMatches(willow, (k) => near[k]!), isTrue);
    });

    test('复位之后四档都不亮', () {
      // 眉影都归 0 了，没有任何一档成立。这一条挡住「一打开就亮一颗」
      // 的假选中——四档的眉影最低也是 55。
      for (final s in browShapes) {
        expect(browShapeMatches(s, (_) => 0), isFalse, reason: '${s.id} 在复位后亮着');
      }
    });
  });
}
