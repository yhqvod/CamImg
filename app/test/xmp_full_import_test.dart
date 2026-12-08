import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/adjustments.dart';
import 'package:camimg/adjust/edit_doc.dart';
import 'package:camimg/adjust/filter.dart';
import 'package:camimg/adjust/module_preview.dart';
import 'package:camimg/services/file_picker_service.dart';
import 'package:camimg/services/preset_import.dart';
import 'package:camimg/services/xmp_curves.dart';
import 'package:flutter_test/flutter_test.dart';

/// 真实 KIRINOMA-1.xmp：Lightroom 18.3，基本 / 曲线 / 混色器 / 颜色分级 /
/// 细节 / 效果 / 校准 / 蒙版八个面板都动过。以前只映射了「基本 + 混色 +
/// 一点点效果」，曲线与校准整个被丢掉，导入后跟原预设完全是两张图。
ParsedPreset _real() => PresetImporter.parse(PickedFile(
      'KIRINOMA-1.xmp',
      Uint8List.fromList(
          utf8.encode(File('test/fixtures/kirinoma-1.xmp').readAsStringSync())),
    ));

void main() {
  group('KIRINOMA-1 八大面板逐项还原', () {
    test('基本：曝光 / 影调 / 黑白场 / 纹理', () {
      final a = _real().doc.adjustments;
      expect(a.get('exposure'), closeTo(1.45, 1e-6));
      expect(a.get('highlights'), closeTo(-41, 1e-6));
      expect(a.get('shadows'), closeTo(39, 1e-6));
      expect(a.get('whites'), closeTo(-56, 1e-6));
      expect(a.get('blacks'), closeTo(75, 1e-6));
      expect(a.get('texture'), closeTo(-15, 1e-6));
    });

    test('曲线：4 条点曲线 + 参数曲线复合，影调不再被丢掉', () {
      final doc = _real().doc;
      expect(doc.curves.isDefault, isFalse);
      expect(doc.curves.channels, hasLength(4));
      // 主曲线首点 (0,56) 抬黑场、末点 (255,212) 压白场；
      // 参数曲线只在低光加了一点，端点仍要落在这两个值附近。
      final master = doc.curves.channels[0];
      expect(master.points.first.dx, 0);
      expect(master.points.last.dx, 1);
      expect(master.points.first.dy, closeTo(56 / 255, 0.02));
      expect(master.points.last.dy, closeTo(212 / 255, 0.01));
      // 红 / 绿 / 蓝三条单通道曲线也都非直线
      for (var i = 1; i < 4; i++) {
        expect(doc.curves.channels[i].isLinear, isFalse, reason: '通道 $i');
      }
      expect(_real().notes.any((n) => n.contains('已导入 4 条色调曲线')),
          isTrue,
          reason: '实际=${_real().notes}');
      expect(_real().notes.any((n) => n.contains('未导入') && n.contains('曲线')),
          isFalse,
          reason: '曲线不能再列为未导入，实际=${_real().notes}');
    });

    test('混色器：8 色 HSL 全部落到对应参数', () {
      final a = _real().doc.adjustments;
      expect(a.get('hslRedH'), closeTo(23, 1e-6));
      expect(a.get('hslYellowH'), closeTo(-30, 1e-6));
      expect(a.get('hslGreenH'), closeTo(-50, 1e-6));
      expect(a.get('hslAquaH'), closeTo(-25, 1e-6));
      expect(a.get('hslBlueH'), closeTo(-7, 1e-6));
      expect(a.get('hslGreenS'), closeTo(-77, 1e-6));
      expect(a.get('hslBlueS'), closeTo(-32, 1e-6));
      expect(a.get('hslRedL'), closeTo(-10, 1e-6));
      expect(a.get('hslYellowL'), closeTo(10, 1e-6));
    });

    test('颜色分级：源文件里浓度全为 0，如实保持不染色', () {
      // XMP 里 SplitToningHighlightHue=198 / Balance=-100，但两个浓度都是 0，
      // ColorGrade* 也全是 0 —— Lightroom 里这个面板其实没有着色效果。
      // 颜色分级的代码在，参数也接了新版字段，但不该凭空造出颜色。
      final a = _real().doc.adjustments;
      expect(a.get('gradeSatH'), 0);
      expect(a.get('gradeSatS'), 0);
      expect(a.get('gradeSatM'), 0);
      expect(a.get('gradeLumH'), 0);
      expect(a.get('gradeLumS'), 0);
      expect(a.get('gradeBalance'), closeTo(-100, 1e-6));
    });

    test('细节：锐化与彩色降噪的次级参数不再被丢', () {
      final a = _real().doc.adjustments;
      expect(a.get('sharpen'), closeTo(100, 1e-6));
      expect(a.get('sharpenRadius'), closeTo(1.4, 1e-6));
      expect(a.get('sharpenDetail'), closeTo(25, 1e-6));
      expect(a.get('sharpenMasking'), closeTo(40, 1e-6));
      expect(a.get('colorNoise'), closeTo(25, 1e-6));
      expect(a.get('colorNoiseDetail'), closeTo(50, 1e-6));
      expect(a.get('colorNoiseSmooth'), closeTo(50, 1e-6));
    });

    test('效果：颗粒三件套全部还原', () {
      final a = _real().doc.adjustments;
      expect(a.get('grain'), closeTo(10, 1e-6));
      expect(a.get('grainSize'), closeTo(100, 1e-6));
      expect(a.get('grainFrequency'), closeTo(100, 1e-6));
    });

    test('校准：红 / 绿 / 蓝原色与阴影色调全部还原', () {
      final a = _real().doc.adjustments;
      expect(a.get('calRedHue'), closeTo(30, 1e-6));
      expect(a.get('calRedSat'), 0);
      expect(a.get('calGreenHue'), closeTo(80, 1e-6));
      expect(a.get('calGreenSat'), closeTo(-15, 1e-6));
      expect(a.get('calBlueHue'), closeTo(-10, 1e-6));
      expect(a.get('calBlueSat'), closeTo(-15, 1e-6));
      expect(a.get('calShadowTint'), 0);
    });

    test('蒙版：2 个（亮部柔光 + 下方暗角）保持可用', () {
      expect(_real().doc.masks, hasLength(2));
    });

    test('映射量：真实预设至少还原 35 项参数', () {
      final count = _real().doc.adjustments.toJson().length;
      expect(count, greaterThanOrEqualTo(35), reason: '实际 $count 项');
    });
  });

  group('曲线解析的边界', () {
    test('没有曲线数据的文件返回默认曲线', () {
      final r = XmpCurves.parse('<crs:Exposure2012="+1"/>', {});
      expect(r.isEmpty, isTrue);
      expect(r.hasContent, isFalse);
      expect(r.curves.isDefault, isTrue);
    });

    test('只有参数曲线也能生成可用曲线，且端点不回折', () {
      final text = '<crs:ToneCurvePV2012><rdf:Seq>'
          '<rdf:li>0, 0</rdf:li><rdf:li>255, 255</rdf:li>'
          '</rdf:Seq></crs:ToneCurvePV2012>';
      final r = XmpCurves.parse(text, {
        'ParametricShadows': '+30',
        'ParametricDarks': '+20',
        'ParametricLights': '-15',
        'ParametricHighlights': '+10',
        'ParametricShadowSplit': '20',
        'ParametricMidtoneSplit': '48',
        'ParametricHighlightSplit': '75',
      });
      expect(r.hasParametric, isTrue);
      expect(r.hasContent, isTrue);
      final p = r.curves.channels[0].points;
      expect(p.first.dx, 0);
      expect(p.last.dx, 1);
      for (var i = 1; i < p.length; i++) {
        expect(p[i].dx, greaterThan(p[i - 1].dx));
      }
      // 阴影 +30 会把暗部抬起来，不能只留一条对角线
      expect(p[1].dy, greaterThan(p[1].dx));
    });

    test('横坐标乱序的坏曲线被拒绝，不会画出回折', () {
      final text = '<crs:ToneCurvePV2012><rdf:Seq>'
          '<rdf:li>0, 0</rdf:li><rdf:li>200, 100</rdf:li>'
          '<rdf:li>100, 180</rdf:li><rdf:li>255, 255</rdf:li>'
          '</rdf:Seq></crs:ToneCurvePV2012>';
      final r = XmpCurves.parse(text, {});
      expect(r.pointCurveCount, 0);
      expect(r.curves.channels[0].isLinear, isTrue);
    });

    test('端点缺失时补齐 0 / 1，curve LUT 不会在边界失定义', () {
      final text = '<crs:ToneCurvePV2012><rdf:Seq>'
          '<rdf:li>60, 70</rdf:li><rdf:li>180, 190</rdf:li>'
          '</rdf:Seq></crs:ToneCurvePV2012>';
      final r = XmpCurves.parse(text, {});
      final p = r.curves.channels[0].points;
      expect(p.first.dx, 0);
      expect(p.last.dx, 1);
    });
  });

  group('预设携带曲线', () {
    test('Filter 序列化后曲线、参数、蒙版都不丢', () {
      final p = _real();
      final f = Filter(
        id: 'user_x',
        name: p.name,
        group: '导入',
        adjustments: p.doc.adjustments,
        masks: p.doc.masks,
        curves: p.doc.curves,
        builtin: false,
      );
      final back = Filter.fromJson(
          jsonDecode(jsonEncode(f.toJson())) as Map<dynamic, dynamic>);
      expect(back.curves, f.curves);
      expect(back.curves.isDefault, isFalse);
      expect(back.curves.channels[0].points.last.dy,
          closeTo(212 / 255, 0.01));
      expect(back.masks, hasLength(2));
      expect(back.adjustments.get('calGreenHue'), closeTo(80, 1e-6));
    });

    test('老记录不带曲线时，重新导入同一文件会就地修复', () {
      final p = _real();
      final stale = Filter(
        id: 'x',
        name: p.name,
        group: '导入',
        adjustments: p.doc.adjustments,
        masks: p.doc.masks,
      );
      expect(PresetImporter.needsRepair(stale, p), isTrue);
      final fixed = Filter(
        id: 'x',
        name: p.name,
        group: '导入',
        adjustments: p.doc.adjustments,
        masks: p.doc.masks,
        curves: p.doc.curves,
        // 当前解析器写出的记录带版本号，不该再被判成需要修复。
        adjustVersion: PresetImporter.adjustVersion,
      );
      expect(PresetImporter.needsRepair(fixed, p), isFalse);
    });

    test('.camimg 往返保留曲线（doc 里写 curves 字段）', () {
      final p = _real();
      final json = p.doc.toJson();
      expect(json['curves'], isA<List>());
      final back = EditDoc.fromJson(jsonDecode(jsonEncode(json)));
      expect(back.curves, p.doc.curves);
    });
  });

  group('新参数与槽位契约', () {
    test('尾段参数 142..158，第二批从 179 起', () {
      final params = AdjustSchema.params;
      expect(params.length, 218);
      expect(AdjustSchema.floatCount, 53);
      expect(AdjustSchema.floatIndexOf('lensVignette'), 52);
      expect(AdjustSchema.floatIndexOf('gradeHueM'), 142);
      expect(AdjustSchema.floatIndexOf('calShadowTint'), 158);
      // 159..174 给颜色范围、175..178 给蒙版叠加预览，都已被占用；
      // 第二批参数必须绕开它们，否则会静默改到别人的槽位。
      expect(AdjustSchema.floatIndexOf('lensDistort'), 179);
      // 第三批：人像美颜 180..191，紧接在镜头畸变之后，只追加不改旧槽位。
      expect(AdjustSchema.floatIndexOf('beautyAuto'), 180);
      expect(AdjustSchema.floatIndexOf('skinSmooth'), 181);
      expect(AdjustSchema.floatIndexOf('skinEven'), 182);
      expect(AdjustSchema.floatIndexOf('skinWhiten'), 183);
      expect(AdjustSchema.floatIndexOf('slimFace'), 184);
      expect(AdjustSchema.floatIndexOf('bigEyes'), 185);
      expect(AdjustSchema.floatIndexOf('brightEyes'), 186);
      expect(AdjustSchema.floatIndexOf('darkCircle'), 187);
      expect(AdjustSchema.floatIndexOf('teethWhite'), 188);
      expect(AdjustSchema.floatIndexOf('blush'), 189);
      expect(AdjustSchema.floatIndexOf('sculpt'), 190);
      expect(AdjustSchema.floatIndexOf('skinWarm'), 191);
      // 第四批：唇色 192..193（口红强度 + 色号）。
      expect(AdjustSchema.floatIndexOf('lipTint'), 192);
      expect(AdjustSchema.floatIndexOf('lipHue'), 193);
      // 第五批：身体美型 194..209。全部排在美颜之后，只追加不改旧槽位。
      expect(AdjustSchema.floatIndexOf('bodyAuto'), 194);
      expect(AdjustSchema.floatIndexOf('waistLength'), 195);
      expect(AdjustSchema.floatIndexOf('slimNeck'), 196);
      expect(AdjustSchema.floatIndexOf('neckLength'), 197);
      expect(AdjustSchema.floatIndexOf('swanNeck'), 198);
      expect(AdjustSchema.floatIndexOf('rightShoulder'), 199);
      expect(AdjustSchema.floatIndexOf('shoulderWidth'), 200);
      expect(AdjustSchema.floatIndexOf('smallHead'), 201);
      expect(AdjustSchema.floatIndexOf('slimWaist'), 202);
      expect(AdjustSchema.floatIndexOf('slimArm'), 203);
      expect(AdjustSchema.floatIndexOf('slimThigh'), 204);
      expect(AdjustSchema.floatIndexOf('slimShank'), 205);
      expect(AdjustSchema.floatIndexOf('lengthenLeg'), 206);
      expect(AdjustSchema.floatIndexOf('legThigh'), 207);
      expect(AdjustSchema.floatIndexOf('legShank'), 208);
      expect(AdjustSchema.floatIndexOf('heighten'), 209);
      // 第六批：面部重塑 210..220。几何在 CPU 的位移场里算，但这些
      // uniform 一个都不能少——少声明一个，后面的槽位会整体前移。
      expect(AdjustSchema.floatIndexOf('faceWidth'), 210);
      expect(AdjustSchema.floatIndexOf('jawSlim'), 211);
      expect(AdjustSchema.floatIndexOf('chinLength'), 212);
      expect(AdjustSchema.floatIndexOf('foreheadHeight'), 213);
      expect(AdjustSchema.floatIndexOf('cheekbone'), 214);
      expect(AdjustSchema.floatIndexOf('eyeDistance'), 215);
      expect(AdjustSchema.floatIndexOf('noseSlim'), 216);
      expect(AdjustSchema.floatIndexOf('noseLength'), 217);
      expect(AdjustSchema.floatIndexOf('lipThick'), 218);
      expect(AdjustSchema.floatIndexOf('lipWidth'), 219);
      expect(AdjustSchema.floatIndexOf('smile'), 220);
      // 第七批：掩码区域效果 221..223（背景虚化 / 头发柔顺 / 衣服平整）。
      expect(AdjustSchema.floatIndexOf('bgBlur'), 221);
      expect(AdjustSchema.floatIndexOf('hairSmooth'), 222);
      expect(AdjustSchema.floatIndexOf('clothSmooth'), 223);
      // 第八批：眼睛形态八项 224..231 + 眉毛五项 232..236。
      expect(AdjustSchema.floatIndexOf('eyeHeight'), 224);
      expect(AdjustSchema.floatIndexOf('eyeWidth'), 225);
      expect(AdjustSchema.floatIndexOf('eyeTilt'), 226);
      expect(AdjustSchema.floatIndexOf('eyeInnerCorner'), 227);
      expect(AdjustSchema.floatIndexOf('eyeOuterCorner'), 228);
      expect(AdjustSchema.floatIndexOf('eyeUnderLid'), 229);
      expect(AdjustSchema.floatIndexOf('pupilSize'), 230);
      expect(AdjustSchema.floatIndexOf('eyePosition'), 231);
      expect(AdjustSchema.floatIndexOf('browThick'), 232);
      expect(AdjustSchema.floatIndexOf('browDistance'), 233);
      expect(AdjustSchema.floatIndexOf('browTilt'), 234);
      expect(AdjustSchema.floatIndexOf('browHeight'), 235);
      expect(AdjustSchema.floatIndexOf('browLength'), 236);
      // 第九批：鼻唇与脸型十五项 237..251（同样只占槽位）。
      expect(AdjustSchema.floatIndexOf('noseBridge'), 237);
      expect(AdjustSchema.floatIndexOf('noseTipSize'), 238);
      expect(AdjustSchema.floatIndexOf('noseTipHeight'), 239);
      expect(AdjustSchema.floatIndexOf('noseBase'), 240);
      expect(AdjustSchema.floatIndexOf('lipUpper'), 241);
      expect(AdjustSchema.floatIndexOf('lipLower'), 242);
      expect(AdjustSchema.floatIndexOf('lipPeak'), 243);
      expect(AdjustSchema.floatIndexOf('mouthPosition'), 244);
      expect(AdjustSchema.floatIndexOf('philtrum'), 245);
      expect(AdjustSchema.floatIndexOf('faceLength'), 246);
      expect(AdjustSchema.floatIndexOf('vFace'), 247);
      expect(AdjustSchema.floatIndexOf('chinPoint'), 248);
      expect(AdjustSchema.floatIndexOf('temples'), 249);
      expect(AdjustSchema.floatIndexOf('midFace'), 250);
      expect(AdjustSchema.floatIndexOf('foreheadWidth'), 251);
      // 第十批：面部丰盈六项 252..257（这六项真的在着色器里算，
      // 前两批只占槽位）。
      expect(AdjustSchema.floatIndexOf('foreheadFull'), 252);
      expect(AdjustSchema.floatIndexOf('eyeSocket'), 253);
      expect(AdjustSchema.floatIndexOf('cheekFull'), 254);
      expect(AdjustSchema.floatIndexOf('nasolabial'), 255);
      expect(AdjustSchema.floatIndexOf('chinFull'), 256);
      expect(AdjustSchema.floatIndexOf('faceFlat'), 257);
      // 第十一批：眉妆四项 258..261。它们是**颜料**不是几何——和上面那
      // 十一项重塑参数一样，只在着色器里算，但需要一个新槽位来传浓度、
      // 眉峰、线宽、眉色。
      expect(AdjustSchema.floatIndexOf('browTint'), 258);
      expect(AdjustSchema.floatIndexOf('browArch'), 259);
      expect(AdjustSchema.floatIndexOf('browWeight'), 260);
      expect(AdjustSchema.floatIndexOf('browTone'), 261);
      // 瑕疵清除三项 262..264（走 sampler 8，不参与几何）。
      expect(AdjustSchema.floatIndexOf('blemish'), 262);
      expect(AdjustSchema.floatIndexOf('blemishSpot'), 263);
      expect(AdjustSchema.floatIndexOf('blemishShine'), 264);
      // 第十四批：线状瑕疵与祛红眼 265..267（前两项同走 sampler 8 的
      // A 通道，祛红眼只看人脸锚点）。
      expect(AdjustSchema.floatIndexOf('blemishVein'), 265);
      expect(AdjustSchema.floatIndexOf('blemishTape'), 266);
      expect(AdjustSchema.floatIndexOf('redEye'), 267);
      // 第十五批：磨皮两档与景深焦点 268..270。
      expect(AdjustSchema.floatIndexOf('skinDetail'), 268);
      expect(AdjustSchema.floatIndexOf('skinLevel'), 269);
      expect(AdjustSchema.floatIndexOf('bgFocus'), 270);
      // 补全那批 271..319（九类手段共 49 项，见 beauty_face_test 的顺序表）。
      expect(AdjustSchema.floatIndexOf('foreheadLine'), 271);
      expect(AdjustSchema.floatIndexOf('lipLine'), 279);
      expect(AdjustSchema.floatIndexOf('bgSwap'), 280);
      expect(AdjustSchema.floatIndexOf('bgEdge'), 284);
      expect(AdjustSchema.floatIndexOf('eyeShadow'), 285);
      expect(AdjustSchema.floatIndexOf('lipGloss'), 294);
      expect(AdjustSchema.floatIndexOf('catchAngle'), 299);
      expect(AdjustSchema.floatIndexOf('teethSpot'), 302);
      expect(AdjustSchema.floatIndexOf('hairTone'), 306);
      expect(AdjustSchema.floatIndexOf('clothEdge'), 310);
      expect(AdjustSchema.floatIndexOf('removeBrow'), 315);
      expect(AdjustSchema.floatIndexOf('slimBody'), 319);
      // 第二十五批（v1.3.34 补缺口五项）320..324。它们排在所有参数之后、
      // 锚点之前——加参数只能往这里加，插进中间会把下面每一个锚点顶偏。
      expect(AdjustSchema.floatIndexOf('skinGloss'), 320);
      expect(AdjustSchema.floatIndexOf('eyeBag'), 321);
      expect(AdjustSchema.floatIndexOf('jawLine'), 322);
      expect(AdjustSchema.floatIndexOf('doubleChin'), 323);
      expect(AdjustSchema.floatIndexOf('hairFull'), 324);
      // 第二十六批（v1.3.35 换天空三项）325..327。同样只能追加在参数末尾。
      expect(AdjustSchema.floatIndexOf('skyAmt'), 325);
      expect(AdjustSchema.floatIndexOf('skyTone'), 326);
      expect(AdjustSchema.floatIndexOf('skyDepth'), 327);
      // 第二十七批（v1.3.36 眼镜反光）328。只能追加在参数末尾。
      expect(AdjustSchema.floatIndexOf('glassGlare'), 328);
      // 人脸锚点紧跟其后，329..332（不是参数，不进面板也不进 XMP）。
      expect(AdjustSchema.faceBase, 329);
      // 身形锚点再往后，333..346。
      expect(AdjustSchema.bodyBase, 333);
      // 面部位移场的配置再往后，347..351。
      expect(AdjustSchema.faceWarpBase, 347);
      // 分割掩码开关，352。
      expect(AdjustSchema.segFloat, 352);
      // 眉妆几何 353..365（两条眉各三点 + 开关）。
      expect(AdjustSchema.browBase, 353);
      expect(AdjustSchema.browBase + AdjustSchema.browFloatCount, 366);
      // 掩码开关收尾：瑕疵 366 / 牙齿 367 / 妆区 368 / 纹路 369。
      expect(AdjustSchema.blemishFloat, 366);
      expect(AdjustSchema.toothFloat, 367);
      expect(AdjustSchema.makeupFloat, 368);
      expect(AdjustSchema.wrinkleFloat, 369);
      // 眼部几何 370..378（两只眼各中心 + 半宽半高 + 开关）。
      expect(AdjustSchema.eyeGeomFloat, 370);
      expect(AdjustSchema.floatIndexOf('不存在'), -1);
    });

    test('新参数默认值等于恒等变换，老照片不会变样', () {
      expect(Adjustments.zero.get('grainFrequency'), 50);
      expect(Adjustments.zero.get('sharpenRadius'), 1);
      for (final p in AdjustSchema.params.skip(51)) {
        expect(Adjustments.zero.get(p.key), p.def, reason: p.key);
      }
    });

    test('校准组有 7 项，眼睛关掉时整组归零', () {
      expect(AdjustSchema.of(AdjustGroup.calibration), hasLength(7));
      expect(AdjustSchema.groupTitle(AdjustGroup.calibration), '校准');
      final doc = EditDoc(
        adjustments: Adjustments.zero.withValues({
          'calRedHue': 30,
          'calGreenHue': 80,
          'exposure': 1.0,
        }),
      );
      final hidden = previewDocWithout(doc, {EditModule.calibration});
      expect(hidden.adjustments.get('calRedHue'), 0);
      expect(hidden.adjustments.get('calGreenHue'), 0);
      expect(hidden.adjustments.get('exposure'), 1.0);
      // 原始文档不能被眼睛改写
      expect(doc.adjustments.get('calRedHue'), 30);
    });

    test('calibration 有眼睛按钮，历史记录仍然没有', () {
      expect(hasEyeToggle(EditModule.calibration), isTrue);
      expect(hasEyeToggle(EditModule.history), isFalse);
    });

    test('着色器里每个新参数都真的参与了运算', () {
      final src = File('shaders/adjust.frag').readAsStringSync();
      for (final key in const [
        'uGradeHueM', 'uGradeSatM', 'uGradeLumH', 'uGradeLumS',
        'uGrainFrequency', 'uSharpenRadius', 'uSharpenDetail',
        'uSharpenMasking', 'uColorNoiseDetail', 'uColorNoiseSmooth',
        'uCalRedHue', 'uCalRedSat', 'uCalGreenHue', 'uCalGreenSat',
        'uCalBlueHue', 'uCalBlueSat', 'uCalShadowTint',
        // 掩码区域效果：三个参数都必须在渲染段里被读，而不是只声明。
        'uBgBlur', 'uHairSmooth', 'uClothSmooth',
      ]) {
        // 声明之外至少要再出现一次，否则就是「存了但没生效」的空参数。
        final uses = RegExp('\\b$key\\b').allMatches(src).length;
        expect(uses, greaterThanOrEqualTo(2), reason: '$key 只在声明处出现');
      }
      expect(src.contains('c = applyCalibration(c);'), isTrue);
      expect(src.contains('mat3 norm = mat3(m[0] / rows'), isTrue);
    });
  });
}
