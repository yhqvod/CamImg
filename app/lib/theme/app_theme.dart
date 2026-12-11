import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'theme_store.dart';

/// WCAG 相对对比度（1 到 21）。
///
/// 主题令牌里好几个颜色是「同色不同用途」（例如深色主题下选中态图标和
/// 标记点都取 highlight），单看色值判断不出会不会糊在一起。用这个算一下
/// 才知道两个颜色是「能分清」还是「叠成一坨」。
double contrastRatio(Color a, Color b) {
  final la = a.computeLuminance();
  final lb = b.computeLuminance();
  final hi = math.max(la, lb);
  final lo = math.min(la, lb);
  return (hi + 0.05) / (lo + 0.05);
}

/// 把半透明前景色压到背景上，得到实际看见的那个颜色。
///
/// [contrastRatio] 只看 RGB、不看 alpha：一个 16% 的淡底会被当成它自己
/// 那个**实色**去算，于是「深色主题选中卡片」的对比度全被判成 1.0，
/// 看上去像「没问题」，其实那层底根本没铺成实色。凡是叠色，先过这里。
Color flattenOn(Color fg, Color bg) =>
    fg.a >= 1.0 ? fg : Color.alphaBlend(fg, bg);

/// 把 [fg] 推到「在 [bg] 上至少 [min] 对比度」的最近明度。
///
/// 只沿 HSL 明度轴走，色相与饱和度不动——柠檬绿压成深橄榄，仍然认得出
/// 是那支绿；而直接换成黑白会让主题失去性格。推到头还不够（只在明度
/// 居中的底色上发生）才退到纯黑／纯白。
///
/// 用这个函数兜底的地方，都是「文字必须读得出」的场景：正文、副标题、
/// 语义色、选中态上的每一档前景。
Color readableOn(Color fg, Color bg, {double min = 4.5}) {
  final flat = flattenOn(fg, bg);
  if (contrastRatio(flat, bg) >= min) return fg;
  final hsl = HSLColor.fromColor(flat);
  // 往暗走还是往亮走，取决于哪边天花板更高。
  final toDark = contrastRatio(const Color(0xFF000000), bg) >=
      contrastRatio(const Color(0xFFFFFFFF), bg);
  var l = hsl.lightness;
  for (var i = 0; i < 100; i++) {
    l = (l + (toDark ? -0.01 : 0.01)).clamp(0.0, 1.0);
    final c = hsl.withLightness(l).toColor();
    if (contrastRatio(c, bg) >= min) return c;
    if (l <= 0.0 || l >= 1.0) break;
  }
  return toDark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
}

/// 8 套界面主题，对应 docs/ui-style-proposals.html 里的 8 款效果图。
enum AppThemeId {
  quietDarkroom,
  liquidGlass,
  swissEditorial,
  neonUtility,
  neoAnalog,
  softLight,
  cinematic,
  blueprint,
}

/// 外观模式：在 8 套风格之上统一控制明度。
enum AppAppearance { light, dark, system }

/// 页面框架变体：不只是换色，网格、卡片、工具栏、底栏的形态也跟着变。
enum AppLayout {
  minimal,
  glass,
  editorial,
  utility,
  analog,
  soft,
  cinematic,
  blueprint,
}

/// 一套主题的全部设计令牌。
///
/// 颜色分成「界面层」（bg / surface / bar / chip / line / border / text ...）和
/// 「语义层」（star / danger / success），后者不随主题乱变，避免星级、删除
/// 这类含义被配色吞掉。
class AppTheme {
  const AppTheme({
    required this.id,
    required this.name,
    required this.summary,
    required this.layout,
    required this.swatches,
    required this.bg,
    required this.surface,
    required this.bar,
    required this.chip,
    required this.line,
    required this.border,
    required this.text,
    required this.subtext,
    required this.faint,
    required this.accent,
    required this.accentBlock,
    required this.onAccent,
    required this.highlight,
    required this.photoBg,
    required this.star,
    required this.danger,
    required this.success,
    required this.brightness,
    required this.radius,
    required this.tileRadius,
    required this.gridGap,
    required this.gridLines,
    required this.glass,
    required this.paper,
    required this.hardEdges,
    required this.mono,
    required this.serif,
    required this.bigTitle,
  });

  final AppThemeId id;
  final String name;
  final String summary;
  final AppLayout layout;
  final List<Color> swatches;

  final Color bg;
  final Color surface;
  final Color bar;
  final Color chip;
  final Color line;
  final Color border;
  final Color text;
  final Color subtext;
  final Color faint;
  final Color accent;
  final Color accentBlock;
  final Color onAccent;

  /// 「当前选中 / 正在生效」的视觉标记色。
  ///
  /// 与 [accent] 分开是必要的，因为两者承担的角色不同：
  /// [accent] 是「在底色上写字」用的墨色，必须与背景有足够对比；
  /// [highlight] 是「铺一大块颜色」用的色块，可以很亮。
  ///
  /// 编辑部网格就是典型例子：accent 是墨黑（在纸白上写字很清楚），
  /// highlight 是柠檬绿（设计稿写着「柠檬绿是唯一的高光」）。
  /// 若让选中态直接用 accent，选中与否就完全分不出来。
  final Color highlight;

  final Color photoBg;

  /// 画在 [highlight] 实底上的前景色。
  ///
  /// 用实际对比度来挑黑白，而不是拍一个亮度阈值——八个主题的高光色
  /// 亮度差得很远（柠檬绿 0.83、砖红 0.18），阈值法必然有一两个配错。
  Color get onHighlight => _onColorOf(highlight);

  /// 强调色能不能直接当文字色用。
  ///
  /// 浅色主题里强调色往往很亮：编辑部网格的柠檬绿配白纸只有 1.4:1，
  /// 拿它写「已选中」的标签等于看不见。这种主题的选中态必须反过来——
  /// 实底 + 深字，而不是淡底 + 亮字。
  bool get accentAsText => contrastRatio(accent, surface) >= 3.0;

