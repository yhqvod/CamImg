import 'dart:math' as math;

import 'package:camimg/theme/app_theme.dart';
import 'package:flutter/foundation.dart' show mapEquals;
import 'package:flutter/material.dart';

import '../export/color_space.dart';
import '../frame/builtin_templates.dart';
import '../frame/frame_store.dart';
import '../models/export_options.dart';
import '../models/photo.dart';
import '../pages/frame_page.dart';
import '../services/export_meta_store.dart';

/// 导出的三种「用途」。
///
/// 这是这次改版的核心：大部分人只想「发出去」或「存起来」，不该先读十个
/// 参数才能导出。选一个用途就把格式 / 尺寸 / 质量 / 色域一次设好，剩下的
/// 细节收进「高级选项」，想深入再展开。
enum ExportPreset {
  share('分享', '2048 长边 · 质量 100'),
  original('原始尺寸', '不缩放 · 质量 100'),
  archive('无损存档', 'TIFF 16 位 · P3');

  const ExportPreset(this.label, this.spec);
  final String label;
  final String spec;
}

/// 当前参数命中哪一个用途。三个都不像就是 `null`（自定义）。
ExportPreset? matchPreset(ExportOptions o) {
  for (final p in ExportPreset.values) {
    if (_sameAsPreset(o, p)) return p;
  }
  return null;
}

/// 命中判据只认「意图」：格式 + 长边（+ TIFF 位深）。
///
/// 不把质量、色域算进去——用户把质量从 85 拖到 95 仍然是「分享」，选中态
/// 不该突然掉到「自定义」；否则每调一个细节用途卡就灭一次，反而更迷惑。
bool _sameAsPreset(ExportOptions o, ExportPreset p) {
  switch (p) {
    case ExportPreset.share:
      return o.format == 'jpeg' && o.maxDim == 2048;
    case ExportPreset.original:
      return o.format == 'jpeg' && o.maxDim == 0;
    case ExportPreset.archive:
      return o.format == 'tiff';
  }
}

/// 套用某个用途。只动「这一张图长什么样」的参数，署名 / 后缀这类
/// 属于「我是谁」的字段原样保留。
ExportOptions applyPreset(ExportOptions o, ExportPreset p) {
  switch (p) {
    case ExportPreset.share:
      // 只缩尺寸、不降质量：2048 长边已经是「发出去不会被压第二次」的甜点，
      // 再叠一层 85 的量化损失，缩略图上就能看出文字发毛。
      return o.copyWith(
          format: 'jpeg', maxDim: 2048, quality: 100, colorSpace: ExportColorSpace.srgb, tiffBits: 8);
    case ExportPreset.original:
      return o.copyWith(
          format: 'jpeg', maxDim: 0, quality: 100, colorSpace: ExportColorSpace.srgb, tiffBits: 8);
    case ExportPreset.archive:
      return o.copyWith(
          format: 'tiff',
          maxDim: 0,
          tiffBits: 16,
          colorSpace: ExportColorSpace.displayP3);
  }
}

/// 一行摘要：「JPEG · 长边 2048 · 约 1.2 MB」。
String exportSummary(ExportOptions o) {
  final parts = <String>[
    o.format == 'tiff' ? 'TIFF ${o.tiffBits} 位' : o.format.toUpperCase(),
    o.maxDim > 0 ? '长边 ${o.maxDim}' : '原始尺寸',
  ];
  if (o.format != 'png' && !o.colorSpace.isSrgb) parts.add(o.colorSpace.label);
  final size = approxBytes(o);
  if (size != null) parts.add('约 ${humanBytes(size)}');
  return parts.join(' · ');
}

/// 粗略体积估算。只有知道长边时才算（原始尺寸不知道源图多大）。
///
/// 系数按 3:2 画幅的常见成品反推，误差 ±30% 量级——它的用途是让人心里
/// 有数（几百 KB 还是几十 MB），不是精确值，所以界面上写「约」。
int? approxBytes(ExportOptions o) {
  if (o.maxDim <= 0) return null;
  final px = o.maxDim * o.maxDim * 2 / 3;
  final bpp = switch (o.format) {
    'png' => 1.4,
    'tiff' => o.tiffBits == 16 ? 6.0 : 3.0,
    _ => 0.05 + 0.42 * math.pow(o.quality / 100, 2.4),
  };
  return (px * bpp).round();
}

