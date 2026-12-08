import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

/// 语义分割掩码：把 MediaPipe Selfie Multiclass 的 6 类类别图，变成
/// 着色器要的 RGBA 四通道纹理，以及可以塞进 sidecar 的一小段文本。
///
/// 为什么需要这一层：分割一次出来的是**每像素一个类别**（0 背景 / 1 头发 /
/// 2 身体皮肤 / 3 面部皮肤 / 4 衣服 / 5 其他），而着色器只想要「这块像素
/// 有多少分像皮肤 / 头发 / 衣服 / 背景」。打包成四通道之后，一个 sampler
/// 就能同时喂四组功能，不用为「磨皮」「背景虚化」「衣服平整」各传一张。
///
/// 为什么还要能存：相框页、批量导出、编辑缩略图都走
/// [EditRenderer.render]，那里没有相机通道、也拿不到 [PortraitAnchor]。
/// 不把掩码存进文档，这些路径上的效果会静默消失——「编辑页里背景糊了、
/// 导出还是原样」比「效果弱一点」难查得多。
class SegMask {
  SegMask._();

  /// 降采样后的边长。
  ///
  /// **256 = 模型原生输出，一格不丢。** 原生侧
  /// `PortraitPerception.SEG_SIZE = 256`（`selfie_multiclass_256x256`），
  /// 分割结果最多有 256×256 个独立判断。此前降到 192 格虽然只压 1.33 倍，
  /// 但众数降采样会把「只有一两格宽的发丝、下颌线拐角」直接吃掉——
  /// 那正是分割精度这一轮要救回来的东西。存 256 格等于原样保留模型的
  /// 每一次裁决，RLE 只多几百字节（大片同值的图压完仍不到 2 KB）。
  ///
  /// 再往上（384/512）纯属插值：**模型给不出新的判断**，只是把 RLE 撑胖，
  /// 所以 256 是这条链路信息量的天花板。
  ///
  /// 换算成用户能看见的：一张半身照铺满 1080 宽时，96 格的裁决边界能偏
  /// 5–8 个屏幕像素，192 格压到 2–3 像素，256 格则不再引入降采样误差。
  /// 再小（64）发际线和手指缝会糊成一团，磨皮会溢出到背景。
  static const int size = 256;

  /// 老版本落盘用的边长。读老 sidecar 时按它上采样到 [size]。
  ///
  /// 96（更老）和 192（上一版）都存在：96 的 RLE 没有边长头，靠长度反推；
  /// 192 带 `[0,6]` 头，[decode] 按头读出边长后一样最近邻升到 256。
  ///
  /// 上采样只能**最近邻**：类别是离散的，0（背景）与 1（头发）插值出
  /// 0.5 不对应任何真实类别，打包后会变成「半头发半背景」的假区域。
  /// 所以老文档的边界不会因为这次升级变细腻——信息在那时就丢了。
  static const int legacySize = 96;

  /// 解码时允许接受的边长范围。
  ///
  /// RLE 里不存边长（老格式），只能由「总格数是完全平方数」反推。这个
  /// 范围是最后一道闸：防止把一段损坏数据误读成 3×3 或 4096×4096。
  static const int _minDecodedSide = 32;
  static const int _maxDecodedSide = 1024;

  /// 类别数：0 背景 / 1 头发 / 2 身体皮肤 / 3 面部皮肤 / 4 衣服 / 5 其他。
  static const int classCount = 6;

  /// 贴图边长。**存储**是 [size]（256 格），**贴图**是 [texSize]（512）。
  ///
  /// 为什么两者要分开：类别是离散的，贴图必须是连续的权重，否则 0.5
  /// 等值线就是源格的直角折线。以前直接把源格当纹理用，换背景/背景
  /// 明度一拉，人像剪影上就是一圈锯齿台阶，右下颌还会因为边缘两侧
  /// 同类像素相位不同冒出彩色边。加模糊没用——模糊只能把折线糊掉，
  /// 仍然是折线。
  ///
  /// 真正的修法是让**等值线本身变成曲线**：在 CPU 上用双三次
  /// （Catmull-Rom）把 256 格插到 512，折线的拐角被插值抹圆；再按
  /// 源格物理尺寸收紧过渡带，保证边缘不糊成一团。512 是为了 1080 宽下
  /// 每纹素 2.1 像素，再高收益迅速衰减。
  ///
  /// 512 这个数**不随 [size] 动**：它由屏幕分辨率决定（每纹素几个像素），
  /// 与信息源多细无关。格数从 192 提到 256 之后，这里从「放大 2.7 倍」
  /// 变成「放大 2 倍」——拐角抹得更轻、边缘更忠实，纹理内存不变。
  static const int texSize = 512;

