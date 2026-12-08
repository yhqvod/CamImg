import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_widgets.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../services/receive_baseline.dart';
import '../services/sftp_credentials.dart';
import '../services/sftp_service.dart';

Color get _kLine => appTheme.line;
Color get _kText => appTheme.text;
Color get _kSub => appTheme.subtext;
Color get _kAccent => appTheme.accent;
/// 接收页：SFTP 服务器控制 + 相机连接信息。
class ReceivePage extends StatefulWidget {
  const ReceivePage({super.key});

  @override
  State<ReceivePage> createState() => _ReceivePageState();
}

class _ReceivePageState extends State<ReceivePage> {
  final SftpService _sftp = SftpService();

  /// 账号持久化：与主题、预设放在同一个应用目录。
  final SftpCredentialPersistence _credStore = FileSftpCredentialStore();

  final TextEditingController _userCtrl =
      TextEditingController(text: SftpCredentials.defaults.username);
  final TextEditingController _passCtrl =
      TextEditingController(text: SftpCredentials.defaults.password);

  bool _running = false;
  String? _ip;
  int? _port;
  String? _username;
  String? _password;
  String? _error;
  String? _userErr;
  String? _passErr;
  bool _obscurePassword = true;

  /// 账号是低频操作：默认收起成一行，点「修改」才展开输入框。
  bool _accountExpanded = false;

  /// 接收进度：本次启动后新增的照片数 / 字节数，以及最近一张的文件名。
  int _newCount = 0;
  int _newBytes = 0;
  String? _lastFile;
  int _totalCount = 0;
  Timer? _pollTimer;
  String? _incomingDir;
  Set<String> _baseline = <String>{};
  bool _haveBaseline = false;

  /// 基线跨页面实例保存（进程级）。
  ///
  /// 页面被销毁重建很常见（切走再回来、主题切换重建），基线跟着 State 走
  /// 就会丢——丢了之后目录里的历史照片会被整片算成「本次新增」。冷启动时
  /// 这里是 null，于是重拍一次，等于「每次打开 App 都从 0 开始数」，这正是
  /// 用户要的语义：接收张数只对「这一次启动」有意义。
  static Set<String>? _baselineCache;
  static String? _baselineDir;

  @override
  void initState() {
    super.initState();
    _restore();
    _loadCredentials();
  }

