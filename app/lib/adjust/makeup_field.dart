import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'face_features.dart';

/// 妆区图：把「眼睑 / 唇 / 面颊」光栅化成一张 256×256 的权重图。
///
/// **为什么是纯几何。** 化妆和「祛痘」「换背景」不是一类问题：后两者要
/// 知道像素内容（这块是不是痘、这一片是不是背景），前者只要知道「这一
/// 条像素落在眼睑上方 1.6 个眼高以内吗」。人脸特征点已经回答了这个问题，
/// 所以这张图**不需要读原图像素**，也不受曝光、色温、妆容影响——换一张
/// 脸、换一种光，图的形状一模一样。
///
/// 四个通道的分工（与 `shaders/adjust.frag` 里 sampler 10 的约定一致）：
///
/// | 通道 | 区域 | 谁在读 |
/// |---|---|---|
/// | R | 上眼皮的**眼影带**（睑缘往上、横向收到眼角） | 眼影、祛妆-眼妆 |
/// | G | **睫毛线**（沿睑缘一条窄带，外眼角略宽） | 眼线、睫毛、祛妆-眼妆 |
/// | B | **外唇形**（外唇椭圆减掉内唇开口） | 口红、唇釉、唇纹、祛妆-唇 |
/// | A | **面颊**（颧骨前的一块椭圆） | 腮红、修容、雀斑妆、祛妆-腮红 |
///
/// 坐标必须是**归一化画面坐标**（与 `FaceFeatures` 一致），着色器直接用
/// 画面 `uv` 采样，不做矩形换算——和牙齿掩码、瑕疵图、分割掩码同一套
/// 约定。少一层换算就少一处「预览对了导出错位」的机会。
class MakeupField {
  /// 分析分辨率。妆区是软边界，256 放大到 6000px 后一条边约 23px，
  /// 但因为整张图最后还要过一次羽化，实际过渡带是 40px 以上，看不出格子。
  static const int analysis = 256;

  /// 纹理（正方形，RGBA 四通道各管一块区域）。
  final ui.Image texture;

  /// 有效区域占比（四通道最大值之和 / 像素数）。诊断用：
  /// 掉到 0 说明特征点退化（眼睛三点重合之类），界面该把妆容置灰。
  final double coverage;

  const MakeupField._(this.texture, this.coverage);

