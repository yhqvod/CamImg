import 'dart:convert';
import 'dart:io';

import '../services/sftp_service.dart';

/// 主题 + 外观模式 + 震动反馈的偏好。字段用枚举名，避免和主题定义层循环依赖。
class ThemePrefs {
  const ThemePrefs({this.theme, this.appearance, this.haptics});

  final String? theme;
  final String? appearance;

  /// 调整参数时是否震动。null = 没存过（按默认开启）。
  final bool? haptics;

  Map<String, dynamic> toJson() => <String, dynamic>{
        if (theme != null) 'theme': theme,
        if (appearance != null) 'appearance': appearance,
        if (haptics != null) 'haptics': haptics,
      };

  static ThemePrefs? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final theme = raw['theme'];
    final appearance = raw['appearance'];
    final haptics = raw['haptics'];
    if (theme is! String && appearance is! String && haptics is! bool) {
      return null;
    }
    return ThemePrefs(
      theme: theme is String ? theme : null,
      appearance: appearance is String ? appearance : null,
      haptics: haptics is bool ? haptics : null,
    );
  }
}

/// 偏好持久化抽象。
abstract class ThemePersistence {
  Future<ThemePrefs?> load();

  Future<void> save(ThemePrefs prefs);
}

/// 和 albums.json / user_presets.json 放在同一个应用目录。
class FileThemeStore implements ThemePersistence {
  static const fileName = 'ui_theme.json';

  Future<String> _filePath() async {
    final dir = await SftpService().getIncomingDir();
    if (dir == null) throw StateError('无法获取应用目录');
    return '${Directory(dir).parent.path}/$fileName';
  }

  @override
  Future<ThemePrefs?> load() async {
    try {
      final file = File(await _filePath());
      if (!await file.exists()) return null;
      return ThemePrefs.fromJson(jsonDecode(await file.readAsString()));
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(ThemePrefs prefs) async {
    try {
      final file = File(await _filePath());
      await file.writeAsString(jsonEncode(prefs.toJson()));
    } catch (_) {
      // 写不进去不影响本次会话：切换在内存里已经生效。
    }
  }
}

/// 测试用的内存实现。
class MemoryThemeStore implements ThemePersistence {
  ThemePrefs? value;
  int writes = 0;

  @override
  Future<ThemePrefs?> load() async => value;

  @override
  Future<void> save(ThemePrefs prefs) async {
    value = prefs;
    writes++;
  }
}
