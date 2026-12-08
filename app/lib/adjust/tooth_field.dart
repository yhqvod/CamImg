import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'face_features.dart';

/// 牙齿掩码：「牙齿美白」只碰牙，不碰唇红、不碰牙龈。
///
/// # 为什么要有这张图
///
/// 老做法是「嘴部椭圆 + 亮且低饱和」。两个毛病：
///
/// 1. **椭圆按眼距猜嘴的位置**（圆心 1.18 个眼距、半轴 0.52×0.20）。
///    唇厚的人、下巴长的人，下半截牙永远落在椭圆外 —— 拖到 100 只白
///    了上半截，看着像「牙上有一道横线」。
/// 2. **唇红上的润唇膏高光正好满足颜色判据**（亮、低饱和）。它还在椭圆
///    里，于是嘴角被提亮成两块白斑。
///
/// 内唇多边形解决第一件事：边界跟着真实唇形走。像素聚类解决第二件：
/// 唇红的高光落在多边形**之外**，压根不在候选里。
///
/// # 为什么用四个点而不是 MediaPipe 的二十个内唇点
///
/// 掩码是派生数据，重开编辑页时手里只有 sidecar 里的 [FaceFeatures]
/// （34 个点），没有 478 点。**预览、导出、重开编辑页必须用同一份输入**，
/// 否则「编辑页里白得刚好，导出成了另一种白」——这是这个项目里已经踩过
/// 一次的坑。所以检测也只准用这 4 个点。
///
/// 菱形对牙列是够的：牙列本身就是个横向长条，上下界是上下唇内缘、左右
/// 界是两个内嘴角，正好是菱形的四条边。
class ToothField {
  /// 分析分辨率（短边）。牙齿是低频形状，256 已经够；再大只是白花 CPU。
  static const int analysis = 256;

  /// 掩码纹理（正方形，R = 这个像素是牙的权重）。
  ///
  /// 正方形 + 归一化 uv 是刻意的：着色器直接用画面的 `tuv` 采样，不需要
  /// 知道纹理的长宽比（瑕疵图、分割掩码都是这套约定）。
  final ui.Image texture;

  /// 牙占内唇多边形的比例。只做诊断用，但很有用：
  /// 它掉了（< 0.03）多半是闭嘴照片，它快满了（> 0.85）说明判据写宽了、
  /// 把整块口腔连同牙龈都收进来了。
  final double coverage;

  const ToothField._(this.texture, this.coverage);

