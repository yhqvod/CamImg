import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camimg/adjust/filter.dart';
import 'package:camimg/adjust/mask.dart';
import 'package:camimg/services/file_picker_service.dart';
import 'package:camimg/services/preset_import.dart';
import 'package:flutter_test/flutter_test.dart';

/// 一段真实的 Lightroom 预设片段：整图参数 + 两个局部调整组
/// （一个椭圆径向、一个线性渐变，都带方向相反的局部曝光）。
const _xmp = '''
<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
   crs:Version="15.0"
   crs:Exposure2012="+0.25"
   crs:Contrast2012="+18"
   crs:Saturation="-4"
   crs:MaskGroupBasedCorrections="">
   <crs:MaskGroupBasedCorrections>
    <rdf:Seq>
     <rdf:li rdf:parseType="Resource">
      <rdf:Description
       crs:What="Correction"
       crs:LocalExposure2012="+0.85"
       crs:LocalContrast2012="+25"
       crs:LocalSaturation="-30"
       crs:LocalTemperature="+40">
       <crs:CorrectionMasks>
        <rdf:Seq>
         <rdf:li rdf:parseType="Resource">
          <rdf:Description
           crs:What="Mask/Image"
           crs:MaskInverted="false"
           crs:MaskValue="1"
           crs:CenterX="0.38"
           crs:CenterY="0.44"
           crs:RadiusX="0.22"
           crs:RadiusY="0.18"
           crs:Feather="55"/>
         </rdf:li>
        </rdf:Seq>
       </crs:CorrectionMasks>
      </rdf:Description>
     </rdf:li>
     <rdf:li rdf:parseType="Resource">
      <rdf:Description
       crs:What="Correction"
       crs:LocalExposure2012="-1.10"
       crs:LocalShadows="+15">
       <crs:CorrectionMasks>
        <rdf:Seq>
         <rdf:li rdf:parseType="Resource">
          <rdf:Description
           crs:What="Mask/Image"
           crs:MaskInverted="true"
           crs:MaskValue="0.8"
           crs:ZeroX="0.5"
           crs:ZeroY="0.05"
           crs:FullX="0.5"
           crs:FullY="0.62"/>
         </rdf:li>
        </rdf:Seq>
       </crs:CorrectionMasks>
      </rdf:Description>
     </rdf:li>
    </rdf:Seq>
   </crs:MaskGroupBasedCorrections>
  </rdf:Description>
 </rdf:RDF>
</x:xmpmeta>
''';

ParsedPreset _parse(String text, {String name = 'p.xmp'}) =>
    PresetImporter.parse(PickedFile(name, Uint8List.fromList(utf8.encode(text))));

/// 真实 Lightroom 18.x 导出预设的结构：预设名在 `<crs:Name>` 的 rdf:Alt 里，
/// 文件末尾挂一个 `crs:Name="Adobe Color"` 的 Look 存根，线性渐变的几何写在
/// `<rdf:li>` 上（不是 `<rdf:Description>`），局部量是 -1..1 的比例。
const _lightroomXmp = '''
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
   crs:Version="18.3"
   crs:Exposure2012="+1.25"
   crs:HasSettings="True">
   <crs:Name>
    <rdf:Alt>
     <rdf:li xml:lang="x-default">KIRINOMA - 0</rdf:li>
    </rdf:Alt>
   </crs:Name>
   <crs:MaskGroupBasedCorrections>
    <rdf:Seq>
     <rdf:li>
      <rdf:Description
       crs:What="Correction"
       crs:CorrectionName="#LC - 蒙版 - 下方 - 暗"
       crs:LocalExposure2012="-0.16"
       crs:LocalShadows2012="-0.527873">
      <crs:CorrectionMasks>
       <rdf:Seq>
        <rdf:li
         crs:What="Mask/Gradient"
         crs:MaskActive="true"
         crs:MaskInverted="false"
         crs:MaskValue="1"
         crs:ZeroX="0.398953"
         crs:ZeroY="0.621817"
         crs:FullX="0.401291"
         crs:FullY="1.02819"/>
       </rdf:Seq>
      </crs:CorrectionMasks>
      </rdf:Description>
     </rdf:li>
    </rdf:Seq>
   </crs:MaskGroupBasedCorrections>
   <crs:Look>
    <rdf:Description
     crs:Name="Adobe Color"
     crs:Amount="1"
     crs:UUID="B952C231111CD8E0ECCF14B86BAA7077"
     crs:Stubbed="true"/>
   </crs:Look>
  </rdf:Description>
 </rdf:RDF>
</x:xmpmeta>
''';

