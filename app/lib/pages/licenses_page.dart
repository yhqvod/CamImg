import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// 开源许可页：第三方组件与数据来源、spektrafilm 的 profile 许可与改动记录、
/// GPL-3.0 全文，以及获取源码的地址。
///
/// 为什么必须做在应用里：光谱显影引擎是 **GPL-3.0**（分发二进制必须能拿到完整
/// 对应源代码），胶片 profile 里那 28 个是 **CC BY-SA 4.0**（每一份拷贝都要带
/// 署名与许可通知，改过的还要说明改了什么）。这两条都不是"README 里提一句"就够，
/// 而是要在**用户能点到的地方**可查——所以四份文件一起打进包里。
class LicensesPage extends StatefulWidget {
  const LicensesPage({super.key});

  @override
  State<LicensesPage> createState() => _LicensesPageState();
}

/// 与 `assets/legal/` 一一对应：（资源路径, 标题, 副标题）。
const List<(String, String, String)> _docs = [
  ('assets/legal/NOTICE.md', '第三方组件与数据来源', '引擎 GPL-3.0 · profile CC BY-SA 4.0'),
  (
    'assets/legal/LICENSE-SPEKTRAFILM.txt',
    'spektrafilm 许可（CC BY-SA 4.0）',
    '28 个胶片/相纸 profile 的来源与署名要求'
  ),
  (
    'assets/legal/CHANGELOG.txt',
    'profile 改动记录',
    '20 个原样 · 8 个相纸多一个 edr_tone_map 键'
  ),
  ('assets/legal/GPL-3.0.txt', 'GNU 通用公共许可证 第 3 版（全文）', '本应用的整体许可'),
];

/// 获取源码的地址。**改仓库地址时这里与 README 一起改**：
/// `scripts/license_check.py` 会核对两边都在、一致，且不是占位符。
const String kSourceCodeUrl = 'https://github.com/yhqvod/CamImg';

class _LicensesPageState extends State<LicensesPage> {
  final Map<String, String> _loaded = {};
  final Set<String> _open = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final texts = await Future.wait(
      _docs.map((d) => rootBundle.loadString(d.$1)),
    );
    if (!mounted) return;
    setState(() {
      for (var i = 0; i < _docs.length; i++) {
        _loaded[_docs[i].$1] = texts[i];
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    return Scaffold(
      backgroundColor: t.bg,
      appBar: AppBar(
        backgroundColor: t.bg,
        iconTheme: IconThemeData(color: t.text),
        title: Text('开源许可', style: TextStyle(color: t.text, fontSize: 16)),
      ),
      body: _loaded.isEmpty
          ? Center(
              child: CircularProgressIndicator(strokeWidth: 2, color: t.accent),
            )
          : ListView(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
              children: [
                _sourceBox(t),
                const SizedBox(height: 18),
                // 第一份（NOTICE）直接摊开：它是「这是什么、来自哪里、改了什么」
                // 的唯一入口，收起来就等于没有。
                Text(
                  _loaded[_docs.first.$1]!,
                  style: TextStyle(color: t.text, fontSize: 12.5, height: 1.65),
                ),
                const SizedBox(height: 18),
                for (final d in _docs.skip(1)) _section(t, d.$1, d.$2, d.$3),
              ],
            ),
    );
  }

  Widget _sourceBox(AppTheme t) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
      decoration: BoxDecoration(
        color: t.chip,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: t.line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '获取源码',
            style: TextStyle(
              color: t.text,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '本应用包含 GPL-3.0 许可的光谱显影引擎，分发二进制时必须能拿到完整'
            '对应源代码（含引擎源码与构建脚本）。',
            style: TextStyle(color: t.subtext, fontSize: 11.5, height: 1.55),
          ),
          const SizedBox(height: 8),
          SelectableText(
            kSourceCodeUrl,
            style: TextStyle(
              color: t.accent,
              fontSize: 12,
              fontFamily: AppTheme.kMonoFamily,
            ),
          ),
        ],
      ),
    );
  }

  Widget _section(AppTheme t, String asset, String title, String subtitle) {
    final open = _open.contains(asset);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Divider(color: t.line, height: 1),
        const SizedBox(height: 3),
        InkWell(
          onTap: () => setState(() {
            if (!_open.remove(asset)) _open.add(asset);
          }),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: TextStyle(
                          color: t.text,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        subtitle,
                        style: TextStyle(color: t.subtext, fontSize: 11),
                      ),
                    ],
                  ),
                ),
                Icon(
                  open ? Icons.expand_less : Icons.expand_more,
                  size: 18,
                  color: t.subtext,
                ),
              ],
            ),
          ),
        ),
        if (open) ...[
          const SizedBox(height: 4),
          Text(
            _loaded[asset] ?? '',
            style: TextStyle(
              color: t.subtext,
              fontSize: 11,
              height: 1.55,
              fontFamily: AppTheme.kMonoFamily,
            ),
          ),
          const SizedBox(height: 12),
        ],
      ],
    );
  }
}