  /// 光栅化。没有可用人脸时返回 null（妆容与祛妆整段跳过）。
  ///
  /// 不抛异常、也不返回一张空图：空图会让着色器白采样四次，
  /// 而「有没有妆区」本来就是一个开关能说清的事。
  static Future<MakeupField?> build({required FaceFeatures? face}) async {
    final f = face;
    if (f == null || !f.isValid) return null;

    final n = analysis;
    final m = Float32List(n * n * 4);

    // ——— 尺度 ———
    // 脸宽取下颌两点。取不到（退化）时退回眼距的 2.1 倍：眼距是这张脸上
    // 最稳的一个量，几乎所有退化情形它都还在。
    final eyeSpan = (f.eyeRight - f.eyeLeft).distance;
    if (eyeSpan < 1e-4) return null;
    var faceW = (f.jawRight - f.jawLeft).distance;
    if (faceW < eyeSpan) faceW = eyeSpan * 2.1;

    final eyes = <_Eye>[
      _Eye.fromCorners(f.eyeInnerLeft, f.eyeOuterLeft, f.lidTopLeft,
          f.lidBottomLeft),
      _Eye.fromCorners(f.eyeInnerRight, f.eyeOuterRight, f.lidTopRight,
          f.lidBottomRight),
    ];
    if (eyes.any((e) => !e.valid)) return null;

    // 唇：外唇椭圆由嘴角与上下唇中点定。
    final lipCx = (f.mouthLeft.dx + f.mouthRight.dx) * 0.5;
    final lipCy = (f.lipTop.dy + f.lipBottom.dy) * 0.5;
    final lipRx = (f.mouthRight.dx - f.mouthLeft.dx).abs() * 0.5 * 1.04;
    final lipRy = (f.lipBottom.dy - f.lipTop.dy).abs() * 0.5 * 1.22;
    final hasLip = lipRx > 1e-4 && lipRy > 1e-4;
    // 内唇开口：闭嘴时四点全是 0，此时不挖洞（整片唇都要上色）。
    //
    // 开口**不能无条件挖**：闭嘴微张时上下唇之间那条缝只有唇厚的三分之
    // 一，照挖会把整片唇挖掉一半，口红变成「唇上两个小角」。所以按开口
    // 高度占眼距的比例给一个软门——真张嘴（占眼距 1/4 以上）才挖。
    final inner = _innerMouth(f);
    final innerCut = inner == null
        ? 0.0
        : _smooth(0.12, 0.26, (inner.b - inner.t) / eyeSpan);

    // 颊：两颊各一个椭圆。
    //
    // **颊心不等于 MediaPipe 的 234 / 454 点**。那两个点落在**脸轮廓**
    // 上（靠近耳前），拿它当腮红中心会打在颧骨外缘——真机上看是「红晕跑
    // 到脸边上、还偏高」，而脸颊正面反而没红。所以颊心从轮廓点朝脸中线
    // 收 34%、再往下挪 6% 脸宽，落到颧骨下方那块正面。
    //
    // 半径也一并收：0.27 脸宽是半径 ⇒ 直径 0.54 脸宽，涂出来是「两团
    // 大红饼」。0.20 对应直径 0.40 脸宽，与真人腮红的范围相当。
    // 半径再收一次（0.20/0.16 → 0.19/0.125）：真机出图里腮红从下眼睑一直
    // 铺到下颌，高宽比接近 1，而真人腮红是**横向**的一块——纵向收窄之后
    // 才落在苹果肌上，不再压着下颌线。颊心也比原来高 0.02 个脸宽。
    final faceCx = (f.eyeLeft.dx + f.eyeRight.dx) * 0.5;
    final cheekR = faceW * 0.19;
    final cheekRy = faceW * 0.125;
    final cheeks = <ui.Offset>[
      for (final c in [f.cheekLeft, f.cheekRight])
        ui.Offset(c.dx + (faceCx - c.dx) * 0.34, c.dy + faceW * 0.04),
    ];

    var sum = 0.0;
    for (var y = 0; y < n; y++) {
      final py = (y + 0.5) / n;
      for (var x = 0; x < n; x++) {
        final px = (x + 0.5) / n;
        var shade = 0.0;
        var line = 0.0;
        for (final e in eyes) {
          final v = e.shadeAt(px, py);
          if (v > shade) shade = v;
          final l = e.linerAt(px, py);
          if (l > line) line = l;
        }
        var lip = 0.0;
        if (hasLip) {
          final dx = (px - lipCx) / lipRx;
          final dy = (py - lipCy) / lipRy;
          lip = _ellipseWeight(dx, dy, 0.22);
          if (inner != null && innerCut > 0.01) {
            lip *= 1.0 - innerCut * _innerMouthWeight(px, py, inner);
          }
        }
        var cheek = 0.0;
        for (final c in cheeks) {
          final dx = (px - c.dx) / cheekR;
          final dy = (py - c.dy) / cheekRy;
          final v = _ellipseWeight(dx, dy, 0.34);
          if (v > cheek) cheek = v;
        }
        final i = (y * n + x) * 4;
        m[i] = shade;
        m[i + 1] = line;
        m[i + 2] = lip;
        m[i + 3] = cheek;
        sum += math.max(math.max(shade, line), math.max(lip, cheek));
      }
    }
    if (sum < n * n * 0.002) return null;

    // 羽化：256 的硬边放大到 4000px 是一排 16px 的方块。半径 1.4 的
    // box blur 做两次，边界过渡约 6 个分析像素（≈ 原图 90px），
    // 与真实眼影的晕染尺度相当。
    for (var pass = 0; pass < 2; pass++) {
      _blur(m, n, 1.4);
    }

    final tex = await _toTexture(m, n);
    return MakeupField._(tex, sum / (n * n));
  }

