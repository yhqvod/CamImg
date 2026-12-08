import 'dart:math' as math;

/// 证件照尺寸与排版。
///
/// 全部按 300 dpi 换算：`px = mm ÷ 25.4 × 300`。打印店要的是毫米，
/// 相册里存的是像素，两者必须能对上——这套换算写错一位，用户拿去冲印
/// 就会被裁掉一截额头。所以换算只在 [pxW]/[pxH] 一处做，别的地方一律
/// 用毫米。
class IdPhotoSpec {
  /// 稳定标识（存进预设 / 日志，不要跟着文案改）。
  final String id;

  /// 界面上的名字。
  final String label;

  final double mmW;
  final double mmH;

  /// 一句话说明用途，排在名字下面。
  final String note;

  const IdPhotoSpec({
    required this.id,
    required this.label,
    required this.mmW,
    required this.mmH,
    this.note = '',
  });

  static const double dpi = 300;

  int get pxW => (mmW / 25.4 * dpi).round();
  int get pxH => (mmH / 25.4 * dpi).round();

  /// 「25×35mm · 295×413」
  String get sizeLabel => '${mmW.toInt()}×${mmH.toInt()}mm';

  String get pixelLabel => '$pxW×$pxH';

  /// 画布宽高比（宽 ÷ 高）。
  double get aspect => mmW / mmH;
}

/// 国内常见的七种。顺序即界面顺序：一寸二寸是九成需求，放最前。
const List<IdPhotoSpec> idPhotoSpecs = [
  IdPhotoSpec(id: 'one', label: '一寸', mmW: 25, mmH: 35, note: '简历、证件'),
  IdPhotoSpec(id: 'two', label: '二寸', mmW: 35, mmH: 49, note: '毕业证、职称'),
  IdPhotoSpec(id: 'small2', label: '小二寸', mmW: 33, mmH: 48, note: '护照、港澳通行'),
  IdPhotoSpec(id: 'big2', label: '大二寸', mmW: 35, mmH: 53, note: '部分签证'),
  IdPhotoSpec(id: 'visa', label: '签证', mmW: 35, mmH: 45, note: '申根、美签'),
  IdPhotoSpec(id: 'drive', label: '驾照', mmW: 22, mmH: 32, note: '驾驶证'),
  IdPhotoSpec(id: 'social', label: '社保卡', mmW: 26, mmH: 32, note: '社保、医保'),
];

IdPhotoSpec idPhotoSpecById(String id) =>
    idPhotoSpecs.firstWhere((s) => s.id == id, orElse: () => idPhotoSpecs.first);

/// 证件照底色。数值取常见标准（蓝底偏靛、红底偏朱），不是随手挑的纯色：
/// 纯 #0000FF 印出来发紫，纯 #FF0000 偏洋红，都要往中间收一点。
enum IdPhotoBg {
  white('白底', 0xFF, 0xFF, 0xFF),
  blue('蓝底', 0x43, 0x8E, 0xDB),
  red('红底', 0xD9, 0x00, 0x1B),
  gray('灰底', 0xD8, 0xD8, 0xD8);

  const IdPhotoBg(this.label, this.r, this.g, this.b);

  final String label;
  final int r;
  final int g;
  final int b;

  int get argb => 0xFF000000 | (r << 16) | (g << 8) | b;
}

/// 一版多张的排版结果。
class IdPhotoSheet {
  /// 纸张（毫米）。默认 6 寸光面相纸，最常见的冲印尺寸。
  final double paperWmm;
  final double paperHmm;

  final int cols;
  final int rows;

  /// 每张之间的间距、纸边留白（毫米）。
  final double gapMm;
  final double marginMm;

  /// 单张在纸上的尺寸（毫米）。
  final double cellWmm;
  final double cellHmm;

  const IdPhotoSheet({
    required this.paperWmm,
    required this.paperHmm,
    required this.cols,
    required this.rows,
    required this.gapMm,
    required this.marginMm,
    required this.cellWmm,
    required this.cellHmm,
  });

  int get count => cols * rows;

  int get widthPx => (paperWmm / 25.4 * IdPhotoSpec.dpi).round();
  int get heightPx => (paperHmm / 25.4 * IdPhotoSpec.dpi).round();

  /// 第 [i] 张左上角（毫米）。
  (double, double) cellOriginMm(int i) {
    final col = i % cols;
    final row = i ~/ cols;
    return (
      marginMm + col * (cellWmm + gapMm),
      marginMm + row * (cellHmm + gapMm),
    );
  }
}

/// 算一版能排几张。
///
/// 留白和间距都不能省：0 间距在冲印店刀口上必然切到相邻那张，留白不够
/// 则整版无法按尺寸对刀。默认 3mm 边、2mm 缝，是国内冲印店的常规值。
IdPhotoSheet idPhotoSheetFor(
  IdPhotoSpec spec, {
  double paperWmm = 152,
  double paperHmm = 102,
  double gapMm = 2,
  double marginMm = 3,
}) {
  final usableW = paperWmm - marginMm * 2;
  final usableH = paperHmm - marginMm * 2;
  // 「n 张 + (n-1) 个缝」不超过可用宽度 ⇒ n ≤ (可用 + 缝) / (张 + 缝)
  final cols = math.max(0, ((usableW + gapMm) / (spec.mmW + gapMm)).floor());
  final rows = math.max(0, ((usableH + gapMm) / (spec.mmH + gapMm)).floor());
  return IdPhotoSheet(
    paperWmm: paperWmm,
    paperHmm: paperHmm,
    cols: cols,
    rows: rows,
    gapMm: gapMm,
    marginMm: marginMm,
    cellWmm: spec.mmW,
    cellHmm: spec.mmH,
  );
}
