import 'adjustments.dart';
import 'curve.dart';
import 'edit_doc.dart';
import 'mask.dart';

/// 预设：一组可叠加的调整参数（按强度混合）。
class Filter {
  final String id;
  final String name;
  final String group;
  final Adjustments adjustments;
  final bool builtin;

  /// 关联的 3D LUT（从 .cube 导入的预设才有）。
  final String? lutId;

  /// 预设自带的局部蒙版（从带蒙版的 .xmp 导入、或用户把带蒙版的编辑
  /// 存成预设时才有）。套用预设时整串写进编辑文档的 masks。
  final List<Mask> masks;

  /// 预设自带的 4 条色调曲线（Lightroom 的 ToneCurvePV2012 系列）。
  /// 以前导进来的 XMP 只当作「未导入」扔掉了，实际上曲线是这个预设里
  /// 影响最大的一块：主曲线把黑场抬到 56、白场压到 212，等于整张图的
  /// 影调都被重画了一遍。套用预设时整组写进编辑文档的 curves。
  final CurveSet curves;

  /// 导入来源文件的内容指纹（长度 + 双路哈希），用于判重。
  /// 内置预设和旧版本保存的预设没有这个字段。
  final String? fingerprint;

  /// 解析器版本。旧版本导入的预设缺这一项（= 0），重新导入时按版本号
  /// 判定为「半成品」就地修复——那时候滑块参数根本没解析，库里只剩下
  /// 曲线和蒙版，套用后用户看到的就是「只有曲线和蒙版有变化」。
  final int adjustVersion;

