import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

/// 裁剪与几何校正（归一化坐标，非破坏性）。
class CropSpec {
  /// 旋转后画面中的裁剪区域，归一化 0..1。
  final ui.Rect rect;

  /// 顺时针 90° 旋转次数。
  final int quarterTurns;
  final bool flipH;
  final bool flipV;
  final String ratioLabel;

  /// 任意角度微调（度，正为顺时针），用于校地平线/垂直线。
  final double angle;

  /// 垂直透视 -100..100：正值把画面上边撑宽（矫正仰拍建筑的上窄下宽）。
  final double perspectiveV;

  /// 水平透视 -100..100：正值把画面左边撑高（矫正侧向拍摄的梯形）。
  final double perspectiveH;

  /// 镜头畸变 -100..100：正值画面边缘外鼓（桶形），负值边缘内收（枕形）。
  ///
  /// 用来抵消相反的镜头缺陷：广角桶形要用负值拉直，枕形用正值。
  /// 是径向变形，画布的仿射能力做不了，所以只要非 0 就必须走 crop.frag。
  final double distortion;

  /// 四点透视：源图上「要拉正成矩形」的四边形，归一化 0..1，
  /// 顺序固定为 左上 / 右上 / 右下 / 左下。
  ///
  /// 非 null 时接管透视（[perspectiveV] / [perspectiveH] 被忽略），因为
  /// 两个滑块只能生成对称梯形，四个自由角点才是它的超集。null = 未启用。
  /// 坐标相对「旋转 / 翻转之后」的画面，与 [rect] 同一坐标系。
  final List<ui.Offset>? corners;

  const CropSpec({
    this.rect = const ui.Rect.fromLTWH(0, 0, 1, 1),
    this.quarterTurns = 0,
    this.flipH = false,
    this.flipV = false,
    this.ratioLabel = '原图',
    this.angle = 0,
    this.perspectiveV = 0,
    this.perspectiveH = 0,
    this.distortion = 0,
    this.corners,
  });

  static const identity = CropSpec();

  bool get isIdentity =>
      rect == const ui.Rect.fromLTWH(0, 0, 1, 1) &&
      quarterTurns == 0 &&
      !flipH &&
      !flipV &&
      angle == 0 &&
      perspectiveV == 0 &&
      perspectiveH == 0 &&
      distortion == 0 &&
      corners == null;

  /// 是否用了旋转角度、透视或畸变（UI 用来决定要不要提示「已自动收边」）。
  bool get hasGeometry =>
      angle != 0 ||
      perspectiveV != 0 ||
      perspectiveH != 0 ||
      distortion != 0 ||
      corners != null;

  /// 四点透视是否生效（UI 用它决定显示哪套控件）。
  bool get hasQuad => corners != null && isValidQuad(corners!);

  /// 默认四边形：贴在画面四边，启用四点模式时画面不变。
  static const List<ui.Offset> fullQuad = [
    ui.Offset(0, 0),
    ui.Offset(1, 0),
    ui.Offset(1, 1),
    ui.Offset(0, 1),
  ];

  /// 四边形是否可用作单应变换的输入。
  ///
  /// 凹四边形 / 自交 / 退化成一条线会让高斯消元求出奇异矩阵，画面直接塌陷；
  /// 面积太小则会被放大到全是插值噪点。所以在写进 sidecar、拖动手柄、
  /// 传给着色器之前都用这一道统一的校验，非法输入一律拒绝而不是钳制——
  /// 钳制出来的形状和用户手指的位置对不上，更难理解。
  static bool isValidQuad(List<ui.Offset>? q) {
    if (q == null || q.length != 4) return false;
    for (final p in q) {
      if (!p.dx.isFinite ||
          !p.dy.isFinite ||
          p.dx < 0 ||
          p.dx > 1 ||
          p.dy < 0 ||
          p.dy > 1) {
        return false;
      }
    }
    double cross(ui.Offset a, ui.Offset b, ui.Offset c) =>
        (b.dx - a.dx) * (c.dy - a.dy) - (b.dy - a.dy) * (c.dx - a.dx);
    var pos = true;
    var neg = true;
    for (var i = 0; i < 4; i++) {
      final v = cross(q[i], q[(i + 1) % 4], q[(i + 2) % 4]);
      // 三点共线（叉积≈0）也要拒绝：这种四边形虽不凹，但会让单应矩阵
      // 的列接近线性相关，投影出极端的放大倍数。
      if (v.abs() <= 0.002) return false;
      if (v > 0) neg = false;
      if (v < 0) pos = false;
    }
    // 四个叉积必须同号：全正是顺时针（屏幕 y 向下），全负是逆时针。
    if (!pos && !neg) return false;
    var area = 0.0;
    for (var i = 0; i < 4; i++) {
      final a = q[i];
      final b = q[(i + 1) % 4];
      area += a.dx * b.dy - b.dx * a.dy;
    }
    return (area.abs() / 2) > 0.05;
  }

  CropSpec copyWith({
    ui.Rect? rect,
    int? quarterTurns,
    bool? flipH,
    bool? flipV,
    String? ratioLabel,
    double? angle,
    double? perspectiveV,
    double? perspectiveH,
    double? distortion,
    List<ui.Offset>? corners,
    bool clearCorners = false,
  }) =>
      CropSpec(
        rect: rect ?? this.rect,
        quarterTurns: quarterTurns ?? this.quarterTurns,
        flipH: flipH ?? this.flipH,
        flipV: flipV ?? this.flipV,
        ratioLabel: ratioLabel ?? this.ratioLabel,
        angle: angle ?? this.angle,
        perspectiveV: perspectiveV ?? this.perspectiveV,
        perspectiveH: perspectiveH ?? this.perspectiveH,
        distortion: distortion ?? this.distortion,
        // null 既是「没传」也是「想清空」，所以用显式的 clearCorners 区分。
        corners: clearCorners ? null : (corners ?? this.corners),
      );

