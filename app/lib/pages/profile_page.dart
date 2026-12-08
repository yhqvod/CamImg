import 'package:flutter/material.dart';

import '../app_version.dart';
import '../theme/app_theme.dart';
import '../theme/theme_widgets.dart';
import '../services/haptics.dart';
import '../widgets/lut_icon.dart';
import '../widgets/settings_tile.dart';
import 'film_lab_page.dart';
import 'frame_results_page.dart';
import 'licenses_page.dart';
import 'preset_library_page.dart';
import 'receive_page.dart';
import 'theme_picker_page.dart';

/// 「我的」：接收入口、预设与 LUT 管理、外观、主题入口，关于信息放在最后。
///
/// 接收从常驻 tab 移到这里，因为使用频率低；底栏只保留「照片库 / 我的」两项，
/// 每个入口的点击区域更宽，不容易误触。
///
/// 预设 / LUT 管理同样属于低频的「配置类」操作，不该占着照片库顶栏的位置，
/// 这里统一收进「我的」。
///
/// 全页的每一行都走 [SettingsTile]：38 的图标块 + 标题 + 副标题 + 右侧一格。
/// 右侧那一格按语义换：能进下一页是箭头，有当前值是「值 + 箭头」，是开关就
/// 放开关。这样五个入口的骨架完全一致，差别只在右侧那一个控件上。
class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final t = appTheme;
        return Scaffold(
          appBar: AppBar(
            title: Text('我的', style: themedTitleStyle(t)),
          ),
          body: themedSurface(
            theme: t,
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 14, 0),
                  sliver: SliverList(
                    delegate: SliverChildListDelegate([
                      _receiveEntry(context, t),
                      const SizedBox(height: 10),
                      _presetEntry(context, t),
                      const SizedBox(height: 10),
                      _filmEntry(context, t),
                      const SizedBox(height: 10),
                      _frameResultsEntry(context, t),
                      const SizedBox(height: 18),
                      _appearanceEntry(context, t),
                      const SizedBox(height: 10),
                      _themeEntry(context, t),
                      const SizedBox(height: 10),
                      _licensesEntry(context, t),
                      const SizedBox(height: 10),
                      _editorSection(t),
                      const SizedBox(height: 26),
                      _aboutCard(t),
                    ]),
                  ),
                ),
                // 版本号**钉在页面最底**，不是「排在卡片后面」。
                //
                // 用 SliverFillRemaining(hasScrollBody: false)：内容不满
                // 一屏时它拿走剩下的高度、把版本号推到视口底部；内容超过
                // 一屏时它退化成列表最后一项，跟着滚到末尾。两种情况下
                // 位置都是「整页结束的地方」，用户不用先滚到底再找。
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Padding(
                    // 底部 110 是给悬浮底栏让位（与旧 ListView 的
                    // padding 一致，否则版本号会被底栏压住)。
                    padding: const EdgeInsets.fromLTRB(14, 18, 14, 110),
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      child: _versionFooter(t),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _receiveEntry(BuildContext context, AppTheme t) {
    return SettingsTile(
      icon: Icons.wifi_tethering,
      title: '接收照片',
      subtitle: '相机无线传输 · 启动接收服务',
      semanticLabel: '接收照片',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const ReceivePage()),
      ),
    );
  }

  /// 预设 / LUT 管理。
  ///
  /// 从照片库顶栏搬过来：换 LUT 是配置行为，不是每次看照片都要碰的事，
  /// 放在顶栏反而让最常用的排序 / 多选被挤到更边缘。
  ///
  /// 入口再进一层：点进来是一个独立页面（我的预设 / LUT 库 / 导入文件），
  /// 不再是底部弹层——管理类的事情需要能停下来看清单，弹层做不到。
  Widget _presetEntry(BuildContext context, AppTheme t) {
    return SettingsTile(
      leading: LutIcon(size: 21, color: t.accent),
      title: '预设与 LUT',
      subtitle: '导入 .xmp / .cube · 管理所有预设与 LUT',
      semanticLabel: '预设与 LUT 管理',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const PresetLibraryPage()),
      ),
    );
  }

  /// 胶片显影诊断入口。
  ///
  /// 引擎是 C++/Vulkan 的，第一次接入要能在真机上直接看到「引擎起来了没有、
  /// 一帧要多久」；正式功能页做好后这条入口会换成「胶片显影」。
  /// 开源许可：引擎是 GPL-3.0、28 个 profile 是 CC BY-SA 4.0 且要求署名，
  /// 这两条在分发二进制时必须可查，所以做成页面上的一行而不是藏在关于里。
  Widget _licensesEntry(BuildContext context, AppTheme t) {
    return SettingsTile(
      icon: Icons.gavel_outlined,
      title: '开源许可',
      subtitle: '光谱引擎 GPL-3.0 · 胶片数据 CC BY-SA 4.0',
      semanticLabel: '开源许可',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const LicensesPage()),
      ),
    );
  }

  Widget _filmEntry(BuildContext context, AppTheme t) {
    return SettingsTile(
      icon: Icons.science_outlined,
      title: '胶片显影（光谱引擎）',
      subtitle: 'SpektraLab 81 波长 · 诊断与耗时',
      semanticLabel: '胶片显影诊断',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const FilmLabPage()),
      ),
    );
  }

  /// 相框成品集。
  ///
  /// 单独给一个入口，是因为「存到图库」的结果落在系统相册，而照片库只扫
  /// 接收目录——不在 app 里留一条回头路，用户过两天就找不到自己做过什么。
  Widget _frameResultsEntry(BuildContext context, AppTheme t) {
    return SettingsTile(
      icon: Icons.photo_library_outlined,
      title: '相框成品',
      subtitle: '存到图库的成片 · 可回看与移除',
      semanticLabel: '相框成品',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const FrameResultsPage()),
      ),
    );
  }

  /// 外观：三选一收进弹层，卡片上只留「当前是什么」。
  ///
  /// 原来是一排没有卡片的按钮，和上下两张卡片摆在一条列表里很突兀；三个
  /// 选项挤在 14 的屏幕边距里也都不足 100 宽。收进弹层后每种状态都能写全
  /// 名字，卡片本身和「界面主题」长得一样。
  Widget _appearanceEntry(BuildContext context, AppTheme t) {
    final current = AppState.instance.appearance;
    return SettingsTile(
      icon: appearanceIcon(current),
      title: '外观',
      subtitle: '浅色 / 深色 / 跟随系统',
      value: appearanceLabel(current),
      semanticLabel: '外观，当前${appearanceLabel(current)}',
      onTap: () => showAppearanceSheet(context),
    );
  }

  /// 编辑相关偏好。目前只有「调整时震动」——滑杆是位置式的，
  /// 没有刻度，触觉反馈能帮用户确认「这一格真的动了一点」。
  Widget _editorSection(AppTheme t) {
    final on = AppState.instance.haptics;
    return SettingsTile(
      icon: Icons.vibration,
      title: '调整时震动',
      subtitle: '拖动滑杆、旋转色轮时的触感反馈',
      // 开关保持原始尺寸（48 的命中区），行高由 SettingsTile 统一兜住，
      // 不用 FittedBox 去压——缩放过的开关命中区会掉到触控下限以下。
      trailing: Switch(
        value: on,
        activeThumbColor: t.accent,
        onChanged: (v) {
          // 先写状态再震动：打开的那一下就能感受到，反馈更直接。
          AppState.instance.setHaptics(v);
          if (v) Haptics.tap();
        },
      ),
    );
  }

  /// 主题选择收进二级页，这里只留一行入口，左侧是当前主题的四个色块。
  Widget _themeEntry(BuildContext context, AppTheme t) {
    return SettingsTile(
      leading: _SwatchMosaic(colors: t.swatches, line: t.line),
      title: '界面主题',
      subtitle: '8 套界面风格 · 点选即时生效',
      value: t.name,
      semanticLabel: '界面主题，当前${t.name}',
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(builder: (_) => const ThemePickerPage()),
      ),
    );
  }

  /// 关于信息放最下面，做成一块大卡片：没有箭头、没有水波纹，明确是阅读区。
  Widget _aboutCard(AppTheme t) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
      decoration: themedCardDecoration(t),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: t.accentBlock,
                  borderRadius: BorderRadius.circular(t.radius > 8 ? 12 : 2),
                ),
                child: Icon(Icons.camera_alt_outlined,
                    size: 20, color: t.onAccentBlock),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('CamImg',
                        style: TextStyle(
                            color: t.text,
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            letterSpacing: t.bigTitle ? -0.5 : 0)),
                    const SizedBox(height: 3),
                    Text('本地处理，不上传',
                        style: TextStyle(color: t.faint, fontSize: 10)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Text(
            '把相机里的照片通过无线网络传到手机，直接在手机上选片、调色、裁剪和导出。'
            '所有编辑都是非破坏性的，原图始终保留，随时可以还原。',
            style: TextStyle(
                color: t.subtext,
                fontSize: 11.5,
                height: t.serif ? 1.9 : 1.8),
          ),
          const SizedBox(height: 14),
          Container(height: 0.8, color: t.line.withValues(alpha: 0.7)),
          const SizedBox(height: 10),
          Text(
            '主题与外观保存在本机，重启后仍然保留。',
            style: TextStyle(color: t.faint, fontSize: 10),
          ),
        ],
      ),
    );
  }

  /// 页面最下方那行版本号。
  ///
  /// 以前版本号只写在「关于」卡片里，字号 10、紧跟标题，真机上几乎看不见——
  /// 用户问「我这是哪个版本」时得先知道该看哪里。这里在整页内容之后单独给
  /// 一行、居中、可被无障碍读出来：位置固定（永远在最底）、内容单一
  /// （只有版本号），不用猜。
  ///
  /// 不放进卡片里：卡片会随内容增删挪位置，而「版本号在页面最底」是一种
  /// 位置约定，必须与上面的内容解耦。
  Widget _versionFooter(AppTheme t) {
    return Semantics(
      label: 'CamImg 版本 $kAppVersionLabel',
      child: Text(
        'CamImg $kAppVersionLabel',
        textAlign: TextAlign.center,
        style: TextStyle(
          color: t.faint,
          fontSize: 11,
          letterSpacing: 0.2,
        ),
      ),
    );
  }
}

