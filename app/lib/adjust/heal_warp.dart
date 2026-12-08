import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// 修复画笔（祛斑点涂）与液化（推挤变形）的**偏移场**。
///
/// 两者在着色器里是同一套机制：一张 RGBA 纹理，RG 存「往哪个方向偏移」、
/// A 存「这一点的权重」。差别只在偏移的**用途**：
///
/// - 修复画笔：偏移指向「从哪儿搬像素过来」，改的是内容；
/// - 液化：偏移指向「这个像素该显示在哪儿」，改的是几何。
///
/// 为什么烘成纹理而不是把每次点涂当 uniform 传：点涂次数是不设上限的
/// （一张脸上十几个痘很常见），而滑杆 `dy`/`radius` 都集中在小笔刷区域，
/// 采样半径很小，所以纹理精度按 [kHealTextureDim] 就够，而且 GPU 采样
/// 自带双线性插值，正好把偏移场的过渡带抹平。
///
/// **不用 Canvas 画。** 和画笔权重纹理踩过的坑一样：真机上 `PictureRecorder`
/// 里的 Canvas 图元烘出来的离屏纹理是全透明的，只在 CPU 后端正常。这里
/// 一律纯 CPU 算像素 + `decodeImageFromPixels`。

/// 修复画笔的一次点涂。
///
/// [dx]/[dy] 是**取样点相对点涂中心的偏移**（归一化显示坐标，右上为正）。
/// 自动取样取「上方偏右 1.4 个半径」——脸上的痘印周围通常还是同一块皮肤，
/// 这个方向命中的概率最高；用户可以拖「取样方向」重新落点。
class HealDab {
  /// 点涂中心，归一化显示坐标（0..1，左上原点）。
  final double x;
  final double y;

  /// 笔刷半径，相对画面短边。
  final double radius;

  /// 取样偏移（归一化），已含方向。
  final double dx;
  final double dy;

  /// 这一点的强度 0..1。硬度高的边缘会更实，低强度适合轻轻带一下。
  final double strength;

  const HealDab({
    required this.x,
    required this.y,
    this.radius = 0.035,
    this.dx = 0,
    this.dy = -0.05,
    this.strength = 0.92,
  });

  HealDab copyWith({
    double? x,
    double? y,
    double? radius,
    double? dx,
    double? dy,
    double? strength,
  }) =>
      HealDab(
        x: x ?? this.x,
        y: y ?? this.y,
        radius: radius ?? this.radius,
        dx: dx ?? this.dx,
        dy: dy ?? this.dy,
        strength: strength ?? this.strength,
      );

  /// 取样点是否已经在画面内（越界的话着色器会 clamp，但搬过来的就是
  /// 边缘那一列像素，会拉出一条条纹——不值得，直接跳过这一点）。
  bool get sourceInside =>
      (x + dx) >= 0 && (x + dx) <= 1 && (y + dy) >= 0 && (y + dy) <= 1;

  Map<String, dynamic> toJson() => {
        'x': _r4(x),
        'y': _r4(y),
        'r': _r4(radius),
        'dx': _r4(dx),
        'dy': _r4(dy),
        's': _r3(strength),
      };

  factory HealDab.fromJson(Map<dynamic, dynamic> j) => HealDab(
        x: (j['x'] as num?)?.toDouble() ?? 0.5,
        y: (j['y'] as num?)?.toDouble() ?? 0.5,
        radius: (j['r'] as num?)?.toDouble() ?? 0.035,
        dx: (j['dx'] as num?)?.toDouble() ?? 0,
        dy: (j['dy'] as num?)?.toDouble() ?? -0.05,
        strength: (j['s'] as num?)?.toDouble() ?? 0.92,
      );

  @override
  bool operator ==(Object other) =>
      other is HealDab &&
      other.x == x &&
      other.y == y &&
      other.radius == radius &&
      other.dx == dx &&
      other.dy == dy &&
      other.strength == strength;

  @override
  int get hashCode => Object.hash(x, y, radius, dx, dy, strength);
}

/// 液化的一次推挤。
///
/// [dx]/[dy] 是拖拽位移（归一化），[pinch] 是附加的径向缩放：
/// 正值把像素往中心收（瘦脸、收下巴），负值往外放（大眼）。
/// 两者可以同时存在——「往里收一点、再往上推一点」是很常见的修脸手法。
class WarpStamp {
  final double x;
  final double y;

  /// 半径，相对画面短边。
  final double radius;

  final double dx;
  final double dy;

  /// 0 = 纯推挤。正 = 收（向心），负 = 放（离心）。
  final double pinch;

