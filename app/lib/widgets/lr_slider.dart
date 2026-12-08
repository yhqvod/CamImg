import 'package:camimg/theme/app_theme.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

import '../services/haptics.dart';

/// 方案一「八台仪器」的刻度签名。
///
/// 八套主题共用一副滑杆骨架（同一条轨道、同一个拇指、同一套手势），
/// 差异只落在刻度画法上——这是「仪器感」的来源，也是唯一需要新增的代码。
enum TickStyle {
  sparseLong,      // 静默暗室：单点琥珀，稀疏长刻
  glowSoft,        // 液态玻璃：辉光柔刻
  gridSquare,      // 编辑部网格：黑白硬边，方格刻度
  statusLamp,      // 霓虹工作台：荧光密集，状态灯刻度
  arcNeedle,       // 暖调胶片：橙红指针，弧形刻度
  hairline,        // 柔光极简：柔蓝极细，无框刻度
  filmPerforation, // 影院沉浸：朱红电影，片孔刻度
  crosshair,       // 蓝图线框：青色坐标，准星刻度
}

/// 布局变体与刻度签名的唯一映射。
TickStyle tickStyleOf(AppLayout layout) => switch (layout) {
      AppLayout.minimal => TickStyle.sparseLong,
      AppLayout.glass => TickStyle.glowSoft,
      AppLayout.editorial => TickStyle.gridSquare,
      AppLayout.utility => TickStyle.statusLamp,
      AppLayout.analog => TickStyle.arcNeedle,
      AppLayout.soft => TickStyle.hairline,
      AppLayout.cinematic => TickStyle.filmPerforation,
      AppLayout.blueprint => TickStyle.crosshair,
    };

/// Lightroom 风格双向滑块。
///
/// - 中点为 0（可配置 [center]），激活段从中性点延伸到当前值；
/// - 细轨道 + 中心刻度 + 白色圆拇指，拖动时拇指放大；
/// - 拖动 / 点击时通过 [onFeedback] 把数值反馈到顶部标题栏；
/// - 双击重置到 [resetValue]；
/// - 一次操作结束时通过 [onChangedEnd] 通知外部记录历史。
///
/// [gradient] 非空时轨道按渐变色绘制（Lightroom 的色温 / 色调 / 混色器 /
/// 校准滑杆都带颜色信息）：列表左端 = 负向极端、右端 = 正向极端，
/// 整条轨道都是渐变，不再区分「激活段」。
///
/// [labelAbove] 把标签移到轨道上方（旧版「校准」面板用过），否则按旧样式
/// 显示在轨道左侧。
///
/// [labelWidth] / [labelFontSize] / [valueWidth] 用来压缩两侧占位：标签列
/// 越窄、数值列越窄，轨道就越长，越容易拖准（校准面板的「色相 / 饱和度」
/// 只有两三个字，没必要占 66px）。
/// 一个面板内所有行共用的标签列宽：按**最长标签**算一次。
///
/// 这是「值都是 0，拇指却扭来扭去」的根因修复：如果每行按自己的字数收缩，
/// 轨道起点就跟着变，轨道长度也不同，同一个值自然落不到同一条竖线上。
/// 同一面板内必须统一列宽——短标签多留一点白，换来整列对齐。
double sliderLabelWidth(Iterable<String> labels, {double fontSize = 11.5}) {
  var maxLen = 0;
  for (final l in labels) {
    if (l.runes.length > maxLen) maxLen = l.runes.length;
  }
  return (maxLen * fontSize + 4).clamp(26.0, 66.0);
}

/// 一条滑杆可能出现的取值区间，用来算数值列宽。
typedef SliderRange = ({double min, double max, int decimals});

/// 数值格式化：正数在「有负半轴」时才带 `+`，小数位按 [decimals]。
///
/// 单独提出来是因为宽度测量必须和 [LrSlider] 内部显示**完全同一套**规则，
/// 否则量出来的宽度和实际画的字符串对不上，还是会折行。
String formatSliderValue(double v,
    {required double min, required int decimals}) {
  final s = v.toStringAsFixed(decimals);
  return (v > 0 && min < 0) ? '+$s' : s;
}

