import 'dart:io';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/adjustments.dart';
import 'package:camimg/adjust/face_warp.dart';
import 'package:flutter_test/flutter_test.dart';

import 'face_fixture.dart';

/// 分侧调节（左右眼 / 左右眉各自可调）。
///
/// 存在的理由很具体：一只眼大一只小是真实存在的不对称，共用一个滑杆时
/// **用户没有任何办法**把它们调成一样大。这一层的断言全部围绕「同一时刻
/// 左右两侧的幅度能不能不同」。
///
/// 存储约定：`<key>` 是基础值，`<key>.L` / `<key>.R` 是单侧覆盖。
void main() {
  final f = syntheticFeatures();
  final g = FaceWarpGeometry(f, aspect: 1.0);

  /// 左眼中心 (0.40, 0.40)、右眼中心 (0.60, 0.40)；取偏离中心 0.005 的
  /// 一对对称点。瞳孔正中位移恒为 0（`rel` 为零向量），不能用来测幅度。
  const pL = Offset(0.395, 0.40);
  const pR = Offset(0.605, 0.40);

  double mag(Offset p, Map<String, double> values) =>
      g.displace(p, (k) => values[k] ?? 0).distance;

  group('大眼分侧', () {
    test('只有基础值时两侧幅度相等', () {
      final a = mag(pL, {'bigEyes': 60});
      final b = mag(pR, {'bigEyes': 60});
      expect(a, greaterThan(1e-5));
      expect((a - b).abs() / a, lessThan(1e-6));
    });

    test('单侧覆盖只影响那一侧', () {
      final base = mag(pL, {'bigEyes': 60});
      final onlyLeft = mag(pL, {'bigEyes': 60, 'bigEyes.L': 100});
      final rightUnchanged = mag(pR, {'bigEyes': 60, 'bigEyes.L': 100});
      final rightBase = mag(pR, {'bigEyes': 60});

      // 左眼变大 → 采样朝瞳孔收得更狠 → 幅度上升
      expect(onlyLeft, greaterThan(base));
      // 右眼一格都不许动
      expect((rightUnchanged - rightBase).abs(), lessThan(1e-9));
    });

    test('基础值为 0 时只调一侧也能生效', () {
      // 这条是「选了左眼拖滑杆、画面一动不动」的回归：anyActive 只看
      // 基础值的话位移场根本不会重烘。
      final v = {'bigEyes.L': 80.0};
      expect(FaceWarpGeometry.anyActive((k) => v[k] ?? 0), isTrue);
      expect(mag(pL, v), greaterThan(1e-5));
      expect(mag(pR, v), lessThan(1e-9));
    });

    test('两侧不同值时幅度按各自的值算', () {
      final v = {'bigEyes.L': 100.0, 'bigEyes.R': 50.0};
      final a = mag(pL, v);
      final b = mag(pR, v);
      expect((a / b - 2.0).abs(), lessThan(1e-6));
    });
  });

  group('眼睛形态分侧', () {
    const keys = [
      'eyeHeight',
      'eyeWidth',
      'eyeTilt',
      'eyeInnerCorner',
      'eyeOuterCorner',
      'eyeUnderLid',
      'pupilSize',
      'eyePosition',
    ];

    for (final k in keys) {
      test('$k 的单侧覆盖不影响对侧', () {
        final plain = g.displace(pR, (x) => x == k ? 70 : 0);
        final leftOnly = g.displace(pR, (x) => x == k ? 70 : (x == '$k.L' ? 100 : 0));
        expect(
          (plain - leftOnly).distance,
          lessThan(1e-9),
          reason: '$k 在右侧被左侧覆盖值污染了',
        );
      });
    }
  });

  group('眉形分侧', () {
    // 眉峰在 (0.40, 0.36) / (0.60, 0.36)。取眉峰正上方一点测「高低」，
    // 它是最靠近垂直方向的一项。
    const bL = Offset(0.40, 0.345);
    const bR = Offset(0.60, 0.345);

    test('单侧覆盖只改一侧的眉毛', () {
      final v = {'browHeight': 50.0, 'browHeight.R': 100.0};
      final l = g.displace(bL, (k) => v[k] ?? 0).distance;
      final r = g.displace(bR, (k) => v[k] ?? 0).distance;
      expect(l, greaterThan(1e-6));
      expect((r / l - 2.0).abs(), lessThan(1e-6));
    });

    for (final k in const ['browThick', 'browDistance', 'browTilt', 'browLength']) {
      test('$k 的单侧覆盖不影响对侧', () {
        final plain = g.displace(bR, (x) => x == k ? 60 : 0);
        final leftOnly =
            g.displace(bR, (x) => x == k ? 60 : (x == '$k.L' ? 100 : 0));
        expect((plain - leftOnly).distance, lessThan(1e-9));
      });
    }
  });

  group('约定', () {
    test('单侧覆盖写 0 等于跟随基础值', () {
      final a = g.displace(pL, (k) => k == 'eyeHeight' ? 40 : 0);
      final b = g.displace(pL, (k) => k == 'eyeHeight' ? 40 : (k == 'eyeHeight.L' ? 0 : 0));
      expect((a - b).distance, lessThan(1e-12));
    });

    test('sidedKeys 里每一项都是几何键', () {
      // 面板拿这张表决定要不要显示三态开关；混进一个非几何键，
      // 用户会看到一个「拖了没反应」的左右开关。
      for (final k in FaceWarpGeometry.sidedKeys) {
        expect(FaceWarpGeometry.keys, contains(k), reason: '$k 不在几何键里');
      }
    });
  });
  group('双眼不对称', () {
    test('开度是比值：整体放大不影响结果', () {
      final a = FaceWarpGeometry.eyeOpenness(
          const Offset(0.40, 0.385), const Offset(0.40, 0.415),
          const Offset(0.38, 0.40), const Offset(0.42, 0.40));
      // 全部按 2 倍拉开（等于脸离镜头更近），开度必须不变。
      final b = FaceWarpGeometry.eyeOpenness(
          const Offset(0.30, 0.37), const Offset(0.30, 0.430),
          const Offset(0.26, 0.40), const Offset(0.34, 0.40));
      expect((a - b).abs(), lessThan(1e-9));
      expect(a, closeTo(0.75, 1e-6));
    });

    test('换算出来的滑杆值真的把两只眼拉到一样开', () {
      // 右侧比左侧小 9%：ratioDiff = +0.09（左侧更大）。
      const diff = 0.09;
      final v = FaceWarpGeometry.evenEyesAmount(diff);
      // 值 v 的作用是内容放大 1/(1 - v/100*gain)。
      final zoom = 1 / (1 - v / 100 * FaceWarpGeometry.bigEyeGain);
      expect(zoom, closeTo(1 + diff, 1e-9),
          reason: '换算没把 9% 的差补平');
    });

    // 上面那条只证明「反算与常量自洽」——常量和渲染各写一个数时，两边
    // 一起错也一起绿（真实发生过：常量 0.34、渲染写死 0.40，「拉平」
    // 把 9% 补成 1.21 倍）。下面两条把「渲染真的用这个常量」和「提示行
    // 算的是拉平之后的差值」分别钉住。
    test('渲染里的大眼系数就是 bigEyeGain，不许再写第二个魔数', () {
      final code = File('lib/adjust/face_warp.dart')
          .readAsStringSync()
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      expect(code.contains('v * FaceWarpGeometry.bigEyeGain'), isTrue,
          reason: '大眼的幅度系数没引用常量，反算与渲染会再次各走各的');
      expect(RegExp(r'v \* 0\.\d+').hasMatch(code), isFalse,
          reason: '源码里又出现了写死的大眼系数');
    });

    test('拉平之后提示行算出来是零（不是还差 21%）', () {
      // 左侧开度 0.75，右侧小 21%。真机现象：点完「一键拉平」，
      // 右眼写入 50，顶部依然写「右眼比左眼大 21%」。
      const l = 0.75;
      final r = 0.75 / 1.21;
      final before = FaceWarpGeometry.openAsymmetry(l, r, 0, 0)!;
      expect(before, closeTo(0.21, 0.005));

      final v = FaceWarpGeometry.evenEyesAmount(before);
      final after = FaceWarpGeometry.openAsymmetry(l, r, 0, v)!;
      expect(after.abs(), lessThan(0.02),
          reason: '写入拉平值后仍显示差 ${(after * 100).toStringAsFixed(1)}%');
    });

    test('页面算提示时走的是 openAsymmetry，不是又写一遍 l/r-1', () {
      // 纯函数测试证明不了「页面真的调了它」——上一版页面里就是
      // `l / r - 1.0`，与地标无关，参数改完数字不会跟着动。
      final code = File('lib/pages/edit_page.dart')
          .readAsStringSync()
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      expect(code.contains('FaceWarpGeometry.openAsymmetry'), isTrue,
          reason: '提示行没把已写入的大眼算进来');
    });

    test('差异太小返回 0（不提示也不动）', () {
      expect(FaceWarpGeometry.evenEyesAmount(0.004), 0);
      expect(FaceWarpGeometry.evenEyesAmount(0), 0);
    });

    test('差异极大时也有上限，不会把眼睛做成另一副形状', () {
      expect(FaceWarpGeometry.evenEyesAmount(0.9), lessThanOrEqualTo(60));
      expect(FaceWarpGeometry.evenEyesAmount(0.3), greaterThan(40));
    });

    test('符号无关：左眼大和右眼大算出同一个量', () {
      expect(FaceWarpGeometry.evenEyesAmount(0.12),
          FaceWarpGeometry.evenEyesAmount(-0.12));
    });
  });

  /// 存储层：`<key>.L` / `<key>.R` 不在 [AdjustSchema] 里，凡是「遍历
  /// schema 再搬运」的路径都会把它们静默扔掉。这一组就是钉这些路径。
  ///
  /// 全部四条症状都在真机上出现过：拖滑杆松手跳回 0、画面不重绘、
  /// 存盘重开没了、按「重置」还原不干净——而且一条都不报错。
  group('分侧键的存取', () {
    test('manualFrom 不丢分侧键', () {
      const preset = Adjustments.zero;
      final doc = Adjustments.zero;
      final effective = doc
          .withValue('bigEyes', 20)
          .withValue('bigEyes.R', 48);
      final manual = doc.manualFrom(effective, preset, 100);
      expect(manual.get('bigEyes'), 20);
      expect(manual.get('bigEyes.R'), 48,
          reason: '分侧覆盖被 manualFrom 扔掉了：拖完滑杆会跳回 0');
    });

    test('重置时 manualFrom 要能「删掉」已有的单侧值', () {
      final doc = Adjustments.zero.withValue('bigEyes.R', 100);
      // flattenKeys 先把它清了，再回写文档。
      final flat = doc.flattenKeys(Adjustments.zero, 100, const ['bigEyes']);
      expect(flat.get('bigEyes.R'), 0);
      final manual = doc.manualFrom(flat, Adjustments.zero, 100);
      expect(manual.get('bigEyes.R'), 0,
          reason: 'manualFrom 从旧文档出发，不显式删就把单侧值留下来了');
    });

    test('只差单侧的两份调整不相等（否则预览不重绘）', () {
      final a = Adjustments.zero.withValue('bigEyes.R', 30);
      final b = Adjustments.zero.withValue('bigEyes.R', 60);
      expect(a == b, isFalse, reason: '判等相同 => shouldRepaint 跳过重绘');
      expect(a.hashCode == b.hashCode, isFalse);
      expect(a == Adjustments.zero.withValue('bigEyes.R', 30), isTrue);
      // 一侧对一侧：左 30 和右 30 是两件不同的事。
      expect(a == Adjustments.zero.withValue('bigEyes.L', 30), isFalse);
    });

    test('存盘再读回，单侧值还在', () {
      final adj = Adjustments.zero
          .withValue('bigEyes.L', 46)
          .withValue('browThick.R', -18);
      final back = Adjustments.fromJson(adj.toJson());
      expect(back.get('bigEyes.L'), 46);
      expect(back.get('browThick.R'), -18);
      expect(back, adj);
    });

    test('只有单侧值时不算「没编辑」', () {
      final adj = Adjustments.zero.withValue('eyeHeight.L', 25);
      expect(adj.isDefault, isFalse,
          reason: '判成默认 => 退出编辑页时这次改动被当成空操作');
    });

    test('脏键读不进来（防止 JSON 里塞任意字符串）', () {
      final back = Adjustments.fromJson(<String, dynamic>{
        'bigEyes.R': 30.0,
        'foo.L': 30.0,
        'bigEyes.X': 30.0,
        'noSuchParam': 9.0,
      });
      expect(back.get('bigEyes.R'), 30);
      expect(back.get('foo.L'), 0);
      expect(back.get('bigEyes.X'), 0);
      expect(back.get('noSuchParam'), 0);
    });

    test('重置一组要把单侧一起清掉', () {
      final adj = Adjustments.zero
          .withValue('bigEyes', 12)
          .withValue('bigEyes.L', 40)
          .withValue('bigEyes.R', 55);
      final reset = adj.resetGroup(AdjustGroup.beauty);
      expect(reset.get('bigEyes'), 0);
      expect(reset.get('bigEyes.L'), 0, reason: '重置后左眼还是放大的');
      expect(reset.get('bigEyes.R'), 0);
    });

    test('重置单项（flattenKeys）也要清单侧', () {
      final adj = Adjustments.zero
          .withValue('browThick', 30)
          .withValue('browThick.R', -25);
      final flat = adj.flattenKeys(Adjustments.zero, 100, const ['browThick']);
      expect(flat.get('browThick'), 0);
      expect(flat.get('browThick.R'), 0);
    });

    test('分侧键集合与 AdjustSchema 对得上', () {
      // 约定的真源在 face_warp 里，这里只校验它认得出侧别后缀本身。
      expect(Adjustments.isSideKey('bigEyes.R'), isTrue);
      expect(Adjustments.isSideKey('bigEyes.L'), isTrue);
      expect(Adjustments.isSideKey('bigEyes'), isFalse);
      expect(Adjustments.isSideKey('bigEyes.RR'), isFalse);
    });
  });

  /// 位移场缓存：命中与否只看一份「参数摘要」。摘要漏了分侧键，就是
  /// 「切到左/右拖滑杆，滑杆数值在变、画面一动不动」——真机上查了很久。
  group('位移场缓存摘要', () {
    String keyOf(Adjustments a) => FaceWarpCache.amountsKey(a.get);

    test('只改单侧，摘要必须不同', () {
      final base = Adjustments.zero.withValue('bigEyes', 8);
      final right = base.withValue('bigEyes.R', 60);
      expect(keyOf(base), isNot(keyOf(right)),
          reason: '摘要相同 => 缓存命中 => 位移场不重烘 => 画面不动');
    });

    test('左与右不能算成同一个', () {
      final l = Adjustments.zero.withValue('eyeHeight.L', 40);
      final r = Adjustments.zero.withValue('eyeHeight.R', 40);
      expect(keyOf(l), isNot(keyOf(r)));
    });

    test('基础值变与单侧值变都能区分', () {
      final a = Adjustments.zero.withValue('browThick', 10);
      final b = Adjustments.zero.withValue('browThick', 20);
      final c = Adjustments.zero.withValue('browThick', 10).withValue('browThick.L', 5);
      expect(keyOf(a), isNot(keyOf(b)));
      expect(keyOf(a), isNot(keyOf(c)));
    });
  });

  /// 脸型三项（v1.3.48）：这三个算子的作用区本来就是按 `q.dx` 正负分
  /// 左右的侧带/椭圆，所以分侧只改取值，不加新算子。采样点沿用
  /// `face_warp_test` 里已验证过「确实落在作用区」的位置——随手写的点
  /// 若落在作用区外，单侧覆盖和基础值都是 0，测试照样全绿。
  group('脸型分侧', () {
    String keyOf(Adjustments a) => FaceWarpCache.amountsKey(a.get);

    const cases = [
      ('slimFace', Offset(0.33, 0.50), Offset(0.67, 0.50)),
      ('chinPoint', Offset(0.47, 0.615), Offset(0.53, 0.615)),
      ('temples', Offset(0.31, 0.35), Offset(0.69, 0.35)),
    ];

    for (final (key, pL, pR) in cases) {
      test('$key：只覆盖左侧时右侧逐点不变', () {
        final base = g.displace(pR, (k) => k == key ? 80.0 : 0);
        final withLeft = g.displace(pR, (k) {
          if (k == key) return 80.0;
          if (k == '$key.L') return 100.0;
          return 0;
        });
        expect(base.distance, greaterThan(1e-6),
            reason: '采样点没落在 $key 的作用区，这条测试什么都没测到');
        expect((base - withLeft).distance, lessThan(1e-12));
      });

      test('$key：基础值为 0 时只调一侧也能生效', () {
        final v = {'$key.L': 80.0};
        expect(FaceWarpGeometry.anyActive((k) => v[k] ?? 0), isTrue);
        expect(g.displace(pL, (k) => v[k] ?? 0).distance, greaterThan(1e-6));
        expect(g.displace(pR, (k) => v[k] ?? 0).distance, lessThan(1e-12));
      });

      test('$key：缓存摘要包含单侧值', () {
        final a = Adjustments.zero.withValue(key, 10);
        final b = a.withValue('$key.L', 30);
        expect(keyOf(a), isNot(keyOf(b)));
      });
    }

    test('三个算子必须按采样点左右取值', () {
      // 静态守卫：对称点上左右幅度相等，所以「对称」本身证明不了
      // 算子读的是单侧值；这条直接盯着取值表达式。
      final src = File('lib/adjust/face_warp.dart').readAsStringSync();
      for (final key in ['slimFace', 'chinPoint', 'temples']) {
        expect(
          RegExp(r"sideValue\('" + key + r"', q\.dx < 0").hasMatch(src),
          isTrue,
          reason: '$key 不再按采样点左右取值',
        );
        expect(
          RegExp(r"read\('" + key + r"'\) / 100\.0").hasMatch(src),
          isFalse,
          reason: '$key 回退成了不带侧别的 read',
        );
      }
    });
  });
}