  /// 内唇开口（四个点）。任意一点是零就当作「没有开口」。
  static _Quad? _innerMouth(FaceFeatures f) {
    final pts = [f.lipInnerTop, f.lipInnerBottom, f.lipInnerLeft, f.lipInnerRight];
    for (final p in pts) {
      if (p.dx.abs() < 1e-6 && p.dy.abs() < 1e-6) return null;
    }
    final l = math.min(f.lipInnerLeft.dx, f.lipInnerRight.dx);
    final r = math.max(f.lipInnerLeft.dx, f.lipInnerRight.dx);
    final t = math.min(f.lipInnerTop.dy, f.lipInnerBottom.dy);
    final b = math.max(f.lipInnerTop.dy, f.lipInnerBottom.dy);
    if (r - l < 1e-5 || b - t < 1e-5) return null;
    return _Quad(l, t, r, b);
  }

  static double _innerMouthWeight(double px, double py, _Quad q) {
    // 开口是一块胶囊形（两端收窄），用椭圆近似后左右各收 12%。
    final cx = (q.l + q.r) * 0.5;
    final cy = (q.t + q.b) * 0.5;
    final rx = (q.r - q.l) * 0.5 * 0.92;
    final ry = (q.b - q.t) * 0.5 * 1.05;
    if (rx <= 0 || ry <= 0) return 0;
    return _ellipseWeight((px - cx) / rx, (py - cy) / ry, 0.30);
  }

  /// 单通道 box blur（就地）。可分离，两次一维。
  static void _blur(Float32List m, int n, double radius) {
    final r = radius.round().clamp(1, 8);
    final tmp = Float32List(m.length);
    // 横向
    for (var y = 0; y < n; y++) {
      for (var c = 0; c < 4; c++) {
        for (var x = 0; x < n; x++) {
          var s = 0.0;
          var k = 0;
          for (var d = -r; d <= r; d++) {
            final xx = x + d;
            if (xx < 0 || xx >= n) continue;
            s += m[(y * n + xx) * 4 + c];
            k++;
          }
          tmp[(y * n + x) * 4 + c] = s / k;
        }
      }
    }
    // 纵向
    for (var x = 0; x < n; x++) {
      for (var c = 0; c < 4; c++) {
        for (var y = 0; y < n; y++) {
          var s = 0.0;
          var k = 0;
          for (var d = -r; d <= r; d++) {
            final yy = y + d;
            if (yy < 0 || yy >= n) continue;
            s += tmp[(yy * n + x) * 4 + c];
            k++;
          }
          m[(y * n + x) * 4 + c] = s / k;
        }
      }
    }
  }

  static Future<ui.Image> _toTexture(Float32List m, int n) async {
    final bytes = Uint8List(n * n * 4);
    for (var i = 0; i < n * n * 4; i++) {
      final v = m[i];
      bytes[i] = (v.clamp(0.0, 1.0) * 255).round();
    }
    final buf = await ui.ImmutableBuffer.fromUint8List(bytes);
    final desc = ui.ImageDescriptor.raw(
      buf,
      width: n,
      height: n,
      pixelFormat: ui.PixelFormat.rgba8888,
    );
    final codec = await desc.instantiateCodec();
    final frame = await codec.getNextFrame();
    buf.dispose();
    codec.dispose();
    desc.dispose();
    return frame.image;
  }
}

class _Quad {
  final double l, t, r, b;
  const _Quad(this.l, this.t, this.r, this.b);
}

/// 一只眼在妆区图里的局部坐标。
///
/// 归一化到「半个眼宽 = 1」：横向 ±1.2、纵向 −2.0..+0.6，这样同一套
/// 常数在大小眼、近景、远景上都成立，不需要按人脸尺度再乘一遍。
class _Eye {
  final double cx, cy, hw, hh;
  const _Eye(this.cx, this.cy, this.hw, this.hh);

  bool get valid => hw > 1e-5 && hh > 1e-5;

