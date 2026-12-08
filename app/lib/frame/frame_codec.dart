import 'dart:convert';
import 'dart:typed_data';

import 'frame_template.dart';

/// `.camframe` 模板文件。
///
/// 外面套一层薄包装的理由：① 能校验「这确实是相框模板」，不会把随便一个
/// json 当成模板导进来；② 以后加导出人、导出时间这类元信息不用动模板结构；
/// ③ 裸模板（直接 `{id,name,canvas,layers}`）也认，方便手写和贴聊天记录。
class FrameCodec {
  const FrameCodec._();

  static const String magic = 'camimg.frame';
  static const int formatVersion = 1;
  static const String extension = '.camframe';

  static String encode(FrameTemplate template, {String? author}) {
    final json = <String, dynamic>{
      'format': magic,
      'version': formatVersion,
      'exportedAt': DateTime.now().toIso8601String(),
      if (author != null && author.trim().isNotEmpty) 'author': author.trim(),
      'template': template.toJson(),
    };
    return const JsonEncoder.withIndent('  ').convert(json);
  }

  static Uint8List encodeBytes(FrameTemplate template, {String? author}) =>
      Uint8List.fromList(utf8.encode(encode(template, author: author)));

  /// 解析。格式不认识就抛 [FormatException]——静默成功会让用户以为导入了，
  /// 列表里却什么都没有，然后反复重试。
  static FrameTemplate decode(String raw) {
    dynamic json;
    try {
      json = jsonDecode(raw);
    } on FormatException {
      throw const FormatException('不是有效的 JSON');
    }
    if (json is! Map) {
      throw const FormatException('文件内容不是对象');
    }
    final format = json['format'];
    if (format != null && format != magic) {
      throw FormatException('不是相框模板文件（format = $format）');
    }
    final body = json['template'] ?? json;
    if (body is! Map) {
      throw const FormatException('缺少 template 字段');
    }
    final template = FrameTemplate.fromJson(body);
    // 空壳模板（既无留白也无图层）导进来只会让列表里多一个点不开的格子。
    if (template.layers.isEmpty && template.canvas.isZero) {
      throw const FormatException('模板里既没有留白也没有图层');
    }
    return template;
  }

  static FrameTemplate decodeBytes(Uint8List bytes) =>
      decode(utf8.decode(bytes, allowMalformed: true));

  /// 文件名：去掉路径分隔符与系统保留字符，空的回落「模板」。
  static String fileNameFor(String name) {
    var s = name.trim().replaceAll(RegExp(r'[\\/:*?"<>|\n\r\t]'), '_');
    if (s.isEmpty) s = '模板';
    if (s.runes.length > 48) {
      s = String.fromCharCodes(s.runes.take(48));
    }
    return s.toLowerCase().endsWith(extension) ? s : '$s$extension';
  }
}
