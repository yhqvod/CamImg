/// 光谱胶片引擎的参数模型：把 `spk_params_schema` 的 JSON 变成可渲染的
/// 表单，并给每个字段一个人能读的中文名。
///
/// 与上游 SwiftUI 应用一致，参数按「暗房里的工序」分成六栏：胶片、画幅、
/// 打印、场景、效果、图像。分组规则是**名字驱动**的（见 [_rules]），不靠
/// 手工列举——上游新增参数时，归不进已知规则的字段会落到 [FilmPanel.film]
/// 并由测试报出来，而不是静默消失。
library;

import 'dart:convert';

/// 暗房六栏。顺序就是界面上从左到右的顺序。
enum FilmPanel {
  film('胶片', '曝光、颗粒、光晕、镜头'),
  frame('画幅', '裁切、旋转、片幅尺寸'),
  print('打印', '相纸、曝光、滤色、对比蒙版'),
  scene('场景', '宽容度压缩与曲线'),
  effects('效果', '片边、齿孔、日期后背'),
  image('图像', '色彩空间、扫描、分带');

  const FilmPanel(this.label, this.hint);

  final String label;
  final String hint;
}

/// 字段类型。引擎只认这四种。
enum FilmFieldType { float, integer, boolean, text }

/// 一个可调参数。
class FilmParamField {
  FilmParamField({
    required this.name,
    required this.path,
    required this.type,
    required this.layer,
    required this.live,
    this.defaultValue,
    this.lo,
    this.hi,
    this.options = const [],
  });

  /// 下发给引擎时用的键（`spk_set_params` 的 delta key）。
  final String name;

  /// 引擎内部的点分路径，只用于分组与调试。
  final String path;

  final FilmFieldType type;

  /// `shoot` 的改动要重冲洗负片，`print` 只重新印相。
  final String layer;

  /// 拖动时就能生效（不必等停手重算）。
  final bool live;

  final Object? defaultValue;

  /// 数值型字段的取值范围；[type] 不是数值时为 null。
  final double? lo;
  final double? hi;

  /// 文本型字段的封闭取值表（空表示自由输入）。
  final List<FilmOption> options;

  FilmPanel get panel => panelOf(name);

  String get label => labelOf(name);

  bool get isNumeric =>
      type == FilmFieldType.float || type == FilmFieldType.integer;

  /// 整数型但范围极宽的（种子、行数）不该做滑杆。
  bool get isSlider =>
      isNumeric && lo != null && hi != null && (hi! - lo!) <= 1000;

  Map<String, Object?> toJson() => {
    'name': name,
    'path': path,
    'type': type.name,
    'layer': layer,
    'live': live,
    if (defaultValue != null) 'default': defaultValue,
    if (lo != null) 'range': [lo, hi],
  };

  static FilmParamField fromJson(Map<String, Object?> json) {
    final rawType = '${json['type']}';
    final type = switch (rawType) {
      'int' => FilmFieldType.integer,
      'bool' => FilmFieldType.boolean,
      'str' => FilmFieldType.text,
      _ => FilmFieldType.float,
    };
    final range = json['range'];
    double? lo;
    double? hi;
    if (range is List && range.length == 2) {
      lo = _toDouble(range[0]);
      hi = _toDouble(range[1]);
    }
    final name = '${json['name']}';
    return FilmParamField(
      name: name,
      path: '${json['path'] ?? ''}',
      type: type,
      layer: '${json['layer'] ?? 'shoot'}',
      live: json['live'] == true,
      defaultValue: json['default'],
      lo: lo,
      hi: hi,
      options: optionsOf(name),
    );
  }

  static double? _toDouble(Object? v) {
    if (v is num) return v.toDouble();
    if (v is String) return double.tryParse(v);
    return null;
  }
}

/// 一个封闭取值项。[label] 是界面上的中文，[value] 是下发给引擎的原值。
class FilmOption {
  const FilmOption(this.value, this.label);
  final String value;
  final String label;
}

/// 解析 `spk_params_schema`。
List<FilmParamField> parseSchema(String jsonText) {
  Object? root;
  try {
    root = jsonDecode(jsonText);
  } catch (_) {
    // 引擎没起来或回了半截，界面该显示"没有参数"而不是崩在解析上。
    return const [];
  }
  final fields = root is Map ? root['fields'] : null;
  if (fields is! List) return const [];
  return [
    for (final entry in fields)
      if (entry is Map) FilmParamField.fromJson(entry.cast<String, Object?>()),
  ];
}

