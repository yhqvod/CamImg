import 'dart:convert';
import 'dart:io';

import 'sftp_service.dart';

/// 导出时填过的作者 / 版权信息（`files/export_meta.json`）。
///
/// 这两项不跟照片走，是「我这个人」的属性：一次填好，之后每次导出都带上，
/// 不用重复输入。存在应用私有目录里，和 albums.json / user_presets.json 同级。
class ExportMeta {
  final String author;
  final String copyright;

  const ExportMeta({this.author = '', this.copyright = ''});

  static const empty = ExportMeta();

  bool get isEmpty => author.trim().isEmpty && copyright.trim().isEmpty;

  ExportMeta copyWith({String? author, String? copyright}) => ExportMeta(
        author: author ?? this.author,
        copyright: copyright ?? this.copyright,
      );

  Map<String, dynamic> toJson() => {
        'author': author,
        'copyright': copyright,
      };

  factory ExportMeta.fromJson(dynamic json) {
    if (json is! Map) return empty;
    return ExportMeta(
      author: (json['author'] as String?) ?? '',
      copyright: (json['copyright'] as String?) ?? '',
    );
  }
}

/// 作者 / 版权的持久化。
class ExportMetaStore {
  ExportMetaStore._();
  static final instance = ExportMetaStore._();

  ExportMeta? _cache;

  Future<String> _filePath() async {
    final dir = await SftpService().getIncomingDir();
    if (dir == null) throw StateError('无法获取应用目录');
    return '${Directory(dir).parent.path}/export_meta.json';
  }

  Future<ExportMeta> load() async {
    final cached = _cache;
    if (cached != null) return cached;
    try {
      final file = File(await _filePath());
      if (!await file.exists()) return _cache = ExportMeta.empty;
      return _cache = ExportMeta.fromJson(jsonDecode(await file.readAsString()));
    } catch (_) {
      return _cache = ExportMeta.empty;
    }
  }

  Future<void> save(ExportMeta meta) async {
    _cache = meta;
    try {
      final file = File(await _filePath());
      await file.writeAsString(jsonEncode(meta.toJson()));
    } catch (_) {
      // 存不下不影响这次导出，走内存缓存即可。
    }
  }
}