  /// 把原尺寸类别图降采样成 [size]×[size]，每格取**众数**而不是均值。
  ///
  /// 取众数是刻意的：类别是离散的，均值会在「背景 0 与头发 1」的交界处
  /// 算出 0.5，那个值不对应任何一类，打包后会变成「半头发半背景」的
  /// 假类别。众数永远返回一个真实存在的类别。
  static Uint8List? reduce(Uint8List? classes, int w, int h) =>
      reduceTo(classes, w, h, size);

  /// [reduce] 的可指定边长版本。
  ///
  /// 存在只为一件事：质量测试要拿 96 和 192 在同一张源图上对比边界误差，
  /// 而 [size] 是编译期常量，没法在测试里换。生产路径一律走 [reduce]。
  static Uint8List? reduceTo(Uint8List? classes, int w, int h, int side) {
    if (classes == null || w <= 0 || h <= 0) return null;
    if (side <= 0 || side > _maxDecodedSide) return null;
    if (classes.length < w * h) return null;
    final out = Uint8List(side * side);
    final sx = w / side;
    final sy = h / side;
    final counts = List<int>.filled(classCount, 0);
    for (var y = 0; y < side; y++) {
      final y0 = (y * sy).floor();
      final y1 = ((y + 1) * sy).ceil().clamp(y0 + 1, h);
      for (var x = 0; x < side; x++) {
        final x0 = (x * sx).floor();
        final x1 = ((x + 1) * sx).ceil().clamp(x0 + 1, w);
        counts.fillRange(0, classCount, 0);
        for (var yy = y0; yy < y1; yy++) {
          final row = yy * w;
          for (var xx = x0; xx < x1; xx++) {
            final c = classes[row + xx];
            if (c < classCount) counts[c]++;
          }
        }
        var best = 0;
        for (var c = 1; c < classCount; c++) {
          if (counts[c] > counts[best]) best = c;
        }
        out[y * side + x] = best;
      }
    }
    return out;
  }

  /// 类别图 → RGBA 打包，每通道 0–255。
  ///
  /// | 通道 | 区域 | 谁在用 |
  /// |---|---|---|
  /// | R | 皮肤（脸满值 / 身体 78%） | 磨皮、匀肤、美白、肤色冷暖 |
  /// | G | 头发 | 头发柔顺 |
  /// | B | 衣服 | 衣服平整 |
  /// | A | 背景 | 背景虚化 |
  ///
  /// 脸部与身体皮肤给不同权重，是因为「脸上磨皮」和「手臂上磨皮」不是
  /// 同一件事：脸上是主诉求，四肢磨过头像塑料。这个差异写进纹理而不是
  /// 着色器，因为它是**语义**（哪块是脸）而不是**参数**。
  ///
  /// 第 5 类「其他」（配饰、牙齿、眼镜）不进任何通道——宁可少给，
  /// 也不要把墨镜反光当成皮肤去磨。
  static Uint8List pack(Uint8List grid) {
    final out = Uint8List(grid.length * 4);
    for (var i = 0; i < grid.length; i++) {
      final o = i * 4;
      switch (grid[i]) {
        case 0:
          out[o + 3] = 255; // 背景
        case 1:
          out[o + 1] = 255; // 头发
        case 2:
          out[o] = 200; // 身体皮肤
        case 3:
          out[o] = 255; // 面部皮肤
        case 4:
          out[o + 2] = 255; // 衣服
      }
    }
    return out;
  }