/// 一个面板内所有行共用的数值列宽：按会出现的**最长数字串**算。
///
/// 之前写死 30——「+100」勉强够，但局部调整的曝光是 ±5 保留两位小数，
/// 最长「+5.00」有五位，30 直接折成两行（用户截到「+0.8 / 2」）；
/// 裁剪的「角度」是 ±45 一位小数，「+45.0」同样越界。
///
/// 这里**不用 TextPainter 实测**，而是按字符类别估：字形宽度随系统字体变，
/// 实测出来的列宽会跟着漂——同一块面板在换了字体的机器上轨道长度不同，
/// 测试环境（方块等宽字体）更是差出 16px，把轨道挤短、0 点整体偏移。
/// 布局应当与字体无关，所以取保守的每字宽度，宁可多留 1~2px。
///
/// 下限 30 维持现状（不为「0」更窄而抖动），上限 46 兜住轨道长度。
double sliderValueWidth(Iterable<SliderRange> ranges,
    {double fontSize = 11.5, double charWidth = 0.58}) {
  var widest = 0.0;
  for (final r in ranges) {
    for (final v in [r.min, r.max, 0.0]) {
      final s = formatSliderValue(v, min: r.min, decimals: r.decimals);
      final n = _visualUnits(s);
      if (n > widest) widest = n;
    }
  }
  return (widest * fontSize * charWidth + 3).clamp(30.0, 46.0);
}

/// 字符宽度折算成「数字宽」的份数：负号比数字窄，小数点最窄。
double _visualUnits(String s) {
  var sum = 0.0;
  for (final c in s.codeUnits) {
    if (c == 0x2D) {
      sum += 0.64; // '-'：半角连字符，比数字窄一点
    } else if (c == 0x2E) {
      sum += 0.54; // '.'
    } else {
      sum += 1.0; // 数字与 '+'
    }
  }
  return sum;
}

class LrSlider extends StatefulWidget {
  const LrSlider({
    super.key,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
    required this.onFeedback,
    this.onChangedEnd,
    this.center,
    this.resetValue = 0,
    this.decimals = 0,
    this.height = 40,
    this.enabled = true,
    this.gradient,
    this.labelAbove = false,
    this.labelWidth,
    this.labelFontSize = 11.5,
    this.valueWidth,
  });

  final String label;
  final double value;
  final double min;
  final double max;

  /// 中性点（激活段起点）。默认取 min/max 的中点。
  final double? center;

  /// 双击滑块时重置到的值。
  final double resetValue;

  final int decimals;
  final double height;
  final bool enabled;

  /// 轨道渐变色（左端负向、右正向）。为空走普通灰轨道。
  final List<Color>? gradient;

  /// 标签显示在轨道上方而非左侧。
  final bool labelAbove;

  /// 标签列宽度。null = 按标签字数自适应（见 [_autoLabelWidth]）。
  final double? labelWidth;

  /// 标签字号。校准面板用 10.5，基本面板用默认 11.5。
  final double labelFontSize;

  /// 数值列宽度。null = 按本行的 min/max/decimals 实测（见 [sliderValueWidth]）。
  ///
  /// 同一个面板里的多行请传同一个值：用 [sliderValueWidth] 按最长的那条算，
  /// 否则轨道右端会参差不齐（和标签列同一类毛病）。
  final double? valueWidth;

  final ValueChanged<double> onChanged;
  final ValueChanged<String?> onFeedback;
  final VoidCallback? onChangedEnd;

  @override
  State<LrSlider> createState() => _LrSliderState();
}

class _LrSliderState extends State<LrSlider> {
  bool _dragging = false;

  /// 上一次真正触发震动的值。手指按住不动时拖动回调仍会以同一个值
  /// 反复进来（位置式滑杆），只有值变了才该震——否则会一直嗡嗡响。
  double? _lastAppliedForHaptics;

  double get _center => widget.center ?? (widget.min + widget.max) / 2;

  /// 没显式给 [LrSlider.valueWidth] 时按本行区间算（纯字符串运算，很便宜）。
  double get _valueWidth =>
      (widget.valueWidth ??
          sliderValueWidth([
            (min: widget.min, max: widget.max, decimals: widget.decimals),
          ])) *
      _textScale;

  String _format(double v) =>
      formatSliderValue(v, min: widget.min, decimals: widget.decimals);

  double _valueFromDx(double dx, double width) {
    const pad = _SliderPainter.pad;
    final usable = (width - pad * 2).clamp(1.0, double.infinity);
    final t = ((dx - pad) / usable).clamp(0.0, 1.0);
    final raw = widget.min + t * (widget.max - widget.min);
    final step = widget.decimals == 0 ? 1.0 : 0.01;
    final snapped = (raw / step).round() * step;
    final neutral = widget.resetValue;
    final tol = (widget.max - widget.min) * 0.012;
    return (snapped - neutral).abs() < tol ? neutral : snapped;
  }

