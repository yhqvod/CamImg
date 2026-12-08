import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/mask.dart';
import 'package:camimg/adjust/parametric_curve.dart';
import 'package:camimg/services/file_picker_service.dart';
import 'package:camimg/services/preset_import.dart';
import 'package:camimg/services/xmp_curves.dart';
import 'package:camimg/services/xmp_look.dart';
import 'package:flutter_test/flutter_test.dart';

/// 第三十三轮：参数曲线精确插值、Look 真查找表、颜色范围蒙版、
/// 同组多组件组合语义。
ParsedPreset _parse(String text, {String name = 'p.xmp'}) =>
    PresetImporter.parse(
        PickedFile(name, Uint8List.fromList(utf8.encode(text))));

String _xmp(String body) => '''
<?xpacket begin="" id="W5M0MpCehiHzreSzNTczkc9d"?>
<x:xmpmeta xmlns:x="adobe:ns:meta/">
 <rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#">
  <rdf:Description rdf:about=""
    xmlns:crs="http://ns.adobe.com/camera-raw-settings/1.0/"
   crs:Version="18.3"
   crs:Exposure2012="+0.50">
   $body
  </rdf:Description>
 </rdf:RDF>
</x:xmpmeta>
''';

void main() {
  // ————————————————————— 参数曲线 —————————————————————
  group('参数曲线：严格分区的单调三次插值', () {
    test('四个滑块全 0 时不生成参数曲线', () {
      expect(ParametricCurve.from({}), isNull);
      expect(ParametricCurve.from({'ParametricShadows': '0'}), isNull);
    });

    test('端点与分割点固定，曲线严格单调', () {
      final c = ParametricCurve.from({
        'ParametricShadows': '100',
        'ParametricDarks': '-100',
        'ParametricLights': '100',
        'ParametricHighlights': '-100',
      })!;
      expect(c.eval(0), closeTo(0, 1e-9));
      expect(c.eval(1), closeTo(1, 1e-9));
      for (final e in const [0.25, 0.5, 0.75]) {
        expect(c.eval(e), closeTo(e, 1e-6),
            reason: '分割点 $e 不该被滑块推走');
      }
      var prev = -1.0;
      for (var i = 0; i <= 200; i++) {
        final y = c.eval(i / 200);
        expect(y, greaterThanOrEqualTo(prev - 1e-9),
            reason: 'x=${i / 200} 处曲线回折');
        expect(y, inInclusiveRange(0, 1));
        prev = y;
      }
    });

    test('每个滑块只影响自己那一段的中点', () {
      // 只推 Shadows：其它三个区域的中点必须仍在对角线上。
      final c = ParametricCurve.from({'ParametricShadows': '80'})!;
      expect(c.eval(0.125), greaterThan(0.125 + 0.01));
      for (final x in const [0.375, 0.625, 0.875]) {
        expect(c.eval(x), closeTo(x, 0.002),
            reason: '$x 属于别的分区，不该被 Shadows 串扰');
      }
      // 负滑块同理：方向相反、仍然单调。
      final neg = ParametricCurve.from({'ParametricShadows': '-80'})!;
      expect(neg.eval(0.125), lessThan(0.125 - 0.01));
    });

    test('分割点可移动，区域随分割点移动而不是固定 0.08 软窗口', () {
      final a = ParametricCurve.from({
        'ParametricShadows': '60',
        'ParametricShadowSplit': '10',
        'ParametricMidtoneSplit': '50',
        'ParametricHighlightSplit': '75',
      })!;
      final b = ParametricCurve.from({
        'ParametricShadows': '60',
        'ParametricShadowSplit': '40',
        'ParametricMidtoneSplit': '50',
        'ParametricHighlightSplit': '75',
      })!;
      expect((a.eval(0.30) - b.eval(0.30)).abs(), greaterThan(0.01),
          reason: '分割点变了，区域重心应该跟着变');
      expect(a.eval(0.10), closeTo(0.10, 1e-6));
      expect(b.eval(0.40), closeTo(0.40, 1e-6));
    });

    test('XMP 复合曲线的端点仍由点曲线决定', () {
      final text = File('test/fixtures/kirinoma-1.xmp').readAsStringSync();
      final raw = {
        'ParametricShadows': '8',
        'ParametricDarks': '7',
        'ParametricHighlights': '7',
      };
      final result = XmpCurves.parse(text, raw);
      expect(result.hasParametric, isTrue);
      final master = result.curves.channels[0];
      expect(master.points.first.dy, closeTo(56 / 255, 1e-6));
      expect(master.points.last.dy, closeTo(212 / 255, 1e-6));
      expect(master.points.length, XmpCurves.samples + 1);
    });
  });

  // ————————————————————— 相机配置文件 / Look —————————————————————
  group('相机配置文件 / Look 真查找表', () {
    test('真实 KIRINOMA-1 的 Stubbed Look 不伪造 LUT', () {
      final text = File('test/fixtures/kirinoma-1.xmp').readAsStringSync();
      final look = XmpLookParser.parse(text);
      expect(look.name, 'Adobe Color');
      expect(look.stubbed, isTrue);
      expect(look.table, isNull);
      expect(look.needsBinding, isFalse);
    });

    test('1D LookTable 明文表转成 3D LUT，Amount 烘焙进表', () {
      final rows = <String>[];
      for (var i = 0; i < 8; i++) {
        final t = i / 7;
        final v = t * t;
        rows.add('$v ${v * 0.9} ${v.toStringAsFixed(4)}');
      }
      const head =
          '<crs:Look><rdf:Description crs:Name="Test Film" crs:Amount="1"/></crs:Look>';
      final body = '<crs:LookTable>${rows.join(' ')}</crs:LookTable>';
      final look = XmpLookParser.parse(head + body);
      expect(look.hasTable, isTrue);
      expect(look.is3d, isFalse);
      expect(look.tripleCount, 8);

      final lut = look.table!;
      const size = XmpLookParser.default1dSize;
      expect(lut.size, size);
      expect(lut.rgba.length, size * size * size * 4);
      // 灰度中点被平方曲线压暗；恒等时应该是 0.5。
      final mid = ((8 * (size * size)) + (8 * size + 8)) * 4;
      expect(lut.rgba[mid], lessThan(110),
          reason: '1D 表应该真的改变像素值');
      expect(lut.rgba[mid + 3], 255);

      // Amount=0 必须退化成恒等 LUT，老照片才不会变样。
      final zero = XmpLookParser.parse(
              head.replaceAll('crs:Amount="1"', 'crs:Amount="0"') + body)
          .table!;
      for (var r = 0; r < size; r++) {
        final o = (0 * (size * size) + (0 * size + r)) * 4;
        expect(zero.rgba[o], (r / (size - 1) * 255).round(),
            reason: 'Amount=0 时 R 通道应恒等');
      }
    });

    test('3D RGBTable 按立方数识别成 2³ LUT', () {
      final rows = List.filled(8, '0.1 0.2 0.3').join(' ');
      final look = XmpLookParser.parse(
          '<crs:Look><rdf:Description crs:Name="Cube"/></crs:Look>'
          '<crs:RGBTable>$rows</crs:RGBTable>');
      expect(look.is3d, isTrue);
      expect(look.tripleCount, 8);
      expect(look.table!.size, 2);
    });

    test('导入内嵌表时 ParsedPreset 带着 lut，提示写明来源', () {
      const body = '<crs:Look><rdf:Description crs:Name="Test Film" '
          'crs:Amount="1"/></crs:Look>'
          '<crs:LookTable>0 0 0 0.5 0.45 0.4 1 1 1</crs:LookTable>';
      final p = _parse(_xmp(body), name: 'TestFilm.xmp');
      expect(p.lut, isNotNull);
      expect(p.notes.any((n) => n.contains('已应用相机配置文件')), isTrue,
          reason: '实际=${p.notes}');
      expect(p.notes.any((n) => n.contains('相机配置文件 / Look')), isFalse);
    });

    test('自定义 Look 只有名字时标记为需按名绑定', () {
      final look = XmpLookParser.parse(
          '<crs:Look><rdf:Description crs:Name="My Film Look" '
          'crs:Amount="0.7"/></crs:Look>');
      expect(look.needsBinding, isTrue);
      expect(look.amount, closeTo(0.7, 1e-9));
      final p = _parse(
          _xmp('<crs:Look><rdf:Description crs:Name="My Film Look" '
              'crs:Amount="0.7"/></crs:Look>'));
      expect(p.look, isNotNull);
      expect(p.notes.any((n) => n.contains('导入同名 .cube')), isTrue,
          reason: '实际=${p.notes}');
    });

    test('老式 crs:CameraProfile 也能按名绑定', () {
      final look = XmpLookParser.parse(
          '<rdf:Description crs:CameraProfile="Camera Vivid"/>');
      expect(look.needsBinding, isTrue);
      expect(look.name, 'Camera Vivid');
      final standard = XmpLookParser.parse(
          '<rdf:Description crs:CameraProfile="Adobe Color"/>');
      expect(standard.isEmpty, isTrue);
    });
  });

  // ————————————————————— 颜色范围 / 并集 —————————————————————
  group('颜色范围蒙版与同组组合语义', () {
    test('并集取 max，且修正型蒙版自己不调色', () {
      final w = combineMaskWeights(
        [0.3, 0.8, 0.5, 0.2],
        const [
          MaskCombine.add,
          MaskCombine.union,
          MaskCombine.add,
          MaskCombine.add
        ],
      );
      expect(w[0], closeTo(0.8, 1e-9));
      expect(w[1], 0);
      expect(w[2], closeTo(0.5, 1e-9));
    });

    test('union 与颜色范围字段能完整往返 sidecar', () {
      final m = Mask.color().copyWith(
        hueLo: 0.88,
        hueHi: 0.08,
        hueFeather: 0.02,
        satMin: 0.31,
        combine: MaskCombine.union,
      );
      final back = Mask.fromJson(m.toJson());
      expect(back.type, MaskType.color);
      expect(back.hueLo, closeTo(0.88, 1e-9));
      expect(back.hueHi, closeTo(0.08, 1e-9));
      expect(back.hueFeather, closeTo(0.02, 1e-9));
      expect(back.satMin, closeTo(0.31, 1e-9));
      expect(back.combine, MaskCombine.union);
      expect(back.isModifier, isTrue);
      expect(back == m, isTrue);
    });

    test('颜色范围槽位排在 159 起、每组 4 个', () {
      expect(AdjustSchema.colorBase, 159);
      for (var i = 0; i < kMaxMasks; i++) {
        expect(AdjustSchema.colorFloat(i), 159 + i * 4);
      }
    });

    test('同一 Correction 挂两个渐变：add + union，不再只取第一个', () {
      final body = '''
   <crs:MaskGroupBasedCorrections>
    <rdf:Seq>
     <rdf:li>
      <rdf:Description crs:What="Correction" crs:LocalExposure2012="0.5">
       <crs:CorrectionMasks>
        <rdf:Seq>
         <rdf:li crs:What="Mask/Gradient" crs:MaskValue="1" crs:MaskBlendMode="0"
                 crs:ZeroX="0.1" crs:ZeroY="0.5" crs:FullX="0.3" crs:FullY="0.5"/>
         <rdf:li crs:What="Mask/Gradient" crs:MaskValue="1" crs:MaskBlendMode="0"
                 crs:ZeroX="0.7" crs:ZeroY="0.5" crs:FullX="0.9" crs:FullY="0.5"/>
        </rdf:Seq>
       </crs:CorrectionMasks>
      </rdf:Description>
     </rdf:li>
    </rdf:Seq>
   </crs:MaskGroupBasedCorrections>''';
      final p = _parse(_xmp(body));
      expect(p.doc.masks, hasLength(2), reason: '实际=${p.notes}');
      expect(p.doc.masks[0].combine, MaskCombine.add);
      expect(p.doc.masks[0].adjust.isDefault, isFalse);
      expect(p.doc.masks[1].combine, MaskCombine.union);
      expect(p.doc.masks[1].adjust.isDefault, isTrue);
      expect(p.notes.any((n) => n.contains('其他蒙版')), isFalse);
    });

    String twoComponents(String secondMode) => _xmp('''
   <crs:MaskGroupBasedCorrections>
    <rdf:Seq>
     <rdf:li>
      <rdf:Description crs:What="Correction" crs:LocalExposure2012="0.5">
       <crs:CorrectionMasks>
        <rdf:Seq>
         <rdf:li crs:What="Mask/Gradient" crs:MaskValue="1" crs:MaskBlendMode="0"
                 crs:ZeroX="0.1" crs:ZeroY="0.5" crs:FullX="0.3" crs:FullY="0.5"/>
         <rdf:li crs:What="Mask/Gradient" crs:MaskValue="1" crs:MaskBlendMode="$secondMode"
                 crs:ZeroX="0.7" crs:ZeroY="0.5" crs:FullX="0.9" crs:FullY="0.5"/>
        </rdf:Seq>
       </crs:CorrectionMasks>
      </rdf:Description>
     </rdf:li>
    </rdf:Seq>
   </crs:MaskGroupBasedCorrections>''');

    test('MaskBlendMode=1/2 分别映射成相减 / 相交', () {
      final sub = _parse(twoComponents('1')).doc.masks;
      expect(sub, hasLength(2));
      expect(sub[0].combine, MaskCombine.add);
      expect(sub[1].combine, MaskCombine.subtract);
      final inter = _parse(twoComponents('2')).doc.masks;
      expect(inter[1].combine, MaskCombine.intersect);
    });
  });

  // ————————————————————— 着色器契约 —————————————————————
  group('着色器真的用上了新增 uniform', () {
    test('颜色范围 uniform 都有声明之外的引用', () {
      final src = File('shaders/adjust.frag').readAsStringSync();
      for (var i = 0; i < kMaxMasks; i++) {
        for (final suffix in const [
          'HueLo',
          'HueHi',
          'HueFeather',
          'SatMin'
        ]) {
          final key = 'uMask$i$suffix';
          final hits = RegExp('\\b$key\\b').allMatches(src).length;
          expect(hits, greaterThan(1), reason: '$key 只声明没参与运算');
        }
      }
      expect(src.contains('colorWindow('), isTrue);
      expect(src.contains('combinePair('), isTrue);
      expect(src.contains('rgb2hsv('), isTrue);
      expect(src.contains('vec3 srcRgb = c;'), isTrue);
    });
  });
}