/// 只保留真正该出现在界面上的字段：
/// 自动曝光开着时，曝光补偿仍要显示（它是用户唯一的手动入口），
/// 所以这里不做联动过滤——联动在 UI 层按当前值判断。
List<FilmParamField> fieldsOf(List<FilmParamField> all, FilmPanel panel) => [
  for (final f in all)
    if (f.panel == panel) f,
];

// ---------------------------------------------------------------------------
// 分组
// ---------------------------------------------------------------------------

class _Rule {
  const _Rule(this.pattern, this.panel);
  final String pattern;
  final FilmPanel panel;
}

/// 顺序敏感：先匹配先生效。`scene_` 必须排在 `film_` 之前一类的坑都靠顺序避开。
const List<_Rule> _rules = [
  // 片边与日期后背是同一台机器的两件事，放一栏。
  _Rule(r'^(overscan_|date_imprint_)', FilmPanel.effects),
  // 场景宽容度（含半格对的第二帧 scene_latitude_b_*）。
  _Rule(r'^(scene_latitude|scene_curve|scene_layers)', FilmPanel.scene),
  // 画幅几何：裁切、旋转、翻面、片幅尺寸。
  _Rule(r'^geometry_', FilmPanel.frame),
  _Rule(r'^film_format_mm$', FilmPanel.frame),
  // 放大机与相纸侧：曝光、滤色、对比蒙版、数字中间片。
  _Rule(r'^(print_exposure|print_stock|preflash_exposure|enlarger_)', FilmPanel.print),
  _Rule(r'^[cmy]_filter_', FilmPanel.print),
  _Rule(r'^(filter_shift_scale|contrast_mask_)', FilmPanel.print),
  _Rule(r'^digital_intermediate', FilmPanel.print),
  // 图像侧：色彩空间、扫描、分带、预览尺寸。
  _Rule(r'^(input_|output_)', FilmPanel.image),
  _Rule(r'^scan(h|_film|_hdr)', FilmPanel.image),
  _Rule(r'^(scanner_|striped|strip_rows|strip_budget_bytes|preview_long_edge)', FilmPanel.image),
  _Rule(r'^glare_', FilmPanel.image),
  _Rule(r'^extended_dynamic_range$', FilmPanel.image),
];

FilmPanel panelOf(String name) {
  for (final rule in _rules) {
    if (RegExp(rule.pattern).hasMatch(name)) return rule.panel;
  }
  return FilmPanel.film;
}

// ---------------------------------------------------------------------------
// 中文名
// ---------------------------------------------------------------------------

