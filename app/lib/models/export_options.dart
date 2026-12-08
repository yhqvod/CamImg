import '../export/color_space.dart';
import '../frame/frame_template.dart';

/// 导出选项：单张导出与批量导出共用。
class ExportOptions {
  final String format;

  /// JPEG 质量。默认 100（不降质）。
  ///
  /// 92 是「肉眼看不出」的常见推荐值，但从相册二次转发、放大看文字边缘时
  /// 仍能看到振铃；成品是要给客户/买家看的，别在这里省那一两 MB。
  /// 需要小体积时由「分享」预设或滑杆自己降。
  final int quality;
  final int maxDim;
  final String suffix;

  /// 把原始拍摄信息（相机 / 镜头 / 快门 / 光圈 / ISO / 焦距 / 拍摄时间）
  /// 写进成品。PNG 不支持 EXIF，选了 PNG 时这一项不起作用；
  /// JPEG（APP1 段）与 TIFF（文件本体 IFD）都支持。
  final bool keepExif;

  /// 作者（EXIF Artist）。会随「保留拍摄信息」一起写入，PNG 不生效。
  final String author;

  /// 版权（EXIF Copyright）。
  final String copyright;

  /// 导出用哪个色彩空间。默认 sRGB（屏幕与网页通用）。
  ///
  /// 选非 sRGB 时：像素会按目标色域重新编码，并把对应的 ICC 配置文件
  /// 写进文件。两者缺一不可——只改数值不写 profile，看图软件仍按 sRGB
  /// 解释，就是一片偏色。
  final ExportColorSpace colorSpace;

  /// 导出时是否合成水印相框。
  ///
  /// 合成发生在**色域转换之前**（见 `ExportEncoder`）：水印按 sRGB 画，
  /// 随后整体转 P3；反过来的话 sRGB 文字落进 P3 会偏色。
  final bool frameEnabled;

  /// 相框模板 id。空串 = 用兜底的极简留白；[kAutoFrameId] = 按品牌自动识别。
  final String frameTemplateId;

  /// 选择页做的微调（留白 / 字号 / 底色），不写回模板本身。
  final FrameAdjust frameAdjust;

  /// `{custom}` 变量的值（地点、作品名等）。
  final String frameCustom;

  /// 逐张指定模板：`照片路径 → 模板 id`。
  ///
  /// 为什么按路径而不是按序号：导出侧遍历顺序、失败跳过后剩下的集合都可能
  /// 变化，序号会在中途错位，而路径是稳定的。键是完整的文件路径——
  /// 同名文件在不同目录下互不影响。
  ///
  /// 不在这里的照片一律用 [frameTemplateId]，所以「只改其中两张」不需要把
  /// 每张都列出来。空 map 是常态，序列化时省掉这一项。
  final Map<String, String> frameOverrides;

  /// TIFF 的每通道位深：8 或 16。只对 TIFF 生效，其它格式忽略。
  ///
  /// 16 位是把 8 位渲染结果放大进 16 位容器（×257），好处是拿到 PS /
  /// Lightroom 里继续调时中间计算有 65536 级可用，反复拉曲线不会先出台阶。
  final int tiffBits;

  const ExportOptions({
    this.format = 'jpeg',
    this.quality = 100,
    this.maxDim = 0,
    this.suffix = '_camimg',
    this.keepExif = true,
    this.author = '',
    this.copyright = '',
    this.tiffBits = 8,
    this.colorSpace = ExportColorSpace.srgb,
    this.frameEnabled = false,
    this.frameTemplateId = '',
    this.frameAdjust = FrameAdjust.none,
    this.frameCustom = '',
    this.frameOverrides = const {},
  });

  /// 空串在写 EXIF 时按「不写」处理。
  String? get authorOrNull => author.trim().isEmpty ? null : author.trim();
  String? get copyrightOrNull =>
      copyright.trim().isEmpty ? null : copyright.trim();

  static const defaults = ExportOptions();

  /// 0 表示按原始尺寸导出。
  bool get isOriginalSize => maxDim <= 0;

  /// 这一次导出到底会不会带 EXIF。
  bool get writesExif => keepExif && format != 'png';

  /// 需不需要做色域转换（sRGB 时整条路径都不动像素）。
  bool get needsColorConversion => !colorSpace.isSrgb;

  /// 是不是无损 TIFF。
  bool get isTiff => format == 'tiff';

  /// 这一次导出会不会真的合成相框。
  bool get withFrame => frameEnabled;

  ExportOptions copyWith({
    String? format,
    int? quality,
    int? maxDim,
    String? suffix,
    bool? keepExif,
    String? author,
    String? copyright,
    ExportColorSpace? colorSpace,
    int? tiffBits,
    bool? frameEnabled,
    String? frameTemplateId,
    FrameAdjust? frameAdjust,
    String? frameCustom,
    Map<String, String>? frameOverrides,
  }) =>
      ExportOptions(
        format: format ?? this.format,
        quality: quality ?? this.quality,
        maxDim: maxDim ?? this.maxDim,
        suffix: suffix ?? this.suffix,
        keepExif: keepExif ?? this.keepExif,
        author: author ?? this.author,
        copyright: copyright ?? this.copyright,
        colorSpace: colorSpace ?? this.colorSpace,
        tiffBits: tiffBits ?? this.tiffBits,
        frameEnabled: frameEnabled ?? this.frameEnabled,
        frameTemplateId: frameTemplateId ?? this.frameTemplateId,
        frameAdjust: frameAdjust ?? this.frameAdjust,
        frameCustom: frameCustom ?? this.frameCustom,
        frameOverrides: frameOverrides ?? this.frameOverrides,
      );

  /// 输出文件的扩展名（不含点）。
  String get extension {
    switch (format) {
      case 'png':
        return 'png';
      case 'tiff':
        return 'tif';
      default:
        return 'jpg';
    }
  }
}
