import 'package:camimg/theme/app_theme.dart';
import 'package:flutter/material.dart';

import '../adjust/edit_doc.dart';
import '../models/photo.dart';
import '../raw/exif_reader.dart';

Color get _kPanel => appTheme.surface;
Color get _kText => appTheme.text;
Color get _kSub => appTheme.subtext;
Color get _kAccent => appTheme.accent;
String _sizeLabel(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
}

String _timeLabel(DateTime t) =>
    '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')} '
    '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

/// 「信息」面板：文件信息 + 拍摄参数 + 非破坏性编辑记录。
Future<void> showInfoSheet(
  BuildContext context, {
  required Photo photo,
  required PhotoRecord record,
  required ExifData exif,
  required int pixelWidth,
  required int pixelHeight,
}) {
  final fileFields = <String, String>{
    '文件名': photo.fileName,
    // 以前这里硬编码「Sony ARW」，装了佳能/尼康的 RAW 会显示错的品牌名。
    '格式': photo.isRaw ? '${_rawFormatName(photo.path)}（RAW）' : photo.formatLabel,
    '文件大小': _sizeLabel(photo.size),
    '接收时间': _timeLabel(photo.modified),
    '解码尺寸': '$pixelWidth × $pixelHeight',
    // RAW 目前解的是相机内嵌的 JPEG 预览（8 位），不是线性传感器数据。
    // 写在界面上，用户就不会困惑「为什么尺寸比标称像素小」。
    if (photo.isRaw) '解码来源': '相机内嵌 JPEG 预览（8 位）',
    '存储路径': photo.path,
  };

  final editFields = <String, String>{
    '调整项': '${record.doc.adjustments.changedLabels().length} 项',
    '当前预设': record.doc.filterId == 'none' ? '无' : record.doc.filterId,
    '预设强度': '${record.doc.strength.round()}%',
    '曲线': record.doc.curves.isDefault ? '线性' : '已自定义',
    '裁剪': record.doc.crop.isIdentity ? '未裁剪' : record.doc.crop.ratioLabel,
    '历史步骤': '${record.history.length} 步',
    '命名版本': '${record.versions.length} 个',
    '星级': record.rating == 0 ? '无' : List.filled(record.rating, '★').join(),
  };

  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: _kPanel,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(16)),
    ),
    builder: (_) => DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.72,
      maxChildSize: 0.9,
      builder: (context, controller) => ListView(
        controller: controller,
        padding: const EdgeInsets.fromLTRB(18, 10, 18, 26),
        children: [
          Center(
            child: Container(
              width: 34,
              height: 4,
              decoration: BoxDecoration(
                color: appTheme.line,
                borderRadius: BorderRadius.circular(appTheme.hardEdges ? 0 : 2),
              ),
            ),
          ),
          SizedBox(height: 14),
          Text('照片信息',
              style: TextStyle(
                  color: _kText, fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 16),
          _section('拍摄参数', exif.fields),
          _section('文件', fileFields),
          _section('编辑记录', editFields),
          if (record.versions.isNotEmpty)
            _section(
              '版本',
              {
                for (final v in record.versions) v.name: _timeLabel(v.time),
              },
            ),
        ],
      ),
    ),
  );
}

Widget _section(String title, Map<String, String> fields) {
  if (fields.isEmpty) return const SizedBox();
  return Padding(
    padding: const EdgeInsets.only(bottom: 13),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: TextStyle(
                color: _kAccent,
                fontSize: 12,
                fontWeight: FontWeight.w600)),
        const SizedBox(height: 6),
        Container(
          decoration: BoxDecoration(
            // 原来用 bar 当卡片底色——编辑部网格的 bar 是纯黑 #111，
            // 而 text 也是 #111，于是浅色主题下整列数值是黑底黑字，全看不见。
            // chip 是「承载内容的浅色块」，配 text 在任何主题下都有对比。
            color: appTheme.chip,
            borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 9),
            border: Border.all(color: appTheme.line, width: 0.8),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 3),
          child: Column(
            children: fields.entries
                .map(
                  (e) => Padding(
                    // 原来是上下各 8（一行 32 高），整张卡片显得松散。
                    // 收到 5 之后行距紧凑、但仍留出手指的呼吸感，
                    // 一屏能多看到三四行。
                    padding: const EdgeInsets.symmetric(vertical: 5),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 82,
                          child: Text(e.key,
                              style: TextStyle(
                                  color: _kSub,
                                  fontSize: 11.5,
                                  height: 1.35)),
                        ),
                        Expanded(
                          child: Text(e.value,
                              style: TextStyle(
                                  color: _kText,
                                  fontSize: 11.5,
                                  height: 1.35)),
                        ),
                      ],
                    ),
                  ),
                )
                .toList(),
          ),
        ),
      ],
    ),
  );
}

/// RAW 扩展名 → 品牌格式名。认不出就退回大写扩展名。
String _rawFormatName(String path) {
  final dot = path.lastIndexOf('.');
  final ext = dot < 0 ? '' : path.substring(dot).toLowerCase();
  return switch (ext) {
    '.arw' => 'Sony ARW',
    '.cr2' => 'Canon CR2',
    '.cr3' => 'Canon CR3',
    '.nef' => 'Nikon NEF',
    '.dng' => 'DNG',
    '.raf' => 'Fujifilm RAF',
    '.orf' => 'Olympus ORF',
    '.rw2' => 'Panasonic RW2',
    _ => ext.isEmpty ? 'RAW' : ext.substring(1).toUpperCase(),
  };
}