  /// 检测。没有脸 / 缺内唇四点 / 找不到牙（闭嘴、侧脸）都返回 null，
  /// 调用方据此把 `uToothOn` 写 0，着色器退回椭圆判据。
  static Future<ToothField?> detect({
    required ui.Image image,
    required FaceFeatures? face,
  }) async {
    final f = face;
    if (f == null || !f.isValid) return null;
    final quad = _innerLipQuad(f);
    if (quad == null) return null;

    final src = image.width >= image.height
        ? (
            w: analysis,
            h: math.max(16, (analysis * image.height / image.width).round())
          )
        : (
            w: math.max(16, (analysis * image.width / image.height).round()),
            h: analysis
          );

    final small = await _resize(image, src.w, src.h);
    if (small == null) return null;
    final bytes = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
    small.dispose();
    if (bytes == null) return null;
    final px = bytes.buffer.asUint8List();
    final n = src.w * src.h;

    // 多边形在分析图坐标下。四个点全是画面归一化 uv，所以乘宽高即可。
    final poly = [
      for (final p in quad) ui.Offset(p.dx * src.w, p.dy * src.h),
    ];
    final polyArea = _polyArea(poly);
    // 多边形太小（侧脸、嘴被挡住）：这时候任何一个像素判错都会让整块
    // 掩码落到别处，不如不做。
    if (polyArea < 24) return null;

    final luma = Float32List(n);
    final chroma = Float32List(n);
    for (var i = 0; i < n; i++) {
      final r = px[i * 4] / 255.0;
      final g = px[i * 4 + 1] / 255.0;
      final b = px[i * 4 + 2] / 255.0;
      luma[i] = 0.299 * r + 0.587 * g + 0.114 * b;
      final hi = math.max(r, math.max(g, b));
      final lo = math.min(r, math.min(g, b));
      chroma[i] = hi - lo;
    }

    // —— 只在多边形内取候选 ——
    final inside = Uint8List(n);
    var insideCount = 0;
    final hist = Int32List(64);
    for (var y = 0; y < src.h; y++) {
      for (var x = 0; x < src.w; x++) {
        if (!_inPoly(poly, x + 0.5, y + 0.5)) continue;
        final k = y * src.w + x;
        inside[k] = 1;
        insideCount++;
        hist[(luma[k] * 63).round().clamp(0, 63)]++;
      }
    }
    if (insideCount < 24) return null;

    // 多边形内亮度的中位数。用中位数而不是均值：张嘴时口腔是一块近乎
    // 全黑的洞，均值会被它拽下去，于是牙龈（本来不该白）反而过了阈值。
    var acc = 0;
    var medBin = 63;
    for (var i = 0; i < 64; i++) {
      acc += hist[i];
      if (acc * 2 >= insideCount) {
        medBin = i;
        break;
      }
    }
    final lumaMed = medBin / 63.0;

    // —— 判据 ——
    //
    // 「比这块嘴的中位亮度更亮」+「几乎无色」= 牙。两条都是**相对**判据：
    // 欠曝一档的整张脸里，牙齿照样比牙龈亮、照样没彩，绝对门限会全部失效。
    //
    // 0.34 的彩度上限：牙龈与唇红在 0.25 以上（实测唇红 0.30–0.45），
    // 牙釉质在 0.05–0.12。门限卡在它们中间，但**留了宽边**——牙缝里的
    // 阴影会带一点彩，窄门会把牙面切成一条条。
    final mask = Float32List(n);
    for (var i = 0; i < n; i++) {
      if (inside[i] == 0) continue;
      final bright = luma[i] > math.max(0.40, lumaMed * 1.06);
      final pale = chroma[i] < 0.34;
      if (bright && pale) mask[i] = 1.0;
    }

    // —— 开运算（先腐蚀后膨胀）——
    //
    // 目的不是「补牙缝」而是**去孤立点**：多边形里零星的高光（唾液反光、
    // 牙套的金属丝）会留下一两个像素的白点，美白之后是脸上的一块亮斑。
    // 牙缝本身是真实结构，保留它观感才自然——美白把缝也填白，牙就成
    // 了一块牌子。
    _erode(mask, src.w, src.h, 1);
    _dilate(mask, src.w, src.h, 1);

    // —— 取最大连通域 ——
    //
    // 上下牙列常常被一条暗缝分成两块，取最大的那块会把下牙丢掉。所以
    // 这里不按「一块」判决，而是**按面积留**：凡是面积 ≥ 最大块的 35%
    // 都留下，小碎块丢掉。两块牙列面积相近，都能过；一颗孤立的亮牙龈
    // 不可能到 35%。
    _keepLargeComponents(mask, src.w, src.h);

    var area = 0.0;
    for (var i = 0; i < n; i++) {
      area += mask[i];
    }
    final coverage = area / polyArea;
    // 太少＝闭嘴（没有牙可见），太多＝判据写宽了（把口腔全收了）。
    // 两种都不该让「牙齿」这一项去动像素。
    if (coverage < 0.04 || coverage > 0.88) return null;

    // —— 羽化 ——
    //
    // **只做一次半径 1 的 box blur**。羽化过头是这一项最容易犯的错：
    // 256 的分析分辨率下，一张真人人像的内唇只有十几像素高，牙带占其中
    // 一半——半径 1.6 连做两次（≈ 高斯 σ1.6）会把整条牙带削到 0.5，
    // 那不是柔边，是把掩码磨没了，滑杆拖满也不白。
    final soft = _blur(mask, src.w, src.h, 1.0);

    final tex = await _toTexture(soft, src.w, src.h);
    return ToothField._(tex, coverage);
  }

  /// 内唇四点组成的菱形。缺任何一点（旧文档 / 侧面 90 度）就返回 null。
  static List<ui.Offset>? _innerLipQuad(FaceFeatures f) {
    final pts = [f.lipInnerTop, f.lipInnerRight, f.lipInnerBottom, f.lipInnerLeft];
    for (final p in pts) {
      // Offset.zero 是「这一版没有这四个点」的哨兵，见 FaceFeatures 的注释。
      if (p == ui.Offset.zero) return null;
    }
    // 退化检查：四点几乎共线（侧脸到只剩一条边）时多边形面积为 0，
    // 光栅化出来是一条缝，掩码会变成沿唇线的一条白线。
    final w = (pts[1].dx - pts[3].dx).abs();
    final h = (pts[0].dy - pts[2].dy).abs();
    if (w < 0.004 || h < 0.002) return null;
    return pts;
  }

  static double _polyArea(List<ui.Offset> p) {
    var s = 0.0;
    for (var i = 0; i < p.length; i++) {
      final a = p[i];
      final b = p[(i + 1) % p.length];
      s += a.dx * b.dy - b.dx * a.dy;
    }
    return s.abs() / 2;
  }