  /// 选中态的一套配色：底 / 边 / 字。
  ///
  /// 分两种形态，按**底色明暗**决定，而不是拍一个亮度阈值：
  ///
  /// - 浅底主题（编辑部网格、柔光极简）：铺一块**实心**高光，字用反色。
  ///   编辑部网格的设计稿正是「粗黑线 + 一块柠檬绿」，选中项直接压成色块。
  /// - 深底主题（静默暗室、霓虹工作台、蓝图线框）：用**淡底 + 高光色字**，
  ///   在暗背景上发光，而不是糊一整块死板色。
  ///
  /// 无论哪种形态，前景色都由 [onHighlight] / 实际对比度算出来，
  /// 保证选中项永远读得清。
  ({Color fill, Color border, Color text}) get selectedColors {
    if (_isLightSurface) {
      return (
        fill: highlight,
        border: highlight,
        text: onHighlight,
      );
    }
    return (
      fill: highlightSoft,
      border: highlight,
      text: highlight,
    );
  }

  /// 选中态实际铺出来的**不透明**底色。
  ///
  /// 浅底主题是实心高光；深底主题是 [highlightSoft]（16% 的淡底）压在
  /// 自己的表面色上。后者必须合成成实色，否则拿半透明色去算对比度会
  /// 得到 1.0 这种假结果。
  Color get selectedFill =>
      _isLightSurface ? highlight : flattenOn(highlightSoft, surface);

  /// 选中态上的一组前景色。
  ///
  /// 为什么不能直接用 [text] / [subtext] / [accent]：浅底主题的选中态是
  /// **实心高光块**（液态玻璃的蓝紫、编辑部的柠檬绿），主题的常规墨色是
  /// 按「纸白底」挑的，压到色块上直接糊掉。导入文件页那张选中卡片就是
  /// 这么来的——标题反色了、其余四行还是原来的灰紫，几乎看不见。
  ///
  /// 这里按「一档一档的对比度」生成，而不是按 alpha 叠：叠出来的淡色在
  /// 饱和底上照样读不清。四档分别锁 4.6 / 4.6 / 4.2 / 4.6。
  ({Color text, Color subtext, Color faint, Color accent, Color star, Color danger})
      get selectedInk {
    final bg = selectedFill;
    final base = _isLightSurface ? onHighlight : highlight;
    Color tint(double alpha, double min) =>
        readableOn(Color.alphaBlend(base.withValues(alpha: alpha), bg), bg,
            min: min);
    return (
      text: readableOn(base, bg, min: 4.6),
      subtext: tint(0.74, 4.6),
      // 「1KB」「10:24」这类 10 号小字，3.4 在真机上偏虚，抬到 4.2。
      faint: tint(0.62, 4.2),
      // 高光块上再叠一层主题强调色，色相会打架（蓝紫底上的暖橙标签），
      // 所以强调档也走反色，只靠字重区分。
      accent: readableOn(_isLightSurface ? base : accent, bg, min: 4.6),
      star: readableOn(star, bg, min: 4.6),
      danger: readableOn(danger, bg, min: 4.6),
    );
  }

  /// [accentBlock] 实底上的前景色。
  ///
  /// 与 [onAccent] 分开：编辑部网格的 accentBlock 是柠檬绿、accent 是墨黑，
  /// 拿 accent 算出来的「反色」是白的——白字压柠檬绿，对比度 1.02。
  Color get onAccentBlock => _onColorOf(accentBlock);

  /// 在**任意一块**底色上的一组前景色。
  ///
  /// [text]/[subtext]/[faint] 是按 [surface] 挑的，换个底就不成立：编辑部
  /// 网格的底栏是纯黑，纸黑墨色压上去直接消失（对比度 3.1 都不到）。
  /// 底栏、编辑页工具栏、浮层这类「自成一色的条」都要先问一遍这里。
  ({Color text, Color subtext, Color faint, Color accent}) inkOn(Color bg) => (
        text: readableOn(text, bg, min: 7),
        subtext: readableOn(subtext, bg, min: 4.5),
        faint: readableOn(faint, bg, min: 3.2),
        accent: readableOn(accent, bg, min: 4.5),
      );

  /// [bar] 上的一组前景色。
  ({Color text, Color subtext, Color faint, Color accent}) get barInk =>
      inkOn(bar);

  /// 当前表面色是不是浅底（选中态该铺实心色块）。
  bool get _isLightSurface => surface.computeLuminance() >= 0.5;
  final Color star;
  final Color danger;
  final Color success;
  final Brightness brightness;

  final double radius;
  final double tileRadius;
  final double gridGap;
  final bool gridLines;
  final bool glass;
  final bool paper;
  final bool hardEdges;
  final bool mono;
  final bool serif;
  final bool bigTitle;

  bool get isDark => brightness == Brightness.dark;

  /// 主题的字体族。
  ///
  /// 「霓虹工作台」要等宽数字、「暖调胶片」要衬线数字、光线框要等宽坐标——
  /// 这些是主题性格的一半，光改颜色是看不出来的。
  ///
  /// 只使用随包分发的两套 SIL OFL 1.1 字体（见 pubspec 的 fonts 段）：
  /// [kMonoFamily] = IBM Plex Mono、[kSerifFamily] = Noto Serif。
  /// 不写 `monospace` / `serif` 这类通用族名——它们最终落到哪套字体由厂商
  /// ROM 决定，既不可控也无从确认许可。中文两套字体都没有字形，统一走
  /// [kCjkFallback] 回退到系统无衬线中文字体，保证不会出现豆腐块。
  String? get fontFamily {
    if (mono) return kMonoFamily;
    if (serif) return kSerifFamily;
    return null;
  }

  /// 等宽族名（内嵌，IBM Plex Mono，SIL OFL 1.1）。
  static const String kMonoFamily = 'IBMPlexMono';

  /// 衬线族名（内嵌，Noto Serif，SIL OFL 1.1）。
  static const String kSerifFamily = 'NotoSerif';

  /// 内嵌字体只覆盖拉丁与数字，中文交给系统。
  ///
  /// `sans-serif` 是 Android 的通用族名，必然存在且指向 Noto Sans CJK
  /// （思源黑体，SIL OFL 1.1）；在 iOS / macOS 上该族名不存在，
  /// Skia 会跳过它继续用系统默认字体，不会报错也不会显示异常。
  static const List<String> kCjkFallback = <String>['sans-serif'];

  Color get accentSoft => accent.withValues(alpha: 0.14);

  Color get accentBlockSoft => accentBlock.withValues(alpha: 0.16);

  /// 选中态的淡底色（比 [highlight] 更淡，用于大面积背景）。
  Color get highlightSoft => highlight.withValues(alpha: 0.16);