  /// 类别图 → [texSize]² 的四通道贴图字节。
  ///
  /// 与 [pack] 的区别只有一件事：这里是**插值后**的，[pack] 是原格的。
  /// 边界上的通道值会取 0–255 之间的任何值（代表「这一像素有百分之几
  /// 属于该区域」），而不是只有 0 和满值。着色器那边本来就是按权重用的
  /// （`smoothstep` / `mix`），所以下游不用改。
  static Uint8List packTexture(Uint8List grid) => packTextureAt(grid, size);

  /// [packTexture] 的可指定源边长的版本。见 [reduceTo] 为什么需要。
  static Uint8List packTextureAt(Uint8List grid, int s) {
    const t = texSize;

    // 长度对不上就交一张全零纹理：四个通道全 0 等于「哪块区域都不算」，
    // 按区域生效的功能整体关闭，而不是让越界读崩掉整张渲染。
    // 这与 [decode] 对坏数据的态度一致。
    if (s <= 0 || grid.length != s * s) return Uint8List(t * t * 4);

    // 1) 类别码 → 四个权重平面。权重与 [pack] 保持一致，脸和身体皮肤
    //    给不同的值这件事只在 pack 里讲一次，这里复用同一套常量。
    final plane = List<Float32List>.generate(4, (_) => Float32List(s * s));
    for (var i = 0; i < s * s; i++) {
      switch (grid[i]) {
        case 0:
          plane[3][i] = 1.0; // 背景
        case 1:
          plane[1][i] = 1.0; // 头发
        case 2:
          plane[0][i] = 200 / 255; // 身体皮肤
        case 3:
          plane[0][i] = 1.0; // 面部皮肤
        case 4:
          plane[2][i] = 1.0; // 衣服
      }
    }

    // 2) 轴向查找表：每个输出坐标对应 4 个源格下标与 Catmull-Rom 权重。
    //    下标先夹到 [0, s-1]，边缘一行重复自身，等价于 clamp 延拓。
    final idx = List<Int32List>.generate(t, (_) => Int32List(4));
    final wt = List<Float32List>.generate(t, (_) => Float32List(4));
    for (var o = 0; o < t; o++) {
      final src = (o + 0.5) * s / t - 0.5;
      final i1 = src.floor();
      final f = src - i1;
      final f2 = f * f;
      final f3 = f2 * f;
      wt[o][0] = -0.5 * f3 + f2 - 0.5 * f;
      wt[o][1] = 1.5 * f3 - 2.5 * f2 + 1.0;
      wt[o][2] = -1.5 * f3 + 2.0 * f2 + 0.5 * f;
      wt[o][3] = 0.5 * f3 - 0.5 * f2;
      for (var k = 0; k < 4; k++) {
        idx[o][k] = (i1 - 1 + k).clamp(0, s - 1);
      }
    }

    // 3) 横向插值：s 行 → 每行 t 个。中间结果按 [行][输出列] 存。
    final mid = List<Float32List>.generate(
      4,
      (_) => Float32List(s * t),
    );
    for (var c = 0; c < 4; c++) {
      final p = plane[c];
      final m = mid[c];
      for (var y = 0; y < s; y++) {
        final row = y * s;
        final out = y * t;
        for (var x = 0; x < t; x++) {
          final ix = idx[x];
          final wx = wt[x];
          m[out + x] = p[row + ix[0]] * wx[0] +
              p[row + ix[1]] * wx[1] +
              p[row + ix[2]] * wx[2] +
              p[row + ix[3]] * wx[3];
        }
      }
    }

    // 4) 纵向插值 + 收紧 + 量化。
    //
    //    收紧的**强度必须跟着源格数走**，不能写死。双三次把过渡带铺开到
    //    将近一格，一格占几个纹素取决于 s：s=96 时一格 5.3 纹素、s=192
    //    时 2.7 纹素、s=256 时 2 纹素。写死 0.25–0.75 的后果是「格数
    //    翻倍后边缘变硬」——实测过渡带从 7.0 屏幕像素掉到 2.8。
    //
    //    所以先算出**一格对应多少屏幕像素**，再反推该收多紧，让软边宽度
    //    在物理上固定：
    //
    //      目标软边 6 屏幕像素（1080 宽画面）
    //      双三次的原始过渡带 ≈ 1.12 个源格
    //      一格 = 1080/s 屏幕像素
    //      → span = 6 / (1080/s) / 1.12 = 6·s / (1080·1.12)
    //
    //    s=192 → 0.95（几乎不压）；s=96 → 0.48（压掉一半多）；
    //    s=256 → 1.27，被上限夹到 1.0（完全不压，原始过渡带约 4.7 屏幕
    //    像素，仍在 4–8 的柔和区间）。夹到 1.0 不会把等值线挪位，只是
    //    不再人为削坡度。
    //
    //    注意这个式子**与 texSize 无关**：软边的物理宽度由「一格多大」
    //    决定，不信纹理铺多细。把目标写成纹素数（比如「1.8 个纹素」）
    //    就错了——那样 texSize 越大边缘越硬，实测 384→768 时软边从
    //    8.4px 掉到 2.1px。
    //
    //    收紧区间对称于 0.5，所以等值线的**位置**不动，只改两侧的坡度。
    final span = (6.0 * s / (1080 * 1.12)).clamp(0.15, 1.0);
    final lo = 0.5 - span / 2;
    final out = Uint8List(t * t * 4);
    for (var y = 0; y < t; y++) {
      final iy = idx[y];
      final wy = wt[y];
      final r0 = iy[0] * t;
      final r1 = iy[1] * t;
      final r2 = iy[2] * t;
      final r3 = iy[3] * t;
      final o = y * t * 4;
      for (var x = 0; x < t; x++) {
        for (var c = 0; c < 4; c++) {
          final m = mid[c];
          var v = m[r0 + x] * wy[0] +
              m[r1 + x] * wy[1] +
              m[r2 + x] * wy[2] +
              m[r3 + x] * wy[3];
          if (v <= 0.0) {
            out[o + x * 4 + c] = 0;
            continue;
          }
          if (v >= 1.0) {
            out[o + x * 4 + c] = 255;
            continue;
          }
          v = ((v - lo) / span).clamp(0.0, 1.0);
          out[o + x * 4 + c] = (v * 255.0).round();
        }
      }
    }
    return out;
  }

