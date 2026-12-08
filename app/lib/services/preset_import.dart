import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import '../adjust/adjust_schema.dart';
import '../adjust/adjustments.dart';
import '../adjust/brush_mask.dart';
import '../adjust/cube_lut.dart';
import '../adjust/edit_doc.dart';
import '../adjust/filter.dart';
import '../adjust/mask.dart';
import 'file_picker_service.dart';
import 'lut_store.dart';
import 'preset_store.dart';
import 'xmp_curves.dart';
import 'xmp_look.dart';

enum PresetFormat { camimg, xmp, cube }

/// Lightroom 画笔半径在 XMP 里只有一个数，必须按画面某一条边归一化。
///
/// CamImg 的 [BrushStroke.radius] 按**短边**算，这里取同一个基准（系数 1）。
/// 如果哪天确认 Lightroom 实际按长边归一化，只改这一个数即可——
/// 不要挨个去调笔触，那样横竖构图会各错一半。
const double kXmpBrushRadiusScale = 1.0;

/// 没写 `crs:Radius` 时的兜底半径：短边 6%，约等于 Lightroom 的中号笔刷。
const double kXmpBrushDefaultRadius = 0.06;

/// 导入结果：`duplicate` 为 true 表示内容已存在，未重复入库；
/// `repaired` 为 true 表示命中的是旧条目，顺手把名字 / 蒙版修正了。
class ImportOutcome {
  final Filter filter;
  final bool duplicate;
  final bool repaired;

  const ImportOutcome(this.filter, {this.duplicate = false, this.repaired = false});
}

class ParsedPreset {
  final String fileName;
  final String name;
  final PresetFormat format;
  final EditDoc doc;
  final CubeLutData? lut;

  /// XMP 里引用了相机配置文件但本机没有内嵌表时，记下名字供导入阶段按名绑定。
  final XmpLook? look;
  final List<String> notes;

  /// 源文件内容指纹，导入时用来判重。
  final String fingerprint;

  const ParsedPreset({
    required this.fileName,
    required this.name,
    required this.format,
    required this.doc,
    required this.fingerprint,
    this.lut,
    this.look,
    this.notes = const [],
  });

  String get formatLabel => switch (format) {
        PresetFormat.camimg => 'CamImg 预设',
        PresetFormat.xmp => 'Lightroom XMP',
        PresetFormat.cube => '3D LUT (.cube)',
      };

  int get mappedCount =>
      doc.adjustments.toJson().entries.where((e) => (e.value as num) != 0).length;
}

/// 预设文件解析：.camimg / .xmp / .cube。
class PresetImporter {
  PresetImporter._();

  /// 文件内容指纹：长度 + FNV-1a / djb2 双路 32 位哈希。
  /// 只用于判重，不做安全用途；130KB 的 .cube 也在毫秒级。
  static String contentFingerprint(Uint8List bytes) {
    var fnv = 0x811c9dc5;
    var djb = 5381;
    for (var i = 0; i < bytes.length; i++) {
      final b = bytes[i];
      fnv = ((fnv ^ b) * 0x01000193) & 0xFFFFFFFF;
      djb = ((djb * 33) + b) & 0xFFFFFFFF;
    }
    return '${bytes.length.toRadixString(16)}-'
        '${fnv.toRadixString(16)}-${djb.toRadixString(16)}';
  }

  static ParsedPreset parse(PickedFile file) {
    final name = file.name;
    final lower = name.toLowerCase();
    final bytes = file.bytes;
    final fp = contentFingerprint(bytes);
    if (lower.endsWith('.cube')) {
      return _parseCube(name, bytes, fp);
    }
    if (lower.endsWith('.xmp')) {
      return _parseXmp(name, bytes, fp);
    }
    if (lower.endsWith('.camimg') || lower.endsWith('.json')) {
      return _parseCamimg(name, bytes, fp);
    }
    // 内容嗅探
    try {
      final text = const Utf8Decoder().convert(bytes);
      if (text.trimLeft().startsWith('{')) return _parseCamimg(name, bytes, fp);
      if (text.contains('LUT_3D_SIZE') || text.contains('TITLE')) {
        return _parseCube(name, bytes, fp);
      }
      if (text.contains('crs:') || text.contains('<x:xmpmeta')) {
        return _parseXmp(name, bytes, fp);
      }
    } catch (_) {}
    throw const FormatException('无法识别的预设格式（支持 .camimg / .xmp / .cube）');
  }