  /// 在「当前看到的画面」上再顺时针转 90°。
  ///
  /// 翻转是叠在旋转外面的，所以翻转状态下再转 90°，两个翻转标记必须互换——
  /// 否则画面会朝反方向转（这正是「翻转之后按右转向回转」的原因）。
  CropSpec rotatedCw() => copyWith(
        quarterTurns: (quarterTurns + 1) % 4,
        flipH: flipV,
        flipV: flipH,
      );

  /// 在「当前看到的画面」上再逆时针转 90°。
  CropSpec rotatedCcw() => copyWith(
        quarterTurns: (quarterTurns + 3) % 4,
        flipH: flipV,
        flipV: flipH,
      );

  /// 左右镜像当前画面。
  CropSpec flippedH() => copyWith(flipH: !flipH);

  /// 上下镜像当前画面。
  CropSpec flippedV() => copyWith(flipV: !flipV);

  Map<String, dynamic> toJson() => {
        'rect': [rect.left, rect.top, rect.right, rect.bottom],
        'turns': quarterTurns,
        'flipH': flipH,
        'flipV': flipV,
        'ratio': ratioLabel,
        if (angle != 0) 'angle': angle,
        if (perspectiveV != 0) 'pv': perspectiveV,
        if (perspectiveH != 0) 'ph': perspectiveH,
        if (distortion != 0) 'd': distortion,
        // 扁平 8 个数：x0,y0,x1,y1,… 顺序与 corners 一致。
        if (corners != null && isValidQuad(corners!))
          'q': [for (final p in corners!) ...[p.dx, p.dy]],
      };

  factory CropSpec.fromJson(dynamic json) {
    if (json is! Map) return identity;
    try {
      final r = json['rect'] as List;
      return CropSpec(
        rect: ui.Rect.fromLTRB(
          (r[0] as num).toDouble().clamp(0.0, 1.0),
          (r[1] as num).toDouble().clamp(0.0, 1.0),
          (r[2] as num).toDouble().clamp(0.0, 1.0),
          (r[3] as num).toDouble().clamp(0.0, 1.0),
        ),
        quarterTurns: ((json['turns'] as num?)?.toInt() ?? 0) % 4,
        flipH: json['flipH'] == true,
        flipV: json['flipV'] == true,
        ratioLabel: (json['ratio'] as String?) ?? '原图',
        angle: ((json['angle'] as num?)?.toDouble() ?? 0).clamp(-45.0, 45.0),
        perspectiveV:
            ((json['pv'] as num?)?.toDouble() ?? 0).clamp(-100.0, 100.0),
        perspectiveH:
            ((json['ph'] as num?)?.toDouble() ?? 0).clamp(-100.0, 100.0),
        distortion:
            ((json['d'] as num?)?.toDouble() ?? 0).clamp(-100.0, 100.0),
        corners: _quadFromJson(json['q']),
      );
    } catch (_) {
      return identity;
    }
  }

  /// 旧的 sidecar 没有 q，或手工改坏了（凹四边形 / 越界 / 退化）时一律
  /// 当作没启用四点，让照片照常打开而不是渲染出塌陷的画面。
  static List<ui.Offset>? _quadFromJson(dynamic v) {
    if (v is! List || v.length != 8) return null;
    final pts = <ui.Offset>[];
    for (var i = 0; i < 8; i += 2) {
      final x = v[i], y = v[i + 1];
      if (x is! num || y is! num) return null;
      pts.add(ui.Offset(x.toDouble(), y.toDouble()));
    }
    return isValidQuad(pts) ? List<ui.Offset>.unmodifiable(pts) : null;
  }

  @override
  bool operator ==(Object other) =>
      other is CropSpec &&
      other.rect == rect &&
      other.quarterTurns == quarterTurns &&
      other.flipH == flipH &&
      other.flipV == flipV &&
      other.angle == angle &&
      other.perspectiveV == perspectiveV &&
      other.perspectiveH == perspectiveH &&
      other.distortion == distortion &&
      _sameQuad(other.corners, corners);

  static bool _sameQuad(List<ui.Offset>? a, List<ui.Offset>? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        rect,
        quarterTurns,
        flipH,
        flipV,
        angle,
        perspectiveV,
        perspectiveH,
        distortion,
        corners == null ? null : Object.hashAll(corners!),
      );
}

/// 常用裁剪比例（null = 自由 / 原图比例）。
class CropRatios {
  static const List<(String, double?)> all = [
    ('原图', null),
    ('自由', -1),
    ('1:1', 1),
    ('4:3', 4 / 3),
    ('3:2', 3 / 2),
    ('16:9', 16 / 9),
    ('9:16', 9 / 16),
  ];

  /// 按标签取比例值（null = 原图比例，-1 = 自由）。
  ///
  /// 侧边栏里只存标签，拖动裁剪框时要把它还原成数值才能锁比例。
  /// 认不出来的一律当「自由」——宁可放宽，也不要按错误的比例硬套。
  static double? valueOf(String label) {
    for (final (name, ratio) in all) {
      if (name == label) return ratio;
    }
    return -1;
  }

  /// 锁定的宽高比换算到「归一化裁剪框」的坐标系里（w/h）。
  ///
  /// 归一化框的像素宽高比 = (w / h) × 画面宽高比，所以要满足
  /// `(w/h)·aspect = ratio`，即 `w/h = ratio / aspect`。返回 null 表示
  /// 不锁比例（自由裁剪）。
  static double? normalizedAspect({
    required String label,
    required ui.Size srcSize,
    required int quarterTurns,
  }) {
    final ratio = valueOf(label);
    if (ratio == null) return 1; // 原图比例：框就是整幅画面，w/h = 1
    if (ratio < 0) return null; // 自由
    final aspect = viewAspectOf(srcSize, quarterTurns);
    if (aspect <= 0) return null;
    return ratio / aspect;
  }

