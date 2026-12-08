import 'dart:io';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/adjustments.dart';
import 'package:camimg/adjust/face_warp.dart';
import 'package:flutter_test/flutter_test.dart';

/// 肩颈四项的左右独立（v1.3.48）。
///
/// 这四项在着色器里是对称算子，不能像脸型三项那样靠采样点 x 分侧，
/// 所以走另一条路：原槽位存左侧值，末尾四个新槽位存右侧值，着色器
/// 按身体中轴平滑混合。
///
/// 这里的断言大多是静态的——槽位写错、门控漏改，在画面上的表现是
/// 「滑杆在动、一侧不动」或「两侧一起动」，静态分析不会报错，
/// 只有把源码钉住才能抓住。
void main() {
  const keys = [
    'slimNeck',
    'neckLength',
    'swanNeck',
    'rightShoulder',
  ];
  const rightUniforms = [
    'uSlimNeckR',
    'uNeckLengthR',
    'uSwanNeckR',
    'uRightShoulderR',
  ];
  const leftUniforms = [
    'uSlimNeck',
    'uNeckLength',
    'uSwanNeck',
    'uRightShoulder',
  ];
  final shaderSrc = File('shaders/adjust.frag').readAsStringSync();
  final dartSrc = File('lib/adjust/adjust_shader.dart').readAsStringSync();

  group('肩颈分侧', () {
    test('四项进面板侧别集合，但不进位移场集合', () {
      for (final k in keys) {
        expect(FaceWarpGeometry.uiSidedKeys, contains(k));
        expect(AdjustSchema.byKey.keys, contains(k));
        // 混进 sidedKeys 会让每张图白烘一次面部位移场：
        // amountsKey 会把它当成需要重烘的键，但位移场根本不读它。
        expect(FaceWarpGeometry.sidedKeys, isNot(contains(k)));
      }
    });

    test('单侧覆盖值按同一套约定读出来', () {
      final a = Adjustments.zero.withValue('slimNeck', 20);
      expect(FaceWarpGeometry.sideValueOf(a.get, 'slimNeck', -1), 20);
      expect(FaceWarpGeometry.sideValueOf(a.get, 'slimNeck', 1), 20);
      final b = a.withValue('slimNeck.R', 70);
      expect(FaceWarpGeometry.sideValueOf(b.get, 'slimNeck', -1), 20);
      expect(FaceWarpGeometry.sideValueOf(b.get, 'slimNeck', 1), 70);
    });

    test('四个原槽位写左侧值，新槽位写右侧值', () {
      // 循环里用同一个 key 变量，所以只要核对两条 sideValueOf 调用。
      // 任何一个被改回 adj.get(key)，单侧就失效。
      expect(
        dartSrc.contains(
            'FaceWarpGeometry.sideValueOf(adj.get, key, -1)'),
        isTrue,
        reason: '原槽位不再写左侧值',
      );
      expect(
        dartSrc.contains('FaceWarpGeometry.sideValueOf(adj.get, key, 1)'),
        isTrue,
        reason: '新增槽位不再写右侧值',
      );
      for (final k in keys) {
        expect(dartSrc.contains("('$k', AdjustSchema.bodySide"),
            isTrue,
            reason: '$k 没进肩颈侧别写入表');
      }
    });

    test('着色器按中轴平滑混合，不在中线硬切', () {
      expect(shaderSrc.contains('smoothstep(-0.05, 0.05, suv.x - uBodyCx)'),
          isTrue,
          reason: '中线硬切会在只调一侧时拉出一道竖纹');
      for (var i = 0; i < keys.length; i++) {
        expect(
          shaderSrc.contains(
              'mix(${leftUniforms[i]}, ${rightUniforms[i]}, bdSideW)'),
          isTrue,
          reason: '${keys[i]} 的左右值没按中轴混合：'
              '${leftUniforms[i]} → ${rightUniforms[i]}',
        );
        // 声明 + 使用，至少两次。少一次说明新槽位写了却没人读。
        expect(
          rightUniforms[i].allMatches(shaderSrc).length,
          greaterThanOrEqualTo(2),
          reason: '${rightUniforms[i]} 只声明没使用',
        );
      }
    });

    test('门控也跟着混合值走，右侧单独拉非零时整段不能跳过', () {
      // 只改数值不改 if 条件：右侧从 0 拉到 80，mix 有值但 if 不进，
      // 画面一动不动——和没做一样。
      expect(shaderSrc.contains('abs(uNeckLengthR) > 0.5'), isTrue);
      for (final v in const [
        'vSlimNeck > 0.5',
        'vSwanNeck > 0.5',
        'vRightShoulder > 0.5',
      ]) {
        expect(shaderSrc.contains(v), isTrue, reason: '门控没改用混合值：$v');
      }
    });
  });
}