/// 139 个字段的中文名。取词尽量跟上游 zh-Hans 译法一致（"片边""齿孔""宽容度"
/// 等），这样老用户从 SpektraLab 过来不会看到两套词汇。
const Map<String, String> _labels = {
  // —— 胶片
  'film_stock': '胶片',
  'exposure_compensation_ev': '胶片曝光',
  'auto_exposure': '自动曝光',
  'auto_exposure_method': '测光方式',
  'lens_blur_um': '镜头像差柔化',
  'halation_active': '光晕',
  'halation_amount': '光晕强度',
  'halation_boost_ev': '光晕高光余量',
  'halation_scatter_amount': '光晕散射',
  'halation_headroom_ev': '高光裁切余量',
  'antihalation_removed': '除掉防光晕层',
  'grain_active': '颗粒',
  'grain_amount': '颗粒强度',
  'grain_sublayers_active': '分色层颗粒',
  'grain_seed': '颗粒种子',
  'dir_couplers_active': '层间抑制（DIR）',
  'dir_couplers_amount': '抑制强度',
  'density_curve_gamma': '密度曲线反差',
  'camera_filter': '镜头滤色镜',
  'diffusion_filter_active': '柔焦镜',
  'diffusion_filter_family': '柔焦镜型号',
  'diffusion_filter_strength': '柔焦强度',
  'diffusion_filter_spatial_scale': '柔焦扩散尺度',
  'diffusion_filter_halo_warmth': '柔焦光晕色温',
  'diffusion_filter_core_intensity': '柔焦核心亮',
  'diffusion_filter_core_size': '柔焦核心大小',
  'diffusion_filter_halo_intensity': '柔焦光晕亮',
  'diffusion_filter_halo_size': '柔焦光晕大小',
  'diffusion_filter_bloom_intensity': '泛光强度',
  'diffusion_filter_bloom_size': '泛光大小',
  'lens_aberrations_active': '镜头像差',
  'lens_field_curvature_um': '场曲',
  'lens_astigmatism_um': '像散',
  'lens_field_exponent': '像差视场衰减',
  'lens_sharp_radius': '中心锐度半径',
  'lens_coma_um': '彗差',
  'lens_spherical_amount': '球差量',
  'lens_spherical_um': '球差',
  'lens_lateral_ca_r': '红通道倍率色差',
  'lens_lateral_ca_b': '蓝通道倍率色差',
  'lens_loca_um': '轴向色差',
  'lens_loca_sign': '轴向色差方向',
  'lens_loca_highlight_gate': '色差高光门限',
  'leak_kind': '漏光类型',
  'leak_amount': '漏光强度',
  'leak_rate': '漏光衰减',
  'leak_front': '漏光前缘',
  'leak_edge': '边缘烧',
  'leak_seed': '漏光种子',
  // —— 画幅
  'film_format_mm': '片幅长度',
  'geometry_crop_x': '裁切 X',
  'geometry_crop_y': '裁切 Y',
  'geometry_crop_w': '裁切宽',
  'geometry_crop_h': '裁切高',
  'geometry_rotation_deg': '旋转',
  'geometry_quarter_turns': '九十度旋转',
  'geometry_flip_h': '水平翻面',
  'geometry_flip_v': '垂直翻面',
  // —— 打印
  'print_stock': '相纸',
  'print_exposure': '打印曝光',
  'm_filter_shift': '洋红滤色',
  'y_filter_shift': '黄滤色',
  'c_filter_neutral': '青补偿',
  'm_filter_neutral': '洋红补偿',
  'y_filter_neutral': '黄补偿',
  'filter_shift_scale': '滤色一格',
  'preflash_exposure': '预闪曝光',
  'enlarger_illuminant': '放大机光源',
  'contrast_mask_active': '对比蒙版',
  'contrast_mask_highlights': '蒙版高光',
  'contrast_mask_shadows': '蒙版暗部',
  'contrast_mask_core': '蒙版核心',
  'contrast_mask_scale': '蒙版作用尺度',
  'contrast_mask_scheme': '蒙版算法',
  'digital_intermediate': '数字中间片',
  'digital_intermediate_blue_compensation': '中间片蓝补偿',
  // —— 场景
  'scene_latitude_active': '场景宽容度',
  'scene_latitude_norm': '宽容度归一',
  'scene_latitude_highlight_knee': '高光拐点',
  'scene_latitude_highlight_room': '高光收进',
  'scene_latitude_shadow_knee': '暗部拐点',
  'scene_latitude_shadow_room': '暗部收进',
  'scene_latitude_rolloff': '滚降柔和度',
  'scene_latitude_max_lift': '最大提亮',
  'scene_latitude_split': '半格分界',
  'scene_latitude_b_active': '第二帧宽容度',
  'scene_latitude_b_highlight_knee': '二帧高光拐点',
  'scene_latitude_b_highlight_room': '二帧高光收进',
  'scene_latitude_b_shadow_knee': '二帧暗部拐点',
  'scene_latitude_b_shadow_room': '二帧暗部收进',
  'scene_layers': '场景层',
  'scene_curve': '场景曲线',
  // —— 效果
  'overscan_active': '片边',
  'overscan_format': '画幅格式',
  'overscan_mode': '片边方式',
  'overscan_camera_seed': '机身种子',
  'overscan_frame_seed': '格种子',
  'overscan_frame_number': '格号',
  'overscan_fog': '灰雾',
  'overscan_leaks': '漏光',
  'overscan_edge_text': '片边字',
  'overscan_f_number': '光圈值',
  'overscan_gate': '片门形状',
  'overscan_holes': '齿孔底色',
  'overscan_carrier': '扫描托架',
  'overscan_perforation': '齿孔制式',
  'overscan_falloff': '画幅暗角',
  'overscan_pair': '半格双帧',
  'date_imprint_active': '日期后背',
  'date_imprint_text': '日期文字',
  'date_imprint_text_b': '第二帧日期',
  'date_imprint_data_text': '拍摄数据',
  'date_imprint_placement': '日期位置',
  'date_imprint_style': '字型',
  'date_imprint_size': '字号',
  'date_imprint_corner': '角落',
  'date_imprint_inset_x': '横向内缩',
  'date_imprint_inset_y': '纵向内缩',
  'date_imprint_ev': '烧印曝光',
  'date_imprint_data_placement': '数据位置',
  'date_imprint_data_leader': '数据引导符',
  // —— 图像
  'input_color_space': '输入色彩空间',
  'input_cctf_decoding': '输入已编码',
  'output_color_space': '输出色彩空间',
  'output_cctf_encoding': '输出编码',
  'preview_long_edge': '预览长边',
  'scan_film': '按胶片扫描',
  'extended_dynamic_range': '高动态范围',
  'glare_active': '相纸眩光',
  'glare_amount': '眩光强度',
  'scanner_white_correction': '扫描白校正',
  'scanner_black_correction': '扫描黑校正',
  'scanner_lens_blur': '扫描镜头柔化',
  'striped': '分带渲染',
  'strip_rows': '每带行数',
  'strip_budget_bytes': '分带内存上限',
  'scan_hdr_headroom': 'HDR 扫描余量',
  'scan_hdr_stretch': 'HDR 拉伸',
  'scan_hdr_output_scale': 'HDR 输出增益',
};

