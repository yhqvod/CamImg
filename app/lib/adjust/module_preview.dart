import 'dart:convert';

import 'adjust_schema.dart';
import 'adjustments.dart';
import 'crop.dart';
import 'curve.dart';
import 'body_anchor.dart';
import 'edit_doc.dart';
import 'face_anchor.dart';
import 'face_features.dart';
import 'filter.dart';

/// 编辑页底部的模块。放在 adjust 层是为了让「面板效果开关」的预览逻辑
/// 能被单测直接调用，不必把整个 EditPage（依赖原生插件）pump 起来。
enum EditModule {
  presets,
  light,
  color,
  effects,
  detail,
  beauty,
  heal,
  liquify,
  curve,
  crop,
  mask,
  optics,
  calibration,
  history,
}

/// 底部工具栏上按顺序排开的模块。
///
/// 人像（[EditModule.beauty]）**故意不在里面**：它是一套独立的修脸工作区，
/// 有自己的入口（预览区右下角）和自己的分类菜单，跟「光线 / 颜色 / 效果」
/// 这类整幅画面的调整不是同一件事。混在同一条栏里，用户会以为它是第十个
/// 调色滑杆组（像素蛋糕、醒图这类软件也都把人像单开一页）。
List<EditModule> get moduleBarItems =>
    EditModule.values.where((m) => m != EditModule.beauty).toList();

/// 只有「真的有调整量」的面板才显示眼睛按钮。历史记录是操作记录，
/// 不是调整面板，没有可开可关的效果。
bool hasEyeToggle(EditModule m) => m != EditModule.history;

/// 长按眼睛时临时反转当前面板的开关：
/// 原本开着效果 → 按住看关掉的样子；原本已关 → 按住临时看效果。
/// 松手传 null，回到点按留下的持久状态。
Set<EditModule> effectiveHidden(Set<EditModule> off, EditModule? peek) {
  if (peek == null) return off;
  final out = <EditModule>{...off};
  if (!out.add(peek)) out.remove(peek);
  return out;
}

/// 生成**预览用**文档：被眼睛关掉的面板在这里被抹平。
///
/// 这是纯函数，绝不写回 [EditDoc]：眼睛只是 Lightroom 那种「对比开关」，
/// 所以历史、sidecar、导出都继续读原始文档，出片始终带全部调整。
/// 映射规则与编辑页的「重置本模块」保持一致，两边改一处就要改另一处。
///
/// [customFilters] 用于解析当前套用的自定义（导入）预设：分组抹平必须
/// 连预设对该分组的贡献一起减掉，否则套着预设按眼睛不会有任何变化。
EditDoc previewDocWithout(EditDoc doc, Set<EditModule> hidden,
    [List<Filter> customFilters = const []]) {
  if (hidden.isEmpty) return doc;
  var out = doc;

  // 预设 = 风格参数叠加 + 3D LUT；强度滑杆同时控制两者，一起归零。
  if (hidden.contains(EditModule.presets)) {
    out = out.copyWith(
      filterId: 'none',
      clearLut: true,
      strength: 100,
      lutStrength: 100,
    );
  }

  final groups = <AdjustGroup>{
    if (hidden.contains(EditModule.light)) AdjustGroup.light,
    if (hidden.contains(EditModule.color)) AdjustGroup.color,
    if (hidden.contains(EditModule.color)) AdjustGroup.mix,
    if (hidden.contains(EditModule.effects)) AdjustGroup.effects,
    if (hidden.contains(EditModule.detail)) AdjustGroup.detail,
    if (hidden.contains(EditModule.optics)) AdjustGroup.optics,
    if (hidden.contains(EditModule.calibration)) AdjustGroup.calibration,
    if (hidden.contains(EditModule.beauty)) AdjustGroup.beauty,
  };
  if (groups.isNotEmpty) {
    // 注意用 out（可能已被上面清掉预设）解析：全关时预设已经没了，
    // 不能再减一遍预设增量，否则「全部关掉」不等于原图。
    final filter = BuiltinFilters.resolve(out.filterId, customFilters);
    final s = out.strength / 100;
    var a = out.adjustments;
    for (final g in groups) {
      a = a.flattenGroup(filter.adjustments, s, g);
    }
    out = out.copyWith(adjustments: a);
  }

  if (hidden.contains(EditModule.curve)) {
    out = out.copyWith(curves: CurveSet.linear);
  }
  if (hidden.contains(EditModule.mask)) {
    out = out.copyWith(clearMask: true);
  }
  // 修复画笔与液化是**文档级**内容（和蒙版一样），不是参数，所以眼睛
  // 关掉时直接给一份空列表的文档——预览用的副本，不会写回。
  if (hidden.contains(EditModule.heal)) {
    out = out.copyWith(dabs: const []);
  }
  if (hidden.contains(EditModule.liquify)) {
    out = out.copyWith(warps: const []);
  }
  if (hidden.contains(EditModule.crop)) {
    out = out.copyWith(crop: CropSpec.identity);
  }
  return out;
}