  /// 旋转后的画面宽高比（与 [CropRenderer] 内部用的 rotW / rotH 同源）。
  ///
  /// 抽出来是为了让「按比例算裁剪框」和「真正渲染」共用同一个宽高比：
  /// 以前 UI 自己拿预览图算一遍、渲染器再拿 quarterTurns 算一遍，
  /// 两边一旦不一致，选完比例画面就会「转一下」或整块错位。
  static double viewAspectOf(ui.Size srcSize, int quarterTurns) {
    final turns = quarterTurns % 4;
    final w = srcSize.width;
    final h = srcSize.height;
    if (w <= 0 || h <= 0) return 1;
    return turns.isOdd ? h / w : w / h;
  }

  /// 按比例计算裁剪矩形（归一化坐标，落在旋转后的画面里）。
  ///
  /// [srcSize] 传**未旋转**的源图尺寸，[quarterTurns] 传当前旋转次数；
  /// 两者一起决定「用户看到的画面」有多宽多高，比例必须按这个算。
  ///
  /// [anchor] 是保持不动的中心点（默认画面正中）。按它居中之后平移回画面内，
  /// 而不是缩放回画面内——缩放会破坏比例。
  static ui.Rect centeredFor({
    required ui.Size srcSize,
    required int quarterTurns,
    required double? ratio,
    ui.Offset? anchor,
  }) {
    if (ratio == null) return const ui.Rect.fromLTWH(0, 0, 1, 1);
    final aspect = viewAspectOf(srcSize, quarterTurns);
    // 归一化坐标里画面宽高均为 1；目标像素宽高比 ratio = w/h，
    // 而归一化 rect 的像素宽高比 = (rect.width / rect.height) * aspect。
    double w = 1.0;
    double h = 1.0;
    if (ratio > aspect) {
      h = aspect / ratio;
    } else {
      w = ratio / aspect;
    }
    final c = anchor ?? const ui.Offset(0.5, 0.5);
    final left = (c.dx - w / 2).clamp(0.0, 1.0 - w);
    final top = (c.dy - h / 2).clamp(0.0, 1.0 - h);
    return ui.Rect.fromLTWH(left, top, w, h);
  }
}

/// 拖裁剪框时命中的部位。
enum CropHandle {
  none,

  /// 框内拖动：整体平移（「把照片拖到想要的位置」就是它）。
  move,
  topLeft,
  topRight,
  bottomRight,
  bottomLeft,
  left,
  right,
  top,
  bottom,
}

/// 裁剪框的直接操作：平移与缩放，全部在归一化坐标里算。
///
/// 抽成纯函数是因为这几件事最容易出错又最不该靠肉眼验：夹边越界、
/// 锁比例后框歪掉、拖动到画面外。有了纯函数就能把边界值钉在测试里。
class CropGeometry {
  CropGeometry._();

  /// 框的最小边长（归一化）——再小就没法用手指拖了。
  static const double minSide = 0.06;

  /// 平移：尺寸不变，整框夹在 0..1 之内。
  static ui.Rect move(ui.Rect rect, ui.Offset delta) {
    final dx = delta.dx.clamp(-rect.left, 1 - rect.right);
    final dy = delta.dy.clamp(-rect.top, 1 - rect.bottom);
    return ui.Rect.fromLTRB(
      rect.left + dx,
      rect.top + dy,
      rect.right + dx,
      rect.bottom + dy,
    );
  }

  /// 缩放：被拖的那条边跟手，对面固定；[aspect] 非空时锁宽高比（w/h）。
  ///
  /// 锁比例的做法是「以动得多的那条轴为主轴，另一边按比例补齐，再整体
  /// 压回画面内」——直接两次 clamp 会让比例失真，凑出来的框和用户选的
  /// 比例对不上，出图才发现裁歪了。
  static ui.Rect resize({
    required ui.Rect rect,
    required CropHandle handle,
    required ui.Offset delta,
    double? aspect,
  }) {
    if (handle == CropHandle.none || handle == CropHandle.move) {
      return move(rect, delta);
    }
    final movingLeft = handle == CropHandle.topLeft ||
        handle == CropHandle.bottomLeft ||
        handle == CropHandle.left;
    final movingRight = handle == CropHandle.topRight ||
        handle == CropHandle.bottomRight ||
        handle == CropHandle.right;
    final movingTop = handle == CropHandle.topLeft ||
        handle == CropHandle.topRight ||
        handle == CropHandle.top;
    final movingBottom = handle == CropHandle.bottomLeft ||
        handle == CropHandle.bottomRight ||
        handle == CropHandle.bottom;

    if (aspect == null || aspect <= 0) {
      // 自由裁剪：四条边各走各的，只要不越界、不小于最小边长。
      var l = rect.left, t = rect.top, r = rect.right, b = rect.bottom;
      if (movingLeft) l = (l + delta.dx).clamp(0.0, r - minSide);
      if (movingRight) r = (r + delta.dx).clamp(l + minSide, 1.0);
      if (movingTop) t = (t + delta.dy).clamp(0.0, b - minSide);
      if (movingBottom) b = (b + delta.dy).clamp(t + minSide, 1.0);
      return ui.Rect.fromLTRB(l, t, r, b);
    }

    // —— 锁比例 ——
    final corner = (movingLeft || movingRight) && (movingTop || movingBottom);
    final wRaw = movingRight
        ? rect.width + delta.dx
        : movingLeft
            ? rect.width - delta.dx
            : rect.width;
    final hRaw = movingBottom
        ? rect.height + delta.dy
        : movingTop
            ? rect.height - delta.dy
            : rect.height;
    // 主轴：边手柄天然只动一个方向；角手柄按「相对变化更大的那条」算。
    final bool widthPrimary;
    if (corner) {
      final rx = rect.width <= 0 ? 0.0 : wRaw / rect.width;
      final ry = rect.height <= 0 ? 0.0 : hRaw / rect.height;
      widthPrimary = rx >= ry;
    } else {
      widthPrimary = movingLeft || movingRight;
    }
    var nw = widthPrimary ? wRaw : hRaw * aspect;
    var nh = widthPrimary ? wRaw / aspect : hRaw;

    // 固定点（角的对角 / 边的中点）与可增长范围。
    final anchorX = movingLeft
        ? rect.right
        : movingRight
            ? rect.left
            : rect.center.dx;
    final anchorY = movingTop
        ? rect.bottom
        : movingBottom
            ? rect.top
            : rect.center.dy;
    final double availW = corner
        ? (movingRight ? 1 - anchorX : anchorX)
        : 2 * math.min(anchorX, 1 - anchorX);
    final double availH = corner
        ? (movingBottom ? 1 - anchorY : anchorY)
        : 2 * math.min(anchorY, 1 - anchorY);

    // 等比压回画面内（按最小缩放系数同时收缩两边，比例不变）。
    var k = 1.0;
    if (nw > availW && nw > 0) k = math.min(k, availW / nw);
    if (nh > availH && nh > 0) k = math.min(k, availH / nh);
    nw *= k;
    nh *= k;
    if (nw < minSide || nh < minSide) {
      final grow = math.max(minSide / nw, minSide / nh);
      nw = math.min(availW, nw * grow);
      nh = math.min(availH, nh * grow);
    }

    final left = corner
        ? (movingRight ? anchorX : anchorX - nw)
        : anchorX - nw / 2;
    final top = corner
        ? (movingBottom ? anchorY : anchorY - nh)
        : anchorY - nh / 2;
    return ui.Rect.fromLTWH(
      left.clamp(0.0, 1.0 - math.min(nw, 1.0)),
      top.clamp(0.0, 1.0 - math.min(nh, 1.0)),
      math.min(nw, 1.0),
      math.min(nh, 1.0),
    );
  }