  const WarpStamp({
    required this.x,
    required this.y,
    this.radius = 0.10,
    this.dx = 0,
    this.dy = 0,
    this.pinch = 0,
  });

  bool get isNoop => dx == 0 && dy == 0 && pinch == 0;

  Map<String, dynamic> toJson() => {
        'x': _r4(x),
        'y': _r4(y),
        'r': _r4(radius),
        if (dx != 0) 'dx': _r4(dx),
        if (dy != 0) 'dy': _r4(dy),
        if (pinch != 0) 'p': _r4(pinch),
      };

  factory WarpStamp.fromJson(Map<dynamic, dynamic> j) => WarpStamp(
        x: (j['x'] as num?)?.toDouble() ?? 0.5,
        y: (j['y'] as num?)?.toDouble() ?? 0.5,
        radius: (j['r'] as num?)?.toDouble() ?? 0.10,
        dx: (j['dx'] as num?)?.toDouble() ?? 0,
        dy: (j['dy'] as num?)?.toDouble() ?? 0,
        pinch: (j['p'] as num?)?.toDouble() ?? 0,
      );

  @override
  bool operator ==(Object other) =>
      other is WarpStamp &&
      other.x == x &&
      other.y == y &&
      other.radius == radius &&
      other.dx == dx &&
      other.dy == dy &&
      other.pinch == pinch;

  @override
  int get hashCode => Object.hash(x, y, radius, dx, dy, pinch);
}

double _r4(double v) => double.parse(v.toStringAsFixed(4));
double _r3(double v) => double.parse(v.toStringAsFixed(3));

/// 偏移场的栅格化。
///
/// 与 [BrushRaster] 同一套做法：CPU 逐像素算，最后 `decodeImageFromPixels`。
/// 返回的图**由调用方负责 dispose**。
class OffsetFieldRaster {
  OffsetFieldRaster._();

  /// 修复画笔的纹理边长：点涂是「小笔刷 + 软过渡」，512 已经足够，
  /// 1024 在 33MP 的导出上只是多占 3MB 显存。
  static const int healDim = 512;

  /// 液化要覆盖整张脸的推挤，位移场本身是低频的，256 足够。
  static const int warpDim = 256;

  /// 编码范围，必须与 `shaders/adjust.frag` 里的 `kHealMaxOffset` /
  /// `kWarpMaxOffset` 一致。改一处就得改另一处，否则「拖 100 像素
  /// 画面动 30 像素」，而且不报错。
  static const double healMaxOffset = 0.18;
  static const double warpMaxOffset = 0.12;

  static ui.Size _sizeFor(double aspect, int maxDim) {
    final a = (aspect.isFinite && aspect > 0.01) ? aspect : 1.0;
    var w = maxDim.toDouble();
    var h = w / a;
    if (h > maxDim) {
      h = maxDim.toDouble();
      w = h * a;
    }
    return ui.Size(
        math.max(8, w.roundToDouble()), math.max(8, h.roundToDouble()));
  }

  /// 烘修复画笔偏移场。没有有效的点涂时返回 null（调用方据此跳过绑定）。
  static Future<ui.Image?> heal(
    List<HealDab> dabs, {
    required double aspect,
  }) async {
    final usable = dabs.where((d) => d.sourceInside && d.strength > 0.01);
    if (usable.isEmpty) return null;
    final size = _sizeFor(aspect, healDim);
    final w = size.width.round();
    final h = size.height.round();
    final off = Float32List(w * h * 2);
    final weight = Float32List(w * h);
    final shortSide = math.min(w, h);

    for (final d in usable) {
      final r = math.max(1.0, d.radius * shortSide);
      final cx = d.x * w;
      final cy = d.y * h;
      // 羽化带取半径的 45%：比画笔更软，因为「搬过来的一块皮」和周围的
      // 边界本来就该化开，硬边一眼就看出补丁。
      final soft = math.max(1.0, r * 0.45);
      final inner = math.max(0.0, r - soft);
      _stampBox(w, h, cx, cy, r, (idx, fall, _, _) {
        final wgt = d.strength * fall;
        if (wgt <= weight[idx]) return;
        weight[idx] = wgt;
        off[idx * 2] = d.dx;
        off[idx * 2 + 1] = d.dy;
      }, inner: inner, soft: soft);
    }
    return _encode(off, weight, w, h, healMaxOffset);
  }

