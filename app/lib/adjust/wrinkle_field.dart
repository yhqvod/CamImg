import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import 'blemish.dart';
import 'face_features.dart';

/// 纹路图：把「这条像素有多像一条凹陷的暗线」按区域写进四个通道。
///
/// **判据为什么是 DoG 的差，而不是「比周围暗」。** 皱纹、眉毛、鼻影、
/// 发丝在绝对亮度上都比周围暗，只按「暗」取会把眉毛和鼻影一起选上，
/// 一提亮就成白眉。皱纹的特征是**尺度**：它是一条宽 3~8px 的凹槽，
/// 比毛孔粗、比脸部光影细。所以取「大半径均值 − 小半径均值」这个带通：
/// 只有落在这个尺度里的暗结构才有正响应，眉毛（宽得多）与毛孔（细得多）
/// 都出不来。
///
/// 四个通道按**区域**分，不是按强度分——检测只跑一次，channel 决定
/// 「这条纹归哪根滑杆管」：
///
/// | 通道 | 区域 | 谁在读 |
/// |---|---|---|
/// | R | 额（眉线以上） | 抬头纹 / 川字纹（着色器里再按离中线远近分） |
/// | G | 眼周（外眼角两侧） | 眼周纹 |
/// | B | 中脸（眉线到鼻底） | 鼻背纹 / 脸颊纹（同样按离中线远近分） |
/// | A | 下脸与颈（鼻底以下） | 嘴周 / 木偶 / 唇纹 / 颈纹 |
///
/// 分辨率取 384 而不是瑕疵图那个 256：皱纹只有几个像素宽，256 会把
/// 一条纹压成半个像素、DoG 直接抹平。384 在 3000px 原图上相当于 7.8px
/// 一个采样点，刚好保住一条纹的谷底与两侧坡。
class WrinkleField {
  static const int analysis = 384;

  /// 掩码纹理（正方形，RGBA 四通道）。
  final ui.Image texture;

  /// 有响应的像素占比。低于 0.001 时调用方应该写 `uWrinkleOn = 0`：
  /// 一脸光滑的照片上硬跑这九项，只会把毛孔拉成一小块亮斑。
  final double coverage;

  const WrinkleField._(this.texture, this.coverage);