  AppTheme copyWith({
    AppThemeId? id,
    String? name,
    String? summary,
    AppLayout? layout,
    List<Color>? swatches,
    Color? bg,
    Color? surface,
    Color? bar,
    Color? chip,
    Color? line,
    Color? border,
    Color? text,
    Color? subtext,
    Color? faint,
    Color? accent,
    Color? accentBlock,
    Color? onAccent,
    Color? highlight,
    Color? photoBg,
    Color? star,
    Color? danger,
    Color? success,
    Brightness? brightness,
    double? radius,
    double? tileRadius,
    double? gridGap,
    bool? gridLines,
    bool? glass,
    bool? paper,
    bool? hardEdges,
    bool? mono,
    bool? serif,
    bool? bigTitle,
  }) {
    return AppTheme(
      id: id ?? this.id,
      name: name ?? this.name,
      summary: summary ?? this.summary,
      layout: layout ?? this.layout,
      swatches: swatches ?? this.swatches,
      bg: bg ?? this.bg,
      surface: surface ?? this.surface,
      bar: bar ?? this.bar,
      chip: chip ?? this.chip,
      line: line ?? this.line,
      border: border ?? this.border,
      text: text ?? this.text,
      subtext: subtext ?? this.subtext,
      faint: faint ?? this.faint,
      accent: accent ?? this.accent,
      accentBlock: accentBlock ?? this.accentBlock,
      onAccent: onAccent ?? this.onAccent,
      highlight: highlight ?? this.highlight,
      photoBg: photoBg ?? this.photoBg,
      star: star ?? this.star,
      danger: danger ?? this.danger,
      success: success ?? this.success,
      brightness: brightness ?? this.brightness,
      radius: radius ?? this.radius,
      tileRadius: tileRadius ?? this.tileRadius,
      gridGap: gridGap ?? this.gridGap,
      gridLines: gridLines ?? this.gridLines,
      glass: glass ?? this.glass,
      paper: paper ?? this.paper,
      hardEdges: hardEdges ?? this.hardEdges,
      mono: mono ?? this.mono,
      serif: serif ?? this.serif,
      bigTitle: bigTitle ?? this.bigTitle,
    );
  }

  /// 生成同一风格的另一种明度。
  ///
  /// 保留色相、强调色的角色和框架形态，只重算背景/表面/文字/语义色的亮度：
  /// 深色版把纸底压成炭黑，浅色版把炭黑翻成纸白，强调色自动调整到可读区间。
  /// 主题原本就是这个明度时直接返回自身，避免无谓重算。
  AppTheme forBrightness(Brightness target) {
    if (target == brightness) return _ensureReadable();
    // 方案一：每种仪器的另一明度都有**手调的**完整色板（不是 HSL 整体翻转）。
    // 深色蓝图翻浅要保住晒图蓝，暖调胶片翻深要保住暖炭——这些性格是仪器
    // 身份的一部分，自动推导会把它们全部洗成同一个灰白工具皮肤。
    for (final m in _mirrorTokens) {
      if (m.id == id && m.brightness == target) {
        return copyWith(
          brightness: target,
          bg: m.bg,
          surface: m.surface,
          bar: m.bar,
          chip: m.chip,
          line: m.line,
          border: m.border,
          text: m.text,
          subtext: m.subtext,
          faint: m.faint,
          accent: m.accent,
          accentBlock: m.accentBlock,
          onAccent: m.onAccent,
          highlight: m.highlight,
          photoBg: m.photoBg,
          star: m.star,
          danger: m.danger,
          success: m.success,
        )._ensureReadable();
      }
    }
    // 兜底：镜像表漏配时仍可切明度（测试会盯住表必须配齐 8 条）。
    final dark = target == Brightness.dark;
    final acc = _tone(accent,
        dark: dark, darkL: 0.68, lightL: 0.42, sMax: 0.92);
    return copyWith(
      brightness: target,
      bg: _tone(bg, dark: dark, darkL: 0.045, lightL: 0.965, sMax: 0.42),
      surface: _tone(surface,
          dark: dark, darkL: 0.085, lightL: 0.995, sMax: 0.28),
      bar: _tone(bar, dark: dark, darkL: 0.06, lightL: 0.93, sMax: 0.34),
      chip: _tone(chip, dark: dark, darkL: 0.14, lightL: 0.915, sMax: 0.30),
      line: _tone(line, dark: dark, darkL: 0.21, lightL: 0.86, sMax: 0.30),
      border: _tone(border,
          dark: dark, darkL: 0.27, lightL: 0.76, sMax: 0.32),
      text: _tone(text, dark: dark, darkL: 0.95, lightL: 0.105, sMax: 0.14),
      subtext: _tone(subtext,
          dark: dark, darkL: 0.67, lightL: 0.40, sMax: 0.18),
      faint: _tone(faint, dark: dark, darkL: 0.50, lightL: 0.55, sMax: 0.16),
      photoBg: _tone(photoBg,
          dark: dark, darkL: 0.10, lightL: 0.94, sMax: 0.14),
      accent: acc,
      // accentBlock 是「保留的品牌色块」，明度翻转时按契约保持原样。
      accentBlock: accentBlock,
      onAccent: _onColorOf(acc),
      highlight: _tone(highlight,
          dark: dark, darkL: 0.72, lightL: 0.52, sMax: 0.95),
      star: _tone(star, dark: dark, darkL: 0.66, lightL: 0.50, sMax: 0.95),
      danger: _tone(danger,
          dark: dark, darkL: 0.64, lightL: 0.47, sMax: 0.82),
      success: _tone(success,
          dark: dark, darkL: 0.62, lightL: 0.40, sMax: 0.62),
    )._ensureReadable();
  }