  static String _stem(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  static ParsedPreset _parseCube(String name, Uint8List bytes, String fp) {
    final data = CubeLutData.parse(bytes, fallbackName: _stem(name));
    final notes = <String>[
      '尺寸 ${data.size}³，将作为独立预设套用，可用「预设强度」调节浓淡',
    ];
    if (CubeLutData.hasNonUnitDomain(bytes)) {
      notes.add('文件使用了非 0–1 的 DOMAIN 范围，已按 0–1 归一化处理，色彩可能有偏差');
    }
    return ParsedPreset(
      fileName: name,
      name: data.title.isEmpty ? _stem(name) : data.title,
      format: PresetFormat.cube,
      doc: EditDoc.zero,
      lut: data,
      fingerprint: fp,
      notes: notes,
    );
  }

  static ParsedPreset _parseCamimg(String name, Uint8List bytes, String fp) {
    final decoded = jsonDecode(const Utf8Decoder().convert(bytes));
    if (decoded is! Map) {
      throw const FormatException('不是有效的 CamImg 预设文件');
    }
    final type = decoded['type'] as String?;
    if (type != null && type != 'camimg-preset' && decoded['doc'] == null) {
      throw FormatException('预设类型不匹配：$type');
    }
    final doc = EditDoc.fromJson(decoded['doc']);
    final presetName =
        (decoded['name'] as String?)?.trim().isNotEmpty == true
            ? (decoded['name'] as String).trim()
            : _stem(name);
    CubeLutData? lut;
    final lutJson = decoded['lut'];
    if (lutJson != null) {
      try {
        lut = CubeLutData.fromJson(lutJson);
      } catch (e) {
        throw FormatException('文件里的 LUT 数据损坏：$e');
      }
    }
    return ParsedPreset(
      fileName: name,
      name: presetName,
      format: PresetFormat.camimg,
      doc: doc,
      lut: lut,
      fingerprint: fp,
      notes: [
        if (lut != null) '包含内嵌 3D LUT（${lut.size}³）',
        '完整还原 ${doc.adjustments.toJson().entries.where((e) => (e.value as num) != 0).length} 项调整参数',
        if (!doc.curves.isDefault) '包含色调曲线',
        if (!doc.crop.isIdentity) '包含裁剪设置',
      ],
    );
  }

  static ParsedPreset _parseXmp(String name, Uint8List bytes, String fp) {
    final text = const Utf8Decoder().convert(bytes);
    final raw = <String, String>{};

    // 属性形式：crs:Exposure2012="+0.50"
    for (final m in RegExp(r'crs:([A-Za-z0-9_]+)\s*=\s*"([^"]*)"')
        .allMatches(text)) {
      raw[m.group(1)!] = m.group(2)!;
    }
    // 元素形式：<crs:Contrast2012>+20</crs:Contrast2012>
    for (final m in RegExp(
            r'<crs:([A-Za-z0-9_]+)[^>]*>\s*([^<]*?)\s*</crs:\1>')
        .allMatches(text)) {
      raw[m.group(1)!] = m.group(2)!.trim();
    }

    final mapping = _xmpMapping();
    final values = <String, double>{};
    final skipped = <String>[];
    for (final entry in raw.entries) {
      final target = mapping[entry.key];
      if (target == null) continue;
      final param = AdjustSchema.byKey[target];
      if (param == null) continue;
      final v = double.tryParse(entry.value.trim().replaceAll(',', '.'));
      if (v == null) continue;
      // 老版 XMP 的 Temperature 是绝对开尔文值（如 5500），不能当相对偏移用
      if (target == 'temperature' && v.abs() > 200) {
        skipped.add('绝对色温值');
        continue;
      }
      final clamped = v.clamp(param.min, param.max).toDouble();
      // 判断「有没有改过」要跟这个参数自己的默认值比，不能跟 0 比：
      // 颗粒频率默认 50、锐化半径默认 1，XMP 写 0 是真实调整而不是没调。
      if ((clamped - param.def).abs() < 0.0001) continue;
      values[target] = clamped;
    }

    // 新版颜色分级的「混合」换算成 CamImg 的「平衡」：50 → 0、0 → -100、
    // 100 → +100。中性值不写入，让旧版 SplitToningBalance 保留下来——
    // Lightroom 18.x 导出时两个字段都会写，直接映射会把 -100 顶成 +50。
    final blending = double.tryParse(
        (raw['ColorGradeBlending'] ?? '').trim().replaceAll(',', '.'));
    if (blending != null) {
      final converted = ((blending - 50) * 2).clamp(-100.0, 100.0).toDouble();
      if (converted.abs() >= 0.0001) {
        values['gradeBalance'] = converted;
      }
    }

    if (values.isEmpty && raw.isEmpty) {
      throw const FormatException('XMP 里没找到 crs: 调整参数（可能是仅含元数据的文件）');
    }

    // 预设名只认 <crs:Name> 元素（Lightroom 写的是
    // `<crs:Name><rdf:Alt><rdf:li xml:lang="x-default">名字</rdf:li></rdf:Alt></crs:Name>`）。
    // 绝不能读 `crs:Name` 属性：那是 Look（相机配置文件）的名字，几乎所有
    // Lightroom 预设都带一个 `crs:Name="Adobe Color"` 的 Look 存根，读它会让
    // 每一个导入的 XMP 都叫「Adobe Color」。
    var presetName = _xmpPresetName(text);
    if (presetName.isEmpty) presetName = (raw['PresetName'] ?? '').trim();
    if (presetName.isEmpty) presetName = _stem(name);

    // 曲线不再列为「未导入」：点曲线（RGB + 三通道）与参数曲线都还原成
    // CamImg 的 4 条曲线，套用预设时一起生效。
    final curveResult = XmpCurves.parse(text, raw);
    final look = XmpLookParser.parse(text);
    final notes = <String>[
      '已映射 ${values.length} 项参数到 CamImg 调整体系',
      if (curveResult.hasContent)
        '已导入 ${curveResult.pointCurveCount} 条色调曲线'
            '${curveResult.hasParametric ? '（含参数曲线）' : ''}',
      if (look.hasTable)
        '已应用相机配置文件「${look.name}」的内嵌查找表'
            '（${look.is3d ? '3D' : '1D'}，${look.tripleCount} 组，'
            '混合量 ${(look.amount * 100).round()}%）',
    ];
    final unsupported = <String>[];
    // Stubbed 的 Adobe Color 只是名字引用、没有表也没有额外效果，不报「未导入」；
    // 只有名字的自定义 Look 交给导入阶段去 LUT 库按名绑定同名 .cube。
    if (look.needsBinding) {
      unsupported.add('相机配置文件「${look.name}」未在本机'
          '（导入同名 .cube 后可自动套用）');
    }
    // 局部蒙版现在三种都能导入了：径向 / 线性还原成几何蒙版，画笔按
    // `crs:Dabs` 的笔迹点还原成笔触（半径按短边归一化）。
    final parsedMasks = _xmpMasks(text);
    if (parsedMasks.masks.isNotEmpty) {
      final lum = parsedMasks.masks.where((m) => m.isLuminance).length;
      final col = parsedMasks.masks.where((m) => m.isColor).length;
      final br = parsedMasks.masks.where((m) => m.isBrush).length;
      final kinds = <String>[
        if (lum > 0) '$lum 个明亮度范围',
        if (col > 0) '$col 个颜色范围',
        if (br > 0) '$br 个画笔',
      ];
      notes.add('已导入 ${parsedMasks.masks.length} 个局部蒙版'
          '${kinds.isEmpty ? '' : '（含 ${kinds.join('、')}）'}'
          '（套用预设时一起生效）');
    }
    if (parsedMasks.skippedBrush > 0) {
      unsupported.add('画笔蒙版 ${parsedMasks.skippedBrush} 个'
          '（CamImg 只支持 1 个画笔，多出的选区会并成一片、故略去）');
    }
    if (parsedMasks.skippedDepth > 0) {
      unsupported.add('深度范围蒙版 ${parsedMasks.skippedDepth} 个'
          '（需要深度图，本照片没有该通道）');
    }
    if (parsedMasks.skippedRange > 0) {
      unsupported.add('范围蒙版 ${parsedMasks.skippedRange} 个（缺区间数据）');
    }
    if (parsedMasks.skippedOther > 0) {
      unsupported.add('其他蒙版 ${parsedMasks.skippedOther} 个');
    }
    if (parsedMasks.truncated > 0) {
      notes.add('该预设含 ${parsedMasks.masks.length + parsedMasks.truncated} '
          '个蒙版，超出上限的部分已省略（CamImg 最多 $kMaxMasks 个）');
    }
    if (unsupported.isNotEmpty) {
      notes.add('未导入：${unsupported.join('、')}（CamImg 暂不支持）');
    }
    if (skipped.isNotEmpty) {
      notes.add('已跳过 ${skipped.join('、')}（与相对色温单位不兼容）');
    }
    if (values.isEmpty && parsedMasks.masks.isEmpty) {
      notes.add('该文件没有可映射的数值调整，导入后为「原图」效果');
    }

    // XMP 预设 = 滑块参数 + 色调曲线 + 局部蒙版；裁剪保持默认。
    final doc = EditDoc(
      adjustments: Adjustments.zero.withValues(values),
      curves: curveResult.curves,
      masks: parsedMasks.masks,
    );
    return ParsedPreset(
      fileName: name,
      name: presetName,
      format: PresetFormat.xmp,
      doc: doc,
      fingerprint: fp,
      lut: look.table,
      look: look.needsBinding ? look : null,
      notes: notes,
    );
  }

  // ————————————————————————— XMP 局部蒙版 —————————————————————————

  /// 从 XMP 里还原局部调整蒙版（Lightroom 的「蒙版」面板）。
  ///
  /// 结构大致是：
  /// ```xml
  /// <crs:MaskGroupBasedCorrections>
  ///   <rdf:Seq>
  ///     <rdf:li><rdf:Description crs:What="Correction"
  ///         crs:LocalExposure2012="+0.5" ...>
  ///       <crs:CorrectionMasks><rdf:Seq>
  ///         <rdf:li crs:What="Mask/Gradient" crs:ZeroX=".4" crs:ZeroY=".62" .../>
  ///       </rdf:Seq></crs:CorrectionMasks>
  ///     </rdf:Description></rdf:li>
  ///   </rdf:Seq>
  /// </crs:MaskGroupBasedCorrections>
  /// ```
  ///
  /// 这里不做完整 XML 解析，只按「一个 Correction 块 = 一组局部参数」切开，
  /// 再从块内的蒙版节点属性里认出径向 / 线性两种几何、`crs:Dabs` 笔迹，
  /// 以及 `Mask/RangeMask` + `crs:CorrectionRangeMask`（明亮度 / 颜色范围）。
  ///
  /// 画笔按 `crs:Dabs` 的点序列还原（见 [_brushStrokes]）；**一个预设只还原
  /// 一个画笔蒙版**（着色器只有一个权重纹理，见 [kMaxBrushMasks]），多出来的
  /// 计入 [ _XmpMasks.skippedBrush ]。深度范围需要逐像素深度图，计入
  /// [ _XmpMasks.skippedDepth ]。
  ///
  /// 一个 `Correction` 里的多个蒙版组件属于**同一组**：第一个带这一组的调色
  /// 参数，其余按 `crs:MaskBlendMode` 修正这一组的权重（缺省 = 并集），自己
  /// 不调色。以前只能「同组只取第一个几何」，多组件预设会直接丢掉后面的选区。
  static _XmpMasks _xmpMasks(String text) {
    final masks = <Mask>[];
    var brush = 0;
    // 整个预设只还原一个画笔蒙版（着色器只有一个权重纹理），
    // 所以上限要在**所有组之间**累计，不能只看当前组。
    var brushMasks = 0;
    var depth = 0;
    var range = 0;
    var other = 0;
    var truncated = 0;

    /// 超出上限的蒙版不占槽位，但要让用户知道被省略了。
    bool push(Mask m) {
      if (masks.length >= kMaxMasks) {
        truncated++;
        return false;
      }
      masks.add(m);
      return true;
    }

    for (final block in _correctionBlocks(text)) {
      // 每个局部调整组都以 crs:What="Correction" 开头；组内可挂多个蒙版。
      final groups = block.split(RegExp(r'crs:What\s*=\s*"Correction"'));
      for (var i = 1; i < groups.length; i++) {
        final chunk = groups[i];
        final adjust = _correctionAdjust(chunk);
        final nodes = _maskNodes(chunk).toList();
        final parsedRange = _rangeMasks(nodes, chunk);
        depth += parsedRange.skippedDepth;
        range += parsedRange.skipped;

        // 画笔按 Dabs 还原（一段 Dabs = 一笔），几何按节点属性还原。
        final dabs = _dabsElements(chunk);
        final strokes = _brushStrokes(nodes, dabs, chunk);

        // 按 XMP 顺序收集这一组里所有能还原的组件。
        // union 对顺序不敏感；subtract / intersect 按 XMP 原文顺序依次作用，
        // 所以画笔与几何要混在一起按字符位置排，而不是「几何在前画笔在后」。
        final slots = <({int at, Map<String, String> attrs, bool paint})>[
          for (final n in nodes)
            (
              at: int.tryParse(n['__at'] ?? '') ?? 0,
              attrs: n,
              paint: false,
            ),
          // 同一组的多段 Dabs 属于同一个画笔组件，合并进第一次出现的槽位。
          if (dabs.isNotEmpty) (at: dabs.first.at, attrs: dabs.first.attrs, paint: true),
        ]..sort((a, b) => a.at.compareTo(b.at));

        var brushAdded = false;
        final components = <_MaskComponent>[];
        for (final slot in slots) {
          final node = slot.attrs;
          final what = node['__what'] ?? '';
          if (!slot.paint && what.contains('RangeMask')) continue;
          if (slot.paint || what.contains('Paint') || what.contains('Brush')) {
            // 写了 Paint / Brush 却一个可用笔触都没有（Dabs 缺失或被截断），
            // 才计入「未导入」；否则这就是一个能还原的画笔蒙版。
            if (strokes.isEmpty) {
              if (!brushAdded) brush++;
              brushAdded = true;
              continue;
            }
            if (brushAdded) continue;
            brushAdded = true;
            if (brushMasks >= kMaxBrushMasks) {
              // 着色器只有一个画笔权重纹理；第二个画笔只能如实报「未导入」，
              // 不能悄悄叠进同一个纹理（那样两个选区会糊成一片）。
              brush++;
              continue;
            }
            brushMasks++;
            components.add(_MaskComponent(
              Mask(
                type: MaskType.brush,
                strokes: List<BrushStroke>.unmodifiable(strokes),
              ),
              _maskBlendMode(node),
            ));
            continue;
          }
          final geom = _maskGeometry(node);
          if (geom != null) {
            components.add(_MaskComponent(geom, _maskBlendMode(node)));
          } else {
            other++;
          }
        }
        components.addAll(parsedRange.components);

        if (components.isEmpty) {
          // brushAdded 时已经记过一次「未导入」，别重复计数。
          if (!brushAdded && chunk.contains('crs:Dabs')) brush++;
          continue;
        }
        for (var c = 0; c < components.length; c++) {
          final item = components[c];
          final first = c == 0;
          var combine = first ? MaskCombine.add : item.blend;
          // XMP 的 blend=0（Add）在同组里就是并集，不是另起一组调色。
          if (!first && combine == MaskCombine.add) {
            combine = MaskCombine.union;
          }
          push(item.mask.copyWith(
            combine: combine,
            adjust: first ? adjust : MaskAdjust.zero,
          ));
        }
      }
    }
    return _XmpMasks(masks, brush, depth, range, other, truncated);
  }

  /// XMP 的 `crs:MaskBlendMode`：0 = 加入同组（并集）、1 = 减去、2 = 相交。
  /// 新版还会用 `crs:MaskSubType` 明确写 Intersect，优先认它。
  static MaskCombine _maskBlendMode(Map<String, String> a) {
    if ((a['crs:MaskSubType'] ?? '').toLowerCase().contains('intersect')) {
      return MaskCombine.intersect;
    }
    final raw = int.tryParse((a['crs:MaskBlendMode'] ?? '').trim()) ?? 0;
    return switch (raw) {
      1 => MaskCombine.subtract,
      2 => MaskCombine.intersect,
      _ => MaskCombine.union,
    };
  }

  static List<double> _floats(String raw) {
    final out = <double>[];
    for (final s in raw.trim().split(RegExp(r'[\s,]+'))) {
      final d = double.tryParse(s);
      if (d != null) out.add(d);
    }
    return out;
  }

  /// 解析一组里的明亮度范围蒙版。
  ///
  /// 结构是「蒙版节点 + 子元素各存一半」，所以要合起来看：
  /// ```xml
  /// <rdf:Description crs:What="Mask/RangeMask" crs:MaskValue="1" crs:MaskInverted="false">
  ///   <crs:CorrectionRangeMask crs:Type="2" crs:Invert="false"
  ///                            crs:LumRange="0.000000 0.095519 1.000000 1.000000"/>
  /// </rdf:Description>
  /// ```
  /// `crs:Type`：1 = 颜色范围，2 = 明亮度范围，3 = 深度范围。
  /// 1 和 2 都能还原；3 需要逐像素深度图，JPEG / RAW 预览没有这个通道，
  /// 只能如实计数并在导入提示里说清楚，绝不静默当成亮度范围糊过去。
  static ({
    List<_MaskComponent> components,
    int skippedDepth,
    int skipped,
  }) _rangeMasks(
    List<Map<String, String>> nodes,
    String chunk,
  ) {
    final nodeAttrs = nodes
        .where((n) => (n['__what'] ?? '').contains('RangeMask'))
        .toList();
    // 子元素里存区间数据；有的第三方工具直接写在蒙版节点上，所以两边都看。
    final childAttrs = <Map<String, String>>[];
    for (final m
        in RegExp(r'<crs:CorrectionRangeMask\b([^>]*)>').allMatches(chunk)) {
      childAttrs.add(_attrMap(m.group(1)!));
    }
    final count = math.max(nodeAttrs.length, childAttrs.length);
    final out = <_MaskComponent>[];
    var skippedDepth = 0;
    var skipped = 0;
    for (var i = 0; i < count; i++) {
      final merged = <String, String>{
        if (i < nodeAttrs.length) ...nodeAttrs[i],
        if (i < childAttrs.length) ...childAttrs[i],
      };
      final type = int.tryParse((merged['crs:Type'] ?? '2').trim()) ?? 2;
      if (type == 3) {
        skippedDepth++;
        continue;
      }
      final m = type == 1 ? _colorMask(merged) : _luminanceMask(merged);
      if (m == null) {
        skipped++; // 写了范围类型但缺区间数据，解析不出来
        continue;
      }
      out.add(_MaskComponent(m, _maskBlendMode(merged)));
    }
    return (components: out, skippedDepth: skippedDepth, skipped: skipped);
  }

  /// 颜色范围 → [MaskType.color]。
  ///
  /// `crs:ColorRange` 与 `crs:LumRange` 同构，是 **外低 / 内低 / 内高 / 外高**
  /// 四个 0–1（或 0–360 度）的色相值；内低–内高是全强度区间，两侧是过渡带。
  /// CamImg 存成环形色相区间 + 过渡带，再叠一个饱和度门排除灰色像素。
  static Mask? _colorMask(Map<String, String> a) {
    final raw = a['crs:ColorRange'] ?? a['crs:ColorRangeHue'];
    if (raw == null) return null;
    final v = _floats(raw);
    if (v.length < 2) return null;

    double lo;
    double hi;
    var feather = 0.04;
    if (v.length >= 4) {
      lo = v[1];
      hi = v[2];
      feather = math.max((v[1] - v[0]).abs(), (v[3] - v[2]).abs());
    } else {
      lo = v[0];
      hi = v[1];
      if (v.length >= 3) feather = v[2];
    }
    // 部分工具把色相写成角度 0..360。
    if (lo > 1.0 || hi > 1.0) {
      lo = (lo / 360.0) % 1.0;
      hi = (hi / 360.0) % 1.0;
      feather /= 360.0;
    }

    // 采样信息若带饱和度，用它推门限；否则默认 0.12，排除不稳定色相的中性灰。
    var satMin = 0.12;
    final sample = a['crs:ColorSampleInfo'];
    if (sample != null) {
      final s = _floats(sample);
      if (s.length >= 2) {
        var sv = s[1];
        if (sv > 1.0) sv /= 100.0;
        satMin = (sv * 0.55).clamp(0.05, 0.6);
      }
    }
    return Mask(
      type: MaskType.color,
      hueLo: lo.clamp(0.0, 1.0),
      hueHi: hi.clamp(0.0, 1.0),
      hueFeather: feather.clamp(0.001, 0.25),
      satMin: satMin,
      strength: _maskValue(a),
      inverted: a['crs:Invert'] == 'true' ||
          (a['crs:Invert'] == null && a['crs:MaskInverted'] == 'true'),
    );
  }

  /// 明亮度范围 → [MaskType.luminance]。
  ///
  /// `crs:LumRange` 是四个 0–1 的数：**外低 / 内低 / 内高 / 外高**。
  /// 内低–内高是全强度区间，外低–内低与外高–外高是两条过渡带。
  /// CamImg 只存「区间 + 过渡带宽度」，两条过渡带取较宽的那条（绝大多数预设
  /// 两边相等，这一处近似不会造成可见差异）。
  static Mask? _luminanceMask(Map<String, String> a) {
    // Type 缺省按明亮度处理（老文件不写这个字段）。
    final type = int.tryParse((a['crs:Type'] ?? '2').trim()) ?? 2;
    if (type != 2) return null;
    final raw = a['crs:LumRange'];
    if (raw == null) return null;
    final v = <double>[];
    for (final s in raw.trim().split(RegExp(r'[\s,]+'))) {
      final d = double.tryParse(s);
      if (d != null) v.add(d);
    }
    if (v.length < 2) return null;

    double lo;
    double hi;
    var feather = 0.0;
    if (v.length >= 4) {
      lo = v[1];
      hi = v[2];
      feather = math.max((v[1] - v[0]).abs(), (v[3] - v[2]).abs());
    } else {
      lo = v[0];
      hi = v[1];
      if (v.length >= 3) feather = v[2];
    }
    if (hi < lo) {
      final t = lo;
      lo = hi;
      hi = t;
    }
    return Mask(
      type: MaskType.luminance,
      lumMin: lo.clamp(0.0, 1.0),
      lumMax: hi.clamp(0.0, 1.0),
      lumFeather: feather.clamp(0.0, 0.5),
      strength: _maskValue(a),
      // 范围自己的 Invert 优先（Lightroom 的「反转」按钮），
      // 没写时才看蒙版的 MaskInverted。
      inverted: a['crs:Invert'] == 'true' ||
          (a['crs:Invert'] == null && a['crs:MaskInverted'] == 'true'),
    );
  }

  /// 收集所有承载局部调整的容器。
  ///
  /// 新版「蒙版」写在 `MaskGroupBasedCorrections`，旧版渐变滤镜 / 径向滤镜
  /// 写在 `GradientBasedCorrections`，两种都得认 —— 老预设里后者更常见。
  static List<String> _correctionBlocks(String text) {
    const tags = [
      'crs:MaskGroupBasedCorrections',
      'crs:GradientBasedCorrections',
      // 老版本（LR5 以前）画笔写在独立的 PaintBasedCorrections 里，
      // 结构一样是「Correction 块 + What=Paint 的蒙版节点」。
      'crs:PaintBasedCorrections',
      'crs:CircularGradientBasedCorrections',
    ];
    final out = <String>[];
    for (final tag in tags) {
      var from = 0;
      while (true) {
        final start = text.indexOf('<$tag>', from);
        if (start < 0) break;
        final close = text.indexOf('</$tag>', start);
        out.add(text.substring(start, close < 0 ? text.length : close));
        if (close < 0) break;
        from = close + tag.length;
      }
    }
    return out;
  }

  /// 蒙版节点有两种写法：`<rdf:Description …/>` 与 `<rdf:li …/>`。
  ///
  /// 真实 Lightroom 文件里线性渐变恰好写在 `<rdf:li crs:What="Mask/Gradient"…>`，
  /// 只认 Description 的话这种蒙版一个都读不到 —— 这正是「导入了但蒙版没起
  /// 作用」的直接原因。
  static Iterable<Map<String, String>> _maskNodes(String chunk) sync* {
    final re = RegExp(
        r'<(rdf:li|rdf:Description)\b([^>]*crs:What\s*=\s*"([^"]*)"[^>]*)>');
    for (final m in re.allMatches(chunk)) {
      final what = m.group(3)!;
      if (!what.startsWith('Mask')) continue;
      // `__at` 是节点在块里的字符位置：画笔（Dabs）与几何要按 XMP 原文顺序
      // 排在一起，相减 / 相交才是「依次作用」而不是碰巧能跑。
      yield {..._attrMap(m.group(2)!), '__what': what, '__at': '${m.start}'};
    }
  }

  static Mask? _maskGeometry(Map<String, String> a) {
    final what = a['__what'] ?? '';
    if (what.contains('CircularGradient') || what.contains('Radial')) {
      return _radialGeometry(a) ?? _radialFromBounds(a);
    }
    if (what.contains('Gradient')) return _linearGeometry(a);
    // 第三方写法的兜底：按属性存在性判断形状。
    return _radialGeometry(a) ?? _radialFromBounds(a) ?? _linearGeometry(a);
  }

  /// 收集块里所有带 `crs:Dabs` 的元素。**一段 Dabs = 一笔**。
  ///
  /// 画笔的写法跨了三代，属性位置各不相同：
  /// ```xml
  /// <!-- 新版：Dabs 与 Radius / Flow 在同一个 rdf:li 上 -->
  /// <crs:MaskPath><rdf:Seq>
  ///   <rdf:li crs:Dabs="0.31 0.42 0.33 0.45" crs:Radius="0.08" crs:Flow="1"/>
  /// </rdf:Seq></crs:MaskPath>
  ///
  /// <!-- 旧版：Radius / Flow 挂在 Paint 节点上，Dabs 只有一个 -->
  /// <rdf:Description crs:What="Mask/Paint" crs:Dabs="..." crs:Radius="0.08"/>
  /// ```
  ///
  /// 所以这里只按「标签里有 crs:Dabs」扫，不依赖 `crs:What` 的位置——
  /// 有的文件把 What 写成子元素 `<crs:What>Mask/Paint</crs:What>`，
  /// 只认属性的话整段笔迹会凭空消失。
  static List<({int at, Map<String, String> attrs})> _dabsElements(String chunk) {
    final out = <({int at, Map<String, String> attrs})>[];
    final re = RegExp(r'<[A-Za-z0-9_:]+\b([^>]*crs:Dabs\s*=\s*"[^"]*"[^>]*)>');
    for (final m in re.allMatches(chunk)) {
      out.add((at: m.start, attrs: _attrMap(m.group(1)!)));
    }
    return out;
  }

  /// 把 `crs:Dabs` 还原成 [BrushStroke]。
  ///
  /// 约定与坑：
  /// 1. **Dabs 是一串 [x, y] 浮点对**，画面归一化 0..1（不是像素、也不是
  ///    相对笔刷框），所以同一份预设在任何分辨率、任何画幅下都落在同一处；
  /// 2. 半径只有一个数，必须按某一条边归一化 —— CamImg 按**短边**
  ///    （[kXmpBrushRadiusScale] 是唯一的基准开关）；
  /// 3. `crs:Feather` 越大越软，CamImg 的 `hardness` 恰好相反，取 `1 - feather`；
  /// 4. `crs:MaskValue <= 0` 在 Lightroom 里是橡皮擦，这里也按擦除落笔。
  static List<BrushStroke> _brushStrokes(
    List<Map<String, String>> nodes,
    List<({int at, Map<String, String> attrs})> dabs,
    String chunk,
  ) {
    if (dabs.isEmpty) return const [];

    // 默认值：优先 Paint 节点，其次块级属性（几何蒙版不用 Radius，不冲突）。
    var defaults = const <String, String>{};
    for (final n in nodes) {
      final w = n['__what'] ?? '';
      if (w.contains('Paint') || w.contains('Brush')) {
        defaults = n;
        break;
      }
    }
    if (defaults.isEmpty) defaults = _attrMap(chunk);
    double? pick(Map<String, String> el, String key) =>
        _num(el, key) ?? _num(defaults, key);

    final strokes = <BrushStroke>[];
    for (final d in dabs) {
      final nums = _floats(d.attrs['crs:Dabs'] ?? '');
      if (nums.length < 2) continue;
      final points = <StrokePoint>[];
      for (var i = 0; i + 1 < nums.length; i += 2) {
        points.add(StrokePoint(
          nums[i].clamp(0.0, 1.0),
          nums[i + 1].clamp(0.0, 1.0),
        ));
      }
      if (points.isEmpty) continue;
      final radius = (pick(d.attrs, 'crs:Radius') ?? kXmpBrushDefaultRadius) *
          kXmpBrushRadiusScale;
      final flow = pick(d.attrs, 'crs:Flow') ?? 1.0;
      final feather = pick(d.attrs, 'crs:Feather');
      final value = pick(d.attrs, 'crs:MaskValue') ?? 1.0;
      strokes.add(BrushStroke(
        points: points,
        radius: radius.clamp(0.004, 0.35),
        flow: flow.clamp(0.05, 1.0),
        hardness: feather == null ? 0.5 : (1.0 - feather).clamp(0.0, 1.0),
        erase: value <= 0.001,
      ));
    }
    return strokes;
  }

  /// 把 `crs:LocalExposure2012` 这类局部参数映射到 [MaskAdjust]。
  ///
  /// 只映射 CamImg 支持的那 7 项，其余（清晰度 / 去朦胧 / 锐化…）静默丢弃，
  /// 因为蒙版的着色器只有一个 pass，塞不进整套 51 项参数。
  ///
  /// 尺度：Lightroom 的局部量在 XMP 里是 **-1..1 的比例**（曝光除外，它是 EV），
  /// 而全局参数才是 -100..100。以前直接当 -100..100 用，`-0.527873` 的局部阴影
  /// 只剩 0.5% 的效果，看起来就是「蒙版导进来了却什么都没变」。
  /// 整组判定：组里有一个非曝光量超过 1.5，就认为这组本来就是 -100..100
  /// （部分第三方工具这么写），否则整组 ×100。
  static MaskAdjust _correctionAdjust(String chunk) {
    final attrs = _attrMap(chunk);
    double raw(List<String> keys) {
      for (final k in keys) {
        final v = _num(attrs, 'crs:$k');
        if (v != null) return v;
      }
      return 0;
    }

    // 曝光恒为 EV，不参与尺度判定也不缩放。
    final exposure = raw(['LocalExposure2012', 'LocalExposure']);
    final others = <String, double>{
      'contrast': raw(['LocalContrast2012', 'LocalContrast']),
      'highlights': raw(['LocalHighlights2012', 'LocalHighlights']),
      'shadows': raw(['LocalShadows2012', 'LocalShadows']),
      'saturation': raw(['LocalSaturation']),
      'temperature': raw(['LocalTemperature']),
      'tint': raw(['LocalTint']),
      // 局部清晰度最常用于「亮度范围」蒙版（整片压一层负清晰度当柔光），
      // 不映射的话这种蒙版导进来参数全是 0，看起来就是「蒙版没作用」。
      'clarity': raw(['LocalClarity2012', 'LocalClarity']),
    };
    final ratio = others.values.every((v) => v.abs() <= 1.5);
    double s(double v) => ratio ? v * 100 : v;

    return MaskAdjust(
      exposure: exposure.clamp(-5.0, 5.0),
      contrast: s(others['contrast']!).clamp(-100.0, 100.0),
      highlights: s(others['highlights']!).clamp(-100.0, 100.0),
      shadows: s(others['shadows']!).clamp(-100.0, 100.0),
      saturation: s(others['saturation']!).clamp(-100.0, 100.0),
      temperature: s(others['temperature']!).clamp(-100.0, 100.0),
      tint: s(others['tint']!).clamp(-100.0, 100.0),
      clarity: s(others['clarity']!).clamp(-100.0, 100.0),
    );
  }

  /// 径向渐变：CenterX/CenterY + RadiusX/RadiusY + Feather + Angle。
  ///
  /// 尺寸单位有损：Lightroom 的 RadiusX 相对画面宽度、RadiusY 相对高度，
  /// 而 CamImg 的 size 相对**短边**、椭圆比单独给。这里取两个半径的平均值
  /// 当 size、半径比当 aspect —— 方形照片完全一致，极端画幅会有几成偏差，
  /// 但方向和浓淡是对的，用户可以直接在画面上拖中心点微调。
  static Mask? _radialGeometry(Map<String, String> a) {
    final cx = _num(a, 'crs:CenterX');
    final cy = _num(a, 'crs:CenterY');
    if (cx == null || cy == null) return null;
    final rx = (_num(a, 'crs:RadiusX') ?? 0.25).abs();
    final ry = (_num(a, 'crs:RadiusY') ?? rx).abs();
    if (rx < 1e-4 || ry < 1e-4) return null;
    final feather = _num(a, 'crs:Feather') ?? 50;
    var angle = _num(a, 'crs:Angle') ?? 0;
    // 竖椭圆（ry > rx）不能靠 aspect 表达（CamImg 的 aspect 上限是 1），
    // 旋转 90° 再取倒数，形状才不会被压成横向长条。
    var aspect = (ry / rx).clamp(0.2, 1.0).toDouble();
    if (ry > rx) {
      angle += 90;
      aspect = (rx / ry).clamp(0.2, 1.0).toDouble();
    }
    return Mask(
      type: MaskType.radial,
      cx: cx.clamp(0.0, 1.0),
      cy: cy.clamp(0.0, 1.0),
      angle: angle,
      size: ((rx + ry) / 2).clamp(0.02, 1.0),
      feather: feather.clamp(0.0, 100.0),
      aspect: aspect,
      inverted: a['crs:MaskInverted'] == 'true',
      strength: _maskValue(a),
    );
  }

  /// 旧版渐变滤镜 / 径向滤镜的椭圆：Top/Left/Bottom/Right 边界框。
  ///
  /// 老版本 Lightroom 不存中心点与半径，只存外接矩形（x 相对宽度、y 相对高度），
  /// 这里换回中心 + 半径；Roundness 只是把椭圆压扁，忽略。
  static Mask? _radialFromBounds(Map<String, String> a) {
    final t = _num(a, 'crs:Top');
    final l = _num(a, 'crs:Left');
    final b = _num(a, 'crs:Bottom');
    final r = _num(a, 'crs:Right');
    if (t == null || l == null || b == null || r == null) return null;
    final rx = (r - l).abs() / 2;
    final ry = (b - t).abs() / 2;
    if (rx < 1e-4 || ry < 1e-4) return null;
    var angle = _num(a, 'crs:Angle') ?? 0;
    var aspect = (ry / rx).clamp(0.2, 1.0).toDouble();
    if (ry > rx) {
      angle += 90;
      aspect = (rx / ry).clamp(0.2, 1.0).toDouble();
    }
    return Mask(
      type: MaskType.radial,
      cx: ((l + r) / 2).clamp(0.0, 1.0),
      cy: ((t + b) / 2).clamp(0.0, 1.0),
      angle: angle,
      size: ((rx + ry) / 2).clamp(0.02, 1.0),
      feather: (_num(a, 'crs:Feather') ?? 50).clamp(0.0, 100.0),
      aspect: aspect,
      inverted: a['crs:MaskInverted'] == 'true',
      strength: _maskValue(a),
    );
  }

  /// 线性渐变：Zero（权重 0）→ Full（权重 1）。
  ///
  /// CamImg 的线性蒙版是「中心 + 角度 + 半过渡带」，所以取两点的中点做中心、
  /// 连线方向做角度、一半长度做半带宽度；权重 0→1 的方向与 Lightroom 一致。
  static Mask? _linearGeometry(Map<String, String> a) {
    final zx = _num(a, 'crs:ZeroX');
    final zy = _num(a, 'crs:ZeroY');
    final fx = _num(a, 'crs:FullX');
    final fy = _num(a, 'crs:FullY');
    if (zx == null || zy == null || fx == null || fy == null) return null;
    final dx = fx - zx;
    final dy = fy - zy;
    final len = math.sqrt(dx * dx + dy * dy);
    if (len < 0.002) return null;
    return Mask(
      type: MaskType.linear,
      cx: ((zx + fx) / 2).clamp(0.0, 1.0),
      cy: ((zy + fy) / 2).clamp(0.0, 1.0),
      // y 轴向下，与 Mask.dirX / dirY 的约定一致。
      angle: math.atan2(dy, dx) * 180 / math.pi,
      size: (len / 2).clamp(0.02, 1.0),
      feather: 100,
      inverted: a['crs:MaskInverted'] == 'true',
      strength: _maskValue(a),
    );
  }

  /// 蒙版流量（Lightroom 的 MaskValue，0..1）→ CamImg 的 0..100 强度。
  static double _maskValue(Map<String, String> a) {
    final v = _num(a, 'crs:MaskValue');
    if (v == null) return 100;
    return (v * 100).clamp(0.0, 100.0);
  }

  /// XMP 里真正的预设名。
  ///
  /// Lightroom 写成 `<crs:Name><rdf:Alt><rdf:li xml:lang="x-default">名字</rdf:li>`，
  /// 元素形式的那一层套了 Alt/li，普通的「元素文本」正则抓不到（`<` 挡住了），
  /// 于是旧代码落到 `crs:Name` 属性上 —— 那是 Look 的名字，结果全部预设都叫
  /// 「Adobe Color」。
  static String _xmpPresetName(String text) {
    final alt = RegExp(r'<crs:Name>\s*<rdf:Alt>\s*<rdf:li[^>]*>([^<]*)</rdf:li>')
        .firstMatch(text);
    final altName = alt?.group(1)?.trim() ?? '';
    if (altName.isNotEmpty) return _unescapeXml(altName);
    // 少数工具直接写文本
    final plain =
        RegExp(r'<crs:Name>\s*([^<\s][^<]*)</crs:Name>').firstMatch(text);
    if (plain != null) return _unescapeXml(plain.group(1)!.trim());
    // 再退一步：dc:title
    final dc = RegExp(r'<dc:title>[\s\S]{0,400}?<rdf:li[^>]*>([^<]+)</rdf:li>')
        .firstMatch(text);
    return _unescapeXml(dc?.group(1)?.trim() ?? '');
  }

  /// Look 里是否真有查找表。`Stubbed="true"` 只是名字引用（Adobe Color
  /// 基本都是这种），没有实际效果，不必提示「未导入」。
  /// LUT 库条目名与 XMP 相机配置文件名是否匹配：忽略大小写、扩展名与空白。
  /// 只认严格相等，避免 "Warm" 误绑到 "Warm Contrast" 这种不同配置文件。
  static bool _lookNameMatch(String entryName, String lookName) {
    String norm(String s) => s
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'\.(cube|dcp|xmp)$'), '')
        .replaceAll(RegExp(r'\s+'), '');
    final a = norm(entryName);
    return a.isNotEmpty && a == norm(lookName);
  }

  static String _unescapeXml(String s) => s
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&apos;', "'")
      .replaceAll('&amp;', '&');

  static Map<String, String> _attrMap(String body) {
    final map = <String, String>{};
    for (final m
        in RegExp(r'([A-Za-z0-9_:]+)\s*=\s*"([^"]*)"').allMatches(body)) {
      map[m.group(1)!] = m.group(2)!;
    }
    return map;
  }

  static double? _num(Map<String, String> a, String key) {
    final raw = a[key];
    if (raw == null) return null;
    return double.tryParse(raw.trim().replaceAll(',', '.'));
  }

  static Map<String, String> _xmpMapping() {
    final m = <String, String>{
      'Exposure2012': 'exposure',
      'Exposure': 'exposure',
      'Contrast2012': 'contrast',
      'Contrast': 'contrast',
      'Highlights2012': 'highlights',
      'Shadows2012': 'shadows',
      'Whites2012': 'whites',
      'Blacks2012': 'blacks',
      'Temperature': 'temperature',
      'Tint': 'tint',
      'Vibrance': 'vibrance',
      'Saturation': 'saturation',
      'Texture': 'texture',
      'Clarity2012': 'clarity',
      'Clarity': 'clarity',
      'Dehaze': 'dehaze',
      'VignetteAmount': 'vignette',
      'PostCropVignetteAmount': 'vignette',
      'VignetteFeather': 'vignetteFeather',
      'GrainAmount': 'grain',
      'GrainSize': 'grainSize',
      'Sharpness': 'sharpen',
      'LuminanceSmoothing': 'noiseReduction',
      'ColorNoiseReduction': 'colorNoise',
      'ChromaticAberrationR': 'chromatic',
      'LensVignette': 'lensVignette',
      // 新版颜色分级
      'ColorGradeHighlightHue': 'gradeHueH',
      'ColorGradeHighlightSat': 'gradeSatH',
      'ColorGradeShadowHue': 'gradeHueS',
      'ColorGradeShadowSat': 'gradeSatS',
      // ColorGradeBlending 不在表里映射：它是 0..100、50 为中性的「混合量」，
      // 和 -100..100、0 为中性的「平衡」不是一回事。两个字段都写进
      // gradeBalance 会互相覆盖，50 还会被当成 +50 的平衡偏移。见 _parseXmp。
      // 旧版分离色调
      'SplitToningHighlightHue': 'gradeHueH',
      'SplitToningHighlightSaturation': 'gradeSatH',
      'SplitToningShadowHue': 'gradeHueS',
      'SplitToningShadowSaturation': 'gradeSatS',
      'SplitToningBalance': 'gradeBalance',
      // 新版颜色分级：中间调与高光/阴影亮度
      'ColorGradeMidtoneHue': 'gradeHueM',
      'ColorGradeMidtoneSat': 'gradeSatM',
      'ColorGradeHighlightLum': 'gradeLumH',
      'ColorGradeShadowLum': 'gradeLumS',
      // 效果：颗粒频率
      'GrainFrequency': 'grainFrequency',
      // 细节：锐化与彩色降噪的次级参数（以前整组被丢掉）
      'SharpenRadius': 'sharpenRadius',
      'SharpenDetail': 'sharpenDetail',
      'SharpenEdgeMasking': 'sharpenMasking',
      'ColorNoiseReductionDetail': 'colorNoiseDetail',
      'ColorNoiseReductionSmoothness': 'colorNoiseSmooth',
      // 校准：红 / 绿 / 蓝原色 + 阴影色调
      'RedHue': 'calRedHue',
      'RedSaturation': 'calRedSat',
      'GreenHue': 'calGreenHue',
      'GreenSaturation': 'calGreenSat',
      'BlueHue': 'calBlueHue',
      'BlueSaturation': 'calBlueSat',
      'ShadowTint': 'calShadowTint',
    };
    for (final b in hslBands) {
      m['HueAdjustment${b.key}'] = 'hsl${b.key}H';
      m['SaturationAdjustment${b.key}'] = 'hsl${b.key}S';
      m['LuminanceAdjustment${b.key}'] = 'hsl${b.key}L';
    }
    return m;
  }

  /// 旧版本导入的同一条文件是否需要修复。
  ///
  /// 三个历史 bug 会在预设库里留下「半成品」：名字被 Look 顶成「Adobe Color」、
  /// 蒙版一个都没解出来、色调曲线整组被丢掉。预检与真正导入共用这条判断，
  /// 用户重新导入同一批文件即可就地修好，不必先去把坏记录删掉。
  /// 当前解析器能还原出来的参数版次。
  ///
  /// 1 = 八大面板的滑块参数（含校准 / 混色器 / 效果 / 细节次级参数）全部解析。
  /// 比它旧的记录一律视为半成品：早期版本只存了名字和曲线、蒙版，
  /// 滑块一个都没进来，套用起来就是「只有曲线和蒙版有变化」。
  static const int adjustVersion = 1;

  static bool needsRepair(Filter existing, ParsedPreset preset,
      {bool hasLut = false}) {
    final name = existing.name.trim();
    return name.isEmpty ||
        name == 'Adobe Color' ||
        existing.masks.length < preset.doc.masks.length ||
        (existing.curves.isDefault && !preset.doc.curves.isDefault) ||
        // 旧版解析器导入的记录：版本号对不上就重解析一遍。
        existing.adjustVersion < adjustVersion ||
        // 版本号对得上、参数却被吞掉（例如早期写盘丢了 values）：按覆盖率补。
        _adjustmentsMissing(existing.adjustments, preset.doc.adjustments) ||
        // 旧版本完全不解析 Look，重新导入时要把新解出来的 LUT 补回去。
        (hasLut && existing.lutId == null);
  }

  /// 库里的参数是不是「半成品」。
  ///
  /// 只比较「源文件有、库里没有」的覆盖率，不要求逐项完全相等：
  /// 用户后来在预设库里自己调过参数，重新导入不应该把他的改动抹掉。
  /// 阈值取一半——少数几项缺失（早期少解析一两个参数）不惊动用户，
  /// 整组缺失（滑块一个都没进来）才判为半成品。
  static bool _adjustmentsMissing(Adjustments stored, Adjustments parsed) {
    var want = 0;
    var have = 0;
    for (final p in AdjustSchema.params) {
      if ((parsed.get(p.key) - p.def).abs() < 0.0001) continue;
      want++;
      if ((stored.get(p.key) - p.def).abs() >= 0.0001) have++;
    }
    return want > 0 && have * 2 < want;
  }

  /// 把解析结果写入预设库，返回可直接套用的 Filter。
  ///
  /// 内容已经存在的文件不会重复入库：`duplicate` 为 true 时直接返回已有条目。
  static Future<ImportOutcome> importPreset(ParsedPreset preset) async {
    // 只有名字、没有内嵌表的相机配置文件：去 LUT 库里找用户导入的同名 .cube。
    // 放在判重之前，因为「本机后来补了同名 LUT」也是需要就地修复的一种。
    String? boundId;
    if (preset.look != null) {
      for (final e in await LutStore.instance.list()) {
        if (_lookNameMatch(e.name, preset.look!.name)) {
          boundId = e.id;
          break;
        }
      }
    }
    final hasLut = preset.lut != null || boundId != null;
    final existing = await PresetStore.instance.findDuplicate(
      fingerprint: preset.fingerprint,
      name: preset.name,
      adjustments: preset.doc.adjustments,
    );
    if (existing != null &&
        !needsRepair(existing, preset, hasLut: hasLut)) {
      return ImportOutcome(existing, duplicate: true);
    }

    // 内嵌明文表在这里才真正落盘，重复导入不会生成一堆孤儿 LUT。
    String? lutId = boundId;
    if (preset.lut != null) {
      final title = preset.lut!.title;
      lutId = await LutStore.instance.save(
          title.isEmpty ? preset.name : title, preset.lut!);
    }

    if (existing != null) {
      // 旧版本导入的同一条文件可能缺蒙版、缺曲线、名字被 Look 顶成
      // 「Adobe Color」，或完全没解出 LUT。重新导入就地覆盖，不用先删。
      final fixed = Filter(
        id: existing.id,
        name: preset.name,
        group: existing.group,
        adjustments: preset.doc.adjustments,
        lutId: lutId ?? existing.lutId,
        masks: preset.doc.masks,
        curves: preset.doc.curves,
        fingerprint: preset.fingerprint,
        adjustVersion: adjustVersion,
        builtin: false,
      );
      await PresetStore.instance.replace(fixed);
      return ImportOutcome(fixed, duplicate: true, repaired: true);
    }

    final filter = Filter(
      id: 'user_${DateTime.now().microsecondsSinceEpoch}',
      name: preset.name,
      group: '导入',
      adjustments: preset.doc.adjustments,
      lutId: lutId,
      // 带蒙版的 XMP 必须把蒙版一起存进预设，否则「导入成功、套用没效果」。
      masks: preset.doc.masks,
      // 曲线同理：KIRINOMA 这类预设的影调全靠曲线，丢了就只剩滑块。
      curves: preset.doc.curves,
      fingerprint: preset.fingerprint,
      adjustVersion: adjustVersion,
      builtin: false,
    );
    await PresetStore.instance.add(filter);
    return ImportOutcome(filter);
  }

  /// 把用户预设导出为可分享的 .camimg 文件（含内嵌 LUT 数据）。
  static Future<Uint8List> exportFilter(Filter filter) async {
    final doc = EditDoc(
      adjustments: filter.adjustments,
      curves: filter.curves,
      masks: filter.masks,
    ).toJson();
    CubeLutData? lut;
    if (filter.lutId != null) {
      lut = await LutStore.instance.data(filter.lutId!);
    }
    final json = <String, dynamic>{
      'type': 'camimg-preset',
      'version': 1,
      'name': filter.name,
      'doc': doc,
      if (lut != null) 'lut': lut.toJson(),
    };
    return Uint8List.fromList(utf8.encode(
      const JsonEncoder.withIndent('  ').convert(json),
    ));
  }

  static String exportFileName(String name) {
    final clean = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    return '${clean.isEmpty ? 'preset' : clean}.camimg';
  }
}

