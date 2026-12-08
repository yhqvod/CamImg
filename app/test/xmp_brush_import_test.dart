import 'dart:convert';
import 'dart:typed_data';

import 'package:camimg/adjust/mask.dart';
import 'package:camimg/services/file_picker_service.dart';
import 'package:camimg/services/preset_import.dart';
import 'package:flutter_test/flutter_test.dart';

/// Lightroom 的画笔蒙版：`crs:Dabs` 是一串 [x, y] 浮点对（画面归一化），
/// 一段 Dabs = 一笔。这里放的是新版写法（Dabs 与 Radius / Flow / Feather
/// 都在同一个 `rdf:li` 上，`crs:What` 写成子元素）。
const _xmpNewStyle = '''
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
   crs:Version="15.0"
   crs:Exposure2012="+0.20">
   <crs:MaskGroupBasedCorrections>
    <rdf:Seq>
     <rdf:li rdf:parseType="Resource">
      <rdf:Description
       crs:What="Correction"
       crs:LocalExposure2012="+0.60">
       <crs:CorrectionMasks>
        <rdf:Seq>
         <rdf:li rdf:parseType="Resource">
          <crs:What>Mask/Paint</crs:What>
          <crs:MaskPath>
           <rdf:Seq>
            <rdf:li crs:Dabs="0.20 0.30 0.22 0.32 0.24 0.34"
                   crs:Radius="0.05" crs:Flow="1" crs:Feather="0.4"/>
            <rdf:li crs:Dabs="0.60 0.60 0.62 0.62"
                   crs:Radius="0.08" crs:Flow="0.5" crs:Feather="1"/>
           </rdf:Seq>
          </crs:MaskPath>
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

/// 旧版写法：`crs:What="Mask/Paint"` 是属性，半径 / 流量 / 蒙版值挂在这个
/// 节点上，Dabs 在子元素里。容器是 `PaintBasedCorrections`。
const _xmpOldStyle = '''
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/">
   <crs:PaintBasedCorrections>
    <rdf:Seq>
     <rdf:li
      crs:What="Correction"
      crs:LocalExposure2012="-0.45">
      <crs:CorrectionMasks>
       <rdf:Seq>
        <rdf:li
         crs:What="Mask/Paint"
         crs:Radius="0.12"
         crs:Flow="0.8"
         crs:MaskValue="1">
         <crs:MaskPath>
          <rdf:Seq>
           <rdf:li crs:Dabs="0.10 0.10 0.20 0.20 0.30 0.30"/>
          </rdf:Seq>
         </crs:MaskPath>
        </rdf:li>
       </rdf:Seq>
      </crs:CorrectionMasks>
     </rdf:li>
    </rdf:Seq>
   </crs:PaintBasedCorrections>
  </rdf:Description>
 </rdf:RDF>
</x:xmpmeta>
''';

/// 两处独立的画笔调整：CamImg 只有一个画笔权重纹理，第二处必须如实报告
/// 「未导入」，不能悄悄并进同一张纹理。
const _xmpTwoBrushes = '''
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/">
   <crs:MaskGroupBasedCorrections>
    <rdf:Seq>
     <rdf:li rdf:parseType="Resource">
      <rdf:Description crs:What="Correction" crs:LocalExposure2012="+0.3">
       <crs:CorrectionMasks><rdf:Seq>
        <rdf:li crs:What="Mask/Paint" crs:Radius="0.05" crs:MaskValue="1">
         <crs:MaskPath><rdf:Seq>
          <rdf:li crs:Dabs="0.10 0.10 0.12 0.12"/>
         </rdf:Seq></crs:MaskPath>
        </rdf:li>
       </rdf:Seq></crs:CorrectionMasks>
      </rdf:Description>
     </rdf:li>
     <rdf:li rdf:parseType="Resource">
      <rdf:Description crs:What="Correction" crs:LocalExposure2012="-0.3">
       <crs:CorrectionMasks><rdf:Seq>
        <rdf:li crs:What="Mask/Paint" crs:Radius="0.05" crs:MaskValue="1">
         <crs:MaskPath><rdf:Seq>
          <rdf:li crs:Dabs="0.80 0.80 0.82 0.82"/>
         </rdf:Seq></crs:MaskPath>
        </rdf:li>
       </rdf:Seq></crs:CorrectionMasks>
      </rdf:Description>
     </rdf:li>
    </rdf:Seq>
   </crs:MaskGroupBasedCorrections>
  </rdf:Description>
 </rdf:RDF>
</x:xmpmeta>
''';

/// 写了 Paint 节点但 Dabs 缺失：这是「真的有东西没导进来」，不能静默跳过。
const _xmpPaintWithoutDabs = '''
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/">
   <crs:MaskGroupBasedCorrections>
    <rdf:Seq>
     <rdf:li rdf:parseType="Resource">
      <rdf:Description crs:What="Correction" crs:LocalExposure2012="+0.3">
       <crs:CorrectionMasks><rdf:Seq>
        <rdf:li crs:What="Mask/Paint" crs:Radius="0.05" crs:MaskValue="1"/>
       </rdf:Seq></crs:CorrectionMasks>
      </rdf:Description>
     </rdf:li>
    </rdf:Seq>
   </crs:MaskGroupBasedCorrections>
  </rdf:Description>
 </rdf:RDF>