String labelOf(String name) => _labels[name] ?? name;

/// 缺中文名的字段（测试用：必须为空）。
List<String> missingLabels(Iterable<String> names) => [
  for (final n in names)
    if (!_labels.containsKey(n)) n,
];

// ---------------------------------------------------------------------------
// 封闭取值表
// ---------------------------------------------------------------------------

const List<FilmOption> _colourSpaces = [
  FilmOption('sRGB', 'sRGB'),
  FilmOption('ProPhoto RGB', 'ProPhoto RGB'),
  FilmOption('Adobe RGB (1998)', 'Adobe RGB'),
  FilmOption('Display P3', 'Display P3'),
  FilmOption('ACES2065-1', 'ACES2065-1'),
  FilmOption('ACEScg', 'ACEScg'),
];

/// 16 个片边画幅，名称与尺寸来自 `spk_overscan_formats`（overscan.cpp 的
/// `kFormats`）。这里存一份是为了**不打开引擎也能画选择器**；运行时若引擎
/// 给出了更新的表，以引擎为准。
const List<FilmOption> kOverscanFormats = [
  FilmOption('135', '135 全画幅'),
  FilmOption('135_half', '135 半格'),
  FilmOption('120_645', '120 · 645'),
  FilmOption('120_6x6', '120 · 6×6'),
  FilmOption('120_6x7', '120 · 6×7'),
  FilmOption('120_6x8', '120 · 6×8'),
  FilmOption('120_6x9', '120 · 6×9'),
  FilmOption('135_xpan', '135 宽幅'),
  FilmOption('120_6x12', '120 · 6×12'),
  FilmOption('120_6x17', '120 · 6×17'),
  FilmOption('135_sprocket', '135 齿孔'),
  FilmOption('8_super', '超 8'),
  FilmOption('16_super', '超 16'),
  FilmOption('35_4perf', '35mm 四孔'),
  FilmOption('65_5perf', '65mm 五孔'),
  FilmOption('65_15perf', '65mm 十五孔'),
];