/// XMP 蒙版解析结果。
///
/// [masks] 是能还原的蒙版（几何 / 画笔 / 明亮度 / 颜色范围，已按 [kMaxMasks] 截断）；
/// [skippedBrush] 是**没能还原**的画笔蒙版个数（超出 [kMaxBrushMasks] 的、
/// 或写了 Paint 节点却缺 `crs:Dabs` 的）；
/// [skippedDepth] 是深度范围蒙版个数（需要深度图，JPEG / RAW 预览没有该通道）；
/// [skippedRange] 是写了范围类型但缺区间数据、解析不出来的个数；
/// [skippedOther] 是其余还原不了的蒙版（AI 主体等）；
/// [truncated] 是超出数量上限被丢掉的个数，用来在导入提示里说清楚。
class _XmpMasks {
  final List<Mask> masks;
  final int skippedBrush;
  final int skippedDepth;
  final int skippedRange;
  final int skippedOther;
  final int truncated;

  const _XmpMasks(
    this.masks,
    this.skippedBrush,
    this.skippedDepth,
    this.skippedRange,
    this.skippedOther,
    this.truncated,
  );
}

/// 一个蒙版组件及其在所属组里的组合方式。
class _MaskComponent {
  final Mask mask;
  final MaskCombine blend;

  const _MaskComponent(this.mask, this.blend);
}