/// 当前主题的四个色块，铺在设置行左侧那格 38×38 里。
class _SwatchMosaic extends StatelessWidget {
  const _SwatchMosaic({required this.colors, required this.line});

  final List<Color> colors;
  final Color line;

  @override
  Widget build(BuildContext context) {
    final c = colors.length >= 4
        ? colors.sublist(0, 4)
        : [...colors, ...List.filled(4 - colors.length, colors.last)];
    Widget cell(Color color) => Expanded(
          child: Container(
            decoration: BoxDecoration(
              color: color,
              border: Border.all(color: line.withValues(alpha: 0.35), width: 0.5),
            ),
          ),
        );
    return SizedBox.expand(
      child: Column(
        children: [
          Expanded(child: Row(children: [cell(c[0]), cell(c[1])])),
          Expanded(child: Row(children: [cell(c[2]), cell(c[3])])),
        ],
      ),
    );
  }
}

/// 外观三选的元数据，卡片和弹层共用一份，避免两处写不同的图标。
typedef _AppearanceOption = ({AppAppearance value, String label, IconData icon});

const List<_AppearanceOption> _appearanceOptions = [
  (
    value: AppAppearance.light,
    label: '浅色',
    icon: Icons.light_mode_outlined
  ),
  (
    value: AppAppearance.dark,
    label: '深色',
    icon: Icons.dark_mode_outlined
  ),
  (
    value: AppAppearance.system,
    label: '跟随系统',
    // 不用 brightness_auto：那个「太阳里套个 A」，20 像素下看着就像齿轮。
    icon: Icons.contrast
  ),
];