/// 把「AI 自动检测到的人脸」补进文档，**仅当文档里还没有锚点时**。
///
/// 纯函数，返回副本，调用方绝不能写回存储：照片里有人脸不是一次编辑，
/// 不该进撤销历史、也不该进 sidecar。文档里已经有锚点（用户手点过、或推
/// 过五官参数后写进去的那份）时一律以文档为准，自动结果不许盖掉它。
///
/// [features] 是 24 个面部地标（[FaceFeatures]），独立判断：老照片可能
/// 已经存了锚点却没有地标（1.3.16 之前记的），这时应该补上地标，
/// 否则那些照片的面部重塑永远只能走解析式降级路径。
EditDoc withDetectedFace(EditDoc doc, FaceAnchor? detected,
    [FaceFeatures? features]) {
  var out = doc;
  if (detected != null && out.face == null) {
    out = out.copyWith(face: detected);
  }
  if (features != null && out.faceFeatures == null) {
    out = out.copyWith(faceFeatures: features);
  }
  return out;
}

/// 把「AI 自动检测到的身形」补进文档，**仅当文档里还没有身形锚点时**。
///
/// 和 [withDetectedFace] 同一个理由：照片里有个人不是一次编辑。轮廓分析
/// 只在内存里待着，推了身形滑杆才落盘。
EditDoc withDetectedBody(EditDoc doc, BodyAnchor? detected) {
  if (detected == null || doc.body != null) return doc;
  return doc.copyWith(body: detected);
}

/// 文档里的手动参数 + 预设叠加，得到最终送进着色器的 51 个值。
/// 预览传 [previewDocWithout] 的结果，导出传原始文档。
Adjustments previewAdjustments(EditDoc doc, List<Filter> customFilters) {
  final filter = BuiltinFilters.resolve(doc.filterId, customFilters);
  return doc.adjustments.blend(filter.adjustments, doc.strength / 100);
}

/// 面板显示用的「有效值」：手动值 + 预设叠加，**不受眼睛与对比原图
/// 影响**——滑杆永远停在眼睛看到的真实位置上，套用预设后全部面板的
/// 滑杆一起移动到预设值（Lightroom 的行为）。
Adjustments panelAdjustments(EditDoc doc, List<Filter> customFilters) =>
    previewAdjustments(doc, customFilters);

/// [panelAdjustments] 的逆运算：把面板上的有效值换算回手动值写进文档。
/// 拖到哪个位置，叠加后就落在哪个位置；强度 ≤ 0 时原样返回。
Adjustments panelManual(
    EditDoc doc, List<Filter> customFilters, Adjustments effective) {
  final filter = BuiltinFilters.resolve(doc.filterId, customFilters);
  return doc.adjustments.manualFrom(
      effective, filter.adjustments, doc.strength / 100);
}

/// 「重置预设」时需要一并清掉的东西。
///
/// 套用预设不只写 filterId：曲线与蒙版也是那一刻写进文档的。只清 filterId
/// 会出现「点了重置，曲线和蒙版还留着」——用户看到的就是重置按钮没反应。
class PresetResidue {
  const PresetResidue({required this.curves, required this.masks});

  /// 文档里的曲线仍是预设写进去的那一组。
  final bool curves;

  /// 文档里的蒙版仍是预设带进来的那一串。
  final bool masks;

  bool get any => curves || masks;
}

/// 判断文档里的曲线 / 蒙版是否还是预设原样。
///
/// 只有「完全没被改过」才建议清掉：用户套完预设又手调过曲线或蒙版，
/// 重置预设不该顺手把他的改动删了（它们各有自己的重置按钮）。
PresetResidue presetResidue(EditDoc doc,
    [List<Filter> customFilters = const []]) {
  final filter = BuiltinFilters.resolve(doc.filterId, customFilters);
  final curves = !filter.curves.isDefault &&
      jsonEncode(doc.curves.toJson()) == jsonEncode(filter.curves.toJson());
  final masks = filter.masks.isNotEmpty &&
      jsonEncode([for (final m in doc.masks) m.toJson()]) ==
          jsonEncode([for (final m in filter.masks) m.toJson()]);
  return PresetResidue(curves: curves, masks: masks);
}

/// 预设面板「重置」的结果文档。
///
/// 预设套用时把曲线与蒙版一起写进文档，所以重置必须三段一起清：
/// filterId / LUT / 预设带来的曲线与蒙版。只清 filterId 就是用户报的那个
/// 「重置之后曲线和蒙版还在」。用户自己改过的那部分不动（见 [presetResidue]）。
EditDoc presetResetDoc(EditDoc doc, [List<Filter> customFilters = const []]) {
  final residue = presetResidue(doc, customFilters);
  return doc.copyWith(
    filterId: 'none',
    strength: 100,
    lutStrength: 100,
    clearLut: true,
    curves: residue.curves ? CurveSet.linear : null,
    clearMask: residue.masks,
  );
}