/// 每个画幅的片门尺寸（横向 mm, 沿片方向 mm），来自 `overscan.cpp` 的
/// `kFormats`（film_w, across, along）。
///
/// 用途只有一个：**开片边前必须把画面裁到片门的比例**。引擎的校验是
/// `(画面长边/短边) ÷ (片门长边/短边)` 必须落在 ±5% 内，否则 `spk_render`
/// 直接报错——它不会替你裁。
///
/// 例如 96×96 的方图开 135 会得到：
/// `overscan: a 96 x 96 frame is not the 135 gate's shape (36.25 x 24.3)`。
/// 这里存**长边 / 短边**，不是引擎 `kFormats` 的 `across`/`along`——那两个字段
/// 分别指「跨片方向」与「沿片方向」（120 的片宽只有 61 mm，所以 6×7 的长边
/// 69.5 落在沿片方向，`across` 反而是短边 56）。引擎校验时说的
/// `(36.25 x 24.3)` 也正是长边×短边，写成同一个语义才不会有人拿它去判横竖。
const Map<String, ({double long, double short})> kFormatGates = {
  '135': (long: 36.25, short: 24.3),
  '135_half': (long: 24.0, short: 18.0),
  '120_645': (long: 56.0, short: 41.5),
  '120_6x6': (long: 56.0, short: 56.0),
  '120_6x7': (long: 69.5, short: 56.0),
  '120_6x8': (long: 76.0, short: 56.0),
  '120_6x9': (long: 84.0, short: 56.0),
  '135_xpan': (long: 65.0, short: 24.0),
  '120_6x12': (long: 112.0, short: 56.0),
  '120_6x17': (long: 168.0, short: 56.0),
  '135_sprocket': (long: 72.0, short: 36.0),
  '8_super': (long: 5.79, short: 4.01),
  '16_super': (long: 12.35, short: 7.50),
  '35_4perf': (long: 24.89, short: 18.67),
  '65_5perf': (long: 52.63, short: 23.01),
  '65_15perf': (long: 70.41, short: 52.63),
};

/// 把 [sourceAspect] 的画面居中裁到 [targetAspect]，返回归一化裁切框
/// `(x, y, w, h)`（对应引擎的 `geometry_crop_x/y/w/h`）。
///
/// 纯函数，好测：这几行算错的表现是"开了片边就报 gate's shape 不符"，而
/// 报错信息只会说尺寸不对，不会告诉你是哪个分量算错了。
({double x, double y, double w, double h}) cropToAspect(
  double sourceAspect,
  double targetAspect,
) {
  if (!sourceAspect.isFinite ||
      !targetAspect.isFinite ||
      sourceAspect <= 0 ||
      targetAspect <= 0) {
    return (x: 0, y: 0, w: 1, h: 1);
  }
  if (sourceAspect > targetAspect) {
    // 画面比片门更宽：收两侧。
    final w = targetAspect / sourceAspect;
    return (x: (1 - w) / 2, y: 0, w: w, h: 1);
  }
  // 画面比片门更高：收上下。
  final h = sourceAspect / targetAspect;
  return (x: 0, y: (1 - h) / 2, w: 1, h: h);
}

/// 片门的「长边 ÷ 短边」。引擎只比这个比值，不管画面横竖。
double? gateAspect(String format) {
  final gate = kFormatGates[format];
  if (gate == null) return null;
  final long = gate.long > gate.short ? gate.long : gate.short;
  final short = gate.long > gate.short ? gate.short : gate.long;
  return long / short;
}

/// 日期后背在某个画幅上到底怎么落。
///
/// 三条来自引擎 `overscan.cpp` 的 date 分支（照着抄的，改引擎版本要回看）：
/// * `135` / `135_half`：按 `placement` 选画面里还是帧间；
/// * 120 的 645…6x9：中画幅后背（GA645、Contax 645、645AFD、Rollei 6008、
///   GX680）只把它印在画面旁的片边上，`placement` / `corner` / `inset` 都不读；
/// * 其余（全景 6x12 / 6x17、齿孔、超 8 / 超 16、35 mm 与 65 mm 电影片）：
///   引擎在 `if (!is135 && !is120) return;` 处直接返回，**开着日期后背也
///   一个像素都不会变**。
enum DateImprintSupport {
  /// 由 `date_imprint_placement` 决定印在画面里还是片边上。
  placement,

  /// 只印在画面旁的片边上（中画幅后背的印法）。
  marginOnly,

  /// 这个画幅没有日期后背。
  none,
}

DateImprintSupport dateImprintSupport(String format) {
  if (format == '135' || format == '135_half') {
    return DateImprintSupport.placement;
  }
  const margin = {
    '120_645',
    '120_6x6',
    '120_6x7',
    '120_6x8',
    '120_6x9',
  };
  return margin.contains(format)
      ? DateImprintSupport.marginOnly
      : DateImprintSupport.none;
}