  /// 把整套令牌校正到「读得清」的下限。
  ///
  /// 主题是手写的色值，凭手感挑出来的墨色只对自己那张效果图成立：把同一套
  /// 色搬到另一种明度上（`forBrightness`），浅底上的柠檬绿、亮黄星标、
  /// 灰白副标题就会掉到 1.0–3.0 对比度。与其逐个主题手调 16 种组合，不如
  /// 在出口处统一兜底一次——手写值仍是设计意图，只有够不着下限的才被推。
  ///
  /// 下限取 WCAG AA：正文 7（高于 AA 的 4.5，因为这是密集小字界面）、
  /// 次要文字 4.5、提示字 3.2、语义色 3.0–3.5。
  AppTheme _ensureReadable() {
    // 墨色会落在卡片 / 胶囊 / 页面底三种底上，逐个校正到全部达标。
    //
    // **故意不含 bar**：编辑部网格的底栏是纯黑、页面是纸白，同一个灰色
    // 不可能同时在两边都达标（往黑那边提亮就在纸上糊，反之亦然）。底栏
    // 自己的前景交给 [barInk] 按 bar 现算。
    Color onAll(Color ink, double min) {
      final bgs = [surface, chip, bg];
      var out = ink;
      for (var pass = 0; pass < 3; pass++) {
        for (final b in bgs) {
          out = readableOn(out, b, min: min);
        }
      }
      return out;
    }

    final nextText = readableOn(text, bg, min: 7);
    final nextSubtext = onAll(subtext, 4.5);
    final nextFaint = onAll(faint, 3.2);
    final nextAccent = onAll(accent, 3.0);
    final nextStar = onAll(star, 3.2);
    final nextDanger = readableOn(danger, surface, min: 3.5);
    final nextSuccess = onAll(success, 3.0);
    final nextOnAccent = _onColorOf(accent);
    // 本来就达标就返回自身：同明度调用要拿到同一个实例（测试钉着这条），
    // 也免得每帧复制出一堆等价对象。
    if (nextText == text &&
        nextSubtext == subtext &&
        nextFaint == faint &&
        nextAccent == accent &&
        nextStar == star &&
        nextDanger == danger &&
        nextSuccess == success &&
        nextOnAccent == onAccent) {
      return this;
    }
    return copyWith(
      text: nextText,
      subtext: nextSubtext,
      faint: nextFaint,
      accent: nextAccent,
      star: nextStar,
      danger: nextDanger,
      success: nextSuccess,
      onAccent: nextOnAccent,
    );
  }

  /// 全 App 的 Material 主题。页面内部的细粒度样式走 [appTheme] 令牌。
  ThemeData get material {
    final scheme = ColorScheme.fromSeed(
      seedColor: accent,
      brightness: brightness,
    ).copyWith(
      surface: surface,
      primary: accent,
      onPrimary: onAccent,
      onSurface: text,
      outline: border,
      error: danger,
    );
    return ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      // 字体族跟着主题走：等宽 / 衬线是主题性格的一半。
      // fallback 兜住中文：内嵌字体只覆盖拉丁与数字。
      fontFamily: fontFamily,
      fontFamilyFallback: kCjkFallback,
      scaffoldBackgroundColor: bg,
      canvasColor: bg,
      dividerColor: line,
      // 页面进出统一走「淡入 + 轻微右滑」。详见 [SlideFadePageTransitionsBuilder]。
      pageTransitionsTheme: const PageTransitionsTheme(
        builders: {
          TargetPlatform.android: SlideFadePageTransitionsBuilder(),
          TargetPlatform.iOS: SlideFadePageTransitionsBuilder(),
          TargetPlatform.macOS: SlideFadePageTransitionsBuilder(),
          TargetPlatform.linux: SlideFadePageTransitionsBuilder(),
          TargetPlatform.windows: SlideFadePageTransitionsBuilder(),
          TargetPlatform.fuchsia: SlideFadePageTransitionsBuilder(),
        },
      ),
      iconTheme: IconThemeData(color: text, size: 20),
      appBarTheme: AppBarTheme(
        backgroundColor: bg,
        foregroundColor: text,
        elevation: 0,
        centerTitle: true,
        iconTheme: IconThemeData(color: text, size: 20),
        titleTextStyle: TextStyle(
          color: text,
          fontSize: bigTitle ? 19 : 16,
          fontWeight: bigTitle ? FontWeight.w800 : FontWeight.w600,
          letterSpacing: bigTitle ? -0.6 : 0,
          fontFamily: fontFamily,
          fontFamilyFallback: kCjkFallback,
        ),
      ),
      popupMenuTheme: PopupMenuThemeData(
        color: surface,
        elevation: 6,
        textStyle: TextStyle(
          color: text,
          fontSize: 12,
          fontFamily: fontFamily,
          fontFamilyFallback: kCjkFallback,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        backgroundColor: bar,
        indicatorColor: highlightSoft,
        labelTextStyle: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
            // 底栏自成一色，前景按它现算，别拿纸白底上的墨色直接用。
            color: selected
                ? readableOn(highlight, bar, min: 4.5)
                : inkOn(bar).subtext,
          );
        }),
        iconTheme: WidgetStateProperty.resolveWith((states) {
          final selected = states.contains(WidgetState.selected);
          return IconThemeData(size: 24, color: selected ? highlight : subtext);
        }),
      ),
      textSelectionTheme: TextSelectionThemeData(
        cursorColor: accent,
        selectionColor: highlightSoft,
      ),
      progressIndicatorTheme: ProgressIndicatorThemeData(color: accent),
    );
  }
}

/// 页面切换动画：新页面淡入 + 从右侧轻微滑入，旧页面保持静止。
///
/// 为什么不用 Android 默认的 `ZoomPageTransitionsBuilder`：它会把**两个页面
/// 一起缩放**，编辑页那种「大图 + 片元着色器 + 曲线 LUT」的页面在缩放的每一帧
/// 都要重新合成整棵子树，真机上直接掉帧——观感就是「先缩小一下，然后卡住」。
/// 这里只对即将上场的页面做位移（0.06 屏宽）与透明度渐变，离场的页面不参与
/// 变换，交给系统直接出栈，成本低一个量级，看起来也更像原生相册。
class SlideFadePageTransitionsBuilder extends PageTransitionsBuilder {
  const SlideFadePageTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    // 首页（底部两个 Tab 的宿主）不做进场动画，避免冷启动多闪一下。
    if (route.isFirst) return child;
    // 用 Tween.drive 而不是 CurvedAnimation：后者需要 dispose，
    // 在 buildTransitions 里创建容易漏掉。
    final curved = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    return SlideTransition(
      position: Tween<Offset>(
        begin: const Offset(0.06, 0),
        end: Offset.zero,
      ).animate(curved),
      child: FadeTransition(opacity: curved, child: child),
    );
  }
}

/// 8 套预设。色值来自设计稿里的色卡。
class AppThemes {
  AppThemes._();