  @override
  void dispose() {
    _stopPolling();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  /// 读上次保存的账号；没有或不合规则就用默认值（输入框已预填默认）。
  Future<void> _loadCredentials() async {
    final saved = await _credStore.load();
    if (!mounted || saved == null) return;
    setState(() {
      _userCtrl.text = saved.username;
      _passCtrl.text = saved.password;
    });
  }

  /// 输入时即时校验：用户改到合法就立刻消掉红字，不用等点启动。
  void _revalidate() {
    final user = _userCtrl.text.trim();
    setState(() {
      _userErr = SftpCredentialRules.validateUsername(user);
      _passErr = SftpCredentialRules.validatePassword(
        _passCtrl.text,
        username: user,
      );
    });
  }

  static const _photoExts = {
    '.jpg', '.jpeg', '.png', '.tif', '.tiff', //
    '.arw', '.dng', '.cr2', '.cr3', '.nef', '.raf', '.orf', '.rw2',
  };

  /// 开始/恢复进度轮询。每次启动时把现有文件拍个快照当基线，
  /// 之后只统计新增——这样「本次已收到 N 张」不会把历史照片算进来。
  Future<void> _startPolling({required bool resetBaseline}) async {
    _pollTimer?.cancel();
    _incomingDir ??= await _sftp.getIncomingDir();
    final dir = _incomingDir;
    if (dir == null) return;
    final reset = shouldResetReceiveBaseline(
      reset: resetBaseline,
      cache: _baselineCache,
      cacheDir: _baselineDir,
      dir: dir,
    );
    if (reset) {
      _baseline = await _snapshot();
      _baselineCache = _baseline;
      _baselineDir = dir;
    } else {
      _baseline = _baselineCache ?? <String>{};
    }
    _haveBaseline = true;
    if (!mounted) return;
    await _scan();
    _pollTimer =
        Timer.periodic(const Duration(milliseconds: 1500), (_) => _scan());
  }

  void _stopPolling() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  Future<Set<String>> _snapshot() async {
    final dir = _incomingDir;
    if (dir == null) return <String>{};
    try {
      final entries = await Directory(dir)
          .list(recursive: true, followLinks: false)
          .toList();
      return entries.whereType<File>().map((f) => f.path).toSet();
    } catch (_) {
      return <String>{};
    }
  }

  /// 扫一遍接收目录：总张数、本次新增张数 / 字节数、最近一张。
  Future<void> _scan() async {
    final dir = _incomingDir;
    if (dir == null || !mounted) return;
    var total = 0;
    var added = 0;
    var bytes = 0;
    String? last;
    DateTime? lastAt;
    try {
      await for (final e
          in Directory(dir).list(recursive: true, followLinks: false)) {
        if (e is! File) continue;
        final segments = e.uri.pathSegments;
        final name = segments.isEmpty ? '' : segments.last;
        if (name.isEmpty || name.startsWith('.')) continue;
        final dot = name.lastIndexOf('.');
        if (dot < 0) continue;
        if (!_photoExts.contains(name.substring(dot).toLowerCase())) continue;
        total++;
        if (_baseline.contains(e.path)) continue;
        added++;
        try {
          final st = await e.stat();
          bytes += st.size;
          if (lastAt == null || st.modified.isAfter(lastAt)) {
            lastAt = st.modified;
            last = name;
          }
        } catch (_) {
          // 正被写入的文件可能 stat 不到，下一轮再说。
        }
      }
    } catch (_) {
      return;
    }
    if (!mounted) return;
    setState(() {
      _totalCount = total;
      _newCount = added;
      _newBytes = bytes;
      if (last != null) _lastFile = last;
    });
  }

  static String _fmtBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
    if (bytes < 1024 * 1024 * 1024) {
      return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
    }
    return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
  }

  /// 服务可能还在前台跑（离开页面不会停），进来先恢复状态与连接信息。
  Future<void> _restore() async {
    try {
      final info = await _sftp.status();
      if (!mounted || info['running'] != true) return;
      final ip = info['ip'] as String?;
      setState(() {
        _running = true;
        _ip = (ip == null || ip.isEmpty) ? null : ip;
        _port = info['port'] as int?;
        _username = info['username'] as String?;
        _password = info['password'] as String?;
      });
      // 服务还在跑（离开页面再回来）：接着上次数，不重置基线。
      // 若进程是刚起来的（内存里没有基线），`_startPolling` 会自己重拍——
      // 否则目录里的历史照片会被整片算成「本次已接收」（v1.3.36 的 bug：
      // 冷启动后一进接收页就显示 300 多张）。
      _startPolling(resetBaseline: false);
    } catch (_) {
      // 查不到就保持「已关闭」，让用户手动启动。
    }
  }

  Future<void> _start() async {
    final username = _userCtrl.text.trim();
    final password = _passCtrl.text;
    final userErr = SftpCredentialRules.validateUsername(username);
    final passErr =
        SftpCredentialRules.validatePassword(password, username: username);
    setState(() {
      _error = null;
      _userErr = userErr;
      _passErr = passErr;
    });
    if (userErr != null || passErr != null) {
      setState(() => _error = '账号不符合规则，请按上方提示修改后再启动');
      return;
    }

    try {
      // 先请求通知权限（前台服务通知需要；不影响服务器启动）
      await _sftp.requestNotificationPermission();
      final info = await _sftp.start(username: username, password: password);
      await _credStore.save(
        SftpCredentials(username: username, password: password),
      );
      if (!mounted) return;
      setState(() {
        _running = true;
        _ip = info['ip'] as String?;
        _port = info['port'] as int?;
        _username = info['username'] as String?;
        _password = info['password'] as String?;
        // 显式清零：用户点「启动接收」看到的必须是 0，而不是上一轮留下的
        // 数字（基线要异步重拍，中间那一帧不该显示旧值）。
        _newCount = 0;
        _newBytes = 0;
        _lastFile = null;
      });
      // 从现在开始数：之前目录里的照片算历史，不算「本次接收」。
      _startPolling(resetBaseline: true);
    } catch (e) {
      if (mounted) setState(() => _error = '启动失败：$e');
    }
  }

