import 'package:camimg/theme/app_theme.dart';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../adjust/adjust_schema.dart';
import '../adjust/adjustments.dart';
import 'lr_slider.dart';
import 'spread_column.dart';

Color get _kSub => appTheme.subtext;
Color get _kAccent => appTheme.accent;
Color get _kText => appTheme.text;

/// 校准面板里「阴影」组的色标：没有专属色相，用中性灰。
const Color _kShadowTint = Color(0xFF8A8F98);

/// 颜色分级浓度滑杆的轨道渐变：暗灰 → 当前色轮选到的颜色。
/// 色轮选到什么色，浓度滑杆就朝着那个方向加浓——比一条灰轨道直观得多。
List<Color> _gradeRamp(double hue) {
  final c = HSVColor.fromAHSV(1, hue, 0.85, 0.95).toColor();
  return [
    HSLColor.fromColor(c).withSaturation(0.22).withLightness(0.42).toColor(),
    c,
  ];
}

/// 混色面板：选一个色相带，调该色相带的色相 / 饱和度 / 明亮度。
class HslPanel extends StatefulWidget {
  const HslPanel({
    super.key,
    required this.adjustments,
    required this.onChanged,
    required this.onFeedback,
    required this.onCommit,
    required this.onResetBand,
  });

  final Adjustments adjustments;
  final ValueChanged<Adjustments> onChanged;
  final ValueChanged<String?> onFeedback;
  final VoidCallback onCommit;
  final ValueChanged<String> onResetBand;

  @override
  State<HslPanel> createState() => _HslPanelState();
}