  static const all = <AppTheme>[
    AppTheme(
      id: AppThemeId.quietDarkroom,
      name: '静默暗室',
      summary: '暗房安全灯计时器：炭黑机箱，一束琥珀标出当前旋钮，刻度稀疏长刻。',
      layout: AppLayout.minimal,
      swatches: [Color(0xFF0B0C0E), Color(0xFF191B1E), Color(0xFFF3F2EE), Color(0xFFE8A34A)],
      bg: Color(0xFF0B0C0E),
      surface: Color(0xFF191B1E),
      bar: Color(0xFF101112),
      chip: Color(0xFF222428),
      line: Color(0xFF2A2C30),
      border: Color(0xFF3A3D42),
      text: Color(0xFFF5F4F0),
      subtext: Color(0xFF8B8F94),
      faint: Color(0xFF73777C),
      accent: Color(0xFFE8A34A),
      accentBlock: Color(0xFFE8A34A),
      onAccent: Color(0xFF101010),
      highlight: Color(0xFFE8A34A),
      photoBg: Color(0xFF151618),
      star: Color(0xFFFFC53D),
      danger: Color(0xFFFF6B6B),
      success: Color(0xFF5BD18A),
      brightness: Brightness.dark,
      radius: 20,
      tileRadius: 2,
      gridGap: 2,
      gridLines: false,
      glass: false,
      paper: false,
      hardEdges: false,
      mono: false,
      serif: false,
      bigTitle: false,
    ),
    AppTheme(
      id: AppThemeId.liquidGlass,
      name: '液态玻璃',
      summary: '频谱分析仪：深紫玻璃罩下蓝紫与薄荷的频谱在流动，刻度带辉光。',
      layout: AppLayout.glass,
      swatches: [Color(0xFF15142B), Color(0xFF7C6BFF), Color(0xFF69E6D0), Color(0xFFF6F4FF)],
      bg: Color(0xFF15142B),
      surface: Color(0xFF232047),
      bar: Color(0xFF1A1836),
      chip: Color(0xFF2E2A55),
      line: Color(0xFF3B356B),
      border: Color(0xFF4A4382),
      text: Color(0xFFF6F4FF),
      subtext: Color(0xFFC9C4E8),
      faint: Color(0xFF9C96C8),
      accent: Color(0xFFA48FFF),
      accentBlock: Color(0xFF7C6BFF),
      onAccent: Color(0xFF15142B),
      highlight: Color(0xFFA48FFF),
      photoBg: Color(0xFF1C1A3B),
      star: Color(0xFFFFC53D),
      danger: Color(0xFFFF8A7A),
      success: Color(0xFF69E6D0),
      brightness: Brightness.dark,
      radius: 22,
      tileRadius: 16,
      gridGap: 8,
      gridLines: false,
      glass: true,
      paper: false,
      hardEdges: false,
      mono: false,
      serif: false,
      bigTitle: false,
    ),
    AppTheme(
      id: AppThemeId.swissEditorial,
      name: '编辑部网格',
      summary: '印刷打样对位仪：纸白底、粗黑对位线，柠檬绿是唯一套准标记，方格刻度。',
      layout: AppLayout.editorial,
      swatches: [Color(0xFFF3F1EA), Color(0xFF111111), Color(0xFFD8FF3E), Color(0xFF85837C)],
      bg: Color(0xFFF3F1EA),
      surface: Color(0xFFFFFFFF),
      bar: Color(0xFF111111),
      chip: Color(0xFFE5E3DB),
      line: Color(0xFFC9C7BF),
      border: Color(0xFF111111),
      text: Color(0xFF111111),
      subtext: Color(0xFF605E58),
      faint: Color(0xFF62605A),
      accent: Color(0xFF111111),
      accentBlock: Color(0xFFD8FF3E),
      onAccent: Color(0xFFF3F1EA),
      // 柠檬绿是这套主题唯一的高光色：选中态铺它，才看得出「哪一项在生效」。
      highlight: Color(0xFFD8FF3E),
      photoBg: Color(0xFFE5E3DB),
      star: Color(0xFF111111),
      danger: Color(0xFFD0342C),
      success: Color(0xFF2F7D4F),
      brightness: Brightness.light,
      radius: 2,
      tileRadius: 0,
      gridGap: 5,
      gridLines: false,
      glass: false,
      paper: false,
      hardEdges: true,
      mono: true,
      serif: false,
      bigTitle: true,
    ),
    AppTheme(
      id: AppThemeId.neonUtility,
      name: '霓虹工作台',
      summary: '逻辑分析仪：荧光绿方波与状态灯跳动，刻度密到像一整排通道。',
      layout: AppLayout.utility,
      swatches: [Color(0xFF0E110F), Color(0xFFB8FF2E), Color(0xFF2A312B), Color(0xFFFF7A45)],
      bg: Color(0xFF0E110F),
      surface: Color(0xFF1A201B),
      bar: Color(0xFF141814),
      chip: Color(0xFF232A24),
      line: Color(0xFF2A312B),
      border: Color(0xFF3A433B),
      text: Color(0xFFE9EFE7),
      subtext: Color(0xFF9BA79A),
      faint: Color(0xFF89968A),
      accent: Color(0xFFB8FF2E),
      accentBlock: Color(0xFFB8FF2E),
      onAccent: Color(0xFF0E110F),
      highlight: Color(0xFFB8FF2E),
      photoBg: Color(0xFF171C18),
      star: Color(0xFFFFD66B),
      danger: Color(0xFFFF7A45),
      success: Color(0xFF5BD18A),
      brightness: Brightness.dark,
      radius: 2,
      tileRadius: 0,
      gridGap: 3,
      gridLines: false,
      glass: false,
      paper: false,
      hardEdges: true,
      mono: true,
      serif: false,
      bigTitle: false,
    ),
    AppTheme(
      id: AppThemeId.neoAnalog,
      name: '暖调胶片',
      summary: '胶片测光表：暖米相纸面板，橙红指针在弧形刻度上摆动，衬线读数。',
      layout: AppLayout.analog,
      swatches: [Color(0xFFF3EADB), Color(0xFF2B211B), Color(0xFFE2673C), Color(0xFFB9A891)],
      bg: Color(0xFFF3EADB),
      surface: Color(0xFFFBF6EC),
      bar: Color(0xFFE8DCC8),
      chip: Color(0xFFEDE1CD),
      line: Color(0xFFD9CAB4),
      border: Color(0xFFC9B79E),
      text: Color(0xFF2B211B),
      subtext: Color(0xFF72604C),
      faint: Color(0xFF72604C),
      accent: Color(0xFFB4461F),
      accentBlock: Color(0xFFE2673C),
      onAccent: Color(0xFFFFFFFF),
      highlight: Color(0xFFB8431A),
      photoBg: Color(0xFFE8DCC8),
      star: Color(0xFFB4461F),
      danger: Color(0xFFA8332B),
      success: Color(0xFF3F6E3D),
      brightness: Brightness.light,
      radius: 8,
      tileRadius: 6,
      gridGap: 9,
      gridLines: false,
      glass: false,
      paper: true,
      hardEdges: false,
      mono: false,
      serif: true,
      bigTitle: false,
    ),
    AppTheme(
      id: AppThemeId.softLight,
      name: '柔光极简',
      summary: '实验室读数仪：近白台面，极细的柔蓝刻度只在读数处轻轻亮起。',
      layout: AppLayout.soft,
      swatches: [Color(0xFFFAFAF8), Color(0xFFEDF1F6), Color(0xFF3B5BDB), Color(0xFF1B1F26)],
      bg: Color(0xFFFAFAF8),
      surface: Color(0xFFFFFFFF),
      bar: Color(0xFFFFFFFF),
      chip: Color(0xFFEDF1F6),
      line: Color(0xFFE4E9F0),
      border: Color(0xFFD7DEE9),
      text: Color(0xFF1B1F26),
      subtext: Color(0xFF5C6B80),
      faint: Color(0xFF5C6B80),
      accent: Color(0xFF2E4FB8),
      accentBlock: Color(0xFF3B5BDB),
      onAccent: Color(0xFFFFFFFF),
      highlight: Color(0xFF3B5BDB),
      photoBg: Color(0xFFEDF1F6),
      star: Color(0xFF9A6E00),
      danger: Color(0xFFC43535),
      success: Color(0xFF237A51),
      brightness: Brightness.light,
      radius: 18,
      tileRadius: 14,
      gridGap: 10,
      gridLines: false,
      glass: false,
      paper: false,
      hardEdges: false,
      mono: false,
      serif: false,
      bigTitle: false,
    ),
    AppTheme(
      id: AppThemeId.cinematic,
      name: '影院沉浸',
      summary: '电影调色台：近黑银幕前，极细暖白字与一排朱红片孔刻线。',
      layout: AppLayout.cinematic,
      swatches: [Color(0xFF08090A), Color(0xFFF5F1E9), Color(0xFFFF4D3D), Color(0xFF2A2C2E)],
      bg: Color(0xFF08090A),
      surface: Color(0xFF17181A),
      bar: Color(0xFF0C0D0E),
      chip: Color(0xFF1D1F20),
      line: Color(0xFF2A2C2E),
      border: Color(0xFF3A3C3E),
      text: Color(0xFFF5F1E9),
      subtext: Color(0xFFA6A5A0),
      faint: Color(0xFF8A8984),
      accent: Color(0xFFFF5545),
      accentBlock: Color(0xFFFF4D3D),
      onAccent: Color(0xFF08090A),
      highlight: Color(0xFFFF4D3D),
      photoBg: Color(0xFF101112),
      star: Color(0xFFFFD66B),
      danger: Color(0xFFFF6B6B),
      success: Color(0xFF5BD18A),
      brightness: Brightness.dark,
      radius: 2,
      tileRadius: 0,
      gridGap: 4,
      gridLines: false,
      glass: false,
      paper: false,
      hardEdges: false,
      mono: true,
      serif: false,
      bigTitle: true,
    ),
    AppTheme(
      id: AppThemeId.blueprint,
      name: '蓝图线框',
      summary: '示波器／坐标测量仪：深蓝晒图纸上青色线框与准星刻度铺满。',
      layout: AppLayout.blueprint,
      swatches: [Color(0xFF0B1E33), Color(0xFF9FD8E8), Color(0xFF35D0E0), Color(0xFFFF9A6C)],
      bg: Color(0xFF0B1E33),
      surface: Color(0xFF102942),
      bar: Color(0xFF0D2439),
      chip: Color(0xFF14304A),
      line: Color(0xFF1E4A63),
      border: Color(0xFF2C6280),
      text: Color(0xFFE8F3F7),
      subtext: Color(0xFF9FD8E8),
      faint: Color(0xFF8ABFD2),
      accent: Color(0xFF35D0E0),
      accentBlock: Color(0xFF35D0E0),
      onAccent: Color(0xFF0B1E33),
      highlight: Color(0xFF35D0E0),
      photoBg: Color(0xFF0E2540),
      star: Color(0xFFFFD66B),
      danger: Color(0xFFFF9A6C),
      success: Color(0xFF5BD18A),
      brightness: Brightness.dark,
      radius: 0,
      tileRadius: 0,
      gridGap: 6,
      gridLines: true,
      glass: false,
      paper: false,
      hardEdges: true,
      mono: true,
      serif: false,
      bigTitle: false,
    ),
  ];

