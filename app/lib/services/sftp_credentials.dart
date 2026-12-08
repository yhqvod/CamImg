import 'dart:convert';
import 'dart:io';

import 'sftp_service.dart';

/// SFTP 登录账号。相机端要照着填，所以默认值取「好输入 + 能满足校验」。
class SftpCredentials {
  const SftpCredentials({required this.username, required this.password});

  final String username;
  final String password;

  /// 首次使用的默认账号：用户名好记，密码满足「至少 8 位、字母 + 数字」。
  static const defaults =
      SftpCredentials(username: 'camimg', password: 'camimg123');

  SftpCredentials copyWith({String? username, String? password}) =>
      SftpCredentials(
        username: username ?? this.username,
        password: password ?? this.password,
      );

  Map<String, dynamic> toJson() => {
        'username': username,
        'password': password,
      };

  static SftpCredentials? fromJson(dynamic raw) {
    if (raw is! Map) return null;
    final u = raw['username'];
    final p = raw['password'];
    if (u is! String || p is! String) return null;
    return SftpCredentials(username: u, password: p);
  }

  @override
  bool operator ==(Object other) =>
      other is SftpCredentials &&
      other.username == username &&
      other.password == password;

  @override
  int get hashCode => Object.hash(username, password);
}

/// 账号规则。
///
/// 这些限制不是为了刁难用户，而是**相机端的 FTP 客户端只认这套字符**：
/// 用户名里的空格 / 中文 / 特殊符号很多机型会直接截断或转义，密码里的
/// 空格在部分机型上无法输入。校验放在 App 侧，比让用户在相机上试错强。
class SftpCredentialRules {
  static const int usernameMin = 3;
  static const int usernameMax = 20;
  static const int passwordMin = 8;
  static const int passwordMax = 64;

  /// 字母开头，其余只允许字母、数字、点、下划线、连字符。
  static final RegExp _usernamePattern =
      RegExp(r'^[A-Za-z][A-Za-z0-9._-]*$');

  /// 合法返回 null，否则返回给用户看的中文原因。
  static String? validateUsername(String raw) {
    final v = raw.trim();
    if (v.isEmpty) return '请输入用户名';
    if (v.length < usernameMin) return '用户名至少 $usernameMin 位';
    if (v.length > usernameMax) return '用户名最多 $usernameMax 位';
    if (!_usernamePattern.hasMatch(v)) {
      return '字母开头，只能包含字母、数字、点、下划线、连字符';
    }
    return null;
  }

  /// [username] 用于「密码不能和用户名相同」这一条。
  static String? validatePassword(String raw, {String? username}) {
    if (raw.isEmpty) return '请输入密码';
    if (raw.length < passwordMin) return '密码至少 $passwordMin 位';
    if (raw.length > passwordMax) return '密码最多 $passwordMax 位';
    if (raw.contains(RegExp(r'\s'))) return '密码不能包含空格';
    final hasLetter = raw.contains(RegExp(r'[A-Za-z]'));
    final hasDigit = raw.contains(RegExp(r'[0-9]'));
    if (!hasLetter || !hasDigit) return '密码需同时包含字母和数字';
    final u = username?.trim();
    if (u != null && u.isNotEmpty && u.toLowerCase() == raw.toLowerCase()) {
      return '密码不能和用户名相同';
    }
    return null;
  }

  /// 两项都合法才算通过。
  static bool isValid(SftpCredentials c) =>
      validateUsername(c.username) == null &&
      validatePassword(c.password, username: c.username) == null;
}

/// 账号持久化抽象（与主题存储同一套模式，方便单测注入内存实现）。
abstract class SftpCredentialPersistence {
  Future<SftpCredentials?> load();

  Future<void> save(SftpCredentials credentials);
}

/// 与 albums.json / user_presets.json 放在同一个应用目录。
class FileSftpCredentialStore implements SftpCredentialPersistence {
  static const fileName = 'sftp_credentials.json';

  Future<String> _filePath() async {
    final dir = await SftpService().getIncomingDir();
    if (dir == null) throw StateError('无法获取应用目录');
    return '${Directory(dir).parent.path}/$fileName';
  }

  @override
  Future<SftpCredentials?> load() async {
    try {
      final file = File(await _filePath());
      if (!await file.exists()) return null;
      final parsed =
          SftpCredentials.fromJson(jsonDecode(await file.readAsString()));
      // 存档里的旧账号可能不符合新规则（比如早期默认的 camimg/camimg），
      // 这种情况当作没有存过，让界面回到默认值，避免「一启动就报错」。
      if (parsed == null || !SftpCredentialRules.isValid(parsed)) return null;
      return parsed;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(SftpCredentials credentials) async {
    try {
      final file = File(await _filePath());
      await file.writeAsString(jsonEncode(credentials.toJson()));
    } catch (_) {
      // 写不进去不影响本次启动：本次会话已经用上了。
    }
  }
}

/// 测试用的内存实现。
class MemorySftpCredentialStore implements SftpCredentialPersistence {
  SftpCredentials? value;
  int writes = 0;

  MemorySftpCredentialStore([this.value]);

  @override
  Future<SftpCredentials?> load() async => value;

  @override
  Future<void> save(SftpCredentials credentials) async {
    value = credentials;
    writes++;
  }
}