class _HslPanelState extends State<HslPanel> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final band = hslBands[_index];
    final adj = widget.adjustments;

    Widget slider(String suffix, String label) => LrSlider(
          label: label,
          labelWidth: sliderLabelWidth(const ['色相', '饱和度', '明亮度']),
          labelFontSize: 10.5,
          value: adj.get('hsl${band.key}$suffix'),
          min: -100,
          max: 100,
          // 色相走本色带 ±60° 色环、饱和度走灰→本色、明亮度走黑→白，
          // 与 Lightroom 混色器一致（渐变定义在 AdjustSchema 里）。
          gradient:
              AdjustSchema.byKey['hsl${band.key}$suffix']?.gradient,
          onChanged: (v) => widget.onChanged(
            adj.withValue('hsl${band.key}$suffix', v),
          ),
          onFeedback: widget.onFeedback,
          onChangedEnd: widget.onCommit,
          height: 38,
        );

    return SpreadColumn(
      // 色带 40 + 说明行 26 + 三条滑杆 38×3 = 180；不用平均行高估，
      // 否则这一列里三种高度混在一起，缝宽会算偏、整组仍然贴顶。
      rowHeight: 38,
      naturalHeight: 40 + 26 + 38 * 3,
      minGap: 6,
      maxGap: 34,
      children: [
        SizedBox(
          height: 40,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: hslBands.length,
            separatorBuilder: (_, __) => const SizedBox(width: 7),
            itemBuilder: (context, i) {
              final b = hslBands[i];
              final selected = i == _index;
              final modified = adj.get('hsl${b.key}H') != 0 ||
                  adj.get('hsl${b.key}S') != 0 ||
                  adj.get('hsl${b.key}L') != 0;
              return GestureDetector(
                onTap: () => setState(() => _index = i),
                child: Container(
                  width: 42,
                  decoration: BoxDecoration(
                    // 原来这里写死深灰，浅色主题下整排色带会变成一块块黑砖。
                    color: appTheme.chip,
                    borderRadius:
                        BorderRadius.circular(appTheme.hardEdges ? 2 : 8),
                    border: Border.all(
                      color: selected ? b.color : appTheme.border,
                      width: selected ? 2 : 1,
                    ),
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: b.color,
                          shape: BoxShape.circle,
                        ),
                      ),
                      if (modified)
                        Positioned(
                          right: 4,
                          top: 4,
                          child: CircleAvatar(
                            radius: 3,
                            backgroundColor: _kAccent,
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
        SizedBox(
          // 高度跟着字号走：这是「红 · 单独调整该色相范围 + 重置该色」的
          // 说明行，字号放大后 26 会把文字切掉一半。
          height: MediaQuery.textScalerOf(context).scale(26),
          child: Row(
            children: [
              // 说明文字必须可压缩：以前是 Row 里直接放 Text，窄屏 + 大字号
              // 时它按完整宽度铺开，把后面的「重置该色」挤出屏幕。
              Expanded(
                child: Text(
                  '${band.name}  ·  单独调整该色相范围',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: _kSub, fontSize: 11),
                ),
              ),
              const SizedBox(width: 6),
              TextButton(
                onPressed: () => widget.onResetBand(band.key),
                style: TextButton.styleFrom(
                  minimumSize: const Size(0, 26),
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                ),
                child: const Text('重置该色', style: TextStyle(fontSize: 11)),
              ),
            ],
          ),
        ),
        slider('H', '色相'),
        slider('S', '饱和度'),
        slider('L', '明亮度'),
      ],
    );
  }
}

/// 颜色分级面板：高光 / 阴影色轮 + 浓度 + 平衡。
class GradePanel extends StatelessWidget {
  const GradePanel({
    super.key,
    required this.adjustments,
    required this.onChanged,
    required this.onFeedback,
    required this.onCommit,
  });

  final Adjustments adjustments;
  final ValueChanged<Adjustments> onChanged;
  final ValueChanged<String?> onFeedback;
  final VoidCallback onCommit;

  @override
  Widget build(BuildContext context) {
    final adj = adjustments;

    Widget slider(String key, String label, double min, double max,
            {List<Color>? gradient}) =>
        LrSlider(
          label: label,
          labelWidth: sliderLabelWidth(const ['高光浓度', '阴影浓度', '色彩平衡']),
          labelFontSize: 10.5,
          value: adj.get(key),
          min: min,
          max: max,
          gradient: gradient,
          onChanged: (v) => onChanged(adj.withValue(key, v)),
          onFeedback: onFeedback,
          onChangedEnd: onCommit,
          height: 34,
        );

    return Column(
      children: [
        // 色轮占上半区、滑杆占下半区，各自居中摊开。以前是「色轮 + 2px
        // 空隙 + 三条紧紧贴住的滑杆」全挤在顶部，下面空一大片。滑杆区给
        // 6 份、色轮区给 4 份：色轮本身高度固定，多给的空间只会变成空白，
        // 而滑杆多的是可以摊开的行距。
        Expanded(
          flex: 4,
          child: Center(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _wheel('高光', adj.get('gradeHueH'), (h) =>
                      onChanged(adj.withValue('gradeHueH', h))),
                  const SizedBox(width: 56),
                  _wheel('阴影', adj.get('gradeHueS'), (h) =>
                      onChanged(adj.withValue('gradeHueS', h))),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          flex: 6,
          child: SpreadColumn(
            rowHeight: 34,
            minGap: 12,
            maxGap: 40,
            children: [
              slider('gradeSatH', '高光浓度', 0, 100,
                  gradient: _gradeRamp(adj.get('gradeHueH'))),
              slider('gradeSatS', '阴影浓度', 0, 100,
                  gradient: _gradeRamp(adj.get('gradeHueS'))),
              slider('gradeBalance', '色彩平衡', -100, 100),
            ],
          ),
        ),
      ],
    );
  }

  Widget _wheel(String label, double hue, ValueChanged<double> onChanged) {
    return Column(
      children: [
        HueWheel(
          hue: hue,
          // 76 是能塞进面板、又足够点准的尺寸。以前 62 时色环的外圈
          // 和指示点会被裁掉一条边，看起来像「缺了个口」。
          size: 76,
          onChanged: onChanged,
          onCommit: onCommit,
        ),
        const SizedBox(height: 3),
        Text(label, style: TextStyle(color: _kSub, fontSize: 10.5)),
      ],
    );
  }
}

/// 可拖动选择的色相环。
class HueWheel extends StatelessWidget {
  const HueWheel({
    super.key,
    required this.hue,
    required this.onChanged,
    required this.onCommit,
    this.size = 62,
  });

  final double hue;
  final ValueChanged<double> onChanged;
  final VoidCallback onCommit;
  final double size;

  void _update(Offset local, double s, ValueChanged<double> onChanged) {
    final c = Offset(s / 2, s / 2);
    final angle = math.atan2(local.dy - c.dy, local.dx - c.dx);
    // 色环约定：0° 在正上方，顺时针递增。
    final deg = (angle * 180 / math.pi + 90 + 360) % 360;
    onChanged((deg * 10).round() / 10);
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (d) => _update(d.localPosition, size, onChanged),
        onPanUpdate: (d) => _update(d.localPosition, size, onChanged),
        onPanEnd: (_) => onCommit(),
        onTapUp: (d) {
          _update(d.localPosition, size, onChanged);
          onCommit();
        },
        child: CustomPaint(painter: _HueWheelPainter(hue)),
      ),
    );
  }
}

class _HueWheelPainter extends CustomPainter {
  const _HueWheelPainter(this.hue);
  final double hue;

  /// 色环带宽。环的中心线半径必须比控件半径小 `stroke/2 + 余量`，
  /// 否则环和它上面的指示点都会被裁掉一条边——这就是「色环显示不全」。
  static const double _stroke = 10;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final ring = math.min(size.width, size.height) / 2 - _stroke / 2 - 1.5;
    if (ring <= 4) return;
    const segments = 48;
    for (var i = 0; i < segments; i++) {
      final start = i * 360.0 / segments;
      final color = HSVColor.fromAHSV(1, start, 1, 1).toColor();
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: ring),
        (start - 90) * math.pi / 180,
        (360.0 / segments + 1) * math.pi / 180,
        false,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = _stroke,
      );
    }
    canvas.drawCircle(
      center,
      ring - _stroke / 2 - 1,
      Paint()..color = appTheme.surface,
    );
    canvas.drawCircle(
      center,
      math.max(2, ring - _stroke / 2 - 4),
      Paint()..color = HSVColor.fromAHSV(1, hue, 0.75, 0.85).toColor(),
    );
    final a = (hue - 90) * math.pi / 180;
    final dot = center + Offset(math.cos(a) * ring, math.sin(a) * ring);
    canvas.drawCircle(dot, 4.5, Paint()..color = Colors.white);
    canvas.drawCircle(
      dot,
      4.5,
      Paint()
        ..color = appTheme.surface
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
  }

  @override
  bool shouldRepaint(covariant _HueWheelPainter old) => old.hue != hue;
}