  /// 类别图 → 能直接绑到 sampler 的图片。没有掩码时返回 null。
  static Future<ui.Image?> toImage(Uint8List? grid) {
    if (grid == null || grid.length != size * size) {
      return Future<ui.Image?>.value(null);
    }
    final done = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      packTexture(grid),
      texSize,
      texSize,
      ui.PixelFormat.rgba8888,
      done.complete,
    );
    return done.future;
  }

  /// 类别图 → RLE + base64 的短文本，直接塞进 sidecar。
  ///
  /// 为什么是 RLE 不是 zlib：这段数据要进 JSON，而 `dart:io` 的 zlib 在
  /// 单测里要额外桩、在 Web 上根本没有。RLE 二十行写得完，对「大片同值」
  /// 的分割图压缩比接近 zlib（典型一张半身照压到 1 KB 上下，base64 后
  /// 不到 1.5 KB），而且解码时天然容忍截断。
  ///
  /// **格式带 2 字节头**：`[0, side/32]`。为什么必须有头：
  ///
  /// 老格式是纯 (n, v) 对，边长只能靠「总格数是完全平方数」反推。那在
  /// 只有 96 一种尺寸时够用，但截断的数据同样可能凑出另一个完全平方数，
  /// 于是「读坏数据」会变成「读出一张形状荒诞但合法的掩码」——背景虚化
  /// 糊住的位置全错，却不报任何错。带上边长头之后，展开的格数与头里写
  /// 的边长必须严丝合缝，截断一定被抓住。
  ///
  /// 为什么用 0 当标记：RLE 的 run 长度恒 > 0，所以老格式的首字节必然
  /// ≥ 1，不可能与新格式混淆。老 sidecar 照旧能读（走长度推断那条分支）。
  static String encode(Uint8List grid) {
    final out = BytesBuilder(copy: false);
    final side = _sideOf(grid.length);
    // 只有边长是 32 的倍数时才写头（96/192/384 都是）。否则退化成老格式，
    // 让 decode 自己按长度推断、推断不出就判坏——encode 本身不负责校验。
    if (side != null && side % 32 == 0) {
      out
        ..addByte(0)
        ..addByte(side ~/ 32);
    }
    var i = 0;
    while (i < grid.length) {
      final v = grid[i];
      var n = 1;
      while (i + n < grid.length && grid[i + n] == v && n < 255) {
        n++;
      }
      out
        ..addByte(n)
        ..addByte(v);
      i += n;
    }
    return base64Url.encode(out.takeBytes());
  }

  /// [encode] 的逆，**总是返回 [size]×[size]**。
  ///
  /// 数据坏了、截断了、长度不对，一律返回 null —— 一条坏掩码只该让
  /// 「按区域生效」的功能关闭，不该让整条记录读不出来。
  ///
  /// 老 sidecar（96 格、无头）在这里被最近邻升到 [size]。为什么在 decode
  /// 做而不是让调用方各自判断：下游有六七个消费点（磨皮、换背景、证件照、
  /// 瑕疵检测、编辑页、渲染器），任何一处漏判都是「旧照片的效果变了」，
  /// 而且不会报错。把差异收在解码这一层，下游永远只见一种尺寸。
  static Uint8List? decode(String? s) {
    if (s == null || s.isEmpty) return null;
    try {
      final raw = base64Url.decode(s);
      var i = 0;

      // 新格式带 `[0, side/32]` 头；老格式首字节是 run 长度，必然 ≥ 1。
      int? headSide;
      if (raw.isNotEmpty && raw[0] == 0) {
        if (raw.length < 2) return null;
        if (raw[1] == 0) return null;
        headSide = raw[1] * 32;
        if (headSide < _minDecodedSide || headSide > _maxDecodedSide) {
          return null;
        }
        i = 2;
      }

      final flat = <int>[];
      while (i + 1 < raw.length) {
        final n = raw[i];
        final v = raw[i + 1];
        if (n <= 0 || v >= classCount) return null;
        // 带头时这一条就能抓住「比头里写的边长还长」的坏数据。
        if (headSide != null && flat.length + n > headSide * headSide) {
          return null;
        }
        flat.addAll(List<int>.filled(n, v));
        i += 2;
      }

      final srcSide = headSide ?? _sideOf(flat.length);
      if (srcSide == null) return null;
      // 格数与边长必须严丝合缝。老格式的截断只能靠这一条抓：没填满的
      // 部分会被当成背景，那会让背景虚化糊住半张脸。
      if (flat.length != srcSide * srcSide) return null;

      if (srcSide == size) return Uint8List.fromList(flat);
      return _resampleNearest(flat, srcSide, size);
    } catch (_) {
      return null;
    }
  }

  /// 由总格数反推边长：必须是完全平方数，且落在 [_minDecodedSide] 与
  /// [_maxDecodedSide] 之间。
  static int? _sideOf(int count) {
    if (count <= 0) return null;
    final side = math.sqrt(count).round();
    if (side * side != count) return null;
    if (side < _minDecodedSide || side > _maxDecodedSide) return null;
    return side;
  }

  /// 类别图的最近邻重采样。
  ///
  /// **不能**用双线性：类别是离散的，0（背景）与 1（头发）之间插出 0.4
  /// 这个数不对应任何真实类别，打包后会变成一块既不是背景也不是头发的
  /// 幽灵区域。这也是为什么老文档升到 192 之后边界没有变细腻——它的
  /// 信息在存成 96 格时就丢了，这里只是把格子变大，不制造新信息。
  static Uint8List _resampleNearest(List<int> src, int srcSide, int dstSide) {
    final out = Uint8List(dstSide * dstSide);
    for (var y = 0; y < dstSide; y++) {
      final srcRow = (y * srcSide ~/ dstSide) * srcSide;
      final o = y * dstSide;
      for (var x = 0; x < dstSide; x++) {
        out[o + x] = src[srcRow + (x * srcSide ~/ dstSide)];
      }
    }
    return out;
  }
}