</x:xmpmeta>
''';

ParsedPreset _parse(String text, {String name = 'brush.xmp'}) =>
    PresetImporter.parse(PickedFile(name, Uint8List.fromList(utf8.encode(text))));

List<Mask> _brushes(ParsedPreset p) =>
    p.doc.masks.where((m) => m.isBrush).toList();

void main() {
  group('XMP 画笔蒙版', () {
    test('新版写法：一段 Dabs 还原成一笔，附在同一个画笔蒙版里', () {
      final p = _parse(_xmpNewStyle);
      final brushes = _brushes(p);
      expect(brushes, hasLength(1));
      final strokes = brushes.first.strokes;
      expect(strokes, hasLength(2));
      expect(strokes[0].points, hasLength(3));
      expect(strokes[0].points.first.x, closeTo(0.20, 1e-9));
      expect(strokes[0].points.first.y, closeTo(0.30, 1e-9));
      expect(strokes[0].radius, closeTo(0.05, 1e-9));
      expect(strokes[0].flow, closeTo(1.0, 1e-9));
      // Feather 0.4 → 硬度 0.6（羽化越大越软，两者方向相反）
      expect(strokes[0].hardness, closeTo(0.6, 1e-9));
      expect(strokes[0].erase, isFalse);
      expect(strokes[1].radius, closeTo(0.08, 1e-9));
      expect(strokes[1].flow, closeTo(0.5, 1e-9));
      expect(strokes[1].hardness, closeTo(0.0, 1e-9));
    });

    test('画笔蒙版的局部参数照样映射（曝光不是 0）', () {
      final p = _parse(_xmpNewStyle);
      expect(_brushes(p).first.adjust.exposure, closeTo(0.60, 1e-9));
    });

    test('旧版写法：容器是 PaintBasedCorrections，半径挂在 Paint 节点上', () {
      final p = _parse(_xmpOldStyle);
      final brushes = _brushes(p);
      expect(brushes, hasLength(1));
      final s = brushes.first.strokes.single;
      expect(s.points, hasLength(3));
      expect(s.radius, closeTo(0.12, 1e-9));
      expect(s.flow, closeTo(0.8, 1e-9));
      // 没写 Feather：保持默认硬度
      expect(s.hardness, closeTo(0.5, 1e-9));
      expect(s.erase, isFalse);
    });

    test('MaskValue=0 是橡皮擦，按擦除笔触还原', () {
      final p = _parse(_xmpOldStyle.replaceFirst(
        'crs:MaskValue="1"',
        'crs:MaskValue="0"',
      ));
      expect(_brushes(p).first.strokes.single.erase, isTrue);
    });

    test('笔触点越界被夹回 0..1，奇数个数字不崩', () {
      final p = _parse(_xmpOldStyle.replaceFirst(
        'crs:Dabs="0.10 0.10 0.20 0.20 0.30 0.30"',
        'crs:Dabs="-0.4 2.5 0.5 0.5 0.9"',
      ));
      final pts = _brushes(p).first.strokes.single.points;
      expect(pts, hasLength(2));
      expect(pts[0].x, 0.0);
      expect(pts[0].y, 1.0);
      expect(pts[1].x, closeTo(0.5, 1e-9));
    });

    test('两个画笔只导第一个，并在提示里说清楚', () {
      final p = _parse(_xmpTwoBrushes);
      expect(_brushes(p), hasLength(kMaxBrushMasks));
      expect(
        p.notes.any((n) => n.contains('画笔蒙版') && n.contains('未导入')),
        isTrue,
      );
    });

    test('只有一个画笔时提示里不再出现「未导入画笔」', () {
      final p = _parse(_xmpOldStyle);
      expect(p.notes.any((n) => n.contains('1 个画笔')), isTrue);
      expect(p.notes.any((n) => n.contains('未导入') && n.contains('画笔')), isFalse);
    });

    test('写了 Paint 节点却没有 Dabs：如实计入未导入', () {
      final p = _parse(_xmpPaintWithoutDabs);
      expect(_brushes(p), isEmpty);
      expect(p.notes.any((n) => n.contains('未导入') && n.contains('画笔')), isTrue);
    });

    test('没有画笔的预设不会被塞进一个空画笔蒙版', () {
      final p = _parse('''
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
   crs:Exposure2012="+0.5"/>
 </rdf:RDF>
</x:xmpmeta>
''');
      expect(p.doc.masks, isEmpty);
    });

    test('画笔笔触能存进 sidecar 再读回来（类型与点阵都不丢）', () {
      final m = _brushes(_parse(_xmpNewStyle)).first;
      final back = Mask.fromJson(m.toJson());
      expect(back.isBrush, isTrue);
      expect(back.strokes, hasLength(2));
      expect(back.strokes[0].points.length, 3);
      expect(back.strokes[0].radius, m.strokes[0].radius);
      expect(back, m);
    });
  });
}