  /// 烘液化的位移场。推挤互相叠加（多次推同一块地方应该累积位移），
  /// 但总位移截断在 [warpMaxOffset] 内——超出编码范围会被截成纯色，
  /// 表现为「怎么推都不动了」，所以宁可在这一步就按住。
  static Future<ui.Image?> warp(
    List<WarpStamp> stamps, {
    required double aspect,
  }) async {
    final usable = stamps.where((s) => !s.isNoop);
    if (usable.isEmpty) return null;
    final size = _sizeFor(aspect, warpDim);
    final w = size.width.round();
    final h = size.height.round();
    final off = Float32List(w * h * 2);
    final weight = Float32List(w * h);
    final shortSide = math.min(w, h);

    for (final s in usable) {
      final r = math.max(1.0, s.radius * shortSide);
      final cx = s.x * w;
      final cy = s.y * h;
      final soft = math.max(1.0, r * 0.7);
      final inner = math.max(0.0, r - soft);
      _stampBox(w, h, cx, cy, r, (idx, fall, dx, dy) {
        // pinch：把像素沿半径方向收/放。用「到中心的单位向量 × 系数」
        // 直接算成位移，着色器那边就只剩一种「按偏移取样」的逻辑。
        var ox = s.dx * fall;
        var oy = s.dy * fall;
        if (s.pinch != 0) {
          final ux = (dx / r);
          final uy = (dy / r);
          ox += ux * s.pinch * fall * 0.5;
          oy += uy * s.pinch * fall * 0.5;
        }
        off[idx * 2] += ox;
        off[idx * 2 + 1] += oy;
        if (fall > weight[idx]) weight[idx] = fall;
      }, inner: inner, soft: soft, withDelta: true);
    }

    // 截断到编码范围，免得越界后被 8 位量化夹成饱和值。
    final maxOff = warpMaxOffset;
    for (var i = 0; i < w * h; i++) {
      off[i * 2] = off[i * 2].clamp(-maxOff, maxOff);
      off[i * 2 + 1] = off[i * 2 + 1].clamp(-maxOff, maxOff);
    }
    return _encode(off, weight, w, h, warpMaxOffset);
  }

  /// 在 [cx],[cy] 半径为 [r] 的圆内逐像素回调。
  ///
  /// 回调参数：像素下标、衰减系数 0..1、（可选）像素相对中心的偏移。
  /// 用一个 typedef 而不是两份几乎一样的循环，是为了让上面两个烘焙函数
  /// 的差异只剩「往里写什么」，避免两边羽化公式悄悄改歪。
  static void _stampBox(
    int w,
    int h,
    double cx,
    double cy,
    double r,
    void Function(int idx, double falloff, double dx, double dy) write, {
    required double inner,
    required double soft,
    bool withDelta = false,
  }) {
    final x0 = math.max(0, (cx - r).floor());
    final x1 = math.min(w - 1, (cx + r).ceil());
    final y0 = math.max(0, (cy - r).floor());
    final y1 = math.min(h - 1, (cy + r).ceil());
    for (var y = y0; y <= y1; y++) {
      final ddy = y + 0.5 - cy;
      for (var x = x0; x <= x1; x++) {
        final ddx = x + 0.5 - cx;
        final d = math.sqrt(ddx * ddx + ddy * ddy);
        if (d >= r) continue;
        final t = soft <= 0.001 ? 0.0 : ((d - inner) / soft).clamp(0.0, 1.0);
        final fall = 1.0 - t * t * (3.0 - 2.0 * t);
        write(y * w + x, fall, withDelta ? ddx : 0.0, withDelta ? ddy : 0.0);
      }
    }
  }

  /// 偏移（-max..max）→ 0..255 居中编码，权重写 A。
  static Future<ui.Image> _encode(
    Float32List off,
    Float32List weight,
    int w,
    int h,
    double maxOff,
  ) {
    final pixels = Uint8List(w * h * 4);
    final scale = 127.0 / maxOff;
    for (var i = 0; i < w * h; i++) {
      final o = i * 4;
      final a = weight[i].clamp(0.0, 1.0);
      if (a <= 0.002) {
        // 没被覆盖的像素：偏移居中、权重 0。着色器按 A 门控，所以这些
        // 像素即便被采样到也只是「原样返回」。
        pixels[o] = 128;
        pixels[o + 1] = 128;
        pixels[o + 3] = 0;
        continue;
      }
      pixels[o] = (128.0 + off[i * 2] * scale).round().clamp(0, 255);
      pixels[o + 1] = (128.0 + off[i * 2 + 1] * scale).round().clamp(0, 255);
      pixels[o + 2] = 128;
      pixels[o + 3] = (a * 255).round().clamp(0, 255);
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      pixels,
      w,
      h,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }
}