const Map<String, List<FilmOption>> _options = {
  'input_color_space': _colourSpaces,
  'output_color_space': _colourSpaces,
  'auto_exposure_method': [
    FilmOption('balanced', '均衡'),
    FilmOption('center', '中央重点'),
    FilmOption('protect_highlights', '保高光'),
    FilmOption('protect_shadows', '保暗部'),
    FilmOption('center_weighted', '中央加权（旧）'),
    FilmOption('average', '平均（旧）'),
    FilmOption('median', '中位（旧）'),
  ],
  'contrast_mask_scheme': [FilmOption('gaussian', '高斯')],
  'scene_latitude_norm': [
    FilmOption('power', '幂'),
    FilmOption('y', '亮度'),
    FilmOption('max', '最大通道'),
  ],
  'camera_filter': [
    FilmOption('', '不用'),
    FilmOption('w8', 'W8 黄'),
    FilmOption('w11', 'W11 黄'),
    FilmOption('w12', 'W12 深黄'),
    FilmOption('w15', 'W15 橙'),
    FilmOption('w21', 'W21 橙红'),
    FilmOption('w25', 'W25 红'),
    FilmOption('w47', 'W47 蓝'),
    FilmOption('w58', 'W58 绿'),
  ],
  'overscan_format': kOverscanFormats,
  'overscan_mode': [
    FilmOption('strip', '整条片'),
    FilmOption('filed', '锉边单格'),
  ],
  'overscan_gate': [
    FilmOption('auto', '随画幅'),
    FilmOption('square', '方角'),
    FilmOption('rounded', '圆角'),
    FilmOption('eared', '带耳'),
    FilmOption('shouldered', '带肩'),
    FilmOption('kicked', '斜角'),
  ],
  'overscan_holes': [
    FilmOption('white', '白（透光）'),
    FilmOption('black', '黑'),
  ],
  'overscan_carrier': [
    FilmOption('none', '不显示'),
    FilmOption('black', '黑托架'),
    FilmOption('open', '开口托架'),
  ],
  'overscan_perforation': [
    FilmOption('none', '不画齿孔'),
    FilmOption('ks65', 'KS-65'),
  ],
  // 取值表来自引擎自己的报错信息（`overscan.cpp` 里 `unknown …` 那一串），
  // 猜出来的选项会被 `spk_set_params` 直接拒掉。
  'leak_kind': [
    FilmOption('', '不指定'),
    FilmOption('spot', '点状'),
    FilmOption('edge', '边缘'),
  ],
  'date_imprint_style': [
    FilmOption('lcd', '液晶点阵'),
    FilmOption('dots', '点阵'),
    FilmOption('data', '数据字体'),
  ],
  'date_imprint_corner': [
    FilmOption('br', '右下'),
    FilmOption('bl', '左下'),
    FilmOption('tr', '右上'),
    FilmOption('tl', '左上'),
  ],
  'date_imprint_placement': [
    FilmOption('frame', '印在画面里'),
    FilmOption('rebate', '印在片边上'),
  ],
  'date_imprint_data_placement': [
    FilmOption('gap', '印在画面间隙'),
    FilmOption('perfs', '印在齿孔之间'),
  ],
};

List<FilmOption> optionsOf(String name) => _options[name] ?? const [];

