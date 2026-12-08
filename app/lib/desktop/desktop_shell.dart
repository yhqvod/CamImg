/// CamImg 桌面壳：三栏布局，规格来自 refs/spektra-macos-ui.md 的实测。
///
/// 手机端（lib/main.dart）与桌面端（lib/main_macos.dart）共用 AppState / 主题 /
/// FilmCatalog，但不共用页面：桌面端不加载 aarch64 的 .so，也不调用引擎渲染。
/// 这里呈现的是布局与参数交互；真渲染仍只在安卓设备上进行。
library;

import 'package:flutter/material.dart';

import '../film/film_catalog.dart';
import '../theme/app_theme.dart';

/// 实测规格（逻辑点）。改这些值要同步 test/desktop_layout_test.dart。
class DesktopMetrics {
  static const double windowWidth = 1496;
  static const double windowHeight = 1050;
  static const double minWindowWidth = 1100;
  static const double minWindowHeight = 720;

  static const double topBar = 42;
  static const double statusBar = 26;
  static const double leftRail = 370;
  static const double rightRail = 498;
  static const double divider = 1;

  /// 画布实测 584 逻辑点；窗口更宽时由中间栏吸收剩余宽度。
  static const double canvasWidth = 584;
}

class DesktopShell extends StatefulWidget {
  const DesktopShell({super.key, required this.catalog});

  final FilmCatalog catalog;

  @override
  State<DesktopShell> createState() => _DesktopShellState();
}

class _DesktopShellState extends State<DesktopShell> {
  /// 右侧胶片栏的筛选：全部 / 胶片 / 相纸。
  String _stockFilter = 'all';
  /// 左栏顶部分组（对应 spektrafilm 的 MAIN/FILM/PRINT…）。
  String _section = 'develop';
  /// 当前选中的胶片 id。
  String? _selectedFilm;
  /// 展开的参数节。
  final Set<String> _openGroups = {'exposure', 'whiteBalance'};

  FilmStock? get _current => widget.catalog.stock(_selectedFilm ?? '') ??
      (widget.catalog.films.isEmpty ? null : widget.catalog.films.first);