  /// 归一化点落在哪个手柄上（[tolerance] 是屏幕像素半径）。
  ///
  /// 先判角、再判边、最后判框内：角和边的命中区重叠时，用户更可能想
  /// 拉角（更难对准），所以角的优先级更高。
  static CropHandle hitTest({
    required ui.Rect pixelRect,
    required ui.Offset point,
    double tolerance = 26,
  }) {
    final nearL = (point.dx - pixelRect.left).abs() <= tolerance;
    final nearR = (point.dx - pixelRect.right).abs() <= tolerance;
    final nearT = (point.dy - pixelRect.top).abs() <= tolerance;
    final nearB = (point.dy - pixelRect.bottom).abs() <= tolerance;
    // 纵向/横向都要落在框的范围附近（含容差），否则远处的点也会被算成手柄。
    final inX = point.dx >= pixelRect.left - tolerance &&
        point.dx <= pixelRect.right + tolerance;
    final inY = point.dy >= pixelRect.top - tolerance &&
        point.dy <= pixelRect.bottom + tolerance;

    if (inX && inY) {
      if (nearL && nearT) return CropHandle.topLeft;
      if (nearR && nearT) return CropHandle.topRight;
      if (nearL && nearB) return CropHandle.bottomLeft;
      if (nearR && nearB) return CropHandle.bottomRight;
    }
    if (inY) {
      if (nearL) return CropHandle.left;
      if (nearR) return CropHandle.right;
    }
    if (inX) {
      if (nearT) return CropHandle.top;
      if (nearB) return CropHandle.bottom;
    }
    if (pixelRect.contains(point)) return CropHandle.move;
    return CropHandle.none;
  }
}

/// 把裁剪/旋转/翻转/透视烘焙到一张离屏图，供着色器继续做颜色调整。
///
/// 之所以先烘焙再交给 shader：Flutter 的 FragmentShader 里
/// `FlutterFragCoord()` 是画布物理坐标，canvas 变换不会改变它，
/// 直接变换绘制会导致采样错位。烘焙后 uSize 与图像尺寸重新一致。
typedef _Metrics = ({
  double w,
  double h,
  int turns,
  double rotW,
  double rotH,
  double cropW,
  double cropH,
  double scale,
  int outW,
  int outH,
});

class CropRenderer {
  /// 对外唯一入口。
  ///
  /// - 无几何 → canvas 原语（裁剪 / 90° 旋转 / 翻转）
  /// - 只有角度 → 同样是 canvas 原语（旋转缩放都在仿射能力内，一遍画完）
  /// - 有透视 → 烘焙 + crop.frag（真正的单应，画布做不了）
  static Future<ui.Image> apply(
    ui.Image src,
    CropSpec spec, {
    double maxDim = 1600,
  }) async {
    if (!spec.hasGeometry) return _canvasPath(src, spec, maxDim);
    // 四点模式与滑块模式共用同一条 shader 路径，区别只在单应矩阵怎么求。
    // hasQuad 带合法性校验：sidecar 里损坏的四边形会自然退回仿射路径，
    // 而不是拿奇异矩阵去渲染。
    if (!spec.hasQuad &&
        spec.perspectiveV == 0 &&
        spec.perspectiveH == 0 &&
        spec.distortion == 0) {
      return _canvasGeomPath(src, spec, maxDim);
    }
    return _shaderPath(src, spec, maxDim, await _uvMode());
  }

  static _Metrics _metrics(ui.Image src, CropSpec spec, double maxDim) {
    final w = src.width.toDouble();
    final h = src.height.toDouble();
    final turns = spec.quarterTurns % 4;
    final rotW = turns.isOdd ? h : w;
    final rotH = turns.isOdd ? w : h;
    final cropW = (spec.rect.width * rotW).clamp(1.0, double.infinity).toDouble();
    final cropH = (spec.rect.height * rotH).clamp(1.0, double.infinity).toDouble();
    final scale = math.min(1.0, maxDim / math.max(cropW, cropH));
    return (
      w: w,
      h: h,
      turns: turns,
      rotW: rotW,
      rotH: rotH,
      cropW: cropW,
      cropH: cropH,
      scale: scale,
      outW: math.max(1, (cropW * scale).round()),
      outH: math.max(1, (cropH * scale).round()),
    );
  }