  void _apply(double v) {
    // 只在取值真的变了时震：位置式滑杆在手指不动时也会持续回调同一个值。
    final last = _lastAppliedForHaptics;
    if (last == null || (v - last).abs() > 1e-9) {
      _lastAppliedForHaptics = v;
      // 落到默认值是「归位」，给一记更重的反馈，和普通调节区分开。
      if ((v - widget.resetValue).abs() < 1e-9) {
        Haptics.snap();
      } else {
        Haptics.tick();
      }
    }
    widget.onChanged(v);
    widget.onFeedback('${widget.label}  ${_format(v)}');
  }

  void _end() {
    // 一次手势结束，下一次从头判断。
    _lastAppliedForHaptics = null;
    widget.onChangedEnd?.call();
  }

  void _reset() {
    widget.onChanged(widget.resetValue);
    widget.onFeedback(null);
    // 双击归位也走「落点」反馈。
    Haptics.snap();
    _lastAppliedForHaptics = widget.resetValue;
    _end();
  }

  @override
  Widget build(BuildContext context) {
    final value = widget.value.clamp(widget.min, widget.max);
    final span = widget.max - widget.min;
    final frac = (value - widget.min) / span;
    final centerFrac = (_center - widget.min) / span;

    if (widget.labelAbove) {
      // 旧「校准」布局：子标签在轨道上方、数值在轨道右端。
      // 现在校准面板改成「标签在左 + 组名竖排」，这里保留给未来需要
      // 整行宽度的手势场景。
      return Opacity(
        opacity: widget.enabled ? 1 : 0.4,
        child: SizedBox(
          height: widget.height,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: 14,
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    widget.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: widget.labelFontSize,
                        color: appTheme.subtext),
                  ),
                ),
              ),
              Expanded(
                child: Row(
                  children: [
                    _track(frac, centerFrac, value),
                    const SizedBox(width: 4),
                    _valueText(value),
                  ],
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Opacity(
      opacity: widget.enabled ? 1 : 0.4,
      child: SizedBox(
        // 行高也按字号放大：标签和数值都是单行文本，字体放大两倍时
        // 定高 30 会把字上下切掉。
        height: widget.height * _textScale,
        child: Row(
          children: [
            SizedBox(
              // 两侧占位要跟着系统字号走。写死 50 是按 1.0 倍挑的
              // （4 个字 × 10.5 + 4 = 46），字体一放大「亮度下限」就变成
              // 「亮度…」，用户分不清这行调的是下限还是上限。
              width: (widget.labelWidth ?? _autoLabelWidth()) * _textScale,
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: widget.labelFontSize, color: appTheme.subtext),
              ),
            ),
            _track(frac, centerFrac, value),
            const SizedBox(width: 4),
            _valueText(value),
          ],
        ),
      ),
    );
  }

  /// 系统字体缩放倍数（1.0 = 标准）。宽度按它放大，避免大字号下截字。
  double get _textScale => MediaQuery.textScalerOf(context).scale(1.0);

  /// 标签列宽度按字数估：中文约 1 字 = 字号宽，另留 4px 余量。
  /// 全项目最长的是「自然饱和度」（5 字）→ 61px，最短「色相」（2 字）→ 27px。
  /// 没显式给 [LrSlider.labelWidth] 时的兜底：单行按自己字数算。
  /// 面板里请用 [sliderLabelWidth] 传统一值，否则各行会对不齐。
  double _autoLabelWidth() =>
      sliderLabelWidth([widget.label], fontSize: widget.labelFontSize);

  /// 轨道 + 手势。两种标签布局共用，保证拖动行为完全一致。
  Widget _track(double frac, double centerFrac, double value) {
    return Expanded(
      child: LayoutBuilder(
        builder: (context, constraints) {
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onHorizontalDragStart: widget.enabled
                ? (d) {
                    setState(() => _dragging = true);
                    _apply(_valueFromDx(
                        d.localPosition.dx, constraints.maxWidth));
                  }
                : null,
            onHorizontalDragUpdate: widget.enabled
                ? (d) => _apply(_valueFromDx(
                    d.localPosition.dx, constraints.maxWidth))
                : null,
            onHorizontalDragEnd: widget.enabled
                ? (_) {
                    setState(() => _dragging = false);
                    _end();
                  }
                : null,
            onHorizontalDragCancel: widget.enabled
                ? () => setState(() => _dragging = false)
                : null,
            onTapUp: widget.enabled
                ? (d) {
                    _apply(_valueFromDx(
                        d.localPosition.dx, constraints.maxWidth));
                    _end();
                  }
                : null,
            onDoubleTap: widget.enabled ? _reset : null,
            child: CustomPaint(
              painter: _SliderPainter(
                fraction: frac,
                centerFraction: centerFrac,
                modified: value != widget.resetValue,
                dragging: _dragging,
                gradient: widget.gradient,
                tickStyle: tickStyleOf(appTheme.layout),
              ),
              size: Size(constraints.maxWidth, widget.height),
            ),
          );
        },
      ),
    );
  }

  Widget _valueText(double value) {
    return SizedBox(
      width: _valueWidth,
      child: Text(
        _format(value),
        // 数值列是「一列数字」的视觉锚点，绝不能折行：一旦宽度算漏了，
        // 「+0.82」会变两行，行高固定 34 时下半截还会被切掉。
        maxLines: 1,
        softWrap: false,
        textAlign: TextAlign.right,
        style: TextStyle(
          fontSize: 11.5,
          color: value == widget.resetValue
              ? appTheme.faint
              : appTheme.text,
          fontWeight: value == widget.resetValue
              ? FontWeight.normal
              : FontWeight.w600,
        ),
      ),
    );
  }
}

