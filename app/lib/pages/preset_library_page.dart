import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../adjust/filter.dart';
import '../services/file_picker_service.dart';
import '../services/lut_gc.dart';
import '../services/lut_store.dart';
import '../services/preset_import.dart';
import '../services/preset_store.dart';
import '../theme/app_theme.dart';
import '../theme/theme_widgets.dart';
import '../widgets/inline_toast.dart';
import '../widgets/lut_icon.dart';

/// 预设与 LUT 管理（二级页面）。
///
/// 这里以前是一个从底部弹出的面板：导入完整套流程塞在 76% 屏高的
/// modal 里，而「我导过哪些预设、哪些 LUT、哪个能删」这些真正属于
/// 管理的问题反而没地方放。用户的要求是「进到二级页面统一管理」，
/// 于是改成独立页面：三个分区（我的预设 / LUT 库 / 导入文件）。
///
/// 返回值：本次是否有新导入。编辑页据此决定要不要跳到「导入」分组。
class PresetLibraryPage extends StatefulWidget {
  const PresetLibraryPage({super.key});

  @override
  State<PresetLibraryPage> createState() => _PresetLibraryPageState();
}

class _PresetLibraryPageState extends State<PresetLibraryPage> {
  int _tab = 0;
  bool _busy = false;

  /// 删除/导入反馈走页内条，不用 SnackBar（它会压住底部工具栏且跨页残留）。
  String? _toastText;
  Timer? _toastTimer;
  int _toastSeq = 0;

  @override
  void dispose() {
    _toastTimer?.cancel();
    super.dispose();
  }

  List<Filter> _custom = [];
  List<LutEntry> _luts = [];

  /// LUT 仓库占用 / 孤儿统计，进页面时算一次（要扫一遍照片 sidecar）。
  LutUsage _lutUsage = LutUsage.empty;
  bool _gcBusy = false;