  /// 纯裁剪 / 90° 旋转 / 翻转：走 canvas 原语，硬件最优且实测最稳。
  ///
  /// 这条路径也是「引擎自己认为正确」的基准，几何标定拿它的输出当参照。
  static Future<ui.Image> _canvasPath(
    ui.Image src,
    CropSpec spec,
    double maxDim,
  ) {
    final (
      :w,
      :h,
      :turns,
      :rotW,
      :rotH,
      :cropW,
      :cropH,
      :scale,
      :outW,
      :outH,
    ) = _metrics(src, spec, maxDim);
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.clipRect(ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()));
    canvas.scale(scale);
    canvas.translate(-spec.rect.left * rotW, -spec.rect.top * rotH);
    canvas.translate(rotW / 2, rotH / 2);
    // 翻转必须写在旋转「之前」调用（画布变换是最后调用的最先作用于图形），
    // 这样它是先旋转再翻转，即镜像发生在上屏后的画面上。
    // 写反了就会变成「图像坐标系翻转」：转 90° 后按水平翻转会看到垂直镜像。
    canvas.scale(spec.flipH ? -1 : 1, spec.flipV ? -1 : 1);
    canvas.rotate(turns * math.pi / 2);
    canvas.translate(-w / 2, -h / 2);
    canvas.drawImage(
      src,
      ui.Offset.zero,
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    return recorder.endRecording().toImage(outW, outH);
  }

  /// 只有角度微调（没有透视）时的路径：纯 canvas 原语，一遍画完。
  ///
  /// 旋转 + 缩放 + 按取景框裁切都在画布的仿射能力之内，根本不需要着色器；
  /// 少一次离屏烘焙，也就少一次重采样，比走着色器更清晰。更重要的是这条路径
  /// 的每个原语（rotate / scale / clipRect）都和「旋转 / 翻转 / 裁剪」一样是
  /// 验证过的，不受任何 y 轴约定的影响。
  static Future<ui.Image> _canvasGeomPath(
    ui.Image src,
    CropSpec spec,
    double maxDim,
  ) {
    final (
      :w,
      :h,
      :turns,
      :rotW,
      :rotH,
      :cropW,
      :cropH,
      :scale,
      :outW,
      :outH,
    ) = _metrics(src, spec, maxDim);
    final (frame, _, fc, s) = _fitOf(spec, rotW, rotH, cropW, cropH);

    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.clipRect(ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()));
    canvas.scale(scale); // 源像素 → 输出像素（整条链只在最后做一次）
    canvas.translate(-frame.left, -frame.top); // 取景框左上角归零
    // 以取景框中心为锚点放大（与 _Fit.covers 的假设一致），
    // 旋转则是绕画面自身中心——和着色器那条路径的矩阵完全对应。
    canvas.translate(fc.dx, fc.dy);
    canvas.scale(s);
    canvas.translate(-fc.dx, -fc.dy);
    canvas.rotate(spec.angle * math.pi / 180);
    canvas.scale(spec.flipH ? -1 : 1, spec.flipV ? -1 : 1); // 显示空间翻转
    canvas.rotate(turns * math.pi / 2);
    canvas.translate(-w / 2, -h / 2);
    canvas.drawImage(
      src,
      ui.Offset.zero,
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    return recorder.endRecording().toImage(outW, outH);
  }

  /// 取景框（旋转后画面中心为原点）+ 自动收边参数。
  static (ui.Rect, Float64List, ui.Offset, double) _fitOf(
    CropSpec spec,
    double rotW,
    double rotH,
    double cropW,
    double cropH,
  ) {
    final frame = ui.Rect.fromLTWH(
      spec.rect.left * rotW - rotW / 2,
      spec.rect.top * rotH - rotH / 2,
      cropW,
      cropH,
    );
    final fit = _Fit.of(
      rotW: rotW,
      rotH: rotH,
      frame: frame,
      angle: spec.angle,
      pv: spec.perspectiveV,
      ph: spec.perspectiveH,
      corners: spec.hasQuad ? spec.corners : null,
    );
    return (frame, fit.keystone, fit.frameCenter, fit.scale);
  }