/// 布尔字段开着时才有意义的子参数（用于置灰）。
///
/// 与「父参数为 0 时子滑杆全段不生效」同理：UI 必须把它们显式禁用并说明
/// 原因，否则用户拖到底看不到变化。
const Map<String, String> _dependsOn = {
  'halation_amount': 'halation_active',
  'halation_boost_ev': 'halation_active',
  'halation_scatter_amount': 'halation_active',
  'halation_headroom_ev': 'halation_active',
  'grain_amount': 'grain_active',
  'grain_sublayers_active': 'grain_active',
  'grain_seed': 'grain_active',
  'dir_couplers_amount': 'dir_couplers_active',
  'diffusion_filter_family': 'diffusion_filter_active',
  'diffusion_filter_strength': 'diffusion_filter_active',
  'diffusion_filter_spatial_scale': 'diffusion_filter_active',
  'diffusion_filter_halo_warmth': 'diffusion_filter_active',
  'diffusion_filter_core_intensity': 'diffusion_filter_active',
  'diffusion_filter_core_size': 'diffusion_filter_active',
  'diffusion_filter_halo_intensity': 'diffusion_filter_active',
  'diffusion_filter_halo_size': 'diffusion_filter_active',
  'diffusion_filter_bloom_intensity': 'diffusion_filter_active',
  'diffusion_filter_bloom_size': 'diffusion_filter_active',
  'lens_field_curvature_um': 'lens_aberrations_active',
  'lens_astigmatism_um': 'lens_aberrations_active',
  'lens_field_exponent': 'lens_aberrations_active',
  'lens_sharp_radius': 'lens_aberrations_active',
  'lens_coma_um': 'lens_aberrations_active',
  'lens_spherical_amount': 'lens_aberrations_active',
  'lens_spherical_um': 'lens_aberrations_active',
  'lens_lateral_ca_r': 'lens_aberrations_active',
  'lens_lateral_ca_b': 'lens_aberrations_active',
  'lens_loca_um': 'lens_aberrations_active',
  'lens_loca_sign': 'lens_aberrations_active',
  'lens_loca_highlight_gate': 'lens_aberrations_active',
  'leak_amount': 'leak_kind',
  'leak_rate': 'leak_kind',
  'leak_front': 'leak_kind',
  'leak_seed': 'leak_kind',
  'contrast_mask_highlights': 'contrast_mask_active',
  'contrast_mask_shadows': 'contrast_mask_active',
  'contrast_mask_core': 'contrast_mask_active',
  'contrast_mask_scale': 'contrast_mask_active',
  'contrast_mask_scheme': 'contrast_mask_active',
  'scene_latitude_norm': 'scene_latitude_active',
  'scene_latitude_highlight_knee': 'scene_latitude_active',
  'scene_latitude_highlight_room': 'scene_latitude_active',
  'scene_latitude_shadow_knee': 'scene_latitude_active',
  'scene_latitude_shadow_room': 'scene_latitude_active',
  'scene_latitude_rolloff': 'scene_latitude_active',
  'scene_latitude_max_lift': 'scene_latitude_active',
  'scene_latitude_split': 'scene_latitude_active',
  'scene_latitude_b_active': 'scene_latitude_active',
  'scene_latitude_b_highlight_knee': 'scene_latitude_b_active',
  'scene_latitude_b_highlight_room': 'scene_latitude_b_active',
  'scene_latitude_b_shadow_knee': 'scene_latitude_b_active',
  'scene_latitude_b_shadow_room': 'scene_latitude_b_active',
  'overscan_format': 'overscan_active',
  'overscan_mode': 'overscan_active',
  'overscan_camera_seed': 'overscan_active',
  'overscan_frame_seed': 'overscan_active',
  'overscan_frame_number': 'overscan_active',
  'overscan_fog': 'overscan_active',
  'overscan_leaks': 'overscan_active',
  'overscan_edge_text': 'overscan_active',
  'overscan_f_number': 'overscan_active',
  'overscan_gate': 'overscan_active',
  'overscan_holes': 'overscan_active',
  'overscan_carrier': 'overscan_active',
  'overscan_perforation': 'overscan_active',
  'overscan_falloff': 'overscan_active',
  'overscan_pair': 'overscan_active',
  'date_imprint_text': 'date_imprint_active',
  'date_imprint_text_b': 'date_imprint_active',
  'date_imprint_data_text': 'date_imprint_active',
  'date_imprint_placement': 'date_imprint_active',
  'date_imprint_style': 'date_imprint_active',
  'date_imprint_size': 'date_imprint_active',
  'date_imprint_corner': 'date_imprint_active',
  'date_imprint_inset_x': 'date_imprint_active',
  'date_imprint_inset_y': 'date_imprint_active',
  'date_imprint_ev': 'date_imprint_active',
  'date_imprint_data_placement': 'date_imprint_active',
  'date_imprint_data_leader': 'date_imprint_active',
  'glare_amount': 'glare_active',
  'scan_hdr_headroom': 'scan_hdr_stretch',
  'scan_hdr_output_scale': 'scan_hdr_stretch',
  'strip_rows': 'striped',
  'strip_budget_bytes': 'striped',
};

/// 该字段依赖哪个布尔开关；独立字段返回 null。
String? dependsOf(String name) => _dependsOn[name];

/// 依赖表里点到的父字段之外的键（测试用：必须都是真实字段）。
Iterable<String> get dependencyParents => _dependsOn.values.toSet();

/// 依赖表覆盖的全部子字段（测试用）。
Iterable<String> get dependencyChildren => _dependsOn.keys;