  static AppTheme byId(AppThemeId id) =>
      all.firstWhere((t) => t.id == id, orElse: () => all.first);

  static AppThemeId? idFromName(String? name) {
    if (name == null) return null;
    for (final id in AppThemeId.values) {
      if (id.name == name) return id;
    }
    return null;
  }
}

/// 仪器主题在「非原生明度」下的手调色板。
///
/// 8 套主题 × 2 明度 = 16 组，全部逐色按 WCAG 实算过：正文 ≥7、副标题 ≥4.5、
/// 提示 ≥3.2、强调 ≥3。深色蓝图翻浅仍是晒图蓝，暖调胶片翻深仍是暖炭——
/// 自动 HSL 翻转会把这些性格洗掉，所以每种仪器的另一面都单独写在这里。
class _MirrorTokens {
  const _MirrorTokens({
    required this.id,
    required this.brightness,
    required this.bg,
    required this.surface,
    required this.bar,
    required this.chip,
    required this.line,
    required this.border,
    required this.text,
    required this.subtext,
    required this.faint,
    required this.accent,
    required this.accentBlock,
    required this.onAccent,
    required this.highlight,
    required this.photoBg,
    required this.star,
    required this.danger,
    required this.success,
  });

  final AppThemeId id;
  final Brightness brightness;
  final Color bg;
  final Color surface;
  final Color bar;
  final Color chip;
  final Color line;
  final Color border;
  final Color text;
  final Color subtext;
  final Color faint;
  final Color accent;
  final Color accentBlock;
  final Color onAccent;
  final Color highlight;
  final Color photoBg;
  final Color star;
  final Color danger;
  final Color success;
}

