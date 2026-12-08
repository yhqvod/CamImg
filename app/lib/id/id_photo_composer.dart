import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:ui' show Rect, Size;

import '../adjust/seg_mask.dart';
import 'id_photo_framing.dart';
import 'id_photo_spec.dart';

/// 证件照合成：裁切 + 换底 + 排版，全在 Dart 的 Canvas 上做。
///
/// 为什么不走着色器：证件照的输出是**固定像素尺寸**（一寸 295×413），
/// 而着色器链是按预览尺寸跑的，最后还要再缩一次；两次重采样会把眼睛
/// 糊成一片。这里直接按目标尺寸画一次，边缘最利落。
class IdPhotoComposer {
  const IdPhotoComposer._();

  /// 把源图裁成一张证件照。
  ///
  /// [segGrid] 是 [SegMask.size]×[SegMask.size] 的类别图：给了就按它抠掉
  /// 背景、填 [bg]；`null` 表示没有掩码，保持原背景（界面上要说明
  /// 「底色不生效」）。
  ///
  /// 为什么是**逐像素**合成而不是 `Canvas` + `dstIn`：掩码放大之后边缘
  /// 仍是一串折角，纯按掩码混出来的头发边缘像剪纸。这里在过渡带里再看
  /// 一眼**颜色**——与背景色接近的往透明压、明显不是背景的（深发丝）
  /// 拉回不透明。掩码定「大概在哪」，颜色定「这一像素是不是」。
  static Future<ui.Image> compose({
    required ui.Image src,
    required Rect srcRect,
    required IdPhotoSpec spec,
    required IdPhotoBg bg,
    Uint8List? segGrid,
    double feather = 0.85,
  }) async {
    final w = spec.pxW;
    final h = spec.pxH;
    final srcSize = Size(src.width.toDouble(), src.height.toDouble());
    final rect = clampSourceRect(srcRect, srcSize);

    // 1) 裁切区的像素（目标尺寸下一份）。
    final pixels = await _cropPixels(src, rect, w, h);
    final hasMask = segGrid != null && segGrid.length == SegMask.size * SegMask.size;
    if (!hasMask) {
      return _decode(pixels, w, h);
    }

    // 2) 掩码平面（384×384，已插值 + 平滑）。
    final plane = _alphaPlane(segGrid, feather);

    // 3) 背景色估计：掩码认为「这是背景」的那些像素的中位水平。
    //    不用整帧均值：证件照原背景往往有渐变与阴影，均值会被亮面拉偏。
    final bgEst = _estimateBackground(pixels, plane, rect, srcSize, w, h);

    // 4) 第一遍：alpha 表。
    //
    //    要单独存一张表，因为第二遍的「边界反解」要看**邻域**——a≈1 的
    //    像素只有在自己旁边确实有半透明像素时，才允许怀疑它。
    final alpha = Float32List(w * h);
    for (var y = 0; y < h; y++) {
      // 输出行对应的源图 y（归一化）→ 掩码小数坐标。
      final sy = (rect.top + (y + 0.5) / h * rect.height) / srcSize.height;
      final my = (sy * SegMask.texSize - 0.5).clamp(0.0, SegMask.texSize - 1.0);
      final my0 = my.floor();
      final my1 = math.min(my0 + 1, SegMask.texSize - 1);
      final fy = my - my0;
      for (var x = 0; x < w; x++) {
        final sx = (rect.left + (x + 0.5) / w * rect.width) / srcSize.width;
        final mx = (sx * SegMask.texSize - 0.5).clamp(0.0, SegMask.texSize - 1.0);
        final mx0 = mx.floor();
        final mx1 = math.min(mx0 + 1, SegMask.texSize - 1);
        final fx = mx - mx0;

        final a00 = plane[my0 * SegMask.texSize + mx0];
        final a10 = plane[my0 * SegMask.texSize + mx1];
        final a01 = plane[my1 * SegMask.texSize + mx0];
        final a11 = plane[my1 * SegMask.texSize + mx1];
        var a = (a00 * (1 - fx) + a10 * fx) * (1 - fy) +
            (a01 * (1 - fx) + a11 * fx) * fy;

        if (a > 0.02 && a < 0.98) {
          // 过渡带：颜色离「原背景色」越远，越确定是主体。
          final i = (y * w + x) * 4;
          final r = pixels[i].toDouble();
          final g = pixels[i + 1].toDouble();
          final b = pixels[i + 2].toDouble();
          final d = math.sqrt((r - bgEst[0]) * (r - bgEst[0]) +
                  (g - bgEst[1]) * (g - bgEst[1]) +
                  (b - bgEst[2]) * (b - bgEst[2])) /
              255.0;
          final k = (d / 0.20).clamp(0.0, 1.0);
          // 0.35 的下限：掩码说「这里有一半是人」，那就至少留三分之一，
          // 否则细发丝会被整条削掉，头顶出现缺口。
          a = (a * (0.35 + 0.85 * k)).clamp(0.0, 1.0);
        }
        alpha[y * w + x] = a;
      }
    }

    // 5) 第二遍：合成。
    final out = Uint8List(w * h * 4);
    final br = bg.r.toDouble(), bgg = bg.g.toDouble(), bb = bg.b.toDouble();
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        final idx = y * w + x;
        final i = idx * 4;
        final a = alpha[idx];
        final r = pixels[i].toDouble();
        final g = pixels[i + 1].toDouble();
        final b = pixels[i + 2].toDouble();

        if (a < 0.02) {
          // 纯背景：直接写底色，不走下面的加减。
          //
          // 原背景往往有渐变（墙面一侧受光、招牌带明暗），而 [bgEst] 只是
          // 一个均值。留着加减的那点残差，纯色底上就是一层脏灰。
          out[i] = br.round().clamp(0, 255);
          out[i + 1] = bgg.round().clamp(0, 255);
          out[i + 2] = bb.round().clamp(0, 255);
          out[i + 3] = 255;
          continue;
        }

        // 边界像素：拿旁边实心前景当尺子，反解「这一像素里到底几成是人」。
        //
        // 为什么不是「a≈1 才反解」：a 会**两个方向**都估偏。掩码把蓝招牌
        // 划进人物时 a=0.97，像素里其实只有七成是人；反过来在背景一侧
        // a 又压到 0.05，而重采样出来的混色里有三成是人。前面那种在边缘
        // 留一圈蓝，后一种把发丝扣成白边——都是同一件事：a 和像素里真实
        // 的覆盖率 β 不同源（掩码走 192→512→295 的插值，图像走 64→295
        // 的重采样），只在几何上「大致对齐」。
        //
        //   β = ⟨orig − bg, fg − bg⟩ / |fg − bg|²
        //
        // 求 orig 在「背景→前景」这条线上的投影比例，三通道一起投。合成图
        // 实测 β=0.728，三个通道各自算出来 0.725 / 0.729 / 0.729，一致到
        // 小数点后两位。掩码在这里的 a 是 0.97，按 a 走要留 27 级蓝。
        if (a > 0.02) {
          final fg = _edgeForeground(pixels, alpha, x, y, w, h);
          if (fg != null) {
            final bdr = fg[0] - bgEst[0];
            final bdg = fg[1] - bgEst[1];
            final bdb = fg[2] - bgEst[2];
            final denom = bdr * bdr + bdg * bdg + bdb * bdb;
            // 1600 ≈ 40 级的距离：前景色与背景色太接近时这条线没有方向，
            // 硬投只会把噪声放大成彩点。
            if (denom > 1600) {
              var beta = ((r - bgEst[0]) * bdr +
                      (g - bgEst[1]) * bdg +
                      (b - bgEst[2]) * bdb) /
                  denom;
              // 超出这个范围说明「尺子」取错了（多半取到了另一侧的场景
              // 元素），退回下面的加减式，别硬凑。
              if (beta > -0.15 && beta < 1.15) {
                beta = beta.clamp(0.0, 1.0);
                out[i] = (fg[0] * beta + br * (1 - beta)).round().clamp(0, 255);
                out[i + 1] =
                    (fg[1] * beta + bgg * (1 - beta)).round().clamp(0, 255);
                out[i + 2] =
                    (fg[2] * beta + bb * (1 - beta)).round().clamp(0, 255);
                out[i + 3] = 255;
                continue;
              }
            }
          }
        }

        // 过渡带合成：**先把原背景扣掉，再补上新底色**。
        //
        // 直接 mix(orig, target, inv) 是错的。过渡带里的 orig 本身已经是
        // 「前景·a + 原背景·(1-a)」，再往目标色混，等于把原背景按 (1-a)
        // 整份留了下来——原背景是什么色，发丝外沿就挂一圈什么色的描边。
        //
        // 实测（v1.3.40 真机，蓝招牌背景 → 绿底，头顶一段 42000 像素）：
        // 过渡带均值从正常混合的 B-R = +8 涨到 +31，放大 2 倍是一圈青蓝
        // 描边；证件照裁切放大 3.35 倍后变成 10 个屏幕像素宽的蓝带，白底
        // 上一眼就能看见。
        //
        //      已有   orig = fg·a + bg·(1-a)
        //      想要   out  = fg·a + target·(1-a)
        //      相减   out  = orig + (target - bg)·(1-a)
        //
        // 写成加减而不是反解 fg = (orig - bg·(1-a))/a，是因为后者要除以
        // a：a→0 时放大噪声，细发丝会炸成彩点。加减式在 a=1 时原样返回，
        // 在 a→0 时收敛到 target，两端都是安全的。
        final inv = 1.0 - a;
        out[i] = (r + (br - bgEst[0]) * inv).round().clamp(0, 255);
        out[i + 1] = (g + (bgg - bgEst[1]) * inv).round().clamp(0, 255);
        out[i + 2] = (b + (bb - bgEst[2]) * inv).round().clamp(0, 255);
        out[i + 3] = 255;
      }
    }
    return _decode(out, w, h);
  }

  /// 边界像素的「前景参考色」，没有就返回 null。
  ///
  /// 只在 a≈1 的像素上调用，[alpha] 是整幅的 alpha 表。两个条件缺一不可：
  /// 邻域里必须有半透明像素（证明这里确实是边线，而不是前景内部），
  /// 邻域里必须有实心前景（不然拿什么当尺子）。
  ///
  /// 少了前一条，头发上被蓝招牌映亮的那几缕会被判成「其实是背景」，
  /// 抠出一串透明孔洞——那种洞比描边难看得多。
  static List<double>? _edgeForeground(
    Uint8List px,
    Float32List alpha,
    int x,
    int y,
    int w,
    int h,
  ) {
    var hasSoft = false;
    var bestA = 0.0;
    var bestI = -1;
    for (var dy = -2; dy <= 2; dy++) {
      final yy = y + dy;
      if (yy < 0 || yy >= h) continue;
      for (var dx = -2; dx <= 2; dx++) {
        final xx = x + dx;
        if (xx < 0 || xx >= w) continue;
        if (dx == 0 && dy == 0) continue;
        final a = alpha[yy * w + xx];
        if (a < 0.9) hasSoft = true;
        if (a > bestA) {
          bestA = a;
          bestI = (yy * w + xx) * 4;
        }
      }
    }
    if (!hasSoft || bestI < 0 || bestA < 0.98) return null;
    return [
      px[bestI].toDouble(),
      px[bestI + 1].toDouble(),
      px[bestI + 2].toDouble(),
    ];
  }

  /// 把源图的一块画到 w×h，读回 RGBA。
  static Future<Uint8List> _cropPixels(
      ui.Image src, Rect rect, int w, int h) async {
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    canvas.drawImageRect(
      src,
      rect,
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.high,
    );
    final picture = recorder.endRecording();
    final img = await picture.toImage(w, h);
    picture.dispose();
    final data = await img.toByteData(format: ui.ImageByteFormat.rawRgba);
    img.dispose();
    if (data == null) throw StateError('读取像素失败');
    return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
  }

  static Future<ui.Image> _decode(Uint8List rgba, int w, int h) {
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(rgba, w, h, ui.PixelFormat.rgba8888, done.complete);
    return done.future;
  }

  /// 原背景色估计：掩码里「很确定是背景」（<0.08）的像素求均值。
  ///
  /// 隔行隔列取样即可——只要一个颜色，不需要每个像素。样本不够时退回
  /// 中灰，让过渡带修正退化成「不做修正」，而不是把整张脸压成灰。
  static List<double> _estimateBackground(
    Uint8List pixels,
    Float32List plane,
    Rect rect,
    Size srcSize,
    int w,
    int h,
  ) {
    var r = 0.0, g = 0.0, b = 0.0, n = 0;
    const step = 4;
    for (var y = 0; y < h; y += step) {
      final sy = (rect.top + (y + 0.5) / h * rect.height) / srcSize.height;
      final my = (sy * SegMask.texSize).clamp(0, SegMask.texSize - 1).toInt();
      for (var x = 0; x < w; x += step) {
        final sx = (rect.left + (x + 0.5) / w * rect.width) / srcSize.width;
        final mx = (sx * SegMask.texSize).clamp(0, SegMask.texSize - 1).toInt();
        if (plane[my * SegMask.texSize + mx] > 0.08) continue;
        final i = (y * w + x) * 4;
        r += pixels[i];
        g += pixels[i + 1];
        b += pixels[i + 2];
        n++;
      }
    }
    if (n < 24) return const [128, 128, 128];
    return [r / n, g / n, b / n];
  }

  /// 把一张证件照排到相纸上（一版多张）。
  ///
  /// [cell] 是 [compose] 的结果，本方法不重新裁切——同一张反复画，
  /// 保证一版里的每一格像素完全一致（重算会因浮点误差出现细微差别）。
  static Future<ui.Image> composeSheet({
    required ui.Image cell,
    required IdPhotoSheet sheet,
  }) async {
    final w = sheet.widthPx;
    final h = sheet.heightPx;
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    // 纸是**白的**，不是证件照的底色：冲印店拿到的是一张白纸，上面
    // 贴着若干张蓝底/红底小照。整张刷成蓝的，裁下来每张四周都会多一圈
    // 蓝边，看着像漏印。
    canvas.drawRect(
      Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..color = const ui.Color(0xFFFFFFFF),
    );

    final mmToPx = IdPhotoSpec.dpi / 25.4;
    final cw = sheet.cellWmm * mmToPx;
    final ch = sheet.cellHmm * mmToPx;
    final paint = ui.Paint()..filterQuality = ui.FilterQuality.high;
    for (var i = 0; i < sheet.count; i++) {
      final (x, y) = sheet.cellOriginMm(i);
      final dst = Rect.fromLTWH(x * mmToPx, y * mmToPx, cw, ch);
      canvas.drawImageRect(
        cell,
        Rect.fromLTWH(0, 0, cell.width.toDouble(), cell.height.toDouble()),
        dst,
        paint,
      );
    }

    final picture = recorder.endRecording();
    final out = await picture.toImage(w, h);
    picture.dispose();
    return out;
  }

  /// 类别图 → 人像 alpha 平面（384×384，0–1）。
  ///
  /// 用 `SegMask.packTexture` 的 A 通道（背景权重）取反：它已经把低分辨率
  /// 的类别图做成了带双三次插值的连续量，正是这里要的东西。自己再写
  /// 一遍插值只会和着色器里的边缘对不上——同一张照片，预览里换背景和
  /// 证件照里换底色应该在同一条边线上。
  ///
  /// 最后做一次 3×3 平均（约 2–3 个输出像素）：类别图放大到证件照
  /// 尺寸后，等值线仍是一串小折角，不糊这一下，头发边缘就是一排锯齿。
  /// 模糊只影响 alpha，内部完全不透明区一格都不动。
  static Float32List _alphaPlane(Uint8List grid, double feather) {
    final tex = SegMask.packTexture(grid);
    final n = SegMask.texSize * SegMask.texSize;
    final plane = Float32List(n);
    final half = (0.5 * feather).clamp(0.0, 0.49);
    final lo = 0.5 - half;
    final hi = 0.5 + half;
    final span = math.max(1e-4, hi - lo);
    for (var i = 0; i < n; i++) {
      final person = 1.0 - tex[i * 4 + 3] / 255.0;
      final t = ((person - lo) / span).clamp(0.0, 1.0);
      plane[i] = t * t * (3.0 - 2.0 * t);
    }

    const w = SegMask.texSize;
    final out = Float32List(n);
    for (var y = 0; y < w; y++) {
      final y0 = y > 0 ? y - 1 : 0;
      final y1 = y < w - 1 ? y + 1 : w - 1;
      for (var x = 0; x < w; x++) {
        final x0 = x > 0 ? x - 1 : 0;
        final x1 = x < w - 1 ? x + 1 : w - 1;
        var sum = 0.0;
        for (var yy = y0; yy <= y1; yy++) {
          final row = yy * w;
          for (var xx = x0; xx <= x1; xx++) {
            sum += plane[row + xx];
          }
        }
        out[y * w + x] = sum / ((y1 - y0 + 1) * (x1 - x0 + 1));
      }
    }
    return out;
  }
}