  const Filter({
    required this.id,
    required this.name,
    required this.group,
    required this.adjustments,
    this.builtin = true,
    this.lutId,
    this.masks = const [],
    this.curves = CurveSet.linear,
    this.fingerprint,
    this.adjustVersion = 0,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'group': group,
        'adjustments': adjustments.toJson(),
        if (lutId != null) 'lutId': lutId,
        if (masks.isNotEmpty) 'masks': [for (final m in masks) m.toJson()],
        if (!curves.isDefault) 'curves': curves.toJson(),
        if (fingerprint != null) 'fingerprint': fingerprint,
        if (adjustVersion > 0) 'adjustVersion': adjustVersion,
      };

  factory Filter.fromJson(Map<dynamic, dynamic> json) => Filter(
        id: (json['id'] as String?) ?? 'custom',
        name: (json['name'] as String?) ?? '自定义',
        group: (json['group'] as String?) ?? '我的',
        adjustments: Adjustments.fromJson(json['adjustments']),
        lutId: json['lutId'] as String?,
        masks: _masksFromJson(json['masks']),
        curves: json['curves'] == null
            ? CurveSet.linear
            : CurveSet.fromJson(json['curves']),
        fingerprint: json['fingerprint'] as String?,
        adjustVersion: (json['adjustVersion'] as num?)?.toInt() ?? 0,
        builtin: false,
      );

  static List<Mask> _masksFromJson(dynamic raw) {
    if (raw is! List) return const [];
    return List<Mask>.unmodifiable(
      raw.whereType<Map>().take(kMaxMasks).map(Mask.fromJson),
    );
  }
}

/// 用少量参数描述一个预设。
Adjustments _a(Map<String, double> values) =>
    Adjustments.zero.withValues(values);

/// 内置预设：参考富士胶片模拟、理光 GR 影像风格与 Lightroom 常见分类。
class BuiltinFilters {
  static final List<Filter> all = [
    Filter(id: 'none', name: '原图', group: '全部', adjustments: Adjustments.zero),

    // —— 富士 / 理光经典 ——
    Filter(
      id: 'provia',
      name: '标准',
      group: '经典',
      adjustments: _a({'vibrance': 12, 'contrast': 6}),
    ),
    Filter(
      id: 'velvia',
      name: '鲜艳',
      group: '经典',
      adjustments: _a({
        'saturation': 38,
        'vibrance': 22,
        'contrast': 22,
        'temperature': 4,
        'texture': 8,
      }),
    ),
    Filter(
      id: 'astia',
      name: '柔和',
      group: '经典',
      adjustments: _a({
        'contrast': -18,
        'highlights': -12,
        'shadows': 8,
        'vibrance': 6,
      }),
    ),
    Filter(
      id: 'chrome',
      name: '经典正片',
      group: '经典',
      adjustments: _a({
        'saturation': -22,
        'temperature': -8,
        'contrast': 8,
        'highlights': -10,
        'gradeHueS': 210,
        'gradeSatS': 12,
      }),
    ),
    Filter(
      id: 'neg',
      name: '经典负片',
      group: '经典',
      adjustments: _a({
        'temperature': -12,
        'tint': -10,
        'saturation': -6,
        'contrast': -4,
        'highlights': -22,
        'shadows': 14,
        'gradeHueH': 45,
        'gradeSatH': 8,
      }),
    ),
    Filter(
      id: 'eterna',
      name: '电影',
      group: '电影',
      adjustments: _a({
        'saturation': -28,
        'contrast': -20,
        'highlights': -18,
        'shadows': 12,
        'gradeHueS': 200,
        'gradeSatS': 15,
        'grain': 12,
      }),
    ),
    Filter(
      id: 'acros',
      name: '黑白',
      group: '黑白',
      adjustments: _a({
        'saturation': -100,
        'contrast': 22,
        'clarity': 18,
        'grain': 10,
      }),
    ),
    Filter(
      id: 'gr_pos',
      name: 'GR正片',
      group: '经典',
      adjustments: _a({'saturation': 30, 'contrast': 12, 'temperature': 8}),
    ),
    Filter(
      id: 'gr_neg',
      name: 'GR负片',
      group: '经典',
      adjustments: _a({
        'saturation': -16,
        'contrast': -10,
        'highlights': -8,
        'gradeHueS': 190,
        'gradeSatS': 8,
      }),
    ),
    Filter(
      id: 'hi_bw',
      name: '森山',
      group: '黑白',
      adjustments: _a({
        'saturation': -100,
        'contrast': 45,
        'clarity': 28,
        'grain': 18,
      }),
    ),

    // —— 人像 ——
    Filter(
      id: 'skin',
      name: '柔肤',
      group: '人像',
      adjustments: _a({
        'clarity': -18,
        'texture': -22,
        'shadows': 12,
        'temperature': 6,
        'vibrance': 6,
      }),
    ),
    Filter(
      id: 'cream',
      name: '奶油',
      group: '人像',
      adjustments: _a({
        'highlights': -14,
        'shadows': 16,
        'contrast': -8,
        'temperature': 10,
        'saturation': -6,
      }),
    ),

    // —— 风景 ——
    Filter(
      id: 'teal_orange',
      name: '青橙',
      group: '风景',
      adjustments: _a({
        'gradeHueH': 30,
        'gradeSatH': 18,
        'gradeHueS': 200,
        'gradeSatS': 22,
        'vibrance': 18,
        'dehaze': 12,
      }),
    ),
    Filter(
      id: 'clear',
      name: '通透',
      group: '风景',
      adjustments: _a({'dehaze': 24, 'clarity': 12, 'vibrance': 15, 'contrast': 8}),
    ),

    // —— 胶片 ——
    Filter(
      id: 'warm_film',
      name: '暖黄',
      group: '胶片',
      adjustments: _a({
        'temperature': 18,
        'tint': 4,
        'highlights': -10,
        'shadows': 12,
        'grain': 18,
        'vignette': -12,
      }),
    ),
    Filter(
      id: 'cool_film',
      name: '青调',
      group: '胶片',
      adjustments: _a({
        'temperature': -14,
        'gradeHueS': 190,
        'gradeSatS': 20,
        'contrast': -10,
        'grain': 14,
        'vignette': -18,
      }),
    ),
    Filter(
      id: 'fade',
      name: '日系淡雅',
      group: '胶片',
      adjustments: _a({
        'saturation': -18,
        'contrast': -14,
        'highlights': -8,
        'shadows': 18,
        'temperature': 4,
      }),
    ),

    // —— 黑白 ——
    Filter(
      id: 'bw_soft',
      name: '柔灰',
      group: '黑白',
      adjustments: _a({
        'saturation': -100,
        'contrast': -12,
        'shadows': 20,
        'highlights': -18,
      }),
    ),
    Filter(
      id: 'bw_hard',
      name: '高反差',
      group: '黑白',
      adjustments: _a({
        'saturation': -100,
        'contrast': 42,
        'clarity': 26,
        'grain': 16,
      }),
    ),
  ];

  static Filter byId(String id) {
    for (final f in all) {
      if (f.id == id) return f;
    }
    return all.first;
  }

  static Filter resolve(String id, List<Filter> custom) {
    final builtin = byId(id);
    if (builtin.id == id) return builtin;
    for (final f in custom) {
      if (f.id == id) return f;
    }
    return all.first;
  }

  /// 固定在分组栏最左侧、不随横向滚动移动的分组。
  static const List<String> pinnedGroups = ['收藏', '我的', '导入'];

  /// 其余可横向滚动的分组。
  static const List<String> scrollGroups = [
    '全部', '经典', '人像', '风景', '胶片', '电影', '黑白',
  ];

  static const List<String> groups = [
    '收藏', '我的', '导入',
    '全部', '经典', '人像', '风景', '胶片', '电影', '黑白',
  ];
}

/// 把当前编辑状态（含预设叠加结果）保存为用户预设。
Filter customFilterFrom(String id, String name, EditDoc doc, List<Filter> custom) {
  final base = BuiltinFilters.resolve(doc.filterId, custom);
  return Filter(
    id: id,
    name: name,
    group: '我的',
    adjustments: doc.adjustments.blend(base.adjustments, doc.strength / 100),
    lutId: doc.lutId,
    // 带蒙版一起存：用户辛苦画的径向/渐变不该在「存为预设」时被丢掉。
    masks: doc.masks,
    // 曲线同理：调了半天的 RGB 曲线，存成预设再套用必须能还原。
    curves: doc.curves,
    builtin: false,
  );
}