  // —— 导入区 ——
  final List<PickedFile> _files = [];
  final Map<String, ParsedPreset> _parsed = {};
  final Map<String, String> _errors = {};
  final Map<String, String> _skipped = {};
  String? _activeName;
  bool _importedAny = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final presets = await PresetStore.instance.load();
    final luts = await LutStore.instance.list();
    final usage = await LutGc.usage();
    List<PickedFile> local = [];
    try {
      local = await FilesService.instance.scanLocalPresets();
    } catch (_) {}
    if (!mounted) return;
    setState(() {
      _custom = presets;
      _luts = luts;
      _lutUsage = usage;
      _files
        ..clear()
        ..addAll(local);
      if (_activeName == null && local.isNotEmpty) {
        _activeName = local.first.name;
      }
    });
    _parseAll();
  }

  void _parseAll() {
    for (final f in _files) {
      if (_parsed.containsKey(f.name) || _errors.containsKey(f.name)) continue;
      try {
        _parsed[f.name] = PresetImporter.parse(f);
      } catch (e) {
        _errors[f.name] = e.toString().replaceAll('FormatException: ', '');
      }
    }
    _markDuplicates();
  }

  /// 导入前先标出内容已存在的文件，避免用户重复点导入。
  ///
  /// 命中旧版本留下的「半成品」条目（名字是 Adobe Color、蒙版一个都没
  /// 解析出来、或色调曲线整组被丢掉）时不拦，改成提示「将修复」——
  /// 重新导入即可就地补全。
  Future<void> _markDuplicates() async {
    final pending =
        _parsed.entries.where((e) => !_skipped.containsKey(e.key)).toList();
    for (final entry in pending) {
      final existing = await PresetStore.instance.findDuplicate(
        fingerprint: entry.value.fingerprint,
        name: entry.value.name,
        adjustments: entry.value.doc.adjustments,
      );
      if (existing == null) continue;
      if (!mounted) return;
      final missing = entry.value.doc.masks.length - existing.masks.length;
      final renamed = existing.name.trim() != entry.value.name.trim();
      final lostCurves = existing.curves.isDefault &&
          !entry.value.doc.curves.isDefault;
      final fixes = <String>[
        if (renamed) '改名「${entry.value.name}」',
        if (missing > 0) '补回 $missing 个蒙版',
        if (lostCurves) '补回色调曲线',
      ];
      setState(() {
        _skipped[entry.key] =
            PresetImporter.needsRepair(existing, entry.value) && fixes.isNotEmpty
                ? '将修复：${fixes.join('，')}'
                : '已存在「${existing.name}」，不会重复导入';
      });
    }
  }

  Future<void> _pick() async {
    setState(() => _busy = true);
    try {
      final picked = await FilesService.instance.pick();
      if (picked == null) return;
      _files.removeWhere((f) => f.name == picked.name);
      _files.insert(0, picked);
      _parsed.remove(picked.name);
      _errors.remove(picked.name);
      _skipped.remove(picked.name);
      _parseAll();
      _activeName = picked.name;
    } catch (e) {
      _toast('选择文件失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _import({bool all = false}) async {
    final targets = all
        ? _files.where((f) => _parsed.containsKey(f.name)).toList()
        : _files.where((f) => f.name == _activeName).toList();
    if (targets.isEmpty) {
      _toast('没有可导入的预设');
      return;
    }
    setState(() => _busy = true);
    var ok = 0;
    var skipped = 0;
    var repaired = 0;
    for (final f in targets) {
      final parsed = _parsed[f.name];
      if (parsed == null) continue;
      try {
        final outcome = await PresetImporter.importPreset(parsed);
        if (outcome.repaired) {
          repaired++;
          _skipped[f.name] = '已修复「${outcome.filter.name}」';
        } else if (outcome.duplicate) {
          skipped++;
          _skipped[f.name] = '已存在「${outcome.filter.name}」，已跳过';
        } else {
          _skipped.remove(f.name);
          ok++;
        }
      } catch (e) {
        _errors[f.name] = '导入失败：$e';
      }
    }
    _importedAny = _importedAny || ok > 0 || repaired > 0;
    await _reload();
    if (mounted) setState(() => _busy = false);
    final parts = <String>[
      if (ok > 0) '导入 $ok 个',
      if (repaired > 0) '修复 $repaired 个',
      if (skipped > 0) '跳过 $skipped 个重复',
    ];
    _toast(parts.isEmpty ? '没有可导入的预设' : parts.join('，'));
  }

  Future<void> _export(Filter filter) async {
    try {
      final Uint8List bytes = await PresetImporter.exportFilter(filter);
      final saved = await FilesService.instance.save(
        PresetImporter.exportFileName(filter.name),
        bytes,
      );
      _toast(saved ? '已导出「${filter.name}」' : '已取消导出');
    } catch (e) {
      _toast('导出失败：$e');
    }
  }

  Future<void> _deletePreset(Filter f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: appTheme.surface,
        title: Text('删除预设',
            style: TextStyle(color: appTheme.text, fontSize: 15)),
        content: Text(
          '「${f.name}」会从预设库里移除。已经套用了它的照片保持现状，不会被改动。',
          style: TextStyle(color: appTheme.subtext, fontSize: 12.5, height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: appTheme.subtext)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('删除', style: TextStyle(color: appTheme.danger)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await PresetStore.instance.remove(f.id);
      await _reload();
      _toast('已删除「${f.name}」');
    } catch (e) {
      _toast('删除失败：$e');
    }
  }

  Future<void> _deleteLut(LutEntry entry, int used) async {
    if (used > 0) {
      _toast('还有 $used 个预设在用这个 LUT，先删掉它们');
      return;
    }
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: appTheme.surface,
        title: Text('删除 LUT',
            style: TextStyle(color: appTheme.text, fontSize: 15)),
        content: Text(
          '「${entry.name}」会从 LUT 库里移除，之后无法再套用。',
          style: TextStyle(color: appTheme.subtext, fontSize: 12.5, height: 1.6),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text('取消', style: TextStyle(color: appTheme.subtext)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text('删除', style: TextStyle(color: appTheme.danger)),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await LutStore.instance.remove(entry.id);
      await _reload();
      _toast('已删除「${entry.name}」');
    } catch (e) {
      _toast('删除失败：$e');
    }
  }

  void _toast(String text) {
    if (!mounted) return;
    _toastTimer?.cancel();
    setState(() {
      _toastText = text;
      _toastSeq++;
    });
    _toastTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _toastText = null);
    });
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final t = appTheme;
        return Scaffold(
          backgroundColor: t.bg,
          appBar: AppBar(
            backgroundColor: t.bg,
            leading: IconButton(
              icon: Icon(Icons.arrow_back_ios_new, size: 18, color: t.text),
              onPressed: () => Navigator.pop(context, _importedAny),
            ),
            title: Text('预设与 LUT', style: themedTitleStyle(t)),
          ),
          body: Stack(
            children: [
              themedSurface(
                theme: t,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                      child: Row(
                        children: [
                          LutIcon(size: 17, color: t.accent),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              '${_custom.length} 个自定义预设 · ${_luts.length} 个 LUT',
                              style: TextStyle(color: t.subtext, fontSize: 10.5),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                      child: ThemedSegmented(
                        labels: const ['我的预设', 'LUT 库', '导入文件'],
                        index: _tab,
                        onChanged: (i) => setState(() => _tab = i),
                      ),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                        child: switch (_tab) {
                          0 => _buildPresets(),
                          1 => _buildLuts(),
                          _ => _buildImport(),
                        },
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: InlineToastBar(text: _toastText, seq: _toastSeq),
              ),
            ],
          ),
        );
      },
    );
  }

  // ————————————————————————— 我的预设 —————————————————————————

  Widget _buildPresets() {
    final t = appTheme;
    if (_custom.isEmpty) {
      return _empty(
        icon: Icons.auto_awesome_outlined,
        text: '还没有自建预设。\n在编辑页调好效果后点「存为预设」，或到「导入文件」导入 .xmp / .cube。',
      );
    }
    return ListView.separated(
      itemCount: _custom.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        final f = _custom[i];
        final params = f.adjustments
            .toJson()
            .entries
            .where((e) => (e.value as num) != 0)
            .length;
        final kind = f.lutId != null
            ? '含 3D LUT'
            : params > 0
                ? '参数预设 · $params 项'
                : '预设';
        return Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          decoration: themedCardDecoration(t),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.highlightSoft,
                  borderRadius: BorderRadius.circular(t.radius > 8 ? 10 : 2),
                ),
                child: Icon(
                  f.lutId != null ? Icons.grid_on : Icons.tune,
                  size: 17,
                  color: t.accent,
                ),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(f.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: t.text,
                            fontSize: 13,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      '${f.group} · $kind${f.masks.isEmpty ? '' : ' · ${f.masks.length} 个蒙版'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: t.subtext, fontSize: 10),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '导出文件',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                icon: Icon(Icons.ios_share, size: 16, color: t.subtext),
                onPressed: _busy ? null : () => _export(f),
              ),
              IconButton(
                tooltip: '删除',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                icon: Icon(Icons.delete_outline, size: 17, color: t.faint),
                onPressed: _busy ? null : () => _deletePreset(f),
              ),
            ],
          ),
        );
      },
    );
  }

  // ————————————————————————— LUT 库 —————————————————————————

  Widget _buildLuts() {
    final t = appTheme;
    if (_luts.isEmpty) {
      return _empty(
        icon: Icons.grid_on,
        text: '还没有导入过 3D LUT。\n.cube 文件可以在「导入文件」里选，导入后会作为独立预设出现在编辑页。',
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _lutUsageCard(t),
        const SizedBox(height: 8),
        Expanded(child: _buildLutList(t)),
      ],
    );
  }

  /// 仓库占用 + 孤儿清理入口。
  ///
  /// 「孤儿」不是「没被预设用」那么简单——照片的编辑记录（含历史与命名
  /// 版本）里也可能指着某个 LUT，所以真正的判定在 [LutGc] 里跨三处查。
  Widget _lutUsageCard(AppTheme t) {
    final u = _lutUsage;
    final over = u.overLimit;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 8),
      decoration: themedCardDecoration(t),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                '仓库占用 ${formatBytes(u.bytes)} / ${formatBytes(u.maxBytes)}',
                style: TextStyle(
                  color: over ? t.danger : t.text,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const Spacer(),
              Text('${u.count} 个 LUT',
                  style: TextStyle(color: t.subtext, fontSize: 10)),
            ],
          ),
          const SizedBox(height: 7),
          ClipRRect(
            borderRadius: BorderRadius.circular(t.hardEdges ? 0 : 3),
            child: LinearProgressIndicator(
              value: u.fraction,
              minHeight: 4,
              backgroundColor: t.line,
              valueColor: AlwaysStoppedAnimation(over ? t.danger : t.accent),
            ),
          ),
          const SizedBox(height: 6),
          if (u.hasOrphans)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                style: TextButton.styleFrom(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  minimumSize: const Size(0, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                onPressed: _gcBusy ? null : _cleanOrphans,
                icon: Icon(Icons.cleaning_services_outlined,
                    size: 14, color: t.accent),
                label: Text(
                  '清理 ${u.orphanCount} 个未引用 LUT（释放 ${formatBytes(u.orphanBytes)}）',
                  style: TextStyle(color: t.accent, fontSize: 11),
                ),
              ),
            )
          else
            Text('没有可清理的孤儿 LUT',
                style: TextStyle(color: t.faint, fontSize: 10)),
          if (over)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text('已超过上限，建议先清理未引用的 LUT',
                  style: TextStyle(color: t.danger, fontSize: 10)),
            ),
        ],
      ),
    );
  }

  Future<void> _cleanOrphans() async {
    setState(() => _gcBusy = true);
    final report = await LutGc.cleanOrphans();
    await _reload();
    if (!mounted) return;
    setState(() => _gcBusy = false);
    _toast(report.removed == 0
        ? '没有可清理的 LUT'
        : '已清理 ${report.removed} 个 LUT，释放 ${formatBytes(report.freedBytes)}');
  }

  Widget _buildLutList(AppTheme t) {
    return ListView.separated(
      itemCount: _luts.length + 1,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) {
        if (i == _luts.length) {
          return Padding(
            padding: const EdgeInsets.only(top: 4, left: 2),
            child: Text(
              'LUT 是颜色查找表，套用后可用「预设强度」调浓淡。被预设引用的 LUT 不能删除。',
              style: TextStyle(color: t.faint, fontSize: 9.5, height: 1.6),
            ),
          );
        }
        final entry = _luts[i];
        final used = _custom.where((f) => f.lutId == entry.id).length;
        return Container(
          padding: const EdgeInsets.fromLTRB(12, 10, 6, 10),
          decoration: themedCardDecoration(t),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: t.highlightSoft,
                  borderRadius: BorderRadius.circular(t.radius > 8 ? 10 : 2),
                ),
                child: LutIcon(size: 16, color: t.accent),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: t.text,
                            fontSize: 13,
                            fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(
                      '${entry.data.size}³ 网格 · ${used > 0 ? '被 $used 个预设使用' : '未被引用'}',
                      style: TextStyle(color: t.subtext, fontSize: 10),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: used > 0 ? '仍有预设引用，不能删除' : '删除',
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                icon: Icon(
                  Icons.delete_outline,
                  size: 17,
                  color: used > 0 ? t.faint.withValues(alpha: 0.4) : t.faint,
                ),
                onPressed:
                    _busy || used > 0 ? null : () => _deleteLut(entry, used),
              ),
            ],
          ),
        );
      },
    );
  }

  // ————————————————————————— 导入文件 —————————————————————————

  Widget _buildImport() {
    final t = appTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: t.line),
                  foregroundColor: t.text,
                  minimumSize: const Size(0, 38),
                ),
                onPressed: _busy ? null : _pick,
                icon: const Icon(Icons.file_open_outlined, size: 16),
                label: const Text('从文件选择', style: TextStyle(fontSize: 12)),
              ),
            ),
            const SizedBox(width: 8),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                side: BorderSide(color: t.line),
                minimumSize: const Size(0, 38),
              ),
              onPressed: _busy ? null : _reload,
              child: Text('刷新', style: TextStyle(color: t.text, fontSize: 12)),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '支持 .camimg / .xmp / .cube，也可把文件放进接收目录的 presets 子目录',
          style: TextStyle(color: t.faint, fontSize: 9.5),
        ),
        const SizedBox(height: 10),
        Expanded(
          child: _files.isEmpty
              ? _empty(
                  icon: Icons.folder_open_outlined,
                  text: '点「从文件选择」导入，或把预设文件放到 presets 目录后点「刷新」。',
                )
              : ListView.separated(
                  itemCount: _files.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (_, i) => _fileTile(_files[i]),
                ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: t.line),
                  minimumSize: const Size(0, 42),
                ),
                onPressed: _busy ? null : () => _import(all: true),
                child: Text('全部导入',
                    style: TextStyle(color: t.text, fontSize: 12.5)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: t.accentBlock,
                  // accentBlock 是「不随明度翻转的品牌色块」，它的反色要
                  // 按它自己算——编辑部网格是黑字压柠檬绿，用 onAccent
                  // 会得到白字压柠檬绿（对比度 1.02）。
                  foregroundColor: t.onAccentBlock,
                  minimumSize: const Size(0, 42),
                  shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(t.hardEdges ? 2 : 10)),
                ),
                onPressed: _busy ? null : () => _import(),
                child: _busy
                    ? SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: t.onAccentBlock))
                    : const Text('导入选中',
                        style: TextStyle(
                            fontSize: 12.5, fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _fileTile(PickedFile file) {
    final t = appTheme;
    final parsed = _parsed[file.name];
    final error = _errors[file.name];
    final skipped = _skipped[file.name];
    final active = _activeName == file.name;
    // 选中态是**实心色块**（浅底主题）或淡底（深底主题），两种底上主题的
    // 常规墨色都不成立：这里五处文字必须全走 selectedInk，只换标题等于
    // 「标题反色了、其余四行还留在原来的灰紫上」——就是用户截到的那张。
    final ink = t.selectedInk;
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => setState(() => _activeName = file.name),
      child: Container(
        padding: const EdgeInsets.all(11),
        decoration: BoxDecoration(
          color: active ? t.selectedFill : t.surface,
          borderRadius: BorderRadius.circular(t.radius > 8 ? 10 : 2),
          border: Border.all(
              color: active ? t.selectedColors.border : t.line),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  parsed?.format == PresetFormat.cube
                      ? Icons.grid_on
                      : Icons.tune,
                  size: 15,
                  color: error != null
                      ? (active ? ink.danger : t.danger)
                      : skipped != null
                          ? (active ? ink.star : t.star)
                          : (active ? ink.accent : t.subtext),
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    file.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: active ? ink.text : t.text,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Text('${(file.bytes.length / 1024).toStringAsFixed(0)}KB',
                    style: TextStyle(
                        color: active ? ink.faint : t.subtext, fontSize: 10)),
              ],
            ),
            const SizedBox(height: 6),
            if (error != null)
              Text(error,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: active ? ink.danger : t.danger, fontSize: 10.5))
            else if (parsed != null) ...[
              Row(
                children: [
                  Text(parsed.formatLabel,
                      style: TextStyle(
                          color: active ? ink.accent : t.accent,
                          fontSize: 10.5)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      parsed.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: active ? ink.text : t.text, fontSize: 10.5),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 3),
              if (skipped != null)
                Text(skipped,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: active ? ink.star : t.star, fontSize: 10))
              else
                Text(parsed.notes.join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: active ? ink.subtext : t.subtext, fontSize: 10)),
            ],
          ],
        ),
      ),
    );
  }

  Widget _empty({required IconData icon, required String text}) {
    final t = appTheme;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 30, color: t.faint),
            const SizedBox(height: 10),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: t.subtext, fontSize: 11.5, height: 1.7),
            ),
          ],
        ),
      ),
    );
  }
}