String humanBytes(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  }
  return '${(bytes / 1024).round()} KB';
}

/// 打开面板时的补全：作者 / 版权取上次填的，相框取上次选的。
///
/// 只在「调用方什么都没给」时补（模板 id 空、开关关），否则用调用方的值
/// ——查看页刚点完「加相框」，不能被旧偏好顶掉。
Future<ExportOptions> hydrateExportOptions(ExportOptions o) async {
  final meta = await ExportMetaStore.instance.load();
  final prefs = await FrameStore.instance.load();
  var next = o;
  if (next.author.isEmpty) next = next.copyWith(author: meta.author);
  if (next.copyright.isEmpty) next = next.copyWith(copyright: meta.copyright);
  if (next.frameTemplateId.isEmpty && !next.frameEnabled) {
    next = next.copyWith(
      frameEnabled: prefs.enabled,
      frameTemplateId: prefs.templateId.isNotEmpty
          ? prefs.templateId
          : (prefs.autoMatch ? kAutoFrameId : BuiltinFrames.fallbackId),
      frameAdjust: prefs.adjust,
      frameCustom: prefs.custom,
      // 逐张设置也一起补上：上次给某几张挑过模板，这次导出不该忘。
      // 键是完整路径，不在本批里的条目在取用时自然查不到，不影响结果。
      frameOverrides: prefs.overrides,
    );
  }
  return next;
}

/// 单张与批量共用的导出表单。
///
/// 结构：用途 → 相框 → 高级选项（默认收起）。表单自己持有三个输入框的
/// 控制器，任何改动通过 [onChanged] 把完整的 [ExportOptions] 抛给调用方，
/// 调用方只管最后提交，不用关心中间态。
class ExportForm extends StatefulWidget {
  const ExportForm({
    super.key,
    required this.value,
    required this.onChanged,
    this.photos = const [],
    this.enableFrame = true,
  });

  final ExportOptions value;
  final ValueChanged<ExportOptions> onChanged;

  /// 用来进相框页预览。空列表时「相框」一行只做开关，不给预览入口。
  final List<Photo> photos;

  /// 批量导出里也允许换相框，但不再显示「预览」入口以外的差异。
  final bool enableFrame;

  @override
  State<ExportForm> createState() => _ExportFormState();
}

class _ExportFormState extends State<ExportForm> {
  late final TextEditingController _author;
  late final TextEditingController _copyright;
  late final TextEditingController _suffix;

  bool _advanced = false;
  String _frameName = '';

  ExportOptions get _o => widget.value;

  @override
  void initState() {
    super.initState();
    _author = TextEditingController(text: _o.author);
    _copyright = TextEditingController(text: _o.copyright);
    _suffix = TextEditingController(text: _o.suffix);
    _resolveFrameName();
  }

  @override
  void didUpdateWidget(ExportForm old) {
    super.didUpdateWidget(old);
    if (old.value.frameTemplateId != _o.frameTemplateId ||
        old.value.frameEnabled != _o.frameEnabled ||
        !mapEquals(old.value.frameOverrides, _o.frameOverrides)) {
      _resolveFrameName();
    }
  }

  @override
  void dispose() {
    _author.dispose();
    _copyright.dispose();
    _suffix.dispose();
    super.dispose();
  }

  Future<void> _resolveFrameName() async {
    if (!_o.frameEnabled) {
      if (mounted) setState(() => _frameName = '无相框');
      return;
    }
    final id = _o.frameTemplateId;
    var name = '按品牌自动';
    if (id != kAutoFrameId) {
      name = (await FrameStore.instance.resolve(id)).name;
    }
    // 逐张换过模板就说出来：不然用户看到「复古票根」，导完发现其中一张是
    // 宝丽来，会以为导出错了。
    final solo = widget.photos
        .where((p) => (_o.frameOverrides[p.path] ?? '').isNotEmpty)
        .length;
    if (solo > 0 && widget.photos.length > 1) {
      name = '$name · $solo 张单独';
    }
    if (mounted) setState(() => _frameName = name);
  }

