import 'dart:io';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/adjustments.dart';
import 'package:camimg/adjust/edit_doc.dart';
import 'package:camimg/adjust/face_anchor.dart';
import 'package:flutter_test/flutter_test.dart';

/// 美颜 2.0 的契约测试。
///
/// 这一批功能有一个共同的失败模式：**不报错，只是效果长在别处**。
/// 槽位错一格，推「亮眼」会改到「牙齿」；眼距按错的方向归一化，横构图
/// 下五官整体缩水一半；坐标系算反，脸框和效果不在同一个地方。
/// 所以这里全部钉成数字。
void main() {
  group('美颜参数与槽位', () {
    test('美颜组共 129 项：基础 7 / 五官 9 / 重塑 11 / 掩码 4 / 眉眼 13 / 鼻唇脸型 15 / 丰盈 6 / 眉妆 4 / 祛瑕 3 / 线状祛瑕 3 / 补全 45 / 补缺口 5 / 换天空 3 / 眼镜反光 1', () {
      final beauty = AdjustSchema.of(AdjustGroup.beauty);
      expect(beauty.length, 129);
      expect(beauty.first.key, 'beautyAuto');
      // 顺序即槽位：前面 4 项是第一期（磨皮那一批），接着 10 项是需要
      // 人脸锚点的，最后 11 项是面部重塑（走位移场）。中间不许有别的
      // 组插进来。
      expect(
        beauty.map((p) => p.key).toList(),
        [
          'beautyAuto',
          'skinSmooth',
          'skinEven',
          'skinWhiten',
          'slimFace',
          'bigEyes',
          'brightEyes',
          'darkCircle',
          'teethWhite',
          'blush',
          'sculpt',
          'skinWarm',
          'lipTint',
          'lipHue',
          // —— 面部重塑（第四期）——
          'faceWidth',
          'jawSlim',
          'chinLength',
          'foreheadHeight',
          'cheekbone',
          'eyeDistance',
          'noseSlim',
          'noseLength',
          'lipThick',
          'lipWidth',
          'smile',
          // —— 掩码区域效果（第五期）——
          'bgBlur',
          'hairSmooth',
          'clothSmooth',
          // —— 眼睛形态与眉毛（第六期，v1.3.19）——
          'eyeHeight',
          'eyeWidth',
          'eyeTilt',
          'eyeInnerCorner',
          'eyeOuterCorner',
          'eyeUnderLid',
          'pupilSize',
          'eyePosition',
          'browThick',
          'browDistance',
          'browTilt',
          'browHeight',
          'browLength',
          // —— 鼻唇与脸型补充（第七期，v1.3.20）——
          'noseBridge',
          'noseTipSize',
          'noseTipHeight',
          'noseBase',
          'lipUpper',
          'lipLower',
          'lipPeak',
          'mouthPosition',
          'philtrum',
          'faceLength',
          'vFace',
          'chinPoint',
          'temples',
          'midFace',
          'foreheadWidth',
          // —— 面部丰盈（第八期，v1.3.21）——
          'foreheadFull',
          'eyeSocket',
          'cheekFull',
          'nasolabial',
          'chinFull',
          'faceFlat',
          // —— 眉妆（第九期，v1.3.23）——
          // 前七项「眉毛」全是几何，这四项是颜料，排在整张表最后：
          // 槽位是硬契约，新参数只能追加在末尾，往中间插会把后面全部顶偏。
          'browTint',
          'browArch',
          'browWeight',
          'browTone',
          // —— 瑕疵清除（第十期）——
          // 三项走 sampler 8 的瑕疵图，不参与几何。同样只能追加在末尾。
          'blemish',
          'blemishSpot',
          'blemishShine',
          'blemishVein',
          'blemishTape',
          'redEye',
          // —— 磨皮两档与景深焦点（第十五期）——
          // 三项都追加在参数表末尾：新参数**一律追加**，不能凭语义摆到
          // 「磨皮旁边」或「bgBlur 旁边」——那会顶掉后面所有槽位。
          'skinDetail',
          'skinLevel',
          'bgFocus',
          // —— 功能地图补全（第十六..二十四期）——
          //
          // 45 项，六类手段：纹路图 9 / 换背景 5 / 妆容 10 / 眼睛 5 /
          // 牙齿 3 / 头发 4 / 衣物 4 / 祛妆 5。全部追加在末尾——这条
          // 顺序表本身就是「槽位 = 声明顺序」的护栏，挪一项就红。
          'foreheadLine',
          'glabellaLine',
          'crowFeet',
          'noseLine',
          'cheekLine',
          'perioralLine',
          'marionetteLine',
          'neckLine',
          'lipLine',
          'bgSwap',
          'bgHue',
          'bgBright',
          'bgShadow',
          'bgEdge',
          'eyeShadow',
          'eyeShadowHue',
          'eyeLiner',
          'lashLine',
          'contactLens',
          'contactHue',
          'aegyoSal',
          'contour',
          'freckleArt',
          'lipGloss',
          'eyeWhite',
          'irisFix',
          'doubleLid',
          'catchLight',
          'catchAngle',
          'teethAlign',
          'teethEdge',
          'teethSpot',
          'hairPart',
          'hairGloss',
          'hairGray',
          'hairTone',
          'clothCrease',
          'clothFine',
          'clothSweat',
          'clothEdge',
          'removeMakeup',
          'removeLip',
          'removeEye',
          'removeBlush',
          'removeBrow',
          // —— 补缺口（第二十五期，v1.3.34）——
          // 五项同样只能追加在末尾。它们中间夹一项「双下巴」是走位移场的，
          // 其余四项是着色器光影——顺序表只管槽位，不管手段。
          'skinGloss',
          'eyeBag',
          'jawLine',
          'doubleChin',
          'hairFull',
          // —— 换天空（第二十六期，v1.3.35）——
          'skyAmt',
          'skyTone',
          'skyDepth',
          // —— 眼镜反光（第二十七期，v1.3.36）——
          'glassGlare',
        ],
      );
    });

    test('前十四项占 180..193、重塑十一项占 210..220，与 shader 逐一对应', () {
      const head = [
        'beautyAuto',
        'skinSmooth',
        'skinEven',
        'skinWhiten',
        'slimFace',
        'bigEyes',
        'brightEyes',
        'darkCircle',
        'teethWhite',
        'blush',
        'sculpt',
        'skinWarm',
        'lipTint',
        'lipHue',
      ];
      for (var i = 0; i < head.length; i++) {
        expect(AdjustSchema.floatIndexOf(head[i]), 180 + i,
            reason: '${head[i]} 的槽位');
      }

      // 第四期的十一项排在身体美型（194..209）之后。它们必须**连续**：
      // 中间空一格就说明有人往参数表中间插过东西，那会把身形锚点整体顶偏。
      const reshape = [
        'faceWidth',
        'jawSlim',
        'chinLength',
        'foreheadHeight',
        'cheekbone',
        'eyeDistance',
        'noseSlim',
        'noseLength',
        'lipThick',
        'lipWidth',
        'smile',
      ];
      for (var i = 0; i < reshape.length; i++) {
        expect(AdjustSchema.floatIndexOf(reshape[i]), 210 + i,
            reason: '${reshape[i]} 的槽位');
      }

      // 第五期三项接在重塑之后（221..223）。它们不靠锚点、靠分割掩码，
      // 但槽位必须连续——中间空一格后面全部错位。
      const masked = ['bgBlur', 'hairSmooth', 'clothSmooth'];
      for (var i = 0; i < masked.length; i++) {
        expect(AdjustSchema.floatIndexOf(masked[i]), 221 + i,
            reason: '${masked[i]} 的槽位');
      }
    });

    test('人脸锚点紧跟在最后一个参数之后，GLSL 里的编号也得是同一组', () {
      // Dart 侧自己算出来是 271（179 + 92 个第三到第十五批参数）。
      expect(AdjustSchema.faceBase, 329);

      // GLSL 侧写的是注释里的数字，改参数忘了改着色器就会对不上。
      final frag = File('shaders/adjust.frag').readAsStringSync();
      int slotOf(String uniform) {
        final m = RegExp('uniform float $uniform;\\s*//\\s*(\\d+)')
            .firstMatch(frag);
        if (m == null) {
          fail('adjust.frag 里找不到 $uniform 的槽位注释');
        }
        return int.parse(m.group(1)!);
      }

      expect(slotOf('uFaceX'), AdjustSchema.faceBase + AdjustSchema.faceXAt);
      expect(slotOf('uFaceY'), AdjustSchema.faceBase + AdjustSchema.faceYAt);
      expect(slotOf('uFaceEye'), AdjustSchema.faceBase + AdjustSchema.faceEyeAt);
      expect(slotOf('uFaceOn'), AdjustSchema.faceBase + AdjustSchema.faceOnAt);
    });
  });

  group('面部丰盈', () {
    const full = {
      'foreheadFull': 'uForeheadFull',
      'eyeSocket': 'uEyeSocket',
      'cheekFull': 'uCheekFull',
      'nasolabial': 'uNasolabial',
      'chinFull': 'uChinFull',
      'faceFlat': 'uFaceFlat',
    };

    test('六项都是 0..100 的单向滑杆，默认 0（老照片一个像素不动）', () {
      for (final k in full.keys) {
        final p = AdjustSchema.byKey[k]!;
        expect(p.min, 0, reason: k);
        expect(p.max, 100, reason: k);
        expect(p.def, 0, reason: k);
        expect(Adjustments.zero.get(k), 0, reason: k);
        expect(p.group, AdjustGroup.beauty, reason: k);
      }
    });

    test('全部写在 uFaceOn 门控里，而且真的参与了运算', () {
      final frag = File('shaders/adjust.frag').readAsStringSync();
      final gate = frag.indexOf('if (uFaceOn > 0.5) {');
      expect(gate, greaterThanOrEqualTo(0));
      for (final e in full.entries) {
        final at = frag.indexOf('if (${e.value} > 0.5)');
        expect(at, greaterThan(gate), reason: '${e.key} 落在人脸门控之外');
        // 「只占槽位」的那两批只会在声明里出现一次（`uniform float`）。
        // 参与运算的至少还有一次「读它的值」——用它做乘数。
        final reads = RegExp('${e.value} / 100\\.0').allMatches(frag).length;
        expect(reads, greaterThanOrEqualTo(1), reason: '${e.key} 没有真的被用上');
      }
    });

    test('补光三项乘 luma 门限；祛纹三项只填凹陷（v1.3.53）', () {
      final frag = File('shaders/adjust.frag').readAsStringSync();
      // 旧公式写在注释里解释「为什么不能这么写」，守卫只看真代码。
      final code = frag
          .split('\n')
          .map((l) => l.contains('//') ? l.substring(0, l.indexOf('//')) : l)
          .join('\n');
      // 两条门限仍要各算一次、补光三项共用。额头本身就亮，用沟槽那条
      // 严门限时额头丰盈拉满几乎什么都不变。
      expect(
        RegExp(r'float shade = 1\.0 - smoothstep\(0\.26, 0\.80, lq\);')
            .hasMatch(frag),
        isTrue,
      );
      expect(
        RegExp(r'float shadeL = 1\.0 - smoothstep\(0\.52, 0\.96, lq\);')
            .hasMatch(frag),
        isTrue,
      );
      const fill = ['uForeheadFull', 'uCheekFull', 'uChinFull'];
      // 这三项归在「祛纹」分类里。真机上旧实现（椭圆选区 × 绝对亮度 ×
      // 加灰）拖法令纹到 100 会得到鼻翼两侧两团圆斑，所以它们改成
      // 「只补比周围暗的那一层 + 乘法保纹理」，不再共用 shade。
      const grooveKeys = ['uEyeSocket', 'uNasolabial', 'uFaceFlat'];
      final blocks = <String, String>{};
      for (final key in [...fill, ...grooveKeys]) {
        final start = code.indexOf('if ($key > 0.5) {');
        expect(start, greaterThanOrEqualTo(0), reason: '$key 的代码块找不到');
        final end = code.indexOf('\n            }', start);
        expect(end, greaterThan(start), reason: '$key 的代码块没结束');
        blocks[key] = code.substring(start, end);
      }
      for (final key in fill) {
        expect(RegExp(r'\b(shade|shadeL)\b').hasMatch(blocks[key]!), isTrue,
            reason: '$key 漏了暗部门限');
      }
      for (final key in grooveKeys) {
        final blk = blocks[key]!;
        expect(blk.contains('groove'), isTrue,
            reason: '$key 没有「只填凹陷」门限，又会变成整片提亮');
        expect(blk.contains('c += vec3('), isFalse,
            reason: '$key 又回到整片加灰');
        expect(blk.contains('c *= 1.0 +'), isTrue,
            reason: '$key 没有保住色相与纹理的乘法提亮');
      }
    });
  });

  group('唇色', () {
    test('默认值恒等：强度 0、色号 0，老照片一个像素都不动', () {
      expect(Adjustments.zero.get('lipTint'), 0);
      expect(Adjustments.zero.get('lipHue'), 0);
      final tint = AdjustSchema.byKey['lipTint']!;
      final hue = AdjustSchema.byKey['lipHue']!;
      expect(tint.min, 0);
      expect(tint.max, 100);
      expect(hue.min, -100);
      expect(hue.max, 100);
    });

    test('口红必须写在 uFaceOn 门控里，否则风景照的「像嘴的色块」会被涂红', () {
      final frag = File('shaders/adjust.frag').readAsStringSync();
      final gate = frag.indexOf('if (uFaceOn > 0.5) {');
      final lip = frag.indexOf('if (uLipTint > 0.5)');
      expect(gate, greaterThanOrEqualTo(0));
      expect(lip, greaterThan(gate), reason: '口红块落在人脸门控之外');
      // 牙齿与唇在同一块区域，两条门限必须互补：唇要「有颜色」，
      // 牙要「没颜色」，否则推口红会把笑着的牙一起染红。
      final teeth = frag.indexOf('if (uTeethWhite > 0.5)');
      expect(teeth, greaterThan(gate));
      // 色度门限留在 0.045..0.14。`chromaOf` 返回的是 max-min 的**绝对差**，
      // 嘴唇 0.25、脸颊皮肤 0.30——按相对饱和度去设（0.26 起）等于要求色度
      // 翻倍，口红会整块失效，而且面板上还显示着正常的值。
      expect(frag.contains('smoothstep(0.045, 0.14, ch)'), isTrue);
      // R/G 门限 1.45~1.62，数字来自探针实测：皮肤 1.30~1.47、唇 1.57~1.93。
      // 这里踩了最贵的一跤——`c` 是 gamma 编码值不是线性值（脸颊 lq 0.576、
      // R/G 1.30；按线性算该是 0.36 / 1.76）。我拿 sRGB 截图换算成线性值
      // 去设门限，两版都对不上数据：1.32~1.52 时皮肤 1.47 越线 → 上唇上方
      // 糊出一片红；改按线性写 2.02~2.40 → 唇的 1.93 被关在门外，口红
      // 彻底不生效，而面板上还显示 75。
      expect(frag.contains('smoothstep(1.45, 1.62, rg)'), isTrue,
          reason: 'R/G 门限不在实测区间上，会放行皮肤或关死唇');
      expect(frag.contains('smoothstep(2.02, 2.40, rg)'), isFalse,
          reason: '按线性空间写的 R/G 门限，唇（1.93）会被关在门外');
      // 亮度上限只挡牙齿与最亮的高光：皮肤 0.576 和唇缝 0.498 挨得太近，
      // 不能指望亮度分唇与皮肤。下限挡口腔内部。
      expect(frag.contains('smoothstep(0.60, 0.78, lq)'), isTrue);
      expect(frag.contains('smoothstep(0.10, 0.20, lq)'), isTrue);
    });

    test('嘴部椭圆不能比嘴唇宽太多：0.60fd 会染到嘴角外的头发', () {
      final frag = File('shaders/adjust.frag').readAsStringSync();
      // 嘴宽 ≈ 0.85 瞳距，半宽 ≈ 0.42fd。原来写 0.60fd 是嘴唇实际宽度的
      // 两倍，口红值一提上去，嘴角外侧的头发就整片被染红——那片像素的
      // chroma 0.76 比嘴唇还高，颜色判据拦不住，只能靠范围。
      final matches = RegExp(
        r'vec2\(0\.0, 1\.18 \* fd\), vec2\(([\d.]+) \* fd, ([\d.]+) \* fd\)\)',
      ).allMatches(frag);
      expect(matches, isNotEmpty,
          reason: '找不到嘴部椭圆（牙齿与口红共用 y=1.18fd 这一行）');
      for (final m in matches) {
        expect(double.parse(m.group(1)!), lessThanOrEqualTo(0.52),
            reason: '嘴部椭圆半宽 ${m.group(1)}fd 太宽');
      }
    });
  });

  group('脸锚点的坐标系', () {
    test('竖构图：两点都在 y 方向上拉开，眼距按宽（短边）算', () {
      // 3:4 竖图，aspect = 0.75 → 短边是宽。
      final a = FaceAnchor.fromEyes(
        const Offset(0.4, 0.30),
        const Offset(0.6, 0.30),
        aspect: 0.75,
      );
      // 屏幕上 0.2 个宽度 = 0.2 个短边。
      expect(a.eye, closeTo(0.2, 1e-9));
      expect(a.x, closeTo(0.5, 1e-9));
      expect(a.y, closeTo(0.30, 1e-9));
    });

    test('横构图：短边是高，x 方向间距要乘 aspect 才换算成短边单位', () {
      // 16:9 横图，aspect = 1.777… → 短边是高。屏幕上 0.2 个宽度
      // 等于 0.2 × aspect 个高度，眼距就是 0.3556。
      // 这一步如果写成除法，横构图下五官会整体缩水一半。
      final a = FaceAnchor.fromEyes(
        const Offset(0.4, 0.4),
        const Offset(0.6, 0.4),
        aspect: 16 / 9,
      );
      expect(a.eye, closeTo(0.2 * (16 / 9), 1e-9));
    });

    test('eyes() 与 fromEyes() 互逆：算出两只眼，再算回来还是同一个锚点', () {
      for (final aspect in [0.6, 1.0, 1.78]) {
        final src = FaceAnchor(x: 0.44, y: 0.37, eye: 0.15);
        final (l, r) = src.eyes(aspect: aspect);
        final back = FaceAnchor.fromEyes(l, r, aspect: aspect);
        expect(back.x, closeTo(src.x, 1e-9), reason: 'aspect $aspect 的中心');
        expect(back.y, closeTo(src.y, 1e-9), reason: 'aspect $aspect 的中心');
        expect(back.eye, closeTo(src.eye, 1e-9), reason: 'aspect $aspect 的眼距');
      }
    });

    test('歪头不影响眼距：两点竖直排开也按实际距离算', () {
      final a = FaceAnchor.fromEyes(
        const Offset(0.5, 0.30),
        const Offset(0.5, 0.50),
        aspect: 0.75,
      );
      // 竖直 0.2 个高度 = 0.2 / 0.75 = 0.2667 个短边（短边是宽）。
      expect(a.eye, closeTo(0.2 / 0.75, 1e-9));
    });

    test('间距过小 / 中心跑出画面都算无效锚点', () {
      expect(const FaceAnchor(x: 0.5, y: 0.4, eye: 0.01).isValid, isFalse);
      expect(const FaceAnchor(x: 0.5, y: 0.4, eye: 0.9).isValid, isFalse);
      expect(const FaceAnchor(x: 1.2, y: 0.4, eye: 0.15).isValid, isFalse);
      expect(const FaceAnchor(x: 0.5, y: 0.0, eye: 0.15).isValid, isFalse);
      expect(const FaceAnchor(x: 0.5, y: 0.4, eye: 0.15).isValid, isTrue);
    });
  });

  group('锚点进出 JSON 与 EditDoc', () {
    test('锚点往返：数值保留 5 位小数，手动标记跟着走', () {
      const a = FaceAnchor(x: 0.54321, y: 0.39876, eye: 0.12345, manual: true);
      final back = FaceAnchor.fromJson(a.toJson());
      expect(back.x, 0.54321);
      expect(back.y, 0.39876);
      expect(back.eye, 0.12345);
      expect(back.manual, isTrue);
    });

    test('没有手动标记时 JSON 里不写 manual（自动识别的下次可以覆盖）', () {
      const a = FaceAnchor(x: 0.5, y: 0.4, eye: 0.12);
      expect(a.toJson().containsKey('manual'), isFalse);
      expect(FaceAnchor.fromJson(a.toJson()).manual, isFalse);
    });

    test('EditDoc 往返：face 跟着走，clearFace 能清掉', () {
      const a = FaceAnchor(x: 0.42, y: 0.31, eye: 0.18);
      final doc = EditDoc.zero.copyWith(face: a);
      expect(doc.face, a);
      final back = EditDoc.fromJson(doc.toJson());
      expect(back.face, a);
      // 相等性也要带上 face，否则撤销栈里两个不同的定位会被判成同一步。
      expect(back, doc);
      expect(doc.copyWith(clearFace: true).face, isNull);
    });

    test('只有 face 不同的两份文档不相等', () {
      const a = FaceAnchor(x: 0.42, y: 0.31, eye: 0.18);
      const b = FaceAnchor(x: 0.52, y: 0.31, eye: 0.18);
      expect(EditDoc.zero.copyWith(face: a), isNot(EditDoc.zero.copyWith(face: b)));
    });
  });

  group('皮肤质感的负值方向', () {
    test('负值必须同时抬磨皮强度，否则与 0 逐像素相同', () {
      final frag = File('shaders/adjust.frag').readAsStringSync();
      // 真机实测：磨皮 54 时把「皮肤质感」拖到 −92，与 0 的两次截图
      // 逐像素相同，而面板上的数字照动。原因是负值只把回加率
      // 0.25 → 0.05（行程 0.20），正值是 0.25 → 1.00（行程 0.75）。
      // 修法：负值把混合强度一起推上去。这两行还在，负值才有观感。
      expect(frag.contains('float amtDetail'), isTrue,
          reason: '皮肤质感的负值分支没了');
      expect(
          RegExp(r'clamp\(amtDetail \* skin \* zone').hasMatch(frag), isTrue,
          reason: '磨皮混合强度没走 amtDetail，负值方向又会变成没反应');
    });
  });
}