const _mirrorTokens = <_MirrorTokens>[
  // 静默暗室 · 浅色：安全灯关掉后的校色台，琥珀压深成可读墨色。
  _MirrorTokens(id: AppThemeId.quietDarkroom, brightness: Brightness.light,
    bg: Color(0xFFF2F1ED), surface: Color(0xFFFFFFFF), bar: Color(0xFFE6E5E0),
    chip: Color(0xFFECEBE6), line: Color(0xFFCFCEC7), border: Color(0xFFA8A69E),
    text: Color(0xFF141414), subtext: Color(0xFF565851), faint: Color(0xFF6E7069),
    accent: Color(0xFF8A5A12), accentBlock: Color(0xFFE8A34A),
    onAccent: Color(0xFFFFFFFF), highlight: Color(0xFFC7842A),
    photoBg: Color(0xFFE8E7E2), star: Color(0xFFB87F10),
    danger: Color(0xFFA82424), success: Color(0xFF1F6B42)),
  // 液态玻璃 · 浅色：白天的玻璃展柜，蓝紫压深、薄荷退到背景。
  _MirrorTokens(id: AppThemeId.liquidGlass, brightness: Brightness.light,
    bg: Color(0xFFF1EFFB), surface: Color(0xFFFFFFFF), bar: Color(0xFFE6E2F6),
    chip: Color(0xFFE9E5F8), line: Color(0xFFD3CDF0), border: Color(0xFFAFA6DE),
    text: Color(0xFF191633), subtext: Color(0xFF55507A), faint: Color(0xFF6D6890),
    accent: Color(0xFF5B45C4), accentBlock: Color(0xFF7C6BFF),
    onAccent: Color(0xFFFFFFFF), highlight: Color(0xFF6E5AE0),
    photoBg: Color(0xFFE8E4F6), star: Color(0xFF8A6200),
    danger: Color(0xFFA32E2E), success: Color(0xFF17725C)),
  // 编辑部网格 · 深色：夜间打样台，墨黑翻成纸白，柠檬绿仍是唯一高光。
  _MirrorTokens(id: AppThemeId.swissEditorial, brightness: Brightness.dark,
    bg: Color(0xFF111111), surface: Color(0xFF1A1A1A), bar: Color(0xFF000000),
    chip: Color(0xFF232323), line: Color(0xFF353535), border: Color(0xFF6A6A62),
    text: Color(0xFFF7F6F1), subtext: Color(0xFFB8B6AE), faint: Color(0xFF929088),
    accent: Color(0xFFF7F6F1), accentBlock: Color(0xFFD8FF3E),
    onAccent: Color(0xFF111111), highlight: Color(0xFFD8FF3E),
    photoBg: Color(0xFF151515), star: Color(0xFFF7F6F1),
    danger: Color(0xFFFF6B5E), success: Color(0xFF66C48A)),
  // 霓虹工作台 · 浅色：白天的实验室台面，荧光绿压深仍认得出是那支绿。
  _MirrorTokens(id: AppThemeId.neonUtility, brightness: Brightness.light,
    bg: Color(0xFFF1F5EE), surface: Color(0xFFFFFFFF), bar: Color(0xFFE4EBE1),
    chip: Color(0xFFE8EFE5), line: Color(0xFFCCD8C8), border: Color(0xFF9CAD98),
    text: Color(0xFF121A10), subtext: Color(0xFF4C5A48), faint: Color(0xFF647260),
    accent: Color(0xFF3F6B00), accentBlock: Color(0xFFB8FF2E),
    onAccent: Color(0xFFFFFFFF), highlight: Color(0xFF5B8F0A),
    photoBg: Color(0xFFE5EDE2), star: Color(0xFF856000),
    danger: Color(0xFFA32E1A), success: Color(0xFF1D6B42)),
  // 暖调胶片 · 深色：夜间暗房，暖米翻成暖炭，不洗成冷灰。
  _MirrorTokens(id: AppThemeId.neoAnalog, brightness: Brightness.dark,
    bg: Color(0xFF1E1712), surface: Color(0xFF2B211B), bar: Color(0xFF150F0C),
    chip: Color(0xFF352A21), line: Color(0xFF4A3B2E), border: Color(0xFF6B5542),
    text: Color(0xFFFBF3E5), subtext: Color(0xFFCDBBA1), faint: Color(0xFFAC9A81),
    accent: Color(0xFFF09A6B), accentBlock: Color(0xFFE2673C),
    onAccent: Color(0xFF1E1712), highlight: Color(0xFFE8753F),
    photoBg: Color(0xFF241C16), star: Color(0xFFF0B860),
    danger: Color(0xFFFF7A65), success: Color(0xFF7DBB74)),
  // 柔光极简 · 深色：夜间柔光台，极浅层次换成极深的同色阶。
  _MirrorTokens(id: AppThemeId.softLight, brightness: Brightness.dark,
    bg: Color(0xFF14171C), surface: Color(0xFF1C2026), bar: Color(0xFF0F1216),
    chip: Color(0xFF242930), line: Color(0xFF343B45), border: Color(0xFF4A5462),
    text: Color(0xFFF2F5F9), subtext: Color(0xFFB9C4D4), faint: Color(0xFF98A5B8),
    accent: Color(0xFF8FA9E8), accentBlock: Color(0xFF3B5BDB),
    onAccent: Color(0xFF10141A), highlight: Color(0xFF7C9BE8),
    photoBg: Color(0xFF181C22), star: Color(0xFFD6B050),
    danger: Color(0xFFFF7A7A), success: Color(0xFF63C295)),
  // 影院沉浸 · 浅色：白天审片室，朱红压深成砖红，暖白字翻成暖墨。
  _MirrorTokens(id: AppThemeId.cinematic, brightness: Brightness.light,
    bg: Color(0xFFF5F2EC), surface: Color(0xFFFFFFFF), bar: Color(0xFFE9E6DF),
    chip: Color(0xFFEDEAE3), line: Color(0xFFD6D2C8), border: Color(0xFFAAA69C),
    text: Color(0xFF171513), subtext: Color(0xFF57534C), faint: Color(0xFF6F6B63),
    accent: Color(0xFFAB2518), accentBlock: Color(0xFFFF4D3D),
    onAccent: Color(0xFFFFFFFF), highlight: Color(0xFFC43222),
    photoBg: Color(0xFFEAE7E0), star: Color(0xFF8A5F00),
    danger: Color(0xFFA32118), success: Color(0xFF1F6B42)),
  // 蓝图线框 · 浅色：白天晒图校样，深蓝翻成浅蓝纸，青色压深到可读。
  _MirrorTokens(id: AppThemeId.blueprint, brightness: Brightness.light,
    bg: Color(0xFFEAF3F8), surface: Color(0xFFFFFFFF), bar: Color(0xFFDCEAF2),
    chip: Color(0xFFE0EFF6), line: Color(0xFFC1DAE7), border: Color(0xFF8FB8CC),
    text: Color(0xFF0C2637), subtext: Color(0xFF3F6478), faint: Color(0xFF5C7D90),
    accent: Color(0xFF0B6E80), accentBlock: Color(0xFF35D0E0),
    onAccent: Color(0xFFFFFFFF), highlight: Color(0xFF138EA3),
    photoBg: Color(0xFFE2EFF6), star: Color(0xFF8A6200),
    danger: Color(0xFFB03327), success: Color(0xFF1C6E4C)),
];