  void _emit(ExportOptions next) => widget.onChanged(next);

  Future<void> _openFramePage() async {
    if (widget.photos.isEmpty) return;
    final sel = await Navigator.push<FrameSelection>(
      context,
      MaterialPageRoute(builder: (_) => FramePage(photos: widget.photos)),
    );
    if (sel == null || !mounted) return;
    _emit(_o.copyWith(
      frameEnabled: sel.enabled,
      frameTemplateId: sel.templateId,
      frameAdjust: sel.adjust,
      frameCustom: sel.custom,
      frameOverrides: sel.overrides,
    ));
  }

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    final preset = matchPreset(_o);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        _sectionLabel('用途'),
        Row(
          children: [
            for (final p in ExportPreset.values) ...[
              Expanded(child: _presetCard(p, preset == p)),
              if (p != ExportPreset.values.last) const SizedBox(width: 7),
            ],
          ],
        ),
        const SizedBox(height: 8),
        Text(
          preset == null ? '自定义：下面高级选项里的设置' : '点一下就把格式、尺寸、质量一起设好',
          style: TextStyle(fontSize: 10, color: t.subtext, height: 1.35),
        ),
        const SizedBox(height: 14),
        if (widget.enableFrame && widget.photos.isNotEmpty) ...[
          _frameRow(),
          const SizedBox(height: 12),
        ],
        _advancedHeader(),
        if (_advanced) ...[
          const SizedBox(height: 10),
          _formatRow(),
          if (_o.format == 'jpeg')
            KeyedSubtree(key: const ValueKey('export.quality'), child: _qualityRow()),
          if (_o.format == 'tiff')
            KeyedSubtree(key: const ValueKey('export.depth'), child: _depthRow()),
          const SizedBox(height: 12),
          _sectionLabel('输出尺寸（最长边）'),
          const SizedBox(height: 7),
          Wrap(
            spacing: 7,
            runSpacing: 7,
            children: [
              _sizeChip('原始', 0),
              _sizeChip('4096', 4096),
              _sizeChip('2048', 2048),
              _sizeChip('1024', 1024),
            ],
          ),
          const SizedBox(height: 12),
          _sectionLabel('色彩空间'),
          const SizedBox(height: 7),
          Row(
            children: [
              for (final cs in ExportColorSpace.values) ...[
                Expanded(child: _spaceChip(cs)),
                if (cs != ExportColorSpace.values.last)
                  const SizedBox(width: 7),
              ],
            ],
          ),
          _hint(
            _o.colorSpace.isSrgb
                ? '屏幕与网页通用，也会写入 ICC 配置文件'
                : '像素按该色域重新编码并嵌入 ICC；本机预览仍是 sRGB',
          ),
          const SizedBox(height: 10),
          _switchRow(
            title: '保留拍摄信息',
            subtitle: _o.format == 'png'
                ? 'PNG 不支持 EXIF'
                : '相机 / 镜头 / 快门 / 光圈 / ISO / 拍摄时间',
            value: _o.keepExif && _o.format != 'png',
            onChanged: _o.format == 'png'
                ? null
                : (v) => _emit(_o.copyWith(keepExif: v)),
          ),
          const SizedBox(height: 6),
          _inlineField('作者', _author, '例如 Evan Yang',
              enabled: _o.format != 'png',
              onChanged: (v) => _emit(_o.copyWith(author: v))),
          const SizedBox(height: 6),
          _inlineField('版权', _copyright, '例如 © 2026 Evan Yang',
              enabled: _o.format != 'png',
              onChanged: (v) => _emit(_o.copyWith(copyright: v))),
          const SizedBox(height: 6),
          _inlineField('文件名后缀', _suffix, '例如 _camimg',
              onChanged: (v) => _emit(_o.copyWith(suffix: v))),
          _hint(_o.format == 'png'
              ? 'PNG 不写 EXIF，作者与版权不会进这张图'
              : '作者 / 版权写进成品的 Artist / Copyright，留空不写'),
        ],
      ],
    );
  }

  // ————————————————————— 用途 —————————————————————

  Widget _presetCard(ExportPreset p, bool selected) {
    final t = appTheme;
    final ink = t.selectedInk;
    return GestureDetector(
      onTap: () => _emit(applyPreset(_o, p)),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 6),
        decoration: BoxDecoration(
          color: selected ? t.selectedFill : t.chip,
          borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 9),
          border: Border.all(
            color: selected ? t.selectedColors.border : t.border,
          ),
        ),
        child: Column(
          children: [
            Text(
              p.label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: selected ? ink.text : t.text,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              p.spec,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 9.5,
                color: selected ? ink.faint : t.subtext,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ————————————————————— 相框 —————————————————————

  Widget _frameRow() {
    final t = appTheme;
    final on = _o.frameEnabled;
    return GestureDetector(
      onTap: _openFramePage,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 8, 6, 8),
        decoration: BoxDecoration(
          color: t.chip,
          borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 10),
          border: Border.all(color: t.border),
        ),
        child: Row(
          children: [
            Icon(
              on ? Icons.filter_frames : Icons.crop_original,
              size: 20,
              color: on ? t.accent : t.faint,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('相框',
                      style: TextStyle(fontSize: 12.5, color: t.text)),
                  const SizedBox(height: 2),
                  Text(
                    on ? _frameName : '不加相框',
                    style: TextStyle(fontSize: 10.5, color: t.subtext),
                  ),
                ],
              ),
            ),
            if (on)
              Text('调整',
                  style: TextStyle(fontSize: 11, color: t.accent)),
            Switch(
              value: on,
              activeThumbColor: t.accent,
              onChanged: (v) => _emit(_o.copyWith(frameEnabled: v)),
            ),
          ],
        ),
      ),
    );
  }

  // ————————————————————— 高级 —————————————————————

  Widget _advancedHeader() {
    final t = appTheme;
    return GestureDetector(
      onTap: () => setState(() => _advanced = !_advanced),
      behavior: HitTestBehavior.opaque,
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('高级选项',
                    style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: t.text)),
                const SizedBox(height: 2),
                Text('格式 · 尺寸 · 色域 · 拍摄信息 · 署名',
                    style: TextStyle(fontSize: 10, color: t.subtext)),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(
            _advanced ? Icons.expand_less : Icons.expand_more,
            size: 20,
            color: t.subtext,
          ),
        ],
      ),
    );
  }

  Widget _formatRow() {
    final formats = [
      ('JPEG', 'jpeg', '有损'),
      ('PNG', 'png', '无损'),
      ('TIFF', 'tiff', '无损·参数'),
    ];
    return Row(
      children: [
        for (final f in formats) ...[
          Expanded(child: _formatChip(f.$1, f.$2, f.$3)),
          if (f != formats.last) const SizedBox(width: 7),
        ],
      ],
    );
  }

  Widget _formatChip(String label, String value, String hint) {
    final t = appTheme;
    final selected = _o.format == value;
    final ink = t.selectedInk;
    return GestureDetector(
      onTap: () => _emit(_o.copyWith(format: value)),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
        decoration: BoxDecoration(
          color: selected ? t.selectedFill : t.chip,
          borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 9),
          border: Border.all(
            color: selected ? t.selectedColors.border : t.border,
          ),
        ),
        child: Column(
          children: [
            Text(label,
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: selected ? ink.text : t.text)),
            const SizedBox(height: 2),
            Text(hint,
                style: TextStyle(
                    fontSize: 9.5, color: selected ? ink.faint : t.subtext)),
          ],
        ),
      ),
    );
  }

  Widget _qualityRow() {
    final t = appTheme;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Text('质量', style: TextStyle(fontSize: 11.5, color: t.subtext)),
          const SizedBox(width: 8),
          Expanded(
            child: SliderTheme(
              data: SliderThemeData(
                trackHeight: 3,
                activeTrackColor: t.accent,
                inactiveTrackColor: t.line,
                thumbColor: t.accent,
                overlayColor: t.accent.withValues(alpha: 0.12),
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
                trackShape: const RoundedRectSliderTrackShape(),
              ),
              child: Slider(
                value: _o.quality.toDouble(),
                min: 40,
                max: 100,
                divisions: 60,
                onChanged: (v) => _emit(_o.copyWith(quality: v.round())),
              ),
            ),
          ),
          SizedBox(
            width: 30,
            child: Text('${_o.quality}',
                textAlign: TextAlign.right,
                style: TextStyle(fontSize: 11.5, color: t.accent)),
          ),
        ],
      ),
    );
  }

  Widget _depthRow() {
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Row(
        children: [
          Expanded(child: _depthChip('8 位', 8)),
          const SizedBox(width: 7),
          Expanded(child: _depthChip('16 位', 16)),
          const SizedBox(width: 7),
          const Expanded(child: SizedBox.shrink()),
        ],
      ),
    );
  }

  Widget _depthChip(String label, int bits) {
    final t = appTheme;
    final selected = _o.tiffBits == bits;
    final ink = t.selectedInk;
    return GestureDetector(
      onTap: () => _emit(_o.copyWith(tiffBits: bits)),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        decoration: BoxDecoration(
          color: selected ? t.selectedFill : t.chip,
          borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 9),
          border: Border.all(
            color: selected ? t.selectedColors.border : t.border,
          ),
        ),
        child: Center(
          widthFactor: 1,
          child: Text(label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: selected ? ink.text : t.text)),
        ),
      ),
    );
  }

  Widget _sizeChip(String label, int value) {
    final t = appTheme;
    final selected = _o.maxDim == value;
    final ink = t.selectedInk;
    return GestureDetector(
      onTap: () => _emit(_o.copyWith(maxDim: value)),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? t.selectedFill : t.chip,
          borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 16),
          border: Border.all(
            color: selected ? t.selectedColors.border : t.border,
          ),
        ),
        child: Text(label,
            style: TextStyle(
                fontSize: 11.5, color: selected ? ink.text : t.subtext)),
      ),
    );
  }

  Widget _spaceChip(ExportColorSpace cs) {
    final t = appTheme;
    final selected = _o.colorSpace == cs;
    final ink = t.selectedInk;
    return GestureDetector(
      onTap: () => _emit(_o.copyWith(colorSpace: cs)),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 4),
        decoration: BoxDecoration(
          color: selected ? t.selectedFill : t.chip,
          borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 9),
          border: Border.all(
            color: selected ? t.selectedColors.border : t.border,
          ),
        ),
        child: Center(
          widthFactor: 1,
          child: Text(cs.label,
              maxLines: 1,
              softWrap: false,
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: selected ? ink.text : t.text)),
        ),
      ),
    );
  }

  Widget _switchRow({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    final t = appTheme;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: TextStyle(fontSize: 12.5, color: t.text)),
              const SizedBox(height: 2),
              Text(subtitle, style: TextStyle(fontSize: 10, color: t.subtext)),
            ],
          ),
        ),
        Switch(value: value, activeThumbColor: t.accent, onChanged: onChanged),
      ],
    );
  }

  Widget _inlineField(
    String label,
    TextEditingController controller,
    String hint, {
    bool enabled = true,
    required ValueChanged<String> onChanged,
  }) {
    final t = appTheme;
    final rail = MediaQuery.textScalerOf(context).scale(11.5) * 5.6;
    return Row(
      children: [
        SizedBox(
          width: rail,
          child: Text(label,
              style: TextStyle(fontSize: 11.5, color: t.subtext)),
        ),
        Expanded(
          child: TextField(
            controller: controller,
            enabled: enabled,
            onChanged: onChanged,
            style: TextStyle(fontSize: 12.5, color: t.text),
            decoration: InputDecoration(
              isDense: true,
              filled: true,
              fillColor: t.surface,
              hintText: hint,
              hintStyle: TextStyle(fontSize: 11.5, color: t.faint),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 8),
                borderSide: BorderSide(color: t.border),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _sectionLabel(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 6),
        child: Text(text,
            style: TextStyle(fontSize: 11.5, color: appTheme.subtext)),
      );

  Widget _hint(String text) => Padding(
        padding: const EdgeInsets.only(top: 6),
        child: Text(text,
            style: TextStyle(
                fontSize: 10, color: appTheme.subtext, height: 1.35)),
      );
}