  /// 检测。没有可用人脸时返回 null（九项祛纹全部跳过）。
  static Future<WrinkleField?> detect({
    required ui.Image image,
    required FaceFeatures? face,
  }) async {
    final f = face;
    if (f == null || !f.isValid) return null;

    final eyeSpan = (f.eyeRight - f.eyeLeft).distance;
    if (eyeSpan < 1e-4) return null;
    var faceW = (f.jawRight - f.jawLeft).distance;
    if (faceW < eyeSpan) faceW = eyeSpan * 2.1;

    final cx = (f.jawLeft.dx + f.jawRight.dx) * 0.5;
    final browY = (f.browHeadLeft.dy + f.browHeadRight.dy) * 0.5;
    final eyeY = (f.eyeLeft.dy + f.eyeRight.dy) * 0.5;
    final noseY = f.noseTip.dy;
    final mouthY = (f.lipTop.dy + f.lipBottom.dy) * 0.5;
    final chinY = f.chin.dy;
    final faceH = math.max((chinY - browY).abs(), eyeSpan * 0.6);
    // 与瑕疵检测共用一份五官镂空：眼、眉、鼻底、唇缝一律不进纹路图。
    // 这些地方是全脸最黑的「线」，旧版 DoG 会把它们当成最典型的纹，
    // 一提亮就是白眉 / 白唇缝。
    final holes = BlemishField.featureHoles(f, lipLineOnly: true);

    // 分析图尺寸：短边 384，长边按比例（掩码纹理是正方形，但**计算**
    // 在非方形网格上做更准；最后再把四个通道写进正方形纹理）。
    final n = analysis;
    final long = math.max(16, (n * (image.width > image.height
            ? image.width / image.height
            : image.height / image.width))
        .round());
    final sw = image.width >= image.height ? long : n;
    final sh = image.width >= image.height ? n : long;

    final small = await _resize(image, sw, sh);
    if (small == null) return null;
    final bytes = await small.toByteData(format: ui.ImageByteFormat.rawRgba);
    small.dispose();
    if (bytes == null) return null;
    final px = bytes.buffer.asUint8List();

    final count = sw * sh;
    final lum = Float32List(count);
    for (var i = 0; i < count; i++) {
      final o = i * 4;
      lum[i] = (0.299 * px[o] + 0.587 * px[o + 1] + 0.114 * px[o + 2]) / 255.0;
    }

    // 两个尺度的均值。半径按短边定：384 的短边上 r1 = 2.2（≈毛孔之上）、
    // r2 = 9（≈一条纹的宽度量级）。
    final smallBlur = _boxBlur(lum, sw, sh, 2.2);
    final largeBlur = _boxBlur(lum, sw, sh, 9.0);

    final out = Float32List(n * n * 4);
    var hits = 0;
    final chHits = List<int>.filled(4, 0);

    // 「暗线」和「暗结构」是两件事。DoG 的正响应覆盖一切比周围暗的东西：
    // 毛孔群、鼻翼沟、发丝、衣领褶皱、镜片边框全算。旧版把它们整片写进
    // 掩码、再羽化两遍，得到的不是纹而是**一团团软圆**——真机上拖法令纹
    // 会在鼻翼两侧点亮两块斑。这里先做脊线筛选：
    //
    // - 3×3 非极大值抑制把响应带压成一条线芯；
    // - 四个方向里恰好有 1~2 个方向明显更平才算「线」：4 个都平是孤立
    //   噪点，0 个平是一整片阴影（团），两者都不能当纹。
    final valley = Float32List(count);
    for (var i = 0; i < count; i++) {
      valley[i] = largeBlur[i] - smallBlur[i];
    }
    const int d = 2;
    final ridge = Uint8List(count);
    for (var y = d; y < sh - d; y++) {
      for (var x = d; x < sw - d; x++) {
        final i = y * sw + x;
        final v = valley[i];
        if (v < 0.004) continue;
        var isMax = true;
        for (var dy = -1; dy <= 1 && isMax; dy++) {
          for (var dx = -1; dx <= 1 && isMax; dx++) {
            if (dx == 0 && dy == 0) continue;
            if (valley[(y + dy * d) * sw + x + dx * d] > v) isMax = false;
          }
        }
        if (!isMax) continue;
        final cut = v * 0.55;
        var low = 0;
        if (valley[y * sw + x - d] < cut) low++;
        if (valley[y * sw + x + d] < cut) low++;
        if (valley[(y - d) * sw + x] < cut) low++;
        if (valley[(y + d) * sw + x] < cut) low++;
        if (low < 1 || low > 2) continue;
        ridge[i] = 1;
      }
    }

    for (var y = 0; y < sh; y++) {
      // 屏显归一化 y（与 FaceFeatures 同一套）
      final py = (y + 0.5) / sh;
      final ty = ((py * n).floor()).clamp(0, n - 1);
      for (var x = 0; x < sw; x++) {
        final pxx = (x + 0.5) / sw;
        final i = y * sw + x;
        if (ridge[i] == 0) continue;
        final lo = largeBlur[i];
        final rel = valley[i] / math.max(0.05, lo);
        // **上界比下界更重要**：睫毛、鼻孔、唇缝、发丝的 rel 常在 0.25 以
        // 上，那是「黑线」而不是皮肤上的浅凹槽，提亮只会刷出白线。
        // 下界挡噪声，上界挡五官——两条缺一不可。
        if (rel < 0.028 || rel > 0.16) continue;
        // 暗部不施工：真正的纹长在中亮度的皮肤上。
        if (lum[i] < 0.22) continue;
        if (BlemishField.holeMask(pxx, py, holes) < 0.5) continue;
        final s = _smooth(0.028, 0.075, rel);
        final ch = _channelOf(pxx, py, cx, faceW, browY, eyeY, noseY, mouthY,
            chinY, faceH);
        if (ch < 0) continue;
        chHits[ch]++;
        final tx = ((pxx * n).floor()).clamp(0, n - 1);
        out[(ty * n + tx) * 4 + ch] =
            math.max(out[(ty * n + tx) * 4 + ch], s);
        hits++;
      }
    }
    // 旧阈值是「占全图 0.15%」，NMS 之后只剩线芯，一张有纹的脸也到不了
    // 那个数——九项就这样集体失效。改成「有没有连成线的脊」。
    if (hits < 24) return null;

    // 分通道计数留在日志里：九项祛纹是「一张掩码、四个通道、九道门控」，
    // 某一项拖了没反应时，第一个要回答的问题就是「这个通道到底有没有
    // 数据」。上一轮排查「抬头纹零变化」全靠这一行——R 有 2628 个命中，
    // 说明问题不在检测而在别处，省掉了一整轮瞎猜。
    debugPrint('[wrinkle] hits=$hits R=${chHits[0]} G=${chHits[1]} '
        'B=${chHits[2]} A=${chHits[3]} browY=${browY.toStringAsFixed(3)} '
        'chinY=${chinY.toStringAsFixed(3)} faceH=${faceH.toStringAsFixed(3)}');

    // 只羽化一遍、半径 0.9：两遍会把刚压出来的线芯重新糊成团——旧版
    // 真机热图里鼻翼两侧那两块圆斑，一半是选区画的，一半是羽化糊的。
    _blur4(out, n, 0.9);

    final tex = await _toTexture(out, n);
    return WrinkleField._(tex, hits / count);
  }