  factory _Eye.fromCorners(
      ui.Offset inner, ui.Offset outer, ui.Offset top, ui.Offset bottom) {
    final cx = (inner.dx + outer.dx) * 0.5;
    final cy = (inner.dy + outer.dy) * 0.5;
    final hw = (outer - inner).distance * 0.5;
    var hh = (bottom.dy - top.dy).abs() * 0.5;
    // 眼睑点缺失时按「眼宽的一半」估：真人眼裂高宽比约 0.36，这里给 0.46
    // 略大一点，色带才不会压在睑缘下面（压在下面就成了眼袋）。
    if (hh < hw * 0.12) hh = hw * 0.46;
    return _Eye(cx, cy, hw, hh);
  }

  /// 眼影带：**从睑缘往上**，到眉下收干净。
  ///
  /// v1.3.32 修位置。原来下沿写的是常数 `-0.30`，配上门槛 `dy > -0.30`，
  /// 而眼睑点给的 `hh` 是**半个眼裂高**、`cy` 是眼角连线的中点：上睑在
  /// `dy = -1.0` 的位置，`-0.30` 已经在眼裂**里面**——整条色带的下半截
  /// 压在眼球上。真机拉满眼影，虹膜上一片颜色，像拿颜料刷了眼珠。
  ///
  /// 现在下沿直接取上睑弧线（与 `linerAt` 同一条抛物线，两边必须一致，
  /// 否则眼影和眼线会各走各的），往上 1.7 个眼高渐隐——那大约是眉毛下缘。
  double shadeAt(double px, double py) {
    final dx = (px - cx) / hw;
    final dy = (py - cy) / hh;
    if (dx.abs() > 1.12) return 0;
    // 横向收边：±1.12 之外没有了
    final wx = _ellipseWeight(dx / 1.12, 0, 0.30);
    // 与 `linerAt` **同一族曲线**（中间高、两端低），只允许压进睑缘一点点：
    // 两边不一致的话，眼影的下沿和眼线会各走各的，中间露一条缝。
    final lid = -0.52 - 0.42 * (1 - dx * dx);
    if (dy > lid + 0.05) return 0;
    // 上沿：睑缘往上约 1.5 个眼高（fixture 里正好停在眉毛下缘）。
    final vy = _smooth(lid + 0.05, lid - 0.35, dy) *
        (1 - _smooth(lid - 1.00, lid - 1.55, dy));
    return wx * vy;
  }

  /// 睫毛线：贴着睑缘的一条窄带，眼角两侧各延伸 8%。
  ///
  /// 用「到上睑弧线的距离」而不是固定椭圆：弧线取睑缘那条抛物线的近似
  /// `y = -0.52 - 0.42·(1 − dx²)`，dx = 0 处最高、两端落到 0。真实的上睑
  /// 就是中间高两端低，用平直的带子会在内眼角画到眼球上。
  double linerAt(double px, double py) {
    final dx = (px - cx) / hw;
    final dy = (py - cy) / hh;
    if (dx.abs() > 1.22) return 0;
    final lid = -0.52 - 0.42 * (1 - dx * dx);
    // 带宽：中间 0.16，眼角收细到 0.07（外眼角留一点「眼尾」）
    final w = 0.16 * (1 - 0.45 * dx.abs()) + 0.05 * math.max(0.0, dx);
    final d = (dy - lid).abs() / math.max(w, 1e-3);
    if (d >= 1) return 0;
    final t = 1 - d;
    return t * t * (3 - 2 * t);
  }

  static double _smooth(double e0, double e1, double x) {
    final t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }
}

/// 椭圆的软权重：内部 1、边界 soft 区间内降到 0。
///
/// 提成顶层函数而不是类的静态方法：`_Eye` 也要用（眼影的横向收边），
/// 而两个类之间共享一个私有静态方法在 Dart 里要写成公开成员——那反而
/// 把「内部细节」暴露到包外。
double _ellipseWeight(double dx, double dy, double soft) {
  final r = math.sqrt(dx * dx + dy * dy);
  if (r >= 1) return 0;
  if (r <= 1 - soft) return 1;
  final t = (1 - r) / soft;
  return t * t * (3 - 2 * t);
}

double _smooth(double e0, double e1, double x) {
  final t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
  return t * t * (3 - 2 * t);
}