class _SliderPainter extends CustomPainter {
  const _SliderPainter({
    required this.fraction,
    required this.centerFraction,
    required this.modified,
    required this.dragging,
    required this.tickStyle,
    this.gradient,
  });

  final double fraction;
  final double centerFraction;
  final bool modified;
  final bool dragging;
  final TickStyle tickStyle;

  /// 轨道渐变色（左端负向、右正向）。为空走普通灰轨道。
  final List<Color>? gradient;

  /// 轨道两端的内缩。以前是 16px，拇指半径 7 + 阴影 1.5 只需要 9px；
  /// 现在留 10px：既不会把拇指画到轨道外，又比原来多出 12px 有效行程。
  static const double pad = 10.0;

  static Color get _trackColor => appTheme.line;
  static Color get _activeColor => appTheme.text;
  static Color get _tickColor => appTheme.faint;
  static Color get _accent => appTheme.accent;
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final y = size.height / 2;
    final usable = w - pad * 2;
    final left = pad;
    final right = w - pad;
    final cx = left + centerFraction * usable;
    final x = left + fraction * usable;

    // 渐变轨道比灰轨道略粗：颜色信息需要足够的面积才读得出来
    // （Lightroom 的校准滑杆也是明显加粗的色带）。
    final stroke = gradient != null ? 3.0 : 2.5;
    final track = Paint()
      ..strokeWidth = stroke
      ..strokeCap = StrokeCap.round;
    final colors = gradient;
    if (colors != null && colors.length >= 2) {
      // begin/end 默认 centerLeft → centerRight，渐变只随 x 变化；
      // 矩形要给非零高度，零高度矩形会让着色器退化、整条轨道消失。
      track.shader = LinearGradient(
        colors: colors,
      ).createShader(Rect.fromLTRB(left, y - stroke, right, y + stroke));
    } else {
      track.color = _trackColor;
    }
    canvas.drawLine(Offset(left, y), Offset(right, y), track);

