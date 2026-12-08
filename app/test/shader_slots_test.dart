import 'dart:io';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:flutter_test/flutter_test.dart';

/// 着色器 uniform 槽位契约（**按声明顺序**算，不看注释）。
///
/// 为什么必须这么测：槽位号 = uniform 的**声明顺序**，注释只是给人看的。
/// 第七十三轮就是栽在这里——16 个身形参数按注释排在 194..209，实际却声明
/// 在人脸锚点之后，于是 `bodyAuto` 被写进了 `uFaceX`：推「塑形」画面不动，
/// 人脸先歪了。当时那条测试比对的是注释里的数字，两边一起错、一起绿。
///
/// 所以这里把 GLSL 源码读出来，按声明顺序累加 float 宽度（`vec2` 占 2 个），
/// 得到每个 uniform 的**真实槽位**，再和 Dart 侧的槽位表逐段对。
void main() {
  final src = File('shaders/adjust.frag').readAsStringSync();
  final slots = _parseUniformSlots(src);

  test('着色器总 float 数与槽位表一致', () {
    // 少一个就是「有一格写在别的 uniform 身上」，多一个就是「最后一格越界」。
    expect(
      slots['@total'],
      AdjustSchema.bodySideBase + AdjustSchema.bodySideCount,
      reason: '整个 Float32List 的长度必须和着色器声明的 float 数相等',
    );
    expect(
      slots['uSegOn'],
      AdjustSchema.segFloat,
      reason: 'uSegOn 必须落在槽位表算出来的位置上',
    );
    // 眉妆几何现在后面还有瑕疵图开关，收尾的那个是 uBlemishOn。
    expect(
      slots['uBrowRTy'],
      AdjustSchema.browBase + AdjustSchema.browRTAt + 1,
      reason: '眉妆几何的最后一个 float 必须正好收在瑕疵图开关之前',
    );
    expect(
      slots['uBlemishOn'],
      AdjustSchema.blemishFloat,
      reason: '瑕疵图开关必须紧接在眉妆几何之后',
    );
    // 牙齿掩码开关紧接在瑕疵图开关之后：它只占 1 格，位置算错的表现是
    // 「拖牙齿把瑕疵图的开关改了」——三类祛瑕会一起失灵，而且不报错。
    expect(
      slots['uToothOn'],
      AdjustSchema.toothFloat,
      reason: '牙齿掩码开关必须紧接在瑕疵图开关之后',
    );
    expect(
      slots.containsKey('uToothMap'),
      isFalse,
      reason: 'sampler 不占 float 槽位，解析器不该给它编号',
    );
    // 肩颈四项右侧值（v1.3.48）排在眼部几何之后，原槽位一格没动。
    // 这四条钉死新增段的位置：错一格就是「只调右肩，左肩跟着动」。
    expect(slots['uSlimNeckR'],
        AdjustSchema.bodySideBase + AdjustSchema.bodySideSlimNeckAt);
    expect(slots['uNeckLengthR'],
        AdjustSchema.bodySideBase + AdjustSchema.bodySideNeckLengthAt);
    expect(slots['uSwanNeckR'],
        AdjustSchema.bodySideBase + AdjustSchema.bodySideSwanNeckAt);
    expect(slots['uRightShoulderR'],
        AdjustSchema.bodySideBase + AdjustSchema.bodySideRightShoulderAt);
  });

  test('每段的段首都落在正确的槽位上', () {
    // 一段一段钉：任何一段错位，都会让后面全部跟着偏。
    expect(slots['uSize'], 0);
    expect(AdjustSchema.headerFloats, 2);
    expect(slots['uExposure'], AdjustSchema.floatIndexOf('exposure'));
    expect(slots['uTextureAmt'], AdjustSchema.floatIndexOf('texture'));
    expect(slots['uLutSize'], AdjustSchema.floatCount);
    expect(slots['uMask0Mode'], AdjustSchema.maskBase(0));
    expect(slots['uFlipY'], AdjustSchema.flipYFloat);
    expect(slots['uBrushFlipY'], AdjustSchema.brushFlipYFloat);
    expect(slots['uMask0Combine'], AdjustSchema.combineFloat(0));
    expect(slots['uMask3Combine'], AdjustSchema.combineFloat(3));
    expect(slots['uMask0LumMin'], AdjustSchema.lumFloat(0));
    expect(slots['uMask3Clarity'], AdjustSchema.maskClarityFloat(3));
    expect(slots['uMask0HueLo'], AdjustSchema.colorFloat(0));
    expect(slots['uMask3SatMin'], AdjustSchema.colorFloat(3) + 3);
    expect(slots['uMaskPeek'], AdjustSchema.peekFloat);
    expect(slots['uCalRedHue'], AdjustSchema.floatIndexOf('calRedHue'));
    expect(slots['uGrain'], AdjustSchema.floatIndexOf('grain'));
    expect(slots['uLensDistort'], AdjustSchema.floatIndexOf('lensDistort'));
    expect(slots['uLipHue'], AdjustSchema.floatIndexOf('lipHue'));
  });

  test('人脸锚点紧跟最后一个美颜参数', () {
    expect(slots['uFaceX'], AdjustSchema.faceBase);
    expect(slots['uFaceY'], AdjustSchema.faceBase + AdjustSchema.faceYAt);
    expect(slots['uFaceEye'], AdjustSchema.faceBase + AdjustSchema.faceEyeAt);
    expect(slots['uFaceOn'], AdjustSchema.faceBase + AdjustSchema.faceOnAt);
    // 人脸锚点必须在「唇色」之后、身形锚点之前。
    expect(slots['uFaceX']!, greaterThan(slots['uLipHue']!));
    expect(slots['uFaceX']!, lessThan(slots['uBodyCx']!));
  });

  test('11 个面部重塑参数的槽位与参数表一致', () {
    // 这一批在着色器里只被「有没有改过」用到（几何全在 CPU 的位移场里算），
    // 但声明一个都不能少：少一个，它后面的所有 uniform 会整体前移一位，
    // Dart 侧按索引写值就全部错位，而且不报错。
    const keys = [
      'faceWidth', 'jawSlim', 'chinLength', 'foreheadHeight', 'cheekbone',
      'eyeDistance', 'noseSlim', 'noseLength', 'lipThick', 'lipWidth', 'smile',
    ];
    const uniforms = [
      'uFaceWidth', 'uJawSlim', 'uChinLength', 'uForeheadHeight', 'uCheekbone',
      'uEyeDistance', 'uNoseSlim', 'uNoseLength', 'uLipThick', 'uLipWidth',
      'uSmile',
    ];
    for (var i = 0; i < keys.length; i++) {
      expect(slots[uniforms[i]], AdjustSchema.floatIndexOf(keys[i]),
          reason: '${uniforms[i]} 与 ${keys[i]} 的槽位对不上');
    }
    // 必须整段落在身体美型之后、人脸锚点之前。
    expect(slots['uFaceWidth']!, greaterThan(slots['uHeighten']!));
    expect(slots['uSmile']!, lessThan(slots['uFaceX']!));
  });

  test('面部位移场的 5 个配置槽位连续排在最后', () {
    const at = {
      'uFaceWarpOn': AdjustSchema.faceWarpOnAt,
      'uFaceWarpL': AdjustSchema.faceWarpLAt,
      'uFaceWarpT': AdjustSchema.faceWarpTAt,
      'uFaceWarpR': AdjustSchema.faceWarpRAt,
      'uFaceWarpB': AdjustSchema.faceWarpBAt,
    };
    at.forEach((name, offset) {
      expect(slots[name], AdjustSchema.faceWarpBase + offset, reason: name);
    });
    // 它排在身形锚点之后：身形锚点那 14 个槽位是上一轮才钉住的，
    // 新东西一律往后排，别去动已经稳定下来的编号。
    expect(slots['uFaceWarpOn']!, greaterThan(slots['uBodyCov']!));
  });

  test('16 个身形参数的槽位与参数表一致', () {
    const bodyKeys = [
      'bodyAuto', 'waistLength', 'slimNeck', 'neckLength', 'swanNeck',
      'rightShoulder', 'shoulderWidth', 'smallHead', 'slimWaist', 'slimArm',
      'slimThigh', 'slimShank', 'lengthenLeg', 'legThigh', 'legShank',
      'heighten',
    ];
    const uniforms = [
      'uBodyAuto', 'uWaistLength', 'uSlimNeck', 'uNeckLength', 'uSwanNeck',
      'uRightShoulder', 'uShoulderWidth', 'uSmallHead', 'uSlimWaist', 'uSlimArm',
      'uSlimThigh', 'uSlimShank', 'uLengthenLeg', 'uLegThigh', 'uLegShank',
      'uHeighten',
    ];
    for (var i = 0; i < bodyKeys.length; i++) {
      expect(
        slots[uniforms[i]],
        AdjustSchema.floatIndexOf(bodyKeys[i]),
        reason: '${uniforms[i]} 与 ${bodyKeys[i]} 的槽位对不上',
      );
    }
  });

  test('身形锚点 14 个槽位连续排在末尾', () {
    const at = {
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
    expect(at.length, 14);
    at.forEach((name, offset) {
      expect(slots[name], AdjustSchema.bodyBase + offset, reason: name);
    });
  });

  test('眉妆四项参数与六个点错一位都是「拖滑杆画面不动」', () {
    // 参数那四个夹在人脸锚点之前（它们的槽位由参数表长度推出来），
    // 几何那 13 个追加在整段最后。
    const params = {
      'uBrowTint': 'browTint',
      'uBrowArch': 'browArch',
      'uBrowWeight': 'browWeight',
      'uBrowTone': 'browTone',
    };
    params.forEach((u, k) {
      expect(slots[u], AdjustSchema.floatIndexOf(k), reason: '$u 与 $k 对不上');
      // 必须在人脸锚点之前：锚点那 4 格是「最后由参数表长度推出来的位置」，
      // 参数写到它后面就等于写进了 uFaceX。
      expect(slots[u]!, lessThan(slots['uFaceX']!));
    });

    const geo = {
      'uBrowOn': AdjustSchema.browOnAt,
      'uBrowLHx': AdjustSchema.browLHAt,
      'uBrowLHy': AdjustSchema.browLHAt + 1,
      'uBrowLAx': AdjustSchema.browLAAt,
      'uBrowLAy': AdjustSchema.browLAAt + 1,
      'uBrowLTx': AdjustSchema.browLTAt,
      'uBrowLTy': AdjustSchema.browLTAt + 1,
      'uBrowRHx': AdjustSchema.browRHAt,
      'uBrowRHy': AdjustSchema.browRHAt + 1,
      'uBrowRAx': AdjustSchema.browRAAt,
      'uBrowRAy': AdjustSchema.browRAAt + 1,
      'uBrowRTx': AdjustSchema.browRTAt,
      'uBrowRTy': AdjustSchema.browRTAt + 1,
    };
    expect(geo.length, AdjustSchema.browFloatCount);
    geo.forEach((name, offset) {
      expect(slots[name], AdjustSchema.browBase + offset, reason: name);
    });
    // 它排在 uSegOn 之后：那个槽位是上一轮就钉住的，新东西一律往后排。
    expect(slots['uBrowOn']!, greaterThan(slots['uSegOn']!));
  });

  test('「明暗平整」必须进美颜总门', () {
    // 着色器里那一段是这样开头的：
    //     float beautyMax = max(...);
    //     if (beautyMax > 0.5) { ... 磨皮 / 匀肤 / 美白 / 明暗平整 ... }
    // 「明暗平整」压的是低频明暗、不依赖磨皮，是这个门里唯一能单独用的
    // 一项。漏在门外的症状非常隐蔽：滑杆数字在动、画面一像素不变，而
    // analyze 和全量测试全绿（第一版就是这样，实测拉到 94 与原图逐像素
    // 相同）。所以这里直接盯源码——这是唯一能在离线发现的哨兵。
    final m = RegExp(r'float\s+beautyMax\s*=([^;]+);').firstMatch(src);
    expect(m, isNotNull, reason: 'beautyMax 那道门的写法变了，这条断言要跟着改');
    expect(
      m!.group(1),
      contains('uSkinLevel'),
      reason: '「明暗平整」漏在 beautyMax 之外 = 单独拖它画面不动',
    );
    // 皮肤质感**不该**进来：它只改「磨皮回加多少细节」，磨皮是 0 时
    // 它本就该什么都不做，进门只是白算 12 次采样。
    expect(
      m.group(1),
      isNot(contains('uSkinDetail')),
      reason: '皮肤质感不参与总门，它没有独立效果',
    );
  });

  test('没有「滑杆能动、画面不动」的死参数', () {
    // 第九十一轮真机测出来的：`uPupilSize`（眼瞳大小）在着色器里只出现
    // 一次——就是声明那一行，从头到尾没人读它。拖到底，数字从 0 跳到 93，
    // 画面一个像素不变；`flutter analyze` 全绿、1023 个测试全绿。
    //
    // 这类 bug 的唯一通用判据是：**每个参数要么在着色器里被读（至少出现
    // 两次：声明 + 使用），要么在 CPU 侧位移场里被算**。位移场那 38 项
    // （脸型/眼/眉/鼻唇）只占槽位是设计如此，颜色与光影类必须真读。
    final warp = File('lib/adjust/face_warp.dart').readAsStringSync();
    // 有一个例外：`texture`（纹理）的 uniform 叫 `uTextureAmt`，因为
    // `uTexture` 与 GLSL 的 `texture()` 内建函数重名。写死在这里而不是
    // 去猜命名规则——猜错会让这条测试自己变绿，那就白测了。
    const alias = {'texture': 'uTextureAmt'};
    final dead = <String>[];
    for (final p in AdjustSchema.params) {
      final u = alias[p.key] ??
          'u${p.key[0].toUpperCase()}${p.key.substring(1)}';
      final reads = RegExp('\\b$u\\b').allMatches(src).length;
      if (reads >= 2) continue;
      // 只占槽位的那些必须在位移场里有对应实现，否则就是彻底没做。
      if (warp.contains("'${p.key}'")) continue;
      dead.add('${p.key}（$u 出现 $reads 次）');
    }
    expect(dead, isEmpty,
        reason: '这些参数既没进着色器、也没进位移场：滑杆会动、画面不动 → '
            '${dead.join('、')}');
  });
}

/// 按**声明顺序**解析每个 float 型 uniform 的起始槽位。
///
/// 支持 `uniform float a, b;` 与 `uniform vec2 c;`（占 2 格）；
/// sampler 不占 float 槽位，直接跳过。
Map<String, int> _parseUniformSlots(String src) {
  final clean = src.replaceAll(RegExp(r'//[^\n]*'), '');
  final re = RegExp(
    r'uniform\s+(float|vec2|vec3|vec4|mat2|mat3|mat4|sampler2D)\s+([A-Za-z0-9_,\s]+);',
  );
  final out = <String, int>{};
  var slot = 0;
  for (final m in re.allMatches(clean)) {
    final type = m.group(1)!;
    if (type.startsWith('sampler')) continue;
    final w = const {'float': 1, 'vec2': 2, 'vec3': 3, 'vec4': 4,
        'mat2': 4, 'mat3': 9, 'mat4': 16}[type]!;
    for (final n in m.group(2)!.split(',')) {
      out[n.trim()] = slot;
      slot += w;
    }
  }
  out['@total'] = slot;
  return out;
}