/// 校准面板：布局与配色参考 Lightroom 的「校准」——阴影 / 红 / 绿 / 蓝
/// 原色四组，组名在左侧跨自己的滑杆垂直居中，子标签（色调 / 色相 / 饱和
/// 度）在轨道上方，轨道按 Lightroom 的配色走渐变（左端负向、右端正
/// 向），数值落在轨道右端。
///
/// 与旧版「一行一条灰滑杆」相比：分组一眼能看出谁跟谁是一组，色相 / 饱
/// 和度的走向直接从轨道颜色读出来，不用凭数值想象。
class CalibrationPanel extends StatelessWidget {
  const CalibrationPanel({
    super.key,
    required this.adjustments,
    required this.onChanged,
    required this.onFeedback,
    required this.onCommit,
  });

  /// 面板显示与回调都工作在「有效值」空间（手动值 + 预设叠加），
  /// 套用预设后这一组的滑杆会一起移动到预设值。
  final Adjustments adjustments;
  final ValueChanged<Adjustments> onChanged;
  final ValueChanged<String?> onFeedback;
  final VoidCallback onCommit;

  /// 单条滑杆高：子标签 14 + 轨道 32。
  static const double _rowHeight = 46;

  @override
  Widget build(BuildContext context) {
    final adj = adjustments;

    Widget slider(String key, String label) => LrSlider(
          label: label,
          // 标签放回轨道左侧（比「压在轨道上方」更像 Lightroom 的校准面板，
          // 也把整行高度让给轨道）。标签只有两三个字，列宽压到 34，
          // 数值列 26——省下来的宽度全给轨道，拖起来更准。
          labelAbove: false,
          labelFontSize: 10.5,
          labelWidth: 34,
          // 30 而不是 26：「+100」四个字符在 11.5px 下约 27px，26 会把最后
          // 一位压掉；30 留一点余量，轨道长度几乎不受影响。
          valueWidth: 30,
          value: adj.get(key),
          min: -100,
          max: 100,
          gradient: AdjustSchema.byKey[key]?.gradient,
          height: _rowHeight,
          onChanged: (v) => onChanged(adj.withValue(key, v)),
          onFeedback: onFeedback,
          onChangedEnd: onCommit,
        );

    Widget group(String name, Color tint, List<Widget> children) {
      // 组高 = 滑杆数 × 单条高，定死即可——不用 IntrinsicHeight：
      // 这一列整体在 SpreadColumn 的 SingleChildScrollView 里，可滚动
      // 容器中的内在尺寸计算正是 SpreadColumn 注释里点名要避的。
      //
      // 组名竖排在左（截图的排法）：三列横排文字会把轨道挤短，
      // 竖排只占 22px，且和通道色标连成一条「色条 + 色名」的标识。
      final radius = BorderRadius.circular(appTheme.hardEdges ? 2 : 8);
      return SizedBox(
        height: _rowHeight * children.length,
        child: Container(
          // 不加边框：0.8px 上下边会吃掉固定高度里的 1.6px，两行滑杆正好溢出。
          decoration: BoxDecoration(
            color: tint.withValues(alpha: 0.09),
            borderRadius: radius,
          ),
          padding: const EdgeInsets.only(left: 6, right: 6),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 3,
                  height: 20,
                  decoration: BoxDecoration(
                    color: tint.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(width: 5),
              SizedBox(
                width: 20,
                child: Center(
                  child: Text(
                    // 字符间加换行，竖排成「红 / 原 / 色」。
                    name.split('').join('\n'),
                    textAlign: TextAlign.center,
                    style: TextStyle(
                      fontSize: 10,
                      height: 1.15,
                      color: _kText.withValues(alpha: 0.8),
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: children,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return SpreadColumn(
      rowHeight: _rowHeight,
      // 四组实际高 46 / 92 / 92 / 92，混着两种高度，必须给自然高度，
      // 否则按平均行高估算会把间距算偏、整组不在正中。
      naturalHeight: _rowHeight * 4 + _rowHeight * 3,
      minGap: 8,
      maxGap: 20,
      children: [
        group('阴影', _kShadowTint, [slider('calShadowTint', '色调')]),
        group('红原色', const Color(0xFFE2483C), [
          slider('calRedHue', '色相'),
          slider('calRedSat', '饱和度'),
        ]),
        group('绿原色', const Color(0xFF54A85A), [
          slider('calGreenHue', '色相'),
          slider('calGreenSat', '饱和度'),
        ]),
        group('蓝原色', const Color(0xFF3B79D6), [
          slider('calBlueHue', '色相'),
          slider('calBlueSat', '饱和度'),
        ]),
      ],
    );
  }
}