/// 旧版 Lightroom 的渐变滤镜 / 径向滤镜：容器是 GradientBasedCorrections，
/// 椭圆只存外接矩形 Top/Left/Bottom/Right。
const _legacyGradientXmp = '''
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
   crs:Exposure2012="+0.30">
   <crs:GradientBasedCorrections>
    <rdf:Seq>
     <rdf:li
      crs:What="Correction"
      crs:LocalExposure2012="+0.5"
      crs:LocalContrast2012="-0.3">
      <crs:CorrectionMasks>
       <rdf:Seq>
        <rdf:li
         crs:What="Mask/CircularGradient"
         crs:MaskActive="true"
         crs:MaskInverted="false"
         crs:MaskValue="1"
         crs:Top="0.2"
         crs:Left="0.3"
         crs:Bottom="0.6"
         crs:Right="0.9"
         crs:Feather="40"/>
       </rdf:Seq>
      </crs:CorrectionMasks>
     </rdf:li>
    </rdf:Seq>
   </crs:GradientBasedCorrections>
  </rdf:Description>
 </rdf:RDF>
</x:xmpmeta>
''';

void main() {
  group('XMP 局部蒙版导入', () {
    test('两个 Correction 组各还原一个蒙版，几何与参数落到正确的蒙版上', () {
      final p = _parse(_xmp);
      expect(p.doc.masks, hasLength(2));

      final radial = p.doc.masks[0];
      expect(radial.type, MaskType.radial);
      expect(radial.cx, closeTo(0.38, 1e-6));
      expect(radial.cy, closeTo(0.44, 1e-6));
      expect(radial.feather, closeTo(55, 1e-6));
      expect(radial.strength, closeTo(100, 1e-6));
      expect(radial.inverted, isFalse);
      // 局部曝光 +0.85、对比 +25、饱和 -30、色温 +40 必须挂在这个蒙版上
      expect(radial.adjust.exposure, closeTo(0.85, 1e-6));
      expect(radial.adjust.contrast, closeTo(25, 1e-6));
      expect(radial.adjust.saturation, closeTo(-30, 1e-6));
      expect(radial.adjust.temperature, closeTo(40, 1e-6));

      final linear = p.doc.masks[1];
      expect(linear.type, MaskType.linear);
      // Zero(0.5,0.05) → Full(0.5,0.62)：中点做中心、竖直向下做角度
      expect(linear.cx, closeTo(0.5, 1e-6));
      expect(linear.cy, closeTo(0.335, 1e-6));
      expect(linear.angle, closeTo(90, 1e-6));
      expect(linear.inverted, isTrue);
      expect(linear.strength, closeTo(80, 1e-6));
      expect(linear.adjust.exposure, closeTo(-1.10, 1e-6));
      expect(linear.adjust.shadows, closeTo(15, 1e-6));
    });

    test('整图参数照旧解析，蒙版不干扰 Adjustments', () {
      final p = _parse(_xmp);
      expect(p.doc.adjustments.get('exposure'), closeTo(0.25, 1e-6));
      expect(p.doc.adjustments.get('contrast'), closeTo(18, 1e-6));
      expect(p.notes.any((n) => n.contains('2 个局部蒙版')), isTrue,
          reason: '导入说明要告诉用户带进来几个蒙版，实际=${p.notes}');
    });

    test('没有 MaskGroupBasedCorrections 的普通预设不产生蒙版', () {
      final plain = _xmp.replaceAll(
          RegExp(r'<crs:MaskGroupBasedCorrections>[\s\S]*?</crs:MaskGroupBasedCorrections>'),
          '');
      expect(_parse(plain).doc.masks, isEmpty);
    });

    test('超过 kMaxMasks 的组被截断并给出提示', () {
      final builder = StringBuffer(_xmp.split('<rdf:Seq>').first);
      builder.write('<rdf:Seq>');
      for (var i = 0; i < kMaxMasks + 2; i++) {
        builder.write('''
<rdf:li rdf:parseType="Resource">
 <rdf:Description crs:What="Correction" crs:LocalExposure2012="+0.1">
  <crs:CorrectionMasks><rdf:Seq><rdf:li rdf:parseType="Resource">
   <rdf:Description crs:What="Mask/Image" crs:CenterX="0.5" crs:CenterY="0.5"
    crs:RadiusX="0.1" crs:RadiusY="0.1"/>
  </rdf:li></rdf:Seq></crs:CorrectionMasks>
 </rdf:Description>
</rdf:li>''');
      }
      builder.write('</rdf:Seq></crs:MaskGroupBasedCorrections>'
          '</rdf:Description></rdf:RDF></x:xmpmeta>');
      final p = _parse(builder.toString());
      expect(p.doc.masks, hasLength(kMaxMasks));
      expect(p.notes.any((n) => n.contains('省略')), isTrue);
    });

    test('存进预设再读出来，蒙版不丢', () {
      final p = _parse(_xmp);
      final f = Filter(
        id: 'user_test',
        name: '带蒙版',
        group: '导入',
        adjustments: p.doc.adjustments,
        masks: p.doc.masks,
        builtin: false,
      );
      final json = jsonDecode(jsonEncode(f.toJson())) as Map<String, dynamic>;
      final back = Filter.fromJson(json);
      expect(back.masks, hasLength(2));
      expect(back.masks[1].type, MaskType.linear);
      expect(back.masks[1].adjust.exposure, closeTo(-1.10, 1e-6));
    });
  });

  group('真实 Lightroom 结构', () {
    test('线性渐变写在 rdf:li 上也能读到（只认 rdf:Description 会全丢）', () {
      final p = _parse(_lightroomXmp);
      expect(p.doc.masks, hasLength(1));
      final m = p.doc.masks.first;
      expect(m.type, MaskType.linear);
      expect(m.cx, closeTo(0.400122, 1e-4));
      expect(m.cy, closeTo(0.8250035, 1e-4));
      expect(m.angle, closeTo(89.67, 0.01));
      expect(m.size, closeTo(0.20319, 1e-4));
      expect(m.inverted, isFalse);
    });

    test('局部量 -1..1 的比例要放大成 -100..100，否则等于没效果', () {
      final p = _parse(_lightroomXmp);
      final a = p.doc.masks.first.adjust;
      // 曝光是 EV，不缩放
      expect(a.exposure, closeTo(-0.16, 1e-6));
      // 局部阴影 -0.527873 就是 -52.8，不是 -0.5
      expect(a.shadows, closeTo(-52.7873, 1e-4));
    });

    test('预设名取 <crs:Name>，不被 Look 的 crs:Name="Adobe Color" 顶掉', () {
      final p = _parse(_lightroomXmp);
      expect(p.name, 'KIRINOMA - 0');
      // Adobe Color 的 Look 带 Stubbed="true"，没有实际查找表，不该报未导入
      expect(p.notes.any((n) => n.contains('相机配置文件')), isFalse,
          reason: '实际=${p.notes}');
    });

    test('没有可还原蒙版时用文件名兜底，不会叫 Adobe Color', () {
      final noName = _lightroomXmp
          .replaceAll(RegExp(r'<crs:Name>[\s\S]*?</crs:Name>'), '');
      final p = _parse(noName, name: 'KIRINOMA - 3.xmp');
      expect(p.name, 'KIRINOMA - 3');
    });

    String withRangeMask(String type, String rangeAttr) => _lightroomXmp
        .replaceFirst('<crs:MaskGroupBasedCorrections>', '''
   <crs:MaskGroupBasedCorrections>
    <rdf:Seq>
     <rdf:li>
      <rdf:Description crs:What="Correction" crs:LocalClarity2012="-0.75">
       <crs:CorrectionMasks>
        <rdf:Seq>
         <rdf:li
          crs:What="Mask/RangeMask"
          crs:MaskActive="true"
          crs:MaskValue="1">
          <crs:CorrectionRangeMask
           crs:Type="$type"
           $rangeAttr/>
         </rdf:li>
        </rdf:Seq>
       </crs:CorrectionMasks>
      </rdf:Description>
     </rdf:li>
    </rdf:Seq>
   </crs:MaskGroupBasedCorrections>
   <crs:MaskGroupBasedCorrections>''');

    test('颜色范围蒙版能还原成逐像素色相选区', () {
      final p = _parse(withRangeMask(
          '1', 'crs:ColorRange="0.2 0.4 0.6 0.8"'));
      // 原来的线性渐变 + 新还原的颜色范围，一个都没丢。
      expect(p.doc.masks, hasLength(2));
      final color =
          p.doc.masks.firstWhere((m) => m.type == MaskType.color);
      expect(color.hueLo, closeTo(0.4, 1e-6));
      expect(color.hueHi, closeTo(0.6, 1e-6));
      expect(color.hueFeather, closeTo(0.2, 1e-6));
      expect(color.satMin, greaterThan(0));
      expect(p.notes.any((n) => n.contains('1 个颜色范围')), isTrue,
          reason: '实际=${p.notes}');
      expect(p.notes.any((n) => n.contains('颜色 / 深度范围蒙版')), isFalse);
    });

    test('深度范围蒙版需要深度图，明确提示而不静默丢弃', () {
      final p = _parse(
          withRangeMask('3', 'crs:DepthRange="0.1 0.3 0.7 0.9"'));
      expect(p.doc.masks, hasLength(1));
      expect(p.notes.any((n) => n.contains('深度范围蒙版 1 个')), isTrue,
          reason: '实际=${p.notes}');
      expect(p.notes.any((n) => n.contains('需要深度图')), isTrue);
    });

    test('真实 KIRINOMA-1.xmp 的明亮度范围蒙版必须能导入', () {
      // 用真实文件而不是手写片段：上一轮所有 XMP 测试都是合成的，结构跟
      // Lightroom 实际导出的对不上，于是「一个都没读出来」一直绿。
      final text = File('test/fixtures/kirinoma-1.xmp').readAsStringSync();
      final p = _parse(text, name: 'KIRINOMA-1.xmp');

      expect(p.name, 'KIRINOMA - 1');
      expect(p.doc.masks, hasLength(2));

      final lum = p.doc.masks[0];
      expect(lum.type, MaskType.luminance);
      // LumRange="0.000000 0.095519 1.000000 1.000000"
      expect(lum.lumMin, closeTo(0.095519, 1e-6));
      expect(lum.lumMax, closeTo(1.0, 1e-6));
      expect(lum.lumFeather, closeTo(0.095519, 1e-6));
      expect(lum.strength, closeTo(100, 1e-6));
      expect(lum.inverted, isFalse);
      // 这组是「亮部柔光」，靠局部清晰度生效；漏掉它等于整个蒙版没效果。
      expect(lum.adjust.clarity, closeTo(-75, 1e-6));

      final linear = p.doc.masks[1];
      expect(linear.type, MaskType.linear);
      expect(linear.adjust.exposure, closeTo(-0.16, 1e-6));
      expect(linear.adjust.shadows, closeTo(-52.7873, 1e-4));

      expect(p.notes.any((n) => n.contains('含 1 个明亮度范围')), isTrue,
          reason: '实际=${p.notes}');
      // 色调曲线这类整图参数仍会提示不支持，但蒙版必须一个不落。
      expect(p.notes.any((n) => n.startsWith('未导入') && n.contains('蒙版')),
          isFalse,
          reason: '真实文件里没有还原不了的蒙版，实际=${p.notes}');
    });

    test('旧版渐变滤镜（Top/Left/Bottom/Right）还原成径向椭圆', () {
      final p = _parse(_legacyGradientXmp);
      expect(p.doc.masks, hasLength(1));
      final m = p.doc.masks.first;
      expect(m.type, MaskType.radial);
      expect(m.cx, closeTo(0.6, 1e-6));
      expect(m.cy, closeTo(0.4, 1e-6));
      expect(m.size, closeTo(0.25, 1e-6)); // (0.3 + 0.2) / 2
      expect(m.aspect, closeTo(0.2 / 0.3, 1e-6));
      expect(m.feather, closeTo(40, 1e-6));
      expect(m.adjust.exposure, closeTo(0.5, 1e-6));
      expect(m.adjust.contrast, closeTo(-30, 1e-6));
    });
  });
}