  /// 这个像素归哪个通道。−1 = 不在任何取纹区域（脸颊外侧、耳朵、
  /// 下巴与脖子以下都排除）。
  static int _channelOf(double x, double y, double cx, double faceW,
      double browY, double eyeY, double noseY, double mouthY, double chinY,
      double faceH) {
    final dx = (x - cx) / faceW; // ±0.5 = 脸缘
    // 额
    if (y < browY - 0.015 * faceH && y > browY - 0.42 * faceH) {
      return dx.abs() < 0.42 ? 0 : -1;
    }
    // 眼周：外眼角外侧一条竖带（鱼尾纹是横向的，但分布在眼尾外侧）
    if ((y - eyeY).abs() < 0.075 * faceH) {
      return dx.abs() > 0.30 && dx.abs() < 0.52 ? 1 : -1;
    }
    // 中脸：眉线到鼻底
    if (y > eyeY + 0.02 * faceH && y < noseY + 0.02 * faceH) {
      return dx.abs() < 0.34 ? 2 : -1;
    }
    // 下脸与颈。原来伸到 chinY + 0.55 个脸高、横向 ±0.40，等于把锁骨、
    // 衣领、背景阴影全圈进来；那些褶皱的 DoG 响应比真纹还强。
    if (y > mouthY - 0.06 * faceH && y < chinY + 0.30 * faceH) {
      return dx.abs() < 0.36 ? 3 : -1;
    }
    return -1;
  }

  static double _smooth(double e0, double e1, double x) {
    final t = ((x - e0) / (e1 - e0)).clamp(0.0, 1.0);
    return t * t * (3 - 2 * t);
  }

  /// 可分离 box blur（两次一维，就地）。radius 是浮点的，按整数半径
  /// 加一点小数权重近似——这里只要「大致的高斯」，不需要精确核。
  static Float32List _boxBlur(Float32List src, int w, int h, double radius) {
    final r = radius.round().clamp(1, 32);
    final tmp = Float32List(src.length);
    final dst = Float32List(src.length);
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var s = 0.0;
        var k = 0;
        for (var d = -r; d <= r; d++) {
          final xx = x + d;
          if (xx < 0 || xx >= w) continue;
          s += src[y * w + xx];
          k++;
        }
        tmp[y * w + x] = s / k;
      }
    }
    for (var y = 0; y < h; y++) {
      for (var x = 0; x < w; x++) {
        var s = 0.0;
        var k = 0;
        for (var d = -r; d <= r; d++) {
          final yy = y + d;
          if (yy < 0 || yy >= h) continue;
          s += tmp[yy * w + x];
          k++;
        }
        dst[y * w + x] = s / k;
      }
    }
    return dst;
  }

  static void _blur4(Float32List m, int n, double radius) {
    final r = radius.round().clamp(1, 8);
    final tmp = Float32List(m.length);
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
      bytes[i] = (m[i].clamp(0.0, 1.0) * 255).round();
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

  static Future<ui.Image?> _resize(ui.Image src, int w, int h) async {
    final rec = ui.PictureRecorder();
    final canvas = ui.Canvas(rec);
    canvas.drawImageRect(
      src,
      ui.Rect.fromLTWH(0, 0, src.width.toDouble(), src.height.toDouble()),
      ui.Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
      ui.Paint()..filterQuality = ui.FilterQuality.medium,
    );
    final pic = rec.endRecording();
    final img = await pic.toImage(w, h);
    pic.dispose();
    return img;
  }
}