String appearanceLabel(AppAppearance a) {
  for (final o in _appearanceOptions) {
    if (o.value == a) return o.label;
  }
  return _appearanceOptions.last.label;
}

IconData appearanceIcon(AppAppearance a) {
  for (final o in _appearanceOptions) {
    if (o.value == a) return o.icon;
  }
  return _appearanceOptions.last.icon;
}

/// 外观选择弹层：三行列表，点哪行立刻生效并收起。
///
/// 用弹层而不是页面，是因为只有三个选项、选完就结束，不值得一段页面转场。
Future<void> showAppearanceSheet(BuildContext context) {
  final t = appTheme;
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: t.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(t.radius > 8 ? t.radius : 2),
      ),
    ),
    builder: (_) {
      return SafeArea(
        top: false,
        child: AnimatedBuilder(
          animation: AppState.instance,
          builder: (context, _) {
            final tt = appTheme;
            final current = AppState.instance.appearance;
            final sel = tt.selectedColors;
            return Container(
              padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Text('外观',
                          style: TextStyle(
                              color: tt.text,
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                              letterSpacing: tt.mono ? 0.5 : 0)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text('控制界面的明暗',
                            style:
                                TextStyle(color: tt.subtext, fontSize: 10.5)),
                      ),
                      IconButton(
                        tooltip: '关闭',
                        onPressed: () => Navigator.pop(context),
                        icon: Icon(Icons.close, size: 18, color: tt.subtext),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  for (final o in _appearanceOptions)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 7),
                      child: Semantics(
                        button: true,
                        selected: current == o.value,
                        label: '外观 ${o.label}',
                        child: GestureDetector(
                          key: ValueKey('appearance_${o.value.name}'),
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            AppState.instance.selectAppearance(o.value);
                            Navigator.pop(context);
                          },
                          child: Container(
                            height: 50,
                            padding: const EdgeInsets.symmetric(horizontal: 13),
                            decoration: BoxDecoration(
                              // 未选中用页面底色而不是卡片色：弹层本身是
                              // surface，同色会让三行「浮」不起来，只剩一圈
                              // 淡边框。底色比表面深一档，行与行才读得出边界。
                              color: current == o.value
                                  ? sel.fill
                                  : tt.bg,
                              borderRadius: BorderRadius.circular(
                                  tt.hardEdges ? 2 : tt.radius),
                              border: Border.all(
                                color: current == o.value
                                    ? sel.border
                                    : tt.border,
                                width: current == o.value ? 1.4 : 0.8,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(o.icon,
                                    size: 18,
                                    color: current == o.value
                                        ? sel.text
                                        : tt.subtext),
                                const SizedBox(width: 10),
                                Text(o.label,
                                    style: TextStyle(
                                      color: current == o.value
                                          ? sel.text
                                          : tt.text,
                                      fontSize: 12.5,
                                      fontWeight: current == o.value
                                          ? FontWeight.w700
                                          : FontWeight.normal,
                                    )),
                                const Spacer(),
                                Icon(
                                  current == o.value
                                      ? Icons.check_circle
                                      : Icons.radio_button_unchecked,
                                  size: 18,
                                  color: current == o.value
                                      ? sel.text
                                      : tt.faint,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            );
          },
        ),
      );
    },
  );
}