  /// 带角度/透视的路径：先把旋转与翻转烘焙成图，再用 crop.frag 采样。
  static Future<ui.Image> _shaderPath(
    ui.Image src,
    CropSpec spec,
    double maxDim,
    int mode,
  ) async {
    final (
      :w,
      :h,
      :turns,
      :rotW,
      :rotH,
      :cropW,
      :cropH,
      :scale,
      :outW,
      :outH,
    ) = _metrics(src, spec, maxDim);

    // 取景框 + 自动收边（与纯角度路径共用同一份几何）
    final (frame, keystone, fc, s) =
        _fitOf(spec, rotW, rotH, cropW, cropH);

    // 先把「90° 旋转 + 翻转」烘焙成一张图，几何变形全部交给下面的采样。
    // 放大倍数取 max(1, s)，这样后面的透视采样只会缩小不会拉大，
    // 不会因为自动收边而变糊。
    //
    // 烘焙图是离屏渲染目标，一旦超出 GPU 上限就会被夹取——实测 5400×3600
    // 在 4096 上限的机器上表现为右侧一条斜着的拉扯带。4096 是所有设备都
    // 支持的安全值，宁可少放大一点也不越界。
    const double kMaxBake = 4096;
    var bakeScale = math.min(1.0, scale * math.max(1.0, s));
    final longSide = math.max(rotW, rotH) * bakeScale;
    if (longSide > kMaxBake) bakeScale *= kMaxBake / longSide;
    final rw = math.max(1, (rotW * bakeScale).round());
    final rh = math.max(1, (rotH * bakeScale).round());
    final rotated = await _bakeRotated(
      src,
      turns: turns,
      flipH: spec.flipH,
      flipV: spec.flipV,
      outW: rw,
      outH: rh,
    );

    // 正算：旋转图（烘焙后像素） → 输出画布像素
    //
    // 烘焙图的像素密度可能和原图不同，所以先把烘焙像素除回原图尺度，
    // 之后整条链路都统一在「原图像素」里算，最后才换成输出像素。
    final kx = rw / rotW;
    final ky = rh / rotH;
    var m = _ident3();
    void step(Float64List s) => m = _mul3(s, m);
    step(_m3(1 / kx, 0, 0, 0, 1 / ky, 0, 0, 0, 1)); // 烘焙像素 → 原图像素
    step(_m3(1, 0, -rotW / 2, 0, 1, -rotH / 2, 0, 0, 1)); // 移到中心
    step(_rot3(spec.angle * math.pi / 180)); // 微调角度
    step(keystone); // 梯形透视
    // 自动收边：以「取景框中心」为锚点放大，取景框原地不动、画面长大。
    // 不能写成「把图像中心对到取景框中心」——裁剪框不在正中时会多平移一次，
    // 结果是整幅图被塞进输出框（表现为裁错、上下颠倒）。
    step(_m3(s, 0, fc.dx * (1 - s), 0, s, fc.dy * (1 - s), 0, 0, 1));
    step(_m3(1, 0, -frame.left, 0, 1, -frame.top, 0, 0, 1)); // 取景框左上角归零
    step(_m3(outW / cropW, 0, 0, 0, outH / cropH, 0, 0, 0, 1)); // 输出尺度

    // 着色器需要反向：输出归一化 uv → 旋转图归一化 uv。
    // 正算的输入是烘焙像素，所以反向结果的单位也是烘焙像素，按烘焙尺寸归一化。
    var uvToTex = _mul3(
      _m3(1 / rw, 0, 0, 0, 1 / rh, 0, 0, 0, 1),
      _mul3(_inv3(m), _m3(outW.toDouble(), 0, 0, 0, outH.toDouble(), 0, 0, 0, 1)),
    );
    // 再按引擎的 y 轴约定做一次修正，统一到「左上原点」语义。
    uvToTex = _uvApply(uvToTex, mode);

    final prog = await _program;
    final shader = prog.fragmentShader()
      ..setFloat(0, outW.toDouble())
      ..setFloat(1, outH.toDouble());
    for (var i = 0; i < 9; i++) {
      shader.setFloat(2 + i, uvToTex[i]);
    }
    // 11 = 畸变系数。-100..100 映射到 ±0.35，角上最大位移约 8% 画面。
    shader.setFloat(11, spec.distortion / 100 * 0.35);
    shader.setImageSampler(0, rotated);

    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      ui.Rect.fromLTWH(0, 0, outW.toDouble(), outH.toDouble()),
      ui.Paint()..shader = shader,
    );
    final image = await recorder.endRecording().toImage(outW, outH);
    shader.dispose();
    return image;
  }

  static Future<ui.FragmentProgram>? _programFuture;

  static Future<ui.FragmentProgram> get _program =>
      _programFuture ??= ui.FragmentProgram.fromAsset('shaders/crop.frag');

  /// 归一化坐标下的 y 翻转：(x, y) → (x, 1-y)。
  static final Float64List _flip3 =
      Float64List.fromList(const [1, 0, 0, 0, -1, 1, 0, 0, 1]);

  static Future<int>? _uvModeFuture;

  /// 引擎里「输出归一化 uv → 纹理 uv」这条链的 y 轴约定，取值 0..3：
  ///
  /// | 值 | 修正              | 含义                                   |
  /// |----|-------------------|----------------------------------------|
  /// | 0  | M                 | FragCoord 与 texture 都左上原点         |
  /// | 1  | M·F               | 两者都左下原点（采样前先翻 y）          |
  /// | 2  | F·M               | FragCoord 左上、texture 左下            |
  /// | 3  | F·M·F             | FragCoord 左下、texture 左上            |
  ///
  /// 四种在数学上互不相同，只靠「单位矩阵渲一遍看是否颠倒」只能区分其中两种
  /// （见 [_detectUvMode] 的说明），所以改成一次能唯一确定的标定。
  static Future<int> _uvMode() => _uvModeFuture ??= _detectUvMode();

  /// 当前引擎的 y 轴约定（0..3），仅用于诊断与真机日志。
  static Future<int> get uvTestMode => _uvMode();

  static Float64List _uvApply(Float64List m, int mode) {
    switch (mode) {
      case 1:
        return _mul3(m, _flip3);
      case 2:
        return _mul3(_flip3, m);
      case 3:
        return _mul3(_flip3, _mul3(m, _flip3));
      default:
        return m;
    }
  }

  /// 用「同一套真实管线」自我标定，基准是 canvas 原语路径（引擎自己认可的正确结果）。
  ///
  /// 判据不能用「四角取样」：mode 1（M·F）与 mode 2（F·M）只差一个 2θ 的旋转，
  /// 四角取样点离象限边界太远，两者会给出完全相同的四角配色——实测在 Impeller
  /// 上就是这么选错的。改成整幅逐像素比对，并用一块「每行每列颜色都不同」的
  /// 渐变探针，任何翻转/错位都会立刻变成几十级的平均像素差。
  ///
  /// 裁切框取「下半部分」而不是全幅：y 方向平移量足够大，mode 1 与 mode 2 的
  /// 输出会落在源图完全不同的区域，不可能再撞车。
  static Future<int> _detectUvMode() async {
    ui.Image? probe;
    ui.Image? base;
    final temps = <ui.Image>[];
    try {
      probe = await _probeGradient(128, 96);
      // 参照：同一个角度，用 canvas 原语画一遍。旋转与缩放在画布的仿射能力
      // 之内，这条路径和「旋转 / 翻转 / 裁剪」共用同一批原语，是可靠基准。
      const spec = CropSpec(angle: 15);
      base = await _canvasGeomPath(probe, spec, 128);
      var best = 0;
      var bestDiff = double.infinity;
      for (var mode = 0; mode < 4; mode++) {
        final got = await _shaderPath(probe, spec, 128, mode);
        temps.add(got);
        final diff = await _mad(base, got);
        if (kDebugMode) {
          debugPrint('[crop] uv 约定 mode=$mode 与基准相差 ${diff.toStringAsFixed(2)}');
        }
        if (diff < bestDiff) {
          bestDiff = diff;
          best = mode;
        }
      }
      if (kDebugMode) {
        debugPrint('[crop] 着色器 uv 约定 = $best（相差 '
            '${bestDiff.toStringAsFixed(2)}）');
      }
      return best;
    } catch (_) {
      return 0;
    } finally {
      for (final t in temps) {
        t.dispose();
      }
      base?.dispose();
      probe?.dispose();
    }
  }

  /// 横纵渐变探针：每行每列颜色都不同。
  static Future<ui.Image> _probeGradient(int w, int h) {
    final px = Uint8List(w * h * 4);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final i = (y * w + x) * 4;
        px[i] = x * 255 ~/ (w - 1);
        px[i + 1] = y * 255 ~/ (h - 1);
        px[i + 2] = 128;
        px[i + 3] = 255;
      }
    }
    final c = Completer<ui.Image>();
    ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888, c.complete);
    return c.future;
  }

  /// 两张同尺寸图之间的平均像素差（0..255）。
  static Future<double> _mad(ui.Image a, ui.Image b) async {
    if (a.width != b.width || a.height != b.height) return 999;
    final da = await a.toByteData(format: ui.ImageByteFormat.rawRgba);
    final db = await b.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (da == null || db == null) return 999;
    final pa = da.buffer.asUint8List();
    final pb = db.buffer.asUint8List();
    var sum = 0;
    for (var i = 0; i < pa.length; i += 4) {
      sum += (pa[i] - pb[i]).abs() +
          (pa[i + 1] - pb[i + 1]).abs() +
          (pa[i + 2] - pb[i + 2]).abs();
    }
    return sum / (a.width * a.height * 3);
  }

  /// 透视斜率上限：滑杆打满 100 时梯形最窄边为最宽边的 0.65 倍。
  static const double _kSlope = 0.35;

  /// 把 90° 旋转与翻转烘焙成一张图（纯 canvas 原语，实测最稳）。
  static Future<ui.Image> _bakeRotated(
    ui.Image src, {
    required int turns,
    required bool flipH,
    required bool flipV,
    required int outW,
    required int outH,
  }) {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.translate(outW / 2, outH / 2);
    // 与 canvas 原语路径保持完全一致的顺序：先旋转，再在画面坐标系里翻转。
    canvas.scale(flipH ? -1 : 1, flipV ? -1 : 1);
    canvas.rotate(turns * math.pi / 2);
    canvas.scale(outW / (turns.isOdd ? src.height : src.width));
    canvas.translate(-src.width / 2, -src.height / 2);
    canvas.drawImage(
      src,
      ui.Offset.zero,
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    return recorder.endRecording().toImage(outW, outH);
  }

  // —— 3×3 行主序矩阵工具（第三行为投影行，可含透视分量）——

  static Float64List _ident3() => Float64List.fromList(
        const [1, 0, 0, 0, 1, 0, 0, 0, 1],
      );

  static Float64List _m3(
    double a,
    double b,
    double c,
    double d,
    double e,
    double f,
    double g,
    double h,
    double i,
  ) =>
      Float64List.fromList([a, b, c, d, e, f, g, h, i]);

  /// 顺时针旋转（屏幕坐标 y 向下）。
  static Float64List _rot3(double rad) {
    final cs = math.cos(rad);
    final sn = math.sin(rad);
    return _m3(cs, -sn, 0, sn, cs, 0, 0, 0, 1);
  }

  /// 先应用 [n]，再应用 [m]。
  static Float64List _mul3(Float64List m, Float64List n) {
    final o = Float64List(9);
    for (var r = 0; r < 3; r++) {
      for (var c = 0; c < 3; c++) {
        var sum = 0.0;
        for (var k = 0; k < 3; k++) {
          sum += m[r * 3 + k] * n[k * 3 + c];
        }
        o[r * 3 + c] = sum;
      }
    }
    return o;
  }

  static Float64List _inv3(Float64List m) {
    final a = m[0], b = m[1], c = m[2];
    final d = m[3], e = m[4], f = m[5];
    final g = m[6], h = m[7], i = m[8];
    final A = e * i - f * h;
    final B = -(d * i - f * g);
    final C = d * h - e * g;
    final det = a * A + b * B + c * C;
    if (det.abs() < 1e-12) return _ident3();
    final id = 1 / det;
    return _m3(
      A * id,
      -(b * i - c * h) * id,
      (b * f - c * e) * id,
      B * id,
      (a * i - c * g) * id,
      -(a * f - c * d) * id,
      C * id,
      -(a * h - b * g) * id,
      (a * e - b * d) * id,
    );
  }

  static ui.Offset _project(Float64List m, double x, double y) {
    final w = m[6] * x + m[7] * y + m[8];
    if (w.abs() < 1e-9) return ui.Offset.zero;
    return ui.Offset(
      (m[0] * x + m[1] * y + m[2]) / w,
      (m[3] * x + m[4] * y + m[5]) / w,
    );
  }

  /// 凸多边形包含判定。
  static bool _inside(List<ui.Offset> poly, ui.Offset p) {
    var pos = false, neg = false;
    for (var i = 0; i < poly.length; i++) {
      final a = poly[i];
      final b = poly[(i + 1) % poly.length];
      final cr =
          (b.dx - a.dx) * (p.dy - a.dy) - (b.dy - a.dy) * (p.dx - a.dx);
      if (cr > 1e-9) pos = true;
      if (cr < -1e-9) neg = true;
      if (pos && neg) return false;
    }
    return true;
  }

  /// 求把 [src] 四点映射到 [dst] 四点的单应矩阵（行主序 3×3）。
  static Float64List _homography(List<ui.Offset> src, List<ui.Offset> dst) {
    // 增广矩阵 8x9，未知量顺序 [a, d, g, b, e, h, c, f]
    final a = List<List<double>>.generate(
      8,
      (_) => List<double>.filled(9, 0),
    );
    for (var i = 0; i < 4; i++) {
      final x = src[i].dx, y = src[i].dy;
      final X = dst[i].dx, Y = dst[i].dy;
      final r = i * 2;
      a[r][0] = x;
      a[r][3] = y;
      a[r][2] = -X * x;
      a[r][5] = -X * y;
      a[r][6] = 1;
      a[r][8] = X;
      a[r + 1][1] = x;
      a[r + 1][4] = y;
      a[r + 1][2] = -Y * x;
      a[r + 1][5] = -Y * y;
      a[r + 1][7] = 1;
      a[r + 1][8] = Y;
    }
    // 列主元高斯-约当消元
    for (var col = 0; col < 8; col++) {
      var pivot = col;
      for (var r = col + 1; r < 8; r++) {
        if (a[r][col].abs() > a[pivot][col].abs()) pivot = r;
      }
      if (a[pivot][col].abs() < 1e-12) return _ident3();
      if (pivot != col) {
        final tmp = a[pivot];
        a[pivot] = a[col];
        a[col] = tmp;
      }
      final pvVal = a[col][col];
      for (var c = col; c < 9; c++) {
        a[col][c] /= pvVal;
      }
      for (var r = 0; r < 8; r++) {
        if (r == col) continue;
        final f = a[r][col];
        if (f == 0) continue;
        for (var c = col; c < 9; c++) {
          a[r][c] -= f * a[col][c];
        }
      }
    }
    final u = List<double>.generate(8, (i) => a[i][8]);
    return _m3(u[0], u[3], u[6], u[1], u[4], u[7], u[2], u[5], 1);
  }
}

