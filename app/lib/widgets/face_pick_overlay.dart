import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../adjust/face_anchor.dart';

/// 人脸定位的画面交互层。
///
/// 只做两件事：
/// 1. 把点击位置换算成画面归一化坐标回调出去（手点两只眼睛）；
/// 2. 把**当前锚点推导出来的区域**画在画面上——脸框、两只眼、嘴。
///
/// 为什么要把区域画出来：美颜第二阶段的效果（亮眼 / 黑眼圈 / 牙齿 / 红润）
/// 都是「在某块区域上作画」，锚点错了它们就在鼻子或头发上动。只看滑杆
/// 推了没反应、或者反应在不该反应的地方，用户无从判断是「没检测到脸」
/// 还是「检测歪了」。画出区域，一眼就能看出该不该手点重定位。
///
/// 区域坐标与 `adjust.frag` 里的 `faceSpace` 严格一致：以两眼连线中点
/// 为原点、眼距为 1 个单位、按**短边**归一化。两边算同一套数才不会出现
/// 「框在这儿、效果在别处」。
class FacePickOverlay extends StatelessWidget {
  const FacePickOverlay({
    super.key,
    required this.aspectRatio,
    required this.accent,
    required this.onTap,
    this.face,
    this.first,
    this.picking = false,
  });

  /// 照片宽高比（宽 / 高），用于算 contain 显示矩形。
  final double aspectRatio;

  final Color accent;

  /// 点击回调，参数是画面归一化坐标。
  final void Function(Offset normalized) onTap;

  /// 已定位的锚点（没有就只画引导，不画区域）。
  final FaceAnchor? face;

  /// 手点定位时已经记下的第一只眼睛。
  final Offset? first;

  /// 是否处于手点态。手点态下区域画得更实，方便对齐。
  final bool picking;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final rect = containRect(
          Size(constraints.maxWidth, constraints.maxHeight),
          aspectRatio,
        );
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapUp: (d) {
            if (rect.width <= 0 || rect.height <= 0) return;
            final x = (d.localPosition.dx - rect.left) / rect.width;
            final y = (d.localPosition.dy - rect.top) / rect.height;
            // 点在照片外面：归一化会被夹到边上，等于把眼睛摆到画框角上。
            if (x < 0 || x > 1 || y < 0 || y > 1) return;
            onTap(Offset(x, y));
          },
          child: CustomPaint(
            painter: _FacePainter(
              rect: rect,
              accent: accent,
              face: face,
              first: first,
              picking: picking,
            ),
          ),
        );
      },
    );
  }

  /// BoxFit.contain 下照片在容器里的实际矩形（与 SpotOverlay 同一套算法）。
  static Rect containRect(Size box, double aspect) {
    if (box.width <= 0 || box.height <= 0 || aspect <= 0) return Rect.zero;
    var w = box.width;
    var h = w / aspect;
    if (h > box.height) {
      h = box.height;
      w = h * aspect;
    }
    return Rect.fromLTWH((box.width - w) / 2, (box.height - h) / 2, w, h);
  }
}

class _FacePainter extends CustomPainter {
  _FacePainter({
    required this.rect,
    required this.accent,
    required this.face,
    required this.first,
    required this.picking,
  });

  final Rect rect;
  final Color accent;
  final FaceAnchor? face;
  final Offset? first;
  final bool picking;

  @override
  void paint(Canvas canvas, Size size) {
    if (rect.width <= 0) return;
    final short = math.min(rect.width, rect.height);
    final asp = rect.width / rect.height;

    // 面部空间（原点 = 两眼中点、**单位 = 一个眼距**）→ 屏幕。
    //
    // 最容易错的一步：传进来的 fx / fy 是「几个眼距」，不是归一化坐标，
    // 必须先乘 a.eye 才换算成短边归一化值。漏乘会画出几个脸那么大的圈。
    // 之后按 faceToUv 的规则折算到 uv（横构图 x 除 asp，竖构图 y 乘 asp），
    // 两种构图的结果恰好都等于「短边像素」，所以绘制时乘短边即可。
    Offset toScreen(double fx, double fy, FaceAnchor a) {
      final ux = fx * a.eye;
      final uy = fy * a.eye;
      return Offset(
        rect.left + (a.x + (asp >= 1 ? ux / asp : ux)) * rect.width,
        rect.top + (a.y + (asp >= 1 ? uy : uy * asp)) * rect.height,
      );
    }

    final a = face;
    if (a != null && a.isValid) {
      final fd = a.eye * short;
      final stroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.3
        ..color = accent.withValues(alpha: picking ? 0.95 : 0.55);

      // 脸框：椭圆，中心在眼下一点点，上下各留出额头与下巴。
      final center = toScreen(0, 0.28, a);
      canvas.drawOval(
        Rect.fromCenter(
          center: center,
          width: 1.06 * fd * 2,
          height: 1.36 * fd * 2,
        ),
        stroke,
      );

      // 两只眼（眼白那一圈）与嘴的横向范围。
      final eyePaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6
        ..color = accent.withValues(alpha: picking ? 1.0 : 0.8);
      for (final sx in const [-0.5, 0.5]) {
        final c = toScreen(sx, 0.0, a);
        canvas.drawOval(
          Rect.fromCenter(
            center: c,
            width: 0.62 * fd,
            height: 0.44 * fd,
          ),
          eyePaint,
        );
      }
      final mouth = toScreen(0, 1.18, a);
      canvas.drawLine(
        mouth.translate(-0.42 * fd, 0),
        mouth.translate(0.42 * fd, 0),
        stroke,
      );

      // 中点十字：锚点的实际位置，方便看出偏了多少。
      final mid = toScreen(0, 0, a);
      final cross = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = accent.withValues(alpha: 0.5);
      canvas.drawLine(
          mid.translate(-4, 0), mid.translate(4, 0), cross);
      canvas.drawLine(
          mid.translate(0, -4), mid.translate(0, 4), cross);
    }

    // 手点时已点的第一只眼。
    final f = first;
    if (f != null) {
      final p = Offset(
        rect.left + f.dx * rect.width,
        rect.top + f.dy * rect.height,
      );
      canvas.drawCircle(
        p,
        9,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.8
          ..color = accent,
      );
      canvas.drawCircle(p, 2.6, Paint()..color = accent);
    }
  }

  @override
  bool shouldRepaint(_FacePainter old) =>
      old.rect != rect ||
      old.accent != accent ||
      old.face != face ||
      old.first != first ||
      old.picking != picking;
}