  /// 点在多边形内：叉积同号。四点菱形走这条路比射线法便宜，也没有
  /// 「射线正好穿过顶点」那种边界特例。
  static bool _inPoly(List<ui.Offset> poly, double x, double y) {
    var pos = false;
    var neg = false;
    for (var i = 0; i < poly.length; i++) {
      final a = poly[i];
      final b = poly[(i + 1) % poly.length];
      final cross = (b.dx - a.dx) * (y - a.dy) - (b.dy - a.dy) * (x - a.dx);
      if (cross > 0) pos = true;
      if (cross < 0) neg = true;
      if (pos && neg) return false;
    }
    return true;
  }

  static void _erode(Float32List m, int w, int h, int r) {
    final src = Float32List.fromList(m);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var v = 1.0;
        for (var dy = -r; dy <= r && v > 0; dy++) {
          for (var dx = -r; dx <= r; dx++) {
            final nx = x + dx, ny = y + dy;
            if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
            final s = src[ny * w + nx];
            if (s < v) v = s;
          }
        }
        m[y * w + x] = v;
      }
    }
  }

  static void _dilate(Float32List m, int w, int h, int r) {
    final src = Float32List.fromList(m);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var v = 0.0;
        for (var dy = -r; dy <= r && v < 1; dy++) {
          for (var dx = -r; dx <= r; dx++) {
            final nx = x + dx, ny = y + dy;
            if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
            final s = src[ny * w + nx];
            if (s > v) v = s;
          }
        }
        m[y * w + x] = v;
      }
    }
  }

  /// 保留「够大」的连通域（面积 ≥ 最大块的 35%）。四邻域，显式栈。
  static void _keepLargeComponents(Float32List m, int w, int h) {
    final seen = Uint8List(w * h);
    final stack = <int>[];
    final comps = <List<int>>[];
    for (var i = 0; i < w * h; i++) {
      if (m[i] <= 0.5 || seen[i] == 1) continue;
      final comp = <int>[];
      stack
        ..clear()
        ..add(i);
      seen[i] = 1;
      while (stack.isNotEmpty) {
        final k = stack.removeLast();
        comp.add(k);
        final x = k % w, y = k ~/ w;
        for (var d = 0; d < 4; d++) {
          final nx = x + (d == 0 ? -1 : d == 1 ? 1 : 0);
          final ny = y + (d == 2 ? -1 : d == 3 ? 1 : 0);
          if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
          final nk = ny * w + nx;
          if (seen[nk] == 1 || m[nk] <= 0.5) continue;
          seen[nk] = 1;
          stack.add(nk);
        }
      }
      comps.add(comp);
    }
    if (comps.isEmpty) {
      for (var i = 0; i < w * h; i++) {
        m[i] = 0;
      }
      return;
    }
    var best = 0;
    for (final c in comps) {
      if (c.length > best) best = c.length;
    }
    // 全部先清零，再把够大的写回来：这样「最大块」与「次大块」走同一条
    // 路径，不需要特判。
    for (var i = 0; i < w * h; i++) {
      m[i] = 0;
    }
    for (final c in comps) {
      if (c.length * 100 < best * 35) continue;
      for (final k in c) {
        m[k] = 1.0;
      }
    }
  }

  /// 可分离 box blur。半径 1.6 在 256 上，积分图反而更慢（要多遍历两遍）。
  static Float32List _blur(Float32List m, int w, int h, double radius) {
    final r = radius.round().clamp(1, 8);
    final tmp = Float32List(w * h);
    final out = Float32List(w * h);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var s = 0.0;
        var c = 0;
        for (var i = -r; i <= r; i++) {
          final nx = x + i;
          if (nx < 0 || nx >= w) continue;
          s += m[y * w + nx];
          c++;
        }
        tmp[y * w + x] = s / c;
      }
    }
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var s = 0.0;
        var c = 0;
        for (var i = -r; i <= r; i++) {
          final ny = y + i;
          if (ny < 0 || ny >= h) continue;
          s += tmp[ny * w + x];
          c++;
        }
        out[y * w + x] = s / c;
      }
    }
    return out;
  }

  static Future<ui.Image> _toTexture(Float32List m, int w, int h) {
    final px = Uint8List(w * h * 4);
    for (var i = 0; i < w * h; i++) {
      final v = (m[i] * 255).round().clamp(0, 255);
      px[i * 4] = v;
      px[i * 4 + 1] = v;
      px[i * 4 + 2] = v;
      px[i * 4 + 3] = 255;
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888,
        completer.complete);
    return completer.future;
  }

  static Future<ui.Image?> _resize(ui.Image src, int w, int h) {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      src,
      ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    return recorder.endRecording().toImage(w, h);
  }
}