/// 把颜色换到目标明度：保留色相，限制饱和度，避免生成刺眼的荧光色。
Color _tone(
  Color c, {
  required bool dark,
  required double darkL,
  required double lightL,
  required double sMax,
}) {
  final hsl = HSLColor.fromColor(c);
  return hsl
      .withLightness((dark ? darkL : lightL).clamp(0.0, 1.0).toDouble())
      .withSaturation(hsl.saturation.clamp(0.0, sMax).toDouble())
      .toColor();
}

/// 在给定底色上挑一个前景色：拿近黑与近白比对比度，谁高用谁。
Color _onColorOf(Color bg) {
  const dark = Color(0xFF101010);
  const light = Color(0xFFF8F8F6);
  final l = bg.computeLuminance();
  final contrastDark = (l + 0.05) / (dark.computeLuminance() + 0.05);
  final contrastLight = (light.computeLuminance() + 0.05) / (l + 0.05);
  return contrastDark >= contrastLight ? dark : light;
}

/// 全局界面状态：当前主题 + 当前底部标签。
///
/// 用 ChangeNotifier 而不是引入第三方状态管理；main.dart 监听它重建
/// MaterialApp，页面内的颜色统一走顶层 [appTheme] getter。
class AppState extends ChangeNotifier {
  AppState._();

  static final AppState instance = AppState._();

  ThemePersistence _storage = FileThemeStore();
  AppThemeId _themeId = AppThemeId.quietDarkroom;
  AppAppearance _appearance = AppAppearance.system;
  Brightness _systemBrightness = Brightness.dark;
  int _tabIndex = 0;
  bool _loaded = false;

  /// 调整参数时的震动反馈。默认开，「我的」页可以关掉。
  bool _haptics = true;

  AppThemeId get themeId => _themeId;
  AppAppearance get appearance => _appearance;
  Brightness get systemBrightness => _systemBrightness;

  /// 外观模式解析出的实际明度：浅色/深色强制，跟随系统读最近一次系统广播。
  Brightness get effectiveBrightness => switch (_appearance) {
        AppAppearance.light => Brightness.light,
        AppAppearance.dark => Brightness.dark,
        AppAppearance.system => _systemBrightness,
      };

  /// 当前生效的主题（已经按外观模式解析过明度）。
  ///
  /// 缓存一份：`forBrightness` 现在会逐档校正对比度（十几次 HSL 遍历），
  /// 而 [appTheme] 在一帧里会被几十个 widget 读到，现算就是几十倍白工。
  /// 缓存键是「主题 id + 实际明度」，任何一项变了自然重建。
  AppTheme get theme {
    final b = effectiveBrightness;
    final cached = _themeCache;
    if (cached != null && _cachedId == _themeId && _cachedBrightness == b) {
      return cached;
    }
    final t = AppThemes.byId(_themeId).forBrightness(b);
    _themeCache = t;
    _cachedId = _themeId;
    _cachedBrightness = b;
    return t;
  }

  AppTheme? _themeCache;
  AppThemeId? _cachedId;
  Brightness? _cachedBrightness;

  int get tabIndex => _tabIndex;
  bool get loaded => _loaded;

  /// 编辑时是否震动（全局）。
  bool get haptics => _haptics;

  /// 测试里替换成内存实现，避免碰真机文件。
  set storage(ThemePersistence value) => _storage = value;

  Future<void> load() async {
    final prefs = await _storage.load();
    if (prefs != null) {
      final savedTheme = AppThemes.idFromName(prefs.theme);
      if (savedTheme != null) _themeId = savedTheme;
      for (final a in AppAppearance.values) {
        if (a.name == prefs.appearance) _appearance = a;
      }
      _haptics = prefs.haptics ?? true;
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> selectTheme(AppThemeId id) async {
    if (id == _themeId) return;
    _themeId = id;
    notifyListeners();
    await _persist();
  }

  Future<void> selectAppearance(AppAppearance value) async {
    if (value == _appearance) return;
    _appearance = value;
    notifyListeners();
    await _persist();
  }

  /// 系统深浅色变化。只有「跟随系统」时才需要重绘整个 App。
  void updateSystemBrightness(Brightness value) {
    if (value == _systemBrightness) return;
    _systemBrightness = value;
    if (_appearance == AppAppearance.system) notifyListeners();
  }

  Future<void> _persist() => _storage.save(ThemePrefs(
        theme: _themeId.name,
        appearance: _appearance.name,
        haptics: _haptics,
      ));

  /// 开关「调整时震动」，立刻生效并写盘。
  Future<void> setHaptics(bool value) async {
    if (value == _haptics) return;
    _haptics = value;
    notifyListeners();
    await _persist();
  }

  void selectTab(int index) {
    if (index == _tabIndex) return;
    _tabIndex = index;
    notifyListeners();
  }

  /// 仅供测试：把单例恢复到初始状态。
  void resetForTest({
    AppThemeId theme = AppThemeId.quietDarkroom,
    AppAppearance appearance = AppAppearance.system,
    Brightness systemBrightness = Brightness.dark,
    int tab = 0,
    bool haptics = true,
  }) {
    _themeId = theme;
    _appearance = appearance;
    _systemBrightness = systemBrightness;
    _tabIndex = tab;
    _haptics = haptics;
    _loaded = true;
    notifyListeners();
  }
}

/// 页面里各处直接读它，省去层层传参。
AppTheme get appTheme => AppState.instance.theme;