  Future<void> _stop() async {
    await _sftp.stop();
    _stopPolling();
    // 停服务就把基线作废：下次启动是全新的一轮，「本次已接收」从 0 数。
    _baselineCache = null;
    _baselineDir = null;
    if (mounted) {
      setState(() {
        _running = false;
        _newCount = 0;
        _newBytes = 0;
        _lastFile = null;
        _haveBaseline = false;
      });
    }
  }

  void _copy(String text) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已复制'), duration: Duration(seconds: 1)),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) => Scaffold(
      appBar: AppBar(title: Text('接收', style: themedTitleStyle(appTheme))),
      body: themedSurface(
        child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
        children: [
          // 接收是主功能：状态与进度在最上面；账号是低频设置，收到下面一行。
          _buildStatusCard(),
          const SizedBox(height: 16),
          if (_running) ...[
            _buildConnectionCard(),
            const SizedBox(height: 16),
          ],
          _buildAccountCard(),
          const SizedBox(height: 16),
          if (_error != null) _buildError(),
          _buildHelp(),
        ],
        ),
      ),
      ),
    );
  }

  /// 账号收起态：一行摘要。接收才是主功能，账号是低频设置。
  Widget _buildAccountSummary() {
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
      decoration: themedCardDecoration(appTheme),
      child: Row(
        children: [
          Icon(Icons.badge_outlined, size: 16, color: _kSub),
          const SizedBox(width: 10),
          Text('连接账号', style: TextStyle(fontSize: 12.5, color: _kSub)),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${_userCtrl.text.trim()}  /  ${'•' * math.min(8, _passCtrl.text.length)}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 12.5, color: _kText),
            ),
          ),
          TextButton(
            onPressed: _running
                ? null
                : () => setState(() => _accountExpanded = true),
            style: _smallTextStyle(),
            child: Text(_running ? '接收中不可修改' : '修改',
                style: TextStyle(
                    fontSize: 11.5,
                    color: _running ? appTheme.faint : _kAccent)),
          ),
        ],
      ),
    );
  }

  ButtonStyle _smallTextStyle() => TextButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 8),
        minimumSize: const Size(0, 28),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      );

  /// 连接账号卡：启动接收之前就能改用户名 / 密码，规则不满足时红字提示
  /// 并阻止启动——相机端的 FTP 客户端只认这套字符，先在手机侧拦住，
  /// 比让用户举着相机反复试错强。
  Widget _buildAccountCard() {
    if (!_accountExpanded) return _buildAccountSummary();
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: themedCardDecoration(appTheme),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.badge_outlined, size: 17, color: _kAccent),
              const SizedBox(width: 8),
              Text(
                '连接账号',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: _kText,
                ),
              ),
              const Spacer(),
              if (_running)
                Text(
                  '接收中不可修改',
                  style: TextStyle(fontSize: 11, color: _kSub),
                )
              else
                TextButton(
                  onPressed: () =>
                      setState(() => _accountExpanded = false),
                  style: _smallTextStyle(),
                  child: Text('收起',
                      style: TextStyle(fontSize: 11.5, color: _kSub)),
                ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '相机端「FTP 传输 → 服务器设置」要填同一组账号',
            style: TextStyle(fontSize: 11, color: _kSub),
          ),
          const SizedBox(height: 14),
          _accountField(
            controller: _userCtrl,
            label: '用户名',
            hint: '3–20 位，字母开头',
            error: _userErr,
            enabled: !_running,
            onChanged: (_) => _revalidate(),
          ),
          const SizedBox(height: 12),
          _accountField(
            controller: _passCtrl,
            label: '密码',
            hint: '8–64 位，字母 + 数字',
            error: _passErr,
            enabled: !_running,
            obscure: _obscurePassword,
            onChanged: (_) => _revalidate(),
            suffix: IconButton(
              tooltip: _obscurePassword ? '显示密码' : '隐藏密码',
              icon: Icon(
                _obscurePassword
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                size: 18,
              ),
              color: _kSub,
              onPressed: () =>
                  setState(() => _obscurePassword = !_obscurePassword),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            '规则：用户名 3–20 位、字母开头，只能用字母/数字/点/下划线/连字符；'
            '密码 8–64 位、不能有空格、必须同时含字母和数字',
            style: TextStyle(fontSize: 10.5, height: 1.5, color: _kSub),
          ),
        ],
      ),
    );
  }

  Widget _accountField({
    required TextEditingController controller,
    required String label,
    required String hint,
    required String? error,
    required bool enabled,
    required ValueChanged<String> onChanged,
    bool obscure = false,
    Widget? suffix,
  }) {
    final radius = BorderRadius.circular(appTheme.hardEdges ? 2 : 10);
    final border = OutlineInputBorder(
      borderRadius: radius,
      borderSide: BorderSide(color: appTheme.line, width: 0.8),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: TextStyle(fontSize: 11.5, color: _kSub)),
        const SizedBox(height: 6),
        TextField(
          controller: controller,
          enabled: enabled,
          obscureText: obscure,
          onChanged: onChanged,
          style: TextStyle(fontSize: 13.5, color: _kText),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            hintStyle: TextStyle(
              fontSize: 12,
              color: _kSub.withValues(alpha: 0.7),
            ),
            filled: true,
            fillColor: appTheme.chip,
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
            border: border,
            enabledBorder: border,
            disabledBorder: border,
            focusedBorder: border.copyWith(
              borderSide: BorderSide(color: _kAccent, width: 1.2),
            ),
            suffixIcon: suffix,
            suffixIconConstraints:
                const BoxConstraints(minWidth: 36, minHeight: 36),
          ),
        ),
        if (error != null)
          Padding(
            padding: const EdgeInsets.only(top: 5, left: 2),
            child: Text(
              error,
              style: TextStyle(fontSize: 10.5, color: appTheme.danger),
            ),
          ),
      ],
    );
  }

  /// 接收进度：本次新增张数 + 体积 + 最近一张。
  /// 用目录轮询而不是原生回调——文件落在应用私有目录里，Dart 侧直接能看到，
  /// 不必为了几个数字再改一次 MethodChannel。
  ///
  /// 大数字必须是**本次**新增：目录里历史照片的累计数一旦摆在这个位置、
  /// 标成「已接收照片」，就会被读成「这次收到了 N 张」，而它不会随重启归零。
  /// 目录累计退到辅助行（`目录内共 N 张`），只用于确认老照片还在不在。
  Widget _buildProgress() {
    final hasNew = _haveBaseline && _newCount > 0;
    final headline = !_haveBaseline
        ? '等待相机推送…'
        : (hasNew ? '$_newCount 张 · ${_fmtBytes(_newBytes)}' : '还没有收到新文件');
    final subtitle =
        _lastFile == null ? '目录内共 $_totalCount 张' : '最近：$_lastFile';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: appTheme.chip,
        borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 10),
      ),
      child: Row(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _haveBaseline ? '$_newCount' : '–',
                style: TextStyle(
                  fontSize: 26,
                  height: 1.05,
                  fontWeight: FontWeight.w700,
                  color: _kText,
                ),
              ),
              const SizedBox(height: 2),
              Text('本次接收',
                  style: TextStyle(fontSize: 10.5, color: _kSub)),
            ],
          ),
          const SizedBox(width: 18),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  headline,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: _kText,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 11, color: _kSub),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: themedCardDecoration(appTheme),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: _running
                      ? appTheme.success.withValues(alpha: 0.16)
                      : appTheme.chip,
                  borderRadius:
                      BorderRadius.circular(appTheme.hardEdges ? 2 : 12),
                ),
                child: Icon(
                  _running ? Icons.wifi_tethering : Icons.wifi_tethering_off,
                  color: _running ? appTheme.success : _kSub,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      _running ? '正在接收' : '接收已关闭',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                        color: _kText,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      _running
                          ? '相机可通过 WiFi 推送照片到本机'
                          : '开启后即可在相机上选片传输',
                      style: TextStyle(fontSize: 12, color: _kSub),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),
          if (_running) ...[
            _buildProgress(),
            const SizedBox(height: 14),
          ],
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _running ? _stop : _start,
              style: FilledButton.styleFrom(
                // 最小高度而不是定高：字体放大后按钮要能自己长高。
                minimumSize: Size.fromHeight(44),
                backgroundColor: _running ? appTheme.chip : _kAccent,
                // 底色是 accent，反色就要用 accent 自己算出来的那份；
                // 取 onHighlight 在编辑部网格下是「黑字压黑底」（accent 是墨黑、
                // highlight 是柠檬绿，两者不是同一个颜色）。
                foregroundColor: _running ? _kText : appTheme.onAccent,
                shape: RoundedRectangleBorder(
                  borderRadius:
                      BorderRadius.circular(appTheme.hardEdges ? 2 : 12),
                ),
              ),
              child: Text(
                _running ? '停止接收' : '启动接收',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConnectionCard() {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: themedCardDecoration(appTheme),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.camera_alt_outlined, size: 17, color: _kAccent),
              SizedBox(width: 8),
              Text(
                '相机 FTP 设置',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: _kText,
                ),
              ),
            ],
          ),
          SizedBox(height: 6),
          Text(
            '在相机「FTP 传输 → 服务器设置」中填写以下信息',
            style: TextStyle(fontSize: 11, color: _kSub),
          ),
          const SizedBox(height: 14),
          _infoRow('服务器地址', _ip ?? '-'),
          _infoRow('端口', '${_port ?? '-'}'),
          _infoRow('用户名', _username ?? '-'),
          _infoRow('密码', _password ?? '-'),
        ],
      ),
    );
  }

  Widget _infoRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          SizedBox(
            width: 84,
            child: Text(label, style: TextStyle(fontSize: 12, color: _kSub)),
          ),
          Expanded(
            child: Text(
              value,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: _kText,
              ),
            ),
          ),
          IconButton(
            icon: Icon(Icons.copy, size: 16),
            color: _kSub,
            onPressed: () => _copy(value),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
          ),
        ],
      ),
    );
  }

  Widget _buildError() {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: appTheme.danger.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 12),
        border: Border.all(
          color: appTheme.danger.withValues(alpha: 0.35),
          width: 0.8,
        ),
      ),
      child: Text(
        _error!,
        style: TextStyle(color: appTheme.danger, fontSize: 12),
      ),
    );
  }

  Widget _buildHelp() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(appTheme.hardEdges ? 2 : 14),
        border: Border.all(color: _kLine, width: 0.8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '使用步骤',
            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: _kText),
          ),
          SizedBox(height: 10),
          _Step('1', '手机与相机连接同一个 WiFi'),
          _Step('2', '先设好用户名和密码，点「启动接收」'),
          _Step('3', '把卡片上的地址 / 端口 / 账号填进相机'),
          _Step('4', '相机回放中选片、选格式，执行 FTP 传输'),
          _Step('5', '返回后到「照片库」查看并修图'),
        ],
      ),
    );
  }
}

class _Step extends StatelessWidget {
  final String number;
  final String text;
  const _Step(this.number, this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: appTheme.chip,
              shape: BoxShape.circle,
            ),
            child: Center(
              child: Text(
                number,
                style: TextStyle(fontSize: 10, color: _kAccent),
              ),
            ),
          ),
          SizedBox(width: 10),
          Expanded(
            child: Text(
              text,
              style: TextStyle(fontSize: 12, color: _kSub, height: 1.5),
            ),
          ),
        ],
      ),
    );
  }
}