  List<FilmStock> get _stocks {
    final all = switch (_stockFilter) {
      'film' => widget.catalog.films,
      'paper' => widget.catalog.papers,
      _ => widget.catalog.stocks,
    };
    return all;
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        // 桌面壳固定深色（两份参考都是深色工作台）；手机端偏好不被改写。
        final t = AppState.instance.theme.forBrightness(Brightness.dark);
        return Material(
          color: t.bg,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: DesktopMetrics.topBar, child: _topBar(t)),
              Expanded(
                // 实测尺寸是默认窗口的比例；窗口缩小时两栏按同一比例收，
                // 画布始终留至少 240 逻辑点，避免溢出成黄黑条。
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final spare = constraints.maxWidth -
                        DesktopMetrics.leftRail -
                        DesktopMetrics.rightRail -
                        DesktopMetrics.divider * 2;
                    final scale = spare < 240
                        ? (constraints.maxWidth - 240 - DesktopMetrics.divider * 2) /
                            (DesktopMetrics.leftRail + DesktopMetrics.rightRail)
                        : 1.0;
                    final left = (DesktopMetrics.leftRail * scale).clamp(180.0, DesktopMetrics.leftRail);
                    final right = (DesktopMetrics.rightRail * scale).clamp(220.0, DesktopMetrics.rightRail);
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        SizedBox(width: left, child: _leftRail(t)),
                        _divider(t),
                        Expanded(child: _canvas(t)),
                        _divider(t),
                        SizedBox(width: right, child: _rightRail(t)),
                      ],
                    );
                  },
                ),
              ),
              SizedBox(height: DesktopMetrics.statusBar, child: _statusBar(t)),
            ],
          ),
        );
      },
    );
  }

  Widget _divider(AppTheme t) =>
      Container(width: DesktopMetrics.divider, color: t.line);

  Widget _topBar(AppTheme t) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14),
      color: t.bar,
      child: Row(
        children: [
          // macOS 三个窗口点：只作视觉锚点，不是可点按钮。
          for (final c in [t.danger, t.star, t.success])
            Container(
              width: 9,
              height: 9,
              margin: const EdgeInsets.only(right: 7),
              decoration: BoxDecoration(color: c, shape: BoxShape.circle),
            ),
          const SizedBox(width: 14),
          Text('CamImg', style: TextStyle(color: t.text, fontSize: 13, fontWeight: FontWeight.w600)),
          const SizedBox(width: 18),
          // 居中分段控件：图库 / 冲洗 / 编辑。
          Center(
            child: _segments(
              t,
              items: const ['图库', '冲洗', '编辑'],
              active: '冲洗',
              onTap: (_) {},
            ),
          ),
          const Spacer(),
          TextButton(
            onPressed: () {},
            style: TextButton.styleFrom(
              backgroundColor: t.accent,
              foregroundColor: t.onAccent,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            ),
            child: const Text('导出', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _segments(AppTheme t, {required List<String> items, required String active, required ValueChanged<String> onTap, bool compact = false}) {
    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(color: t.chip, borderRadius: BorderRadius.circular(7)),
      child: Row(
        mainAxisSize: compact ? MainAxisSize.max : MainAxisSize.min,
        children: [
          for (final item in items)
            GestureDetector(
              onTap: () => onTap(item),
              child: Container(
                padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 14, vertical: 5),
                decoration: BoxDecoration(
                  color: item == active ? t.highlight : Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: Text(item, style: TextStyle(
                  color: item == active ? t.onHighlight : t.subtext,
                  fontSize: 12,
                  fontWeight: item == active ? FontWeight.w600 : FontWeight.normal,
                )),
              ),
            ),
        ],
      ),
    );
  }

  Widget _leftRail(AppTheme t) {
    return DefaultTextStyle(
      style: TextStyle(color: t.text, fontSize: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 分组 tab：MAIN / FILM / PRINT / ADVANCED（spektrafilm 的组织方式）。
          Container(
            height: 34,
            color: t.chip,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: [
                for (final s in const ['main', 'film', 'print', 'advanced'])
                  Padding(
                    padding: const EdgeInsets.only(right: 16),
                    child: GestureDetector(
                      onTap: () => setState(() => _section = s),
                      child: Text(
                        switch (s) {
                          'main' => 'MAIN', 'film' => 'FILM',
                          'print' => 'PRINT', _ => 'ADVANCED',
                        },
                        style: TextStyle(
                          color: _section == s ? t.accent : t.faint,
                          fontSize: 10,
                          fontWeight: _section == s ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 10),
              children: [
                _histogram(t),
                const SizedBox(height: 8),
                _selectedStock(t),
                const SizedBox(height: 8),
                _group(t, key: 'exposure', title: '曝光', children: [
                  _slider(t, label: '胶片曝光', value: '0.0 EV', fraction: 0.5),
                  _slider(t, label: '相机自动曝光', value: '1.00', fraction: 0.62),
                ]),
                _group(t, key: 'whiteBalance', title: '白平衡', children: [
                  _slider(t, label: '色温', value: '5187 K', fraction: 0.48),
                  _slider(t, label: '色调', value: '+17', fraction: 0.55),
                ]),
                _group(t, key: 'grain', title: '颗粒', children: [
                  _slider(t, label: '颗粒强度', value: '0.00', fraction: 0.3),
                ]),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _histogram(AppTheme t) {
    return Container(
      height: 78,
      padding: const EdgeInsets.all(8),
      decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(6)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('直方图', style: TextStyle(color: t.subtext, fontSize: 10)),
          const SizedBox(height: 4),
          Expanded(
            child: CustomPaint(
              painter: _HistogramPainter(line: t.accent, grid: t.line),
              size: Size.infinite,
            ),
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('ISO 720', style: TextStyle(color: t.faint, fontSize: 9)),
              Text('1/500 s', style: TextStyle(color: t.faint, fontSize: 9)),
            ],
          ),
        ],
      ),
    );
  }

  Widget _selectedStock(AppTheme t) {
    final stock = _current;
    return Container(
      padding: const EdgeInsets.all(9),
      decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(6)),
      child: Row(
        children: [
          Container(
            width: 30, height: 30,
            decoration: BoxDecoration(
              color: _swatch(stock),
              borderRadius: BorderRadius.circular(5),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(stock?.name ?? '未选胶片', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: t.text, fontSize: 12, fontWeight: FontWeight.w600)),
                Text(stock?.kindZh ?? '', style: TextStyle(color: t.faint, fontSize: 10)),
              ],
            ),
          ),
          Icon(Icons.expand_more, size: 16, color: t.faint),
        ],
      ),
    );
  }

  Widget _group(AppTheme t, {required String key, required String title, required List<Widget> children}) {
    final open = _openGroups.contains(key);
    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(color: t.surface, borderRadius: BorderRadius.circular(6)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            onTap: () => setState(() {
              if (open) {
                _openGroups.remove(key);
              } else {
                _openGroups.add(key);
              }
            }),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 8),
              child: Row(
                children: [
                  Icon(open ? Icons.expand_less : Icons.expand_more, size: 14, color: t.faint),
                  const SizedBox(width: 6),
                  Text(title, style: TextStyle(color: t.text, fontSize: 11, fontWeight: FontWeight.w600)),
                ],
              ),
            ),
          ),
          if (open) ...children,
        ],
      ),
    );
  }

  Widget _slider(AppTheme t, {required String label, required String value, required double fraction}) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 2, 10, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: TextStyle(color: t.subtext, fontSize: 10)),
              Text(value, style: TextStyle(color: t.text, fontSize: 10)),
            ],
          ),
          const SizedBox(height: 3),
          SizedBox(
            height: 14,
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    height: 3,
                    decoration: BoxDecoration(
                      color: t.line,
                      borderRadius: BorderRadius.circular(2),
                    ),
                    child: Align(
                      alignment: Alignment(fraction * 2 - 1, 0),
                      widthFactor: 1,
                      child: Container(
                        width: 8, height: 14,
                        decoration: BoxDecoration(
                          color: t.accent,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _canvas(AppTheme t) {
    return Container(
      color: t.photoBg,
      child: Stack(
        alignment: Alignment.center,
        children: [
          // 相纸白边 + 照片占位。桌面端没有引擎，不放真渲染结果。
          Container(
            width: double.infinity,
            height: double.infinity,
            padding: const EdgeInsets.all(24),
            child: Container(
              color: t.bg,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.photo_size_select_actual_outlined, size: 44, color: t.faint),
                    const SizedBox(height: 10),
                    Text('把照片拖到这里', style: TextStyle(color: t.subtext, fontSize: 13)),
                    const SizedBox(height: 4),
                    Text('桌面版只呈现布局；胶片渲染请在安卓设备上进行',
                        style: TextStyle(color: t.faint, fontSize: 11)),
                  ],
                ),
              ),
            ),
          ),
          Positioned(
            left: 12, bottom: 8,
            child: Text('1/500 s  •  已冲洗  •  ${_current?.name ?? '—'}',
                style: TextStyle(color: t.subtext, fontSize: 10)),
          ),
        ],
      ),
    );
  }

  Widget _rightRail(AppTheme t) {
    final stocks = _stocks;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 计数 + 搜索（SpektraLab 右栏顶部）。
        Container(
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: Row(
            children: [
              Text('${stocks.length} 个胶片', style: TextStyle(color: t.text, fontSize: 11)),
              const SizedBox(width: 10),
              SizedBox(
                width: 140,
                child: _segments(t, items: const ['全部', '胶片', '相纸'], compact: true,
                  active: switch (_stockFilter) {
                    'film' => '胶片', 'paper' => '相纸', _ => '全部',
                  },
                  onTap: (label) => setState(() => _stockFilter = switch (label) {
                    '胶片' => 'film', '相纸' => 'paper', _ => 'all',
                  }),
                ),
              ),
              const Spacer(),
              Icon(Icons.search, size: 15, color: t.faint),
            ],
          ),
        ),
        Expanded(
          child: GridView.builder(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 3,
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              childAspectRatio: 0.82,
            ),
            itemCount: stocks.length,
            itemBuilder: (context, i) {
              final s = stocks[i];
              final selected = s.id == _current?.id;
              return GestureDetector(
                onTap: () => setState(() => _selectedFilm = s.id),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: _swatch(s),
                          borderRadius: BorderRadius.circular(5),
                          border: selected
                              ? Border.all(color: t.highlight, width: 2)
                              : Border.all(color: t.line, width: 1),
                        ),
                        child: Center(
                          child: Text(s.shortName,
                              textAlign: TextAlign.center,
                              maxLines: 2,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.9),
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                                shadows: const [Shadow(color: Colors.black54, blurRadius: 3)],
                              )),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(s.name, maxLines: 1, overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: t.subtext, fontSize: 9)),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _statusBar(AppTheme t) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: t.bar,
      child: Row(
        children: [
          Text('CamImg · 桌面布局 1.3.66', style: TextStyle(color: t.faint, fontSize: 10)),
          const Spacer(),
          Text('窗口 ${DesktopMetrics.windowWidth.toInt()}×${DesktopMetrics.windowHeight.toInt()} · 最小 ${DesktopMetrics.minWindowWidth.toInt()}×${DesktopMetrics.minWindowHeight.toInt()}',
              style: TextStyle(color: t.faint, fontSize: 10)),
        ],
      ),
    );
  }

  Color _swatch(FilmStock? s) {
    if (s == null) return Colors.grey.shade700;
    final value = int.tryParse(s.swatch.replaceFirst('#', ''), radix: 16);
    if (value == null) return Colors.grey.shade700;
    return Color(value | 0xFF000000);
  }
}

class _HistogramPainter extends CustomPainter {
  const _HistogramPainter({required this.line, required this.grid});

  final Color line;
  final Color grid;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()..color = grid..strokeWidth = 0.5;
    for (var i = 1; i < 4; i++) {
      final x = size.width * i / 4;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    final path = Path()..moveTo(0, size.height);
    // 固定形状：只做布局示意，不代表真实直方图。
    final points = [0.05, 0.12, 0.30, 0.58, 0.82, 0.66, 0.42, 0.24, 0.12, 0.06];
    for (var i = 0; i < points.length; i++) {
      path.lineTo(size.width * i / (points.length - 1), size.height * (1 - points[i]));
    }
    path.lineTo(size.width, size.height);
    path.close();
    canvas.drawPath(path, Paint()..color = line.withValues(alpha: 0.25));
    canvas.drawPath(path, Paint()..color = line..style = PaintingStyle.stroke..strokeWidth = 1.2);
  }

  @override
  bool shouldRepaint(covariant _HistogramPainter old) => line != old.line || grid != old.grid;
}
