import 'package:camimg/theme/app_theme.dart';
import 'package:flutter/material.dart';

import '../frame/frame_store.dart';
import '../models/export_options.dart';
import '../models/photo.dart';
import '../services/export_meta_store.dart';
import 'export_form.dart';

export '../models/export_options.dart';

Color get _kPanel => appTheme.surface;
Color get _kText => appTheme.text;
Color get _kSub => appTheme.subtext;

/// 「导出到相册」底部面板。
///
/// 改版思路：先让人一眼知道**会得到什么**（顶部一行摘要），再用三个用途卡
/// 把最常用的组合一键设好；格式 / 质量 / 色域 / 署名这些收进「高级选项」，
/// 想调再展开——而不是像以前那样十几项平铺，读都读不完。
Future<ExportOptions?> showExportSheet(
  BuildContext context, {
  required ExportOptions initial,
  required String fileName,
  Photo? photo,
}) {
  return showModalBottomSheet<ExportOptions>(
    context: context,
    backgroundColor: _kPanel,
    isScrollControlled: true,
    useSafeArea: true,
    clipBehavior: Clip.antiAlias,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) =>
        _ExportSheet(initial: initial, fileName: fileName, photo: photo),
  );
}

class _ExportSheet extends StatefulWidget {
  const _ExportSheet({
    required this.initial,
    required this.fileName,
    this.photo,
  });

  final ExportOptions initial;
  final String fileName;
  final Photo? photo;

  @override
  State<_ExportSheet> createState() => _ExportSheetState();
}

class _ExportSheetState extends State<_ExportSheet> {
  late ExportOptions _options;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _options = widget.initial;
    _hydrate();
  }

  Future<void> _hydrate() async {
    final next = await hydrateExportOptions(widget.initial);
    if (mounted) setState(() => _options = next);
  }

  Future<void> _submit() async {
    if (_busy) return;
    setState(() => _busy = true);
    // 相框选择与署名是全局偏好：下次导出不用重来一遍。
    final store = FrameStore.instance;
    final prefs = await store.load();
    await store.save(prefs.copyWith(
      enabled: _options.frameEnabled,
      templateId: _options.frameTemplateId,
      adjust: _options.frameAdjust,
      custom: _options.frameCustom,
    ));
    await ExportMetaStore.instance.save(
      ExportMeta(author: _options.author, copyright: _options.copyright),
    );
    if (mounted) Navigator.pop(context, _options);
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final keyboard = mq.viewInsets.bottom;
    // 键盘弹起时面板整体在键盘之上，底栏不用再留手势条高度。
    final safeBottom = keyboard > 0 ? 0.0 : mq.padding.bottom;
    return Padding(
      // 让出键盘：Padding 同时把可用高度扣掉这一截，内层不会溢出到屏幕外。
      padding: EdgeInsets.only(bottom: keyboard),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 9),
            width: 34,
            height: 4,
            decoration: BoxDecoration(
              color: appTheme.line,
              borderRadius: BorderRadius.circular(appTheme.hardEdges ? 0 : 2),
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(18, 10, 18, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text(
                        '导出到相册',
                        style: TextStyle(
                          color: _kText,
                          fontSize: 15.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          widget.fileName,
                          textAlign: TextAlign.right,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: _kSub, fontSize: 11),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  // 一行讲清结果：格式 · 长边 · 体积。不用读下面任何设置。
                  Text(
                    exportSummary(_options),
                    style: TextStyle(fontSize: 11, color: appTheme.accent),
                  ),
                  const SizedBox(height: 14),
                  ExportForm(
                    value: _options,
                    photos: widget.photo == null ? const [] : [widget.photo!],
                    onChanged: (v) => setState(() => _options = v),
                  ),
                ],
              ),
            ),
          ),
          _footer(safeBottom),
        ],
      ),
    );
  }

  Widget _footer(double safeBottom) {
    return Container(
      decoration: BoxDecoration(
        color: _kPanel,
        border: Border(top: BorderSide(color: appTheme.line, width: 0.7)),
      ),
      padding: EdgeInsets.fromLTRB(18, 10, 18, 10 + safeBottom),
      child: SizedBox(
        width: double.infinity,
        child: FilledButton(
          style: FilledButton.styleFrom(
            minimumSize: Size.fromHeight(46),
            backgroundColor: appTheme.accent,
            foregroundColor: appTheme.onAccent,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 10),
            ),
          ),
          onPressed: _busy ? null : _submit,
          child: Text(
            _busy ? '正在导出…' : '导出到相册',
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
          ),
        ),
      ),
    );
  }
}