/// 透视 + 微调角度的几何参数（坐标系原点在旋转后画面的中心）。
class _Fit {
  _Fit._({
    required this.keystone,
    required this.frameCenter,
    required this.scale,
  });

  /// 梯形单应矩阵（行主序 3×3）。
  final Float64List keystone;

  /// 取景框中心（旋转后画面中心为原点）。自动收边以它为锚点。
  final ui.Offset frameCenter;

  /// 自动收边的放大倍数：刚好让梯形盖住取景框，绝不露白。
  final double scale;

  factory _Fit.of({
    required double rotW,
    required double rotH,
    required ui.Rect frame,
    required double angle,
    required double pv,
    required double ph,
    required List<ui.Offset>? corners,
  }) {
    final hx = rotW / 2;
    final hy = rotH / 2;

    // 旋转后画面四角（以画面中心为原点），也是两种模式的共同参照矩形。
    final src = <ui.Offset>[
      ui.Offset(-hx, -hy),
      ui.Offset(hx, -hy),
      ui.Offset(hx, hy),
      ui.Offset(-hx, hy),
    ];

    final Float64List hMat;
    if (corners != null) {
      // 四点模式：把用户框出的源图四边形拉正成整个画面矩形。
      // 方向与滑块模式相反——滑块是「矩形 → 梯形」（把图变形），
      // 四点是「四边形 → 矩形」（把选中的那块拉回来）。两者恰好互逆，
      // 所以同一条正算链、同一个自动收边判据都能直接用。
      final q = <ui.Offset>[
        for (final p in corners)
          ui.Offset((p.dx * 2 - 1) * hx, (p.dy * 2 - 1) * hy),
      ];
      hMat = CropRenderer._homography(q, src);
    } else {
      final tv = pv / 100 * CropRenderer._kSlope; // 上边宽度修正
      final th = ph / 100 * CropRenderer._kSlope; // 左边高度修正
      final tw = 1 + tv;
      final bw = 1 - tv;
      final lh = 1 + th;
      final rh = 1 - th;
      final dst = <ui.Offset>[
        ui.Offset(-hx * tw, -hy * lh),
        ui.Offset(hx * tw, -hy * rh),
        ui.Offset(hx * bw, hy * rh),
        ui.Offset(-hx * bw, hy * lh),
      ];
      hMat = CropRenderer._homography(src, dst);
    }

    final rad = angle * math.pi / 180;
    final cs = math.cos(rad);
    final sn = math.sin(rad);

    ui.Offset proj(ui.Offset p) => CropRenderer._project(
          hMat,
          p.dx * cs - p.dy * sn,
          p.dx * sn + p.dy * cs,
        );

    final quad = [for (final p in src) proj(p)];
    final fc = frame.center;
    final frameCorners = [
      frame.topLeft,
      frame.topRight,
      frame.bottomRight,
      frame.bottomLeft,
    ];

    // 二分最小的放大倍数：以取景框中心为锚点放大，直到梯形盖住整个取景框。
    bool covers(double s) {
      final poly = [for (final p in quad) fc + (p - fc) * s];
      for (final c in frameCorners) {
        if (!CropRenderer._inside(poly, c)) return false;
      }
      return true;
    }

    double s;
    if (covers(1)) {
      s = 1;
    } else {
      var lo = 1.0, hi = 64.0;
      for (var i = 0; i < 32; i++) {
        final mid = (lo + hi) / 2;
        if (covers(mid)) {
          hi = mid;
        } else {
          lo = mid;
        }
      }
      s = hi;
    }

    return _Fit._(
      keystone: hMat,
      frameCenter: fc,
      scale: s,
    );
  }
}