    // 渐变轨道上「激活段」没有意义（整条都是颜色信息），只画中性刻度。
    if (gradient == null) {
      final active = Paint()
        ..color = _activeColor
        ..strokeWidth = stroke
        ..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(cx, y), Offset(x, y), active);
    }

    _drawTicks(canvas, left, right, usable, cx, x, y);

    final radius = dragging ? 9.0 : 7.0;
    canvas.drawCircle(
      Offset(x, y + 1),
      radius + 1.5,
      Paint()..color = const Color(0x55000000),
    );
    canvas.drawCircle(Offset(x, y), radius, Paint()..color = _activeColor);
    if (modified) {
      canvas.drawCircle(Offset(x, y), radius - 3.5, Paint()..color = _accent);
    }
  }

  /// 八台仪器的刻度签名。所有画法都限制在 ±10px 内（滑杆默认高 40），
  /// 且只改刻度层：轨道、激活段、拇指和命中区完全共用。
  void _drawTicks(
    Canvas canvas,
    double left,
    double right,
    double usable,
    double cx,
    double x,
    double y,
  ) {
    final tick = Paint()
      ..color = _tickColor
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    switch (tickStyle) {
      case TickStyle.sparseLong:
        // 暗房计时器：中间一根长刻，两端各一根短刻，别的一律没有。
        canvas.drawLine(Offset(cx, y - 7), Offset(cx, y + 7),
            tick..color = _accent..strokeWidth = 2);
        for (final px in [left, right]) {
          canvas.drawLine(Offset(px, y - 3), Offset(px, y + 3),
              tick..color = _tickColor..strokeWidth = 1);
        }

      case TickStyle.glowSoft:
        // 频谱仪：激活段一层柔光，中点一根辉光刻，两侧四分之一柔刻。
        canvas.drawLine(
          Offset(cx, y),
          Offset(x, y),
          Paint()
            ..color = _accent.withValues(alpha: 0.16)
            ..strokeWidth = 7
            ..strokeCap = StrokeCap.round,
        );
        canvas.drawLine(Offset(cx, y - 6), Offset(cx, y + 6),
            tick..color = _accent..strokeWidth = 1.2);
        for (var i = 1; i < 4; i++) {
          final px = left + usable * i / 4;
          canvas.drawLine(Offset(px, y - 3), Offset(px, y + 3),
              Paint()
                ..color = _tickColor.withValues(alpha: 0.55)
                ..strokeWidth = 1);
        }

      case TickStyle.gridSquare:
        // 打样对位仪：八格硬边小方块，没有圆头、没有柔光。
        for (var i = 0; i <= 8; i++) {
          final px = left + usable * i / 8;
          canvas.drawRect(
            Rect.fromCenter(center: Offset(px, y), width: 3, height: 3),
            Paint()..color = i == 0 || i == 8 ? _accent : _tickColor,
          );
        }

      case TickStyle.statusLamp:
        // 逻辑分析仪：十六个通道灯，落在激活段内的点亮成荧光绿。
        for (var i = 0; i <= 16; i++) {
          final px = left + usable * i / 16;
          final lit = px >= (cx < x ? cx : x) && px <= (cx < x ? x : cx);
          canvas.drawCircle(
            Offset(px, y),
            1.4,
            Paint()..color = lit ? _accent : _tickColor,
          );
        }

      case TickStyle.arcNeedle:
        // 测光表：中点指针 + 两侧斜刻，越靠边越短，像一段弧。
        canvas.drawLine(Offset(cx, y - 8), Offset(cx, y + 7),
            tick..color = _accent..strokeWidth = 1.8);
        for (var i = -3; i <= 3; i++) {
          if (i == 0) continue;
          final px = cx + i * 13;
          if (px < left || px > right) continue;
          final len = i.abs() == 3 ? 3.0 : 4.5;
          final skew = i * 0.5;
          canvas.drawLine(
            Offset(px + skew, y - len),
            Offset(px - skew, y + len),
            tick..color = _tickColor..strokeWidth = 1,
          );
        }

      case TickStyle.hairline:
        // 实验室读数仪：只有一根 0.8px 的柔蓝线，无框、无端点。
        canvas.drawLine(Offset(cx, y - 4), Offset(cx, y + 4),
            tick..color = _accent..strokeWidth = 0.8);

      case TickStyle.filmPerforation:
        // 调色台：轨道上下交替的片孔，中点一根朱红刻。
        for (var i = 0; i < 12; i++) {
          final px = left + usable * (i + 0.5) / 12;
          final above = i.isEven;
          canvas.drawRect(
            Rect.fromLTWH(px - 1.5, above ? y - 10 : y + 7, 3, 3),
            Paint()
              ..color = _tickColor.withValues(alpha: above ? 0.5 : 0.8),
          );
        }
        canvas.drawLine(Offset(cx, y - 6), Offset(cx, y + 6),
            tick..color = _accent..strokeWidth = 1.5);

      case TickStyle.crosshair:
        // 示波器：中心十字准星 + 两端坐标刻 + 下方虚线轴。
        canvas.drawLine(Offset(cx, y - 8), Offset(cx, y + 8),
            tick..color = _accent..strokeWidth = 1.2);
        canvas.drawLine(Offset(cx - 6, y), Offset(cx + 6, y),
            tick..color = _accent..strokeWidth = 1.2);
        for (final px in [left, right]) {
          canvas.drawLine(Offset(px, y - 4), Offset(px, y + 4),
              tick..color = _tickColor..strokeWidth = 1);
        }
        for (var px = left; px < right; px += 8) {
          canvas.drawLine(Offset(px, y + 9), Offset(px + 2, y + 9),
              Paint()
                ..color = _tickColor.withValues(alpha: 0.45)
                ..strokeWidth = 1);
        }
    }
  }

  @override
  bool shouldRepaint(covariant _SliderPainter old) =>
      old.fraction != fraction ||
      old.centerFraction != centerFraction ||
      old.modified != modified ||
      old.dragging != dragging ||
      old.tickStyle != tickStyle ||
      !listEquals(old.gradient, gradient);
}
