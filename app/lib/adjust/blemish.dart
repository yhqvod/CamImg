import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'face_features.dart';
import 'seg_mask.dart';

/// 一颗瑕疵。可以序列化——**必须能存进文档**。
///
/// # 为什么不能只留一张纹理
///
/// 瑕疵图是派生的，重开编辑页、批量导出、相框页里的缩略图都拿不到它。
/// 只留纹理的后果是「编辑页里痘没了，导出还是有」——同一张照片两个样子，
/// 而且没人会想到去查「检测结果活了多久」。所以真正落盘的是这份**位置
/// 列表**（一般 10–60 条，编码后不到 1 KB），纹理按它在哪儿需要就在哪儿
/// 重建。
class BlemishSpot {
  /// 画面归一化坐标（0..1）。
  final double x, y;

  /// 分析分辨率（[BlemishField.analysis]）下的像素半径。
  final double radius;

  /// 强度 0..1：抹掉多少。
  final double strength;

  /// 0 = 痘 / 红点，1 = 斑，2 = 亮斑（汗珠 / 油光），
  /// 3 = 线状偏红（红血丝），4 = 线状偏亮（双眼皮贴）。
  ///
  /// 3 / 4 不是「一个大一点的圆」，而是**沿一条细线撒的一串小点**：
  /// [BlemishField] 出纹理时它们落进同一个 A 通道，着色器按像素自身的
  /// 颜色决定走「去红」还是「换成暗邻域」——所以一个通道能同时装两类
  /// 线状瑕疵，两者的判据互不重叠。
  final int channel;

  const BlemishSpot({
    required this.x,
    required this.y,
    required this.radius,
    required this.strength,
    required this.channel,
  });

  /// 6 字节：x / y / 半径 / 强度 / 类别 / 保留。
  void writeTo(BytesBuilder out) {
    out
      ..addByte((x * 255).round().clamp(0, 255))
      ..addByte((y * 255).round().clamp(0, 255))
      ..addByte(radius.round().clamp(0, 255))
      ..addByte((strength * 255).round().clamp(0, 255))
      ..addByte(channel.clamp(0, 4))
      ..addByte(0);
  }

  static BlemishSpot? readFrom(Uint8List raw, int at) {
    if (at + 6 > raw.length) return null;
    return BlemishSpot(
      x: raw[at] / 255.0,
      y: raw[at + 1] / 255.0,
      radius: raw[at + 2].toDouble(),
      strength: raw[at + 3] / 255.0,
      channel: raw[at + 4].clamp(0, 4),
    );
  }

  /// 是不是线状瑕疵（红血丝 / 双眼皮贴）。
  bool get isLine => channel >= 3;
}

/// 一张瑕疵分布图：R = 痘 / 红点，G = 斑，B = 汗珠与油光，A = 线状瑕疵
/// （红血丝、双眼皮贴）。
///
/// # 为什么不能靠「磨皮加大力度」
///
/// 磨皮是**保边平滑**：它压高频、留低频，所以痘印会被压淡，但痘周围
/// 的正常皮肤一并被磨掉，整片脸变成一块橡皮。想靠它祛痘，只能把力度
/// 拉到「皮肤没纹理」的程度——那正是「低廉」的来源。
///
/// 祛痘是另一件事：**把这一小块的极端值换掉**，周围一格不动。所以先要
/// 知道「哪几块是痘」。这类问题在图像里有一个很成熟的解法：斑点就是
/// 局部极值，用两个尺度的模糊相减（DoG）就能把它们从皮肤里择出来，
/// 再按面积过滤一遍，剩下的基本就是痘、痣、汗珠、油点。
///
/// # 为什么用两个半径
///
/// 小半径（[r1]）取「这一点附近有多亮」，大半径（[r2]）取「这一片本该
/// 多亮」。两者之差就是这个点相对周围皮肤的异常量。痘、汗珠、油光全是
/// 这种「孤立的小块」，而脸颊的明暗过渡、鼻影、发际线梯度在 [r2] 尺度
/// 上是连续的，差值接近 0 —— 所以不会把鼻子当成痘。
///
/// # 输出
///
/// 一份斑点列表 + 一张 [texSize] 的正方形纹理。纹理的 uv 与画面**一一
/// 对应**（不是包围盒映射，与分割掩码同一套约定），R/G/B/A 四通道各存
/// 一类痕迹的权重，着色器按通道分别处理。A 通道装的是两件不同的事
/// （偏红的线 / 偏亮的线），靠像素自身的颜色在着色器里分开——两者的判据
/// 天然互斥，所以一个通道够用。
class BlemishField {
  /// 分析用分辨率的长边。512 下痘的直径约 4–20 px，DoG 的两个半径
  /// （2 / 7）刚好卡在这个尺度上。再低会把小痘和毛孔混成一团，再高
  /// 就是白花时间——检测结果最终要画到 256 的纹理上。
  static const int analysis = 512;

  /// 输出纹理边长。**与 [analysis] 保持 1:1**。
  ///
  /// 原先是 256（位移场那个尺度）。但斑点通道只要「有没有痘」，一格
  /// 粗一点看不出来；线状通道不一样：效果权重直接乘在颜色上，256 格
  /// 铺到 1400 px 的预览上，一格就是 5.5 px，`smoothstep` 一收紧，
  /// 眼皮上就出现一片**马赛克方块**（真机放大看非常明显）。
  /// 512 之后一格 2.7 px，方块看不出来了，而一张 512² 的 RGBA 也只有
  /// 1 MB，重建时只写点附近那一小块，代价可以忽略。
  static const int texSize = 512;

  /// 小半径 / 大半径（分析分辨率的像素）。
  static const double r1 = 2.0;
  static const double r2 = 7.0;

  /// 阈值的自适应倍数：以皮肤区 DoG 的标准差为单位。
  ///
  /// 固定阈值在不同曝光、不同肤质上完全不通用——磨砂感强的皮肤标准差
  /// 本来就大，固定阈值会把整片毛孔当痘。用标准差的倍数，一个阈值能
  /// 同时照顾「平滑的棚拍」和「颗粒明显的手机自拍」。
  static const double sigmaK = 2.0;

  /// 线状瑕疵的撒点间距与半径（分析分辨率的像素）。
  ///
  /// 间距 6、半径 5：纹理只有 [texSize] 宽，一格约等于原图的 4–10 px。
  ///
  /// 半径必须**明显粗于**这条线的真实宽度。掩码的作用只是说「这一带
  /// 有条血丝」，精细定位交给着色器里的 R/G 门控；反过来把掩码画得跟线
  /// 一样细，双线性采样会把一格都不到宽度的权重稀释成 0.1，滑杆拖到
  /// 97 也只降 8% 的红（实测），看上去像没生效。
  /// 沿线的落点间距与半径。
  ///
  /// 半径从 6 收到 4.5：撒出来的是**软圆**，半径 6 在 512 的分析图上
  /// 等于一条 ±13 px 的带子，而血丝本身只有 2–3 px——带子里那些本来
  /// 没问题的皮肤（雀斑、毛孔）也被同一个权重削红，看起来是「斑驳」
  /// 而不是「红线淡了」。4.5 仍然明显粗于线本身（上一轮踩过的坑：
  /// 跟线一样细时双线性采样把权重稀释到 0.1，拖满只降 8%）。
  static const double lineStep = 5.0;
  static const double lineRadius = 4.5;

  /// 双眼皮贴的撒点比血丝**更密、圆更大**。
  ///
  /// 血丝是网状的，点与点之间断开没关系（本来就是一缕缕）；胶带必须是
  /// 连着的一条——真机实测间距 5 / 半径 4.5 时，上眼皮那条胶带压掉了
  /// 七八成，剩下的几段亮条在 100 档上**像虚线一样闪**，看上去就是
  /// 「没生效、只抹了几块」。
  static const double tapeStep = 3.2;
  static const double tapeRadius = 6.0;

  /// 阈值下限（0..1 亮度）。低于它的差异肉眼看不出，去掉可以省一大半
  /// 连通域，也避免把噪点当成痘。
  static const double minDiff = 0.012;

  /// 痘与斑的分界之一：块的红度要比**这张脸的红度本底**高出多少。
  ///
  /// 不能写成绝对值。旧值 1.14 比普通皮肤本底（1.23–1.47）还低，
  /// 于是所有暗块都进 R 通道、G 通道恒空——「祛斑」拖到 100 整张图
  /// 一个像素不变，面板上数字却照动。
  ///
  /// 但**只有这一条不够**（v1.3.38 的教训）：雀斑是褐色，R/G 比皮肤
  /// 高 0.14，看上去「比皮肤红」，于是 216 处全被判成痘。真正把褐色
  /// 与炎症分开的是 B/G，见 [brownMargin]。
  static const double redExcess = 0.05;

  /// 痘与斑的分界之二：块的 B/G 比这张脸的本底低多少才算「褐」。
  ///
  /// 黑色素对短波吸收更多，所以褐色色沉 / 雀斑的 B/G 明显低于皮肤；
  /// 炎症痘的红是三通道一起抬，B/G 贴着本底。真机实测（雀斑脸）：
  /// 皮肤 R/G 1.23、B/G 0.858，雀斑面 1.372 / 0.796（差 0.062）。
  /// 取 0.035：既能抓住 0.06 这一档的雀斑，又不会把「整体欠曝的皮肤」
  /// （三通道同降，B/G 几乎不变）误判成斑。
  static const double brownMargin = 0.035;

  final ui.Image texture;
  final List<BlemishSpot> spots;

  const BlemishField._(this.texture, this.spots);

  /// 检测：返回斑点列表 + 纹理。没有脸、读不出像素时返回 null，
  /// 调用方据此把三项滑杆置灰（而不是让它们空转）。
  static Future<BlemishField?> detect({
    required ui.Image image,
    required FaceFeatures? face,
    /// 语义类别图（[SegMask.size]×[SegMask.size]）。给了就只在这些类别的
    /// 格子里找**线状**瑕疵：头发、背景、衣服一格都不撒点。
    ///
    /// 这是线状瑕疵最关键的一道门控。头发（尤其是垂在脸颊前的碎发）是
    /// 「细长、偏红、成缕」的，在「红色细线」这条判据下与血丝没有区别：
    /// 亮度、饱和度、R/G 全在同一个区间里，靠颜色怎么调都是拆东墙补西墙
    /// ——挡掉深色发丝就把暗处的血丝一起挡了。语义分割是唯一能分开它们
    /// 的信息，而它本来就在（磨皮在用）。
    ///
    /// **坐标系必须与 [image] 一致**：传进来的必须是这张图自己的类别图。
    /// 调用方在画面被裁切 / 旋转过时不要传——错位的掩码比没有掩码糟得多。
    Uint8List? segGrid,
  }) async {
    if (face == null || !face.isValid) return null;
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
    final luma = Float32List(n);
    final skin = Float32List(n);
    // 五官镂空单独存，不并进 [skin]：skin 同时是 box blur 的权重，把眼睛
    // 嘴巴从权重里挖掉会在挖空边界制造假的 DoG 响应，自适应阈值 sd 被抬
    // 高，真正的痘反而找不到。blur 照常用整片皮肤估底色，只在连通域
    // 收集时禁止在五官里落点。
    final feature = Float32List(n);
    final redness = Float32List(n);
    // B/G。**痘与斑的真正分界**：炎症痘的红是三通道一起抬的（B/G 贴着
    // 皮肤本底），而褐色色沉 / 雀斑是黑色素吸收，短波吸收更多，B/G 会
    // 明显低于本底。只靠 R/G 判不出来——雀斑的 R/G 是 1.37，比皮肤
    // 本底 1.23 高一大截，于是「比皮肤红」这条筛子把雀斑全划进了痘。
    // 真机实测（这张雀斑脸）：皮肤 1.23 / 0.858，雀斑 1.372 / 0.796。
    final blueGreen = Float32List(n);
    final satArr = Float32List(n);

    final rect = face.rect();
    final x0 = rect.$1.dx, y0 = rect.$1.dy;
    final rx = (rect.$2.dx - x0) * 0.5;
    final ry = (rect.$2.dy - y0) * 0.5;
    final cx = x0 + rx, cy = y0 + ry;
    final irx = math.max(rx * 1.10, 0.02);
    final iry = math.max(ry * 1.08, 0.02);
    // 脸高与下巴线：线状瑕疵的门控要用（颈部和胸口不在射程内）。
    final fh = math.max(0.02, (face.chin.dy - face.forehead.dy).abs());
    final chinCut = face.chin.dy + fh * 0.04;
    // 点状检测的五官镂空。像素蛋糕用一张预烘焙的标准脸模板把眼、眉、
    // 鼻孔、嘴挖黑（见 docs/像素蛋糕人像深挖-磨皮祛斑.md）；这里按 478 点
    // 地标现算同一件事。之前不挖的后果在真机上很直白：一张干净的棚拍
    // 人像被判出 **207 处「瑕疵」**，实际是睫毛根、鼻翼沟、唇缘和发际的
    // 碎影，拖满祛痘后脸上只多出几个随机亮斑，痘一颗没动。
    final pointHoles = BlemishField.featureHoles(face);
    // 老文档里的 sidecar 边长可能是 96 / 192，按长度推回格子边长，
    // 免得用 256 去索引一张 96² 的表（越界直接把检测整个废掉）。
    final segSide = segGrid == null
        ? 0
        : math.max(1, math.sqrt(segGrid.length).round());

    for (var j = 0; j < src.h; j++) {
      // 行优先落到画面 uv：检测在缩略图上做，但 uv 与原图一致。
      final v = (j + 0.5) / src.h;
      for (var i = 0; i < src.w; i++) {
        final o = (j * src.w + i) * 4;
        final r = px[o] / 255.0;
        final g = px[o + 1] / 255.0;
        final b = px[o + 2] / 255.0;
        final idx = j * src.w + i;
        final l = 0.299 * r + 0.587 * g + 0.114 * b;
        luma[idx] = l;
        final mx = math.max(r, math.max(g, b));
        final mn = math.min(r, math.min(g, b));
        final sat = mx <= 0.0001 ? 0.0 : (mx - mn) / mx;
        // 和着色器同一套肤色判据：R 最大 + 中等饱和 + 中等亮度。
        // 三道都是软门限，边界上不会出现「一半算皮肤一半不算」的硬缝。
        var s = 1.0;
        if (!(r > g && g >= b)) s = 0.0;
        s *= _ramp(0.06, 0.16, sat);
        s *= 1.0 - _ramp(0.62, 0.88, sat);
        s *= _ramp(0.10, 0.22, l);
        s *= 1.0 - _ramp(0.93, 0.99, l);
        final u = (i + 0.5) / src.w;
        if (s > 0) {
          final q = ((u - cx) / irx) * ((u - cx) / irx) +
              ((v - cy) / iry) * ((v - cy) / iry);
          // 1.0..1.6 → 0.92..1.35：脸框外扩 60% 时，发际线与下颌阴影
          // 全被算成皮肤，DoG 会把它们收成一块块大斑。
          s *= 1.0 - _ramp(0.92, 1.35, math.sqrt(q));
        }
        // 有语义分割时只认「脸 / 身体皮肤」两类。颜色判据分不开碎发与
        // 深色皮肤，而类别图本来就有，不用白不用。
        if (s > 0 && segSide > 0) {
          final gx = (u * segSide).floor().clamp(0, segSide - 1);
          final gy = (v * segSide).floor().clamp(0, segSide - 1);
          final cls = segGrid![gy * segSide + gx];
          if (cls != 2 && cls != 3) s = 0.0;
        }
        skin[idx] = s;
        feature[idx] = BlemishField.holeMask(u, v, pointHoles);
        redness[idx] = r / math.max(g, 0.02);
        blueGreen[idx] = b / math.max(g, 0.02);
        // 饱和度单独留一份：双眼皮贴是半透明白胶带，判据是「亮且无彩」，
        // 与肤色的那个窗口（有上下两条边）不是同一件事。
        satArr[idx] = sat;
      }
    }

    final fine = _boxBlur(luma, src.w, src.h, r1, skin);
    final broad = _boxBlur(luma, src.w, src.h, r2, skin);
    final diff = Float32List(n);
    var sum = 0.0, sum2 = 0.0, sumRed = 0.0, sumBG = 0.0, cnt = 0;
    for (var k = 0; k < n; k++) {
      // 五官只从**统计与落点**里排除，不从 blur 权重里排除（见 feature
      // 声明处的注释）。眼睛、唇缝的 DoG 响应本来就大，放进 sd 会把
      // 自适应阈值整体抬高。
      if (skin[k] < 0.5 || feature[k] < 0.5) continue;
      final d = fine[k] - broad[k];
      diff[k] = d * skin[k];
      sum += diff[k];
      sum2 += diff[k] * diff[k];
      sumRed += redness[k];
      sumBG += blueGreen[k];
      cnt++;
    }
    // 没有足够皮肤样本时只跳过**点状**检测，别把线状检测一起废掉：
    // 语义掩码把整张脸判成头发时，线状仍要跑完（结果是 0 个点），
    // 调用方据此置灰，而不是收到 null 就什么都不做。
    final hasSkinStats = cnt >= 32;
    final mean = hasSkinStats ? sum / cnt : 0.0;
    final variance =
        hasSkinStats ? math.max(0.0, sum2 / cnt - mean * mean) : 0.0;
    final sd = math.sqrt(variance);
    final t = math.max(minDiff, sd * sigmaK);
    // 这张脸自己的红度本底。痘与斑的分界必须**相对**它来判：
    // 换成绝对值必然一半照片全判成痘、另一半全判成斑——真机上
    // 216 处瑕疵全落进 R 通道（判据写的是 1.14，而皮肤本底就有
    // 1.23+，于是「比皮肤红」这条筛子等于没筛），「祛斑」拖到底
    // 一个像素都不变。同一张脸不同部位、不同肤色差得都很远，
    // 只有同一张脸的均值是稳的。
    final baseRedness = hasSkinStats ? sumRed / cnt : 1.35;
    final baseBG = hasSkinStats ? sumBG / cnt : 0.86;

    // 三类痕迹各跑一次连通域：类别不同，阈值和面积上限也不同。
    final dark = hasSkinStats
        ? _collect(diff, skin, feature, redness, blueGreen, src.w, src.h,
            threshold: t, bright: false, maxArea: 320)
        : <_Blob>[];
    final shine = hasSkinStats
        ? _collect(diff, skin, feature, redness, blueGreen, src.w, src.h,
            threshold: t * 1.15, bright: true, maxArea: 320)
        : <_Blob>[];

    final spots = <BlemishSpot>[];
    for (final b in dark) {
      // 痘 / 斑的分界是**「这点的暗是怎么来的」**，不是大小，也不能只看
      // R/G。两条判据缺一不可：
      //
      // 1. 褐（B/G 低于本底）→ 一定是斑。黑色素吸收短波更多，雀斑 / 色沉
      //    的 B/G 比皮肤低 0.05 以上；炎症痘的红是三通道一起抬的，B/G 贴
      //    着本底。真机实测（雀斑脸）：皮肤 R/G 1.23、B/G 0.858，雀斑
      //    1.372 / 0.796。
      // 2. 不褐但明显更红 → 痘。
      //
      // **只靠 R/G 会全军覆没**：雀斑的 R/G 比皮肤高 0.14，看上去「比
      // 皮肤红」，于是 216 处全被判成痘、G 通道恒空、祛斑拖到底零变化。
      // 半径也不能当判据（小斑和小痘一样大），旧版那半条已删。
      final brown = baseBG - b.bg >= brownMargin;
      final isBlemish = !brown && b.redness >= baseRedness + redExcess;
      spots.add(b.toSpot(isBlemish ? 0 : 1, t));
    }
    for (final b in shine) {
      spots.add(b.toSpot(2, t * 1.15));
    }

    // ——— 线状瑕疵（红血丝 / 双眼皮贴）———
    //
    // 上面那条 _collect 对**长宽比 > 3.2** 的一律丢弃，因为睫毛、发丝、
    // 眼镜框都是细长条会误报。代价是红血丝（网状细纹）和双眼皮贴
    // （上眼皮一条亮条）也被一起扔了——它们恰恰是长宽比 5 以上的。
    // 所以线状结构另走一条，判据反过来说「必须是细长的」。
    //
    // **权重不能用肤色判据**：双眼皮贴是半透明的白色胶带，饱和度低于
    // 肤色的下限（实测 sat 0.03 对门限 0.06），`skin` 在那条线上是 0，
    // 于是 DoG 的结果被乘成 0——第一版就是这么写的，亮线一条都找不到。
    // 线状的两类都长在**脸上**，所以这里改用「脸框」当权重：圈内按 1、
    // 圈外软降到 0，颜色一概不管。红血丝用同一张 gate 也更稳：一条
    // 充血很重的血丝饱和度会超过肤色窗口，用 `skin` 同样会被漏掉。
    final lines = <BlemishSpot>[];
    {
      // 嘴巴要挖掉：唇色的 R/G 在 1.57–1.93，与血丝完全重叠，而唇缘
      // 本身就是一条细线——不挖的话，第一下拖「祛红血丝」就把嘴唇的
      // 红抽干，出来是一张绿嘴唇。椭圆按唇宽 / 唇高放大一圈留余量。
      final mouthCx = (face.mouthLeft.dx + face.mouthRight.dx) * 0.5;
      final mouthCy = (face.lipTop.dy + face.lipBottom.dy) * 0.5;
      final mouthRx = math.max(
          0.02, (face.mouthRight.dx - face.mouthLeft.dx).abs() * 0.5 * 1.20);
      final mouthRy = math.max(
          0.02, (face.lipTop.dy - face.lipBottom.dy).abs() * 0.5 * 1.55);

      // 要**整块挖掉**的区域：(cx, cy, rx, ry)。挖掉 = 这一带连一个点
      // 都不撒，着色器那边也就无从下手。
      //
      // 分两档，因为「睫毛」和「胶带」长在同一个地方：
      //
      // - [holes]：「主」挖空区，作用于两条线状通道。只有嘴——唇色的 R/G
      //   （1.57–1.93）与血丝完全重叠，唇缘本身就是一条细线，不挖的话
      //   第一下拖「祛红血丝」就把嘴唇的红抽干，出来是一张绿嘴唇。
      // - [lashHoles]：只挡**红血丝**。睫毛与眉丝是细长、偏暗、略偏红的，
      //   在「红色细线」判据下与血丝完全一样；而**双眼皮贴恰恰长在上眼皮
      //   上**，把眼睛一起挖掉等于把那一项废掉。所以两档必须分开。
      //   实测：不挖眼睛，97 档上整片睫毛变绿（28 个点落在睫毛上）。
      //
      // 椭圆一律按**地标**定，不按脸宽 / 瞳距的固定比例：闭眼与睁眼的
      // 睑缘差得很远，固定比例要么漏掉睫毛要么把下眼睑一起挖了。
      final holes = <(double, double, double, double)>[
        (mouthCx, mouthCy, mouthRx, mouthRy),
      ];
      final lashHoles = <(double, double, double, double)>[];
      for (final side in [0, 1]) {
        final inner = side == 0 ? face.eyeInnerLeft : face.eyeInnerRight;
        final outer = side == 0 ? face.eyeOuterLeft : face.eyeOuterRight;
        final lidTop = side == 0 ? face.lidTopLeft : face.lidTopRight;
        final lidBot = side == 0 ? face.lidBottomLeft : face.lidBottomRight;
        final eyeRx = math.max(0.012, (outer.dx - inner.dx).abs() * 0.5 * 1.32);
        final lidSpan = (lidBot.dy - lidTop.dy).abs();
        // 纵向：睁眼时睑缘间距就是睑裂高度，闭眼时接近 0——所以取
        // 「睑裂高度」与「按眼长估的睑裂」的较大值，两种都盖得住。
        final eyeRy = math.max(eyeRx * 0.46, lidSpan * 0.85 + eyeRx * 0.20);
        lashHoles.add((
          (inner.dx + outer.dx) * 0.5,
          // 圆心往**上**抬一点：睫毛长在睑缘上方，椭圆对下眼睑要收得紧
          // （下眼睑下面就是眼袋与苹果肌，那是血丝最多的地方）。
          lidTop.dy - eyeRy * 0.10,
          eyeRx,
          eyeRy,
        ));
      }
      for (final side in [0, 1]) {
        final head = side == 0 ? face.browHeadLeft : face.browHeadRight;
        final tail = side == 0 ? face.browTailLeft : face.browTailRight;
        final browRx = math.max(0.012, (tail.dx - head.dx).abs() * 0.5 * 1.28);
        lashHoles.add((
          (head.dx + tail.dx) * 0.5,
          (head.dy + tail.dy) * 0.5,
          browRx,
          math.max(0.005, browRx * 0.32),
        ));
      }
      // 双眼皮贴只可能长在**上眼皮**上。把亮线通道限制在这两条窄带里，
      // 而不是整张脸：亮线在整张脸上的噪声太多（发丝之间的高光缝隙、
      // 背景亮边），实测一张没有胶带的照片也能收出上百个点，一拖滑杆
      // 就把头发丝抹成灰的。窄带之后背景与发丝根本不在射程内。
      final tapeBands = <(double, double, double, double)>[];
      for (final side in [0, 1]) {
        final inner = side == 0 ? face.eyeInnerLeft : face.eyeInnerRight;
        final outer = side == 0 ? face.eyeOuterLeft : face.eyeOuterRight;
        final lidTop = side == 0 ? face.lidTopLeft : face.lidTopRight;
        final eyeRx = math.max(0.012, (outer.dx - inner.dx).abs() * 0.5 * 1.10);
        tapeBands.add((
          (inner.dx + outer.dx) * 0.5,
          lidTop.dy,
          eyeRx,
          math.max(0.006, eyeRx * 0.50),
        ));
      }
      // 语义门：只认「面部皮肤 / 身体皮肤」两类（见 seg_mask.dart 的
      // 类别表：0 背景 / 1 头发 / 2 身体 / 3 脸 / 4 衣服 / 5 其他）。
      int segAt(double u, double v) {
        final g = segGrid!;
        final gx = (u * SegMask.size).floor().clamp(0, SegMask.size - 1);
        final gy = (v * SegMask.size).floor().clamp(0, SegMask.size - 1);
        return g[gy * SegMask.size + gx];
      }

      final gate = Float32List(n);
      final veinGate = Float32List(n);
      final tapeGate = Float32List(n);
      final skinGate = Float32List(n);
      var gCnt = 0;
      for (var j = 0; j < src.h; j++) {
        final v = (j + 0.5) / src.h;
        for (var i = 0; i < src.w; i++) {
          final u = (i + 0.5) / src.w;
          final q = ((u - cx) / irx) * ((u - cx) / irx) +
              ((v - cy) / iry) * ((v - cy) / iry);
          var g = 1.0 - _ramp(1.0, 1.25, math.sqrt(q));
          if (g <= 0) continue;
          for (final h in holes) {
            final hq = ((u - h.$1) / h.$3) * ((u - h.$1) / h.$3) +
                ((v - h.$2) / h.$4) * ((v - h.$2) / h.$4);
            g *= _ramp(1.0, 1.15, math.sqrt(hq));
            if (g <= 0) break;
          }
          if (g <= 0) continue;
          if (segGrid != null) {
            final cls = segAt(u, v);
            if (cls != 2 && cls != 3) continue;
          }
          final k = j * src.w + i;
          gate[k] = g;
          var gv = g;
          for (final h in lashHoles) {
            final hq = ((u - h.$1) / h.$3) * ((u - h.$1) / h.$3) +
                ((v - h.$2) / h.$4) * ((v - h.$2) / h.$4);
            gv *= _ramp(1.0, 1.15, math.sqrt(hq));
            if (gv <= 0) break;
          }
          // 下巴以下不要。脸框椭圆是按人脸包围盒外扩出来的，这张竖构图
          // 上它一直伸到胸口，于是脖子与锁骨边缘的阴影被当成「血丝」
          // 撒了一串点——拖到 100 之后脖子上出现一道发青的边（数值上
          // 只是「红被削掉了」，但旁边是饱和的暖肤色，眼睛看到的是绿）。
          // 血丝长在脸颊与鼻翼，颈部从来不是诉求。
          gv *= 1.0 - _ramp(chinCut, chinCut + fh * 0.10, v);
          veinGate[k] = gv;
          // 窄带的**横向**是普通椭圆，**纵向不对称**：只在 eyelid 顶线
          // 之上有效，往下很快就归零。
          //
          // 为什么：睫毛线（ eyelid 顶线本身）自带一道湿反光，亮度比胶带
          // 还高。实测同一张照片里，胶带的响应峰值 0.19，而睫毛线那道
          // 反光是 0.41——两者在得分图上**上下相连**，y 186..216 这 30 行
          // 全在阈值之上，连成一块 30 px 厚的团；`_collectLines` 要求
          // 「必须是细长条」，厚度超 8 就整块丢掉，于是胶带自己反而不见了
          // （真机上拖到 100 只把睫毛线压暗了两小块）。
          //
          // 物理上胶带贴在**眼皮**上、不在睫毛上，所以把顶线以下切掉，
          // 那道反光根本进不了射程，胶带就成了一条**孤立的**细脊。
          var gt = 0.0;
          for (final b in tapeBands) {
            final du = (u - b.$1) / b.$3;
            final dv = (v - b.$2) / b.$4;
            // 往上留约一个眼半径（胶带可能贴得比顶线高不少）。
            final up = 1.0 - _ramp(1.00, 1.30, -dv);
            // 往下只留 0.30 个眼半径，且 0.05 起就开始衰减。
            final down = 1.0 - _ramp(0.05, 0.30, dv);
            final e = (1.0 - _ramp(0.85, 1.20, du.abs())) * up * down;
            if (e > gt) gt = e;
          }
          tapeGate[k] = g * gt;
          // 血丝的绝对门控：必须是**皮肤**（含亮度区间）、且不是暗部。
          // 头发是细长、偏红、成缕的，形状与血丝一模一样；靠「肤色 +
          // 够亮」这两道把它挡掉——第一版没有这两道，一条红血丝都没拖
          // 之前，发丝先被抽成了一条绿线。
          skinGate[k] = gv * skin[k] * _ramp(0.20, 0.34, luma[k]);
          if (g > 0.5) gCnt++;
        }
      }
      if (gCnt >= 32) {
        final lb = _boxBlur(luma, src.w, src.h, r2, gate);
        final rb = _boxBlur(redness, src.w, src.h, 4.0, gate);
        // 邻域饱和度：胶带的判据要用「比周围皮肤更没彩」，见下面。
        final sb = _boxBlur(satArr, src.w, src.h, r2, gate);
        final bright = Float32List(n);
        final vein = Float32List(n);
        for (var k = 0; k < n; k++) {
          if (gate[k] <= 0) continue;
          // 顶帽（原值 − 邻域均值），不是 DoG（小模糊 − 大模糊）。
          //
          // 血丝只有 1–3 px 宽，在 512 的分析图上就是一根头发丝那么细。
          // DoG 的两端都糊过：`blur(2) − blur(4)` 相差无几，一条 1.5 的血
          // 丝只剩 0.03 的差，被「头发边缘、鼻影、下巴阴影」那几处
          // 0.2 以上的强响应压到阈值以下——实测探针在这张图上筛出的
          // 30 个点全在左侧发丝和脖子的阴影里，脸颊上的血丝一个都没有。
          // 原值 − blur(4) 是细线的最优算子：线本身没被糊，邻域被糊成
          // 皮肤的均值，差值的量级直接是「比周围红多少」。
          //
          // 亮线另加两道：亮度下限（胶带与皮肤同档，而背景亮边更亮）
          // 与「比周围皮肤更没彩」。
          //
          // 为什么是**相对**饱和度、不是绝对门限：绝对门限要么挡掉胶带、
          // 要么放进来一片噪声，没有中间档——
          //
          // - 胶带芯实测 sat 0.271（左眼）/ 0.392（右眼在阴影里，本来就
          //   更闷），同图眼皮皮肤 0.379–0.494。写成 0.12–0.30 时胶带被
          //   整个乘成 0，右眼直接归零；放宽到 0.46–0.64 之后，深色眉线
          //   **边缘的亮晕**（一条挨着眉毛的亮脊，饱和度就是皮肤本身的
          //   0.30）又被收了进来，被当成胶带处理。
          // - 真正的物理差别是**相对的**：半透明胶带把下层的肤色往白里
          //   推，所以它比**紧挨着的那片皮肤**更没彩（实测比值 0.72 /
          //   0.79）；而任何毛发（眉、睫、发丝高光）都比皮肤更有彩
          //   （比值 ≥ 1）。按「自己 ÷ 邻域」判，两头都能分开。
          final chromaRel = satArr[k] / math.max(sb[k], 0.04);
          bright[k] = (luma[k] - lb[k]) *
              tapeGate[k] *
              _ramp(0.22, 0.36, luma[k]) *
              (1.0 - _ramp(0.86, 0.98, chromaRel));
          // 绝对红度也要够：白色高光（双眼皮贴、额头油光）的红度**低于**
          // 皮肤本底，差值是负的，不加这一道会在胶带外圈撒出一排
          // 「红血丝」。门控按皮肤常态红度 1.30–1.47 定，1.28 起跳。
          //
          // 还有一道**明暗平坦**：血丝只是「颜色偏红」，亮度与周围皮肤
          // 几乎一样；而阴影边缘、鼻影、锁骨那种地方是「亮度的台阶」，
          // 它们的红度也会跟着台阶变化，被顶帽算子算成一条红线。
          // 差值的绝对值一超过 0.2 就不是血丝了。
          final dl = luma[k] - lb[k];
          vein[k] = (redness[k] - rb[k]) *
              skinGate[k] *
              _ramp(1.28, 1.46, redness[k]) *
              (1.0 - _ramp(0.14, 0.34, dl.abs()));
        }
        // 阈值各自自适应：线状结构的面积占比很小（一条血丝不到画面的
        // 0.2%），sd 被稀释得厉害，所以两者的 sd 差不多，但分布不同——
        // 亮线那一路里还混着整脸的高光起伏，不能借用 `t`。
        final tBright = _adaptiveThreshold(bright, tapeGate, minDiff * 3.5);
        final tVein = _adaptiveThreshold(vein, veinGate, 0.020);
        for (final line in _collectLines(vein, veinGate, src.w, src.h,
            threshold: tVein, channel: 3)) {
          lines.addAll(line.toSpots(src.h));
        }
        for (final line in _collectLines(bright, tapeGate, src.w, src.h,
            threshold: tBright, channel: 4)) {
          lines.addAll(line.toSpots(src.h,
              step: tapeStep, radius: tapeRadius));
        }
      }
    }
    // 上限保文档体积：一条 60 px 的线约 10 个点，600 点 ≈ 3.6 KB。
    // 240 那条线在有细密网状血丝的照片上会被截断（实测 8 条就顶到），
    // 被截掉的那几条「怎么拖都不动」。
    if (lines.length > 600) lines.removeRange(600, lines.length);
    spots.addAll(lines);

    return BlemishField._(await textureOf(spots), spots);
  }

  /// 按斑点列表重建纹理。编辑页、相框页缩略图、批量导出都走这一条，
  /// 所以「预览里痘没了」和「成品里痘没了」是同一份数据算出来的。
  static Future<ui.Image> textureOf(List<BlemishSpot> spots) async {
    final canvas = _TexCanvas(texSize, texSize);
    for (final s in spots) {
      canvas.dot(s);
    }
    return canvas.toImage();
  }

  /// 序列化：6 字节一条，RLE 之后 base64Url。
  static String encode(List<BlemishSpot> spots) {
    if (spots.isEmpty) return '';
    final out = BytesBuilder(copy: false);
    for (final s in spots) {
      s.writeTo(out);
    }
    final raw = out.takeBytes();
    // RLE：相邻斑点的类别与保留位大量重复，压掉之后一般不到 400 字节。
    final packed = BytesBuilder(copy: false);
    var i = 0;
    while (i < raw.length) {
      final v = raw[i];
      var k = 1;
      while (i + k < raw.length && raw[i + k] == v && k < 255) {
        k++;
      }
      packed
        ..addByte(k)
        ..addByte(v);
      i += k;
    }
    return base64Url.encode(packed.takeBytes());
  }

  /// [encode] 的逆。数据坏了 / 截断了就返回空列表——一条坏记录只该让
  /// 「祛痘」失效，不该让整张照片的编辑记录读不出来。
  static List<BlemishSpot> decode(String? s) {
    if (s == null || s.isEmpty) return const [];
    try {
      final packed = base64Url.decode(s);
      final raw = <int>[];
      for (var i = 0; i + 1 < packed.length; i += 2) {
        final count = packed[i];
        final v = packed[i + 1];
        for (var k = 0; k < count; k++) {
          raw.add(v);
        }
      }
      final bytes = Uint8List.fromList(raw);
      final spots = <BlemishSpot>[];
      for (var at = 0; at + 6 <= bytes.length; at += 6) {
        final spot = BlemishSpot.readFrom(bytes, at);
        if (spot != null) spots.add(spot);
      }
      return spots;
    } catch (_) {
      return const [];
    }
  }

  /// 一份得分图的阈值：均值 + 2 个标准差，再夹一个下限。
  ///
  /// 用它而不是「固定数字」：同一张脸欠曝一档，所有得分都按比例缩小，
  /// 固定阈值就一条都找不到了。
  static double _adaptiveThreshold(
      Float32List score, Float32List gate, double floor) {
    var sum = 0.0, sum2 = 0.0, cnt = 0;
    for (var k = 0; k < score.length; k++) {
      if (gate[k] < 0.5) continue;
      final d = score[k];
      sum += d;
      sum2 += d * d;
      cnt++;
    }
    if (cnt < 16) return floor;
    final mean = sum / cnt;
    final sd = math.sqrt(math.max(0.0, sum2 / cnt - mean * mean));
    return math.max(floor, sd * 2.0);
  }

  /// 点状检测的五官镂空区：(cx, cy, rx, ry)，全部是画面归一化坐标。
  ///
  /// 线状瑕疵另有一套 `holes` / `lashHoles`：双眼皮贴长在**上眼皮**上，
  /// 把眼睛整块挖掉会把那一项一起废掉，所以两边不能共用一张表。
  static List<(double, double, double, double)> featureHoles(
      FaceFeatures face, {bool lipLineOnly = false}) {
    final out = <(double, double, double, double)>[];
    for (final side in [0, 1]) {
      final inner = side == 0 ? face.eyeInnerLeft : face.eyeInnerRight;
      final outer = side == 0 ? face.eyeOuterLeft : face.eyeOuterRight;
      final top = side == 0 ? face.lidTopLeft : face.lidTopRight;
      final bot = side == 0 ? face.lidBottomLeft : face.lidBottomRight;
      final rx = math.max(0.012, (outer.dx - inner.dx).abs() * 0.5 * 1.30);
      final ry =
          math.max(rx * 0.52, (bot.dy - top.dy).abs() * 0.9 + rx * 0.22);
      out.add(((inner.dx + outer.dx) * 0.5, (top.dy + bot.dy) * 0.5, rx, ry));

      final bh = side == 0 ? face.browHeadLeft : face.browHeadRight;
      final bt = side == 0 ? face.browTailLeft : face.browTailRight;
      final brx = math.max(0.012, (bt.dx - bh.dx).abs() * 0.5 * 1.25);
      out.add(((bh.dx + bt.dx) * 0.5, (bh.dy + bt.dy) * 0.5, brx,
          math.max(0.008, brx * 0.42)));
    }
    // 鼻底：鼻孔与鼻翼沟是全脸最容易「暗成一块斑」的地方。
    final ala = (face.alaRight.dx - face.alaLeft.dx).abs();
    out.add((face.noseTip.dx, face.noseTip.dy, math.max(0.014, ala * 0.62),
        math.max(0.010, ala * 0.30)));
    // 嘴：唇缝是全脸最暗的一条线，不挖会整条被判成斑。
    final mouthRx = math.max(
        0.018, (face.mouthRight.dx - face.mouthLeft.dx).abs() * 0.5 * 1.22);
    final mouthRy = math.max(
        0.012, (face.lipTop.dy - face.lipBottom.dy).abs() * 0.5 * 1.60);
    // 祛纹只挖**唇缝**那条最黑的横线：唇面上竖直的唇纹是「祛唇纹」的
    // 诉求，整块挖掉会让那根滑杆变成「数字动、画面不动」。点状检测则
    // 必须整块挖——唇色本身就会被判成一大片暗斑。
    out.add((
      (face.mouthLeft.dx + face.mouthRight.dx) * 0.5,
      (face.lipTop.dy + face.lipBottom.dy) * 0.5,
      mouthRx,
      lipLineOnly ? math.max(0.004, mouthRy * 0.22) : mouthRy,
    ));
    return out;
  }

  /// 椭圆内 0、椭圆外 1，边界 0.80..1.10 软过渡（硬边会在皮肤上留缝）。
  static double holeMask(
      double u, double v, List<(double, double, double, double)> holes) {
    var m = 1.0;
    for (final h in holes) {
      final q = ((u - h.$1) / h.$3) * ((u - h.$1) / h.$3) +
          ((v - h.$2) / h.$4) * ((v - h.$2) / h.$4);
      m *= _ramp(0.80, 1.10, math.sqrt(q));
      if (m <= 0) return 0.0;
    }
    return m;
  }

  /// 一条渐变：x < a 时 0，x > b 时 1。
  static double _ramp(double a, double b, double x) =>
      x <= a ? 0.0 : (x >= b ? 1.0 : (x - a) / (b - a));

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

  /// 带权 box blur（用积分图，O(N)，与半径无关）。
  ///
  /// 皮肤权重为 0 的像素不参与累加，但要按「有多少有效权重」归一化——
  /// 直接除以总格数的话，靠近轮廓的采样点会被背景拉暗，痘还没找到，
  /// 脸缘先多出一圈假的暗斑。
  static Float32List _boxBlur(
      Float32List src, int w, int h, double radius, Float32List weight) {
    final r = math.max(1, radius.round());
    // 两张积分图：加权和 / 权重和。
    final sum = Float64List((w + 1) * (h + 1));
    final wsum = Float64List((w + 1) * (h + 1));
    for (var y = 0; y < h; y++) {
      var rs = 0.0, rw = 0.0;
      for (var x = 0; x < w; x++) {
        final k = y * w + x;
        final a = weight[k];
        rs += src[k] * a;
        rw += a;
        final o = (y + 1) * (w + 1) + (x + 1);
        sum[o] = sum[o - (w + 1)] + rs;
        wsum[o] = wsum[o - (w + 1)] + rw;
      }
    }
    final out = Float32List(w * h);
    for (var y = 0; y < h; y++) {
      final y0 = math.max(0, y - r), y1 = math.min(h - 1, y + r);
      for (var x = 0; x < w; x++) {
        final x0 = math.max(0, x - r), x1 = math.min(w - 1, x + r);
        final a = sum[(y1 + 1) * (w + 1) + (x1 + 1)] -
            sum[y0 * (w + 1) + (x1 + 1)] -
            sum[(y1 + 1) * (w + 1) + x0] +
            sum[y0 * (w + 1) + x0];
        final b = wsum[(y1 + 1) * (w + 1) + (x1 + 1)] -
            wsum[y0 * (w + 1) + (x1 + 1)] -
            wsum[(y1 + 1) * (w + 1) + x0] +
            wsum[y0 * (w + 1) + x0];
        out[y * w + x] = b > 1e-6 ? a / b : 0.0;
      }
    }
    return out;
  }

  /// 连通域标记 + 面积过滤。
  ///
  /// 用显式栈而不是递归：一张图上可能有几百个连通域，递归深度受痘的
  /// 形状影响，栈溢出会变成一个「偶尔崩」的 bug。
  static List<_Blob> _collect(
    Float32List diff,
    Float32List skin,
    Float32List feature,
    Float32List redness,
    Float32List blueGreen,
    int w,
    int h, {
    required double threshold,
    required bool bright,
    required int maxArea,
  }) {
    // 面积上限 320 像素 ≈ 半径 10（512 分析图上）。一片痘印 / 雀斑群
    // 本来该交给「匀肤」或磨皮，不是「一颗痘换一块皮」。900 那档会把
    // 鼻影、颧骨阴影整块收进来，抹出来是一枚比瑕疵本身显眼得多的补丁。
    const minArea = 4;
    final seen = Uint8List(w * h);
    final blobs = <_Blob>[];
    final stack = <int>[];
    for (var start = 0; start < w * h; start++) {
      if (seen[start] != 0 || skin[start] < 0.5 || feature[start] < 0.5) {
        continue;
      }
      final v = diff[start];
      if (bright ? v < threshold : v > -threshold) continue;
      stack
        ..clear()
        ..add(start);
      seen[start] = 1;
      var area = 0;
      var sx = 0.0, sy = 0.0, sv = 0.0, sRed = 0.0, sBG = 0.0;
      var minX = w, maxX = 0, minY = h, maxY = 0;
      while (stack.isNotEmpty) {
        final k = stack.removeLast();
        final x = k % w, y = k ~/ w;
        area++;
        sx += x;
        sy += y;
        sv += diff[k];
        sRed += redness[k];
        sBG += blueGreen[k];
        if (area > maxArea) break;
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
        for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
          final nx = x + dx, ny = y + dy;
          if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
          final nk = ny * w + nx;
          if (seen[nk] != 0 || skin[nk] < 0.5 || feature[nk] < 0.5) continue;
          final nv = diff[nk];
          if (bright ? nv < threshold : nv > -threshold) continue;
          seen[nk] = 1;
          stack.add(nk);
        }
      }
      if (area < minArea || area > maxArea) continue;
      // 细长的一维结构（睫毛、发丝、眼镜框）也算连通域，但它们的包围盒
      // 长宽比很极端。真正的痘是接近圆形的，这一条把它们挡在外面。
      final bw = maxX - minX + 1, bh = maxY - minY + 1;
      final ratio = math.max(bw, bh) / math.max(1, math.min(bw, bh));
      if (ratio > 3.2) continue;
      // 包围盒长宽比对**斜线**失效：一条 45° 走过的直线包围盒是正方形，
      // ratio 恰好等于 1，于是「横穿脸颊的一根头发」会被当成一颗大斑，
      // 半径按面积算出来十几像素——祛斑给它糊一个椭圆补丁，比原来的
      // 头发还显眼。用与 [_collectLines] 同一套厚度判据把它排除掉。
      if (math.max(bw, bh) >= 18) {
        final rowN = Int32List(bh);
        final colN = Int32List(bw);
        for (var yy = minY; yy <= maxY; yy++) {
          for (var xx = minX; xx <= maxX; xx++) {
            final kk = yy * w + xx;
            if (seen[kk] == 0 || feature[kk] < 0.5) continue;
            // seen 在这里是「被本次 BFS 扫到过」，包含别的连通域，所以
            // 还要按 diff 的符号再确认一次它是这一类的。
            final vv = diff[kk];
            if (bright ? vv < threshold : vv > -threshold) continue;
            rowN[yy - minY]++;
            colN[xx - minX]++;
          }
        }
        var mr = 0, mc = 0;
        for (final v in rowN) {
          if (v > mr) mr = v;
        }
        for (final v in colN) {
          if (v > mc) mc = v;
        }
        if (math.min(mr, mc) <= 4) continue;
      }
      final cxk = sx / area, cyk = sy / area;
      blobs.add(_Blob(
        x: (cxk + 0.5) / w,
        y: (cyk + 0.5) / h,
        radius: math.max(1.0, math.sqrt(area / math.pi)),
        peak: sv.abs() / area,
        // R/G 比值：痘的周围一圈有炎症，比值明显高于普通褐色斑点。
        // 用颜色比而不是亮度差，是因为后者受曝光影响——同一张脸欠曝
        // 两档，所有块的 diff 都变小，痘和斑就分不开了。
        redness: sRed / area,
        // B/G 比值：褐色（黑色素）与炎症的真正分界，见 [brownMargin]。
        bg: sBG / area,
      ));
    }
    return blobs;
  }

  /// 线状结构的连通域：判据与 [_collect] **相反**——那里要求「接近圆形」，
  /// 这里要求「必须是细长条」。
  ///
  /// 「细」不能用包围盒的短边判：一条 45° 斜线的包围盒是正方形，短边
  /// 等于斜线本身的长度，会把最典型的血丝挡在门外（实测规则写成
  /// 「短边 ≤ 7」时，斜着走过半张脸的一条血丝一条都找不到）。
  ///
  /// 所以按**行 / 列方向的像素数**判：一条横向的线，每一列只有 2–3 个
  /// 像素、每一行有几十个；取两者较小的那个，就是这条线的**厚度**，
  /// 与走向无关。圆形的两个方向都是直径，一律被挡在外面。
  static List<_Line> _collectLines(
    Float32List score,
    Float32List skin,
    int w,
    int h, {
    required double threshold,
    required int channel,
  }) {
    const minArea = 6;
    const maxArea = 1400;

    /// 厚度上限（像素）。
    ///
    /// 注意这里量的是**响应带**的厚度，不是线本身的宽度：DoG 在两侧各
    /// 多糊开约 [_r2] 的一半，一条 3 px 的血丝在得分图上是一条 7 px 宽的
    /// 带。按 5 卡会把所有血丝都挡在外面（实测一条都找不到），而按 8 卡
    /// 时被误收的只是「直径 8 以内的小圆点」——那种点本来也该由祛痘处理，
    /// 差别只是走了哪一条通道。
    const maxThick = 8;
    final seen = Uint8List(w * h);
    final out = <_Line>[];
    final stack = <int>[];
    for (var start = 0; start < w * h; start++) {
      if (seen[start] != 0 || skin[start] < 0.5) continue;
      if (score[start] < threshold) continue;
      stack
        ..clear()
        ..add(start);
      seen[start] = 1;
      final px = <int>[];
      var sPeak = 0.0;
      var vMax = 0.0;
      var minX = w, maxX = 0, minY = h, maxY = 0;
      var overflow = false;
      while (stack.isNotEmpty) {
        final k = stack.removeLast();
        final x = k % w, y = k ~/ w;
        px.add(k);
        sPeak += score[k];
        if (score[k] > vMax) vMax = score[k];
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
        if (px.length > maxArea) {
          overflow = true;
          break;
        }
        for (final (dx, dy) in const [(1, 0), (-1, 0), (0, 1), (0, -1)]) {
          final nx = x + dx, ny = y + dy;
          if (nx < 0 || ny < 0 || nx >= w || ny >= h) continue;
          final nk = ny * w + nx;
          if (seen[nk] != 0 || skin[nk] < 0.5) continue;
          if (score[nk] < threshold) continue;
          seen[nk] = 1;
          stack.add(nk);
        }
      }
      if (overflow || px.length < minArea) continue;
      final bw = maxX - minX + 1, bh = maxY - minY + 1;
      if (math.max(bw, bh) < 9) continue;
      // 每行 / 每列各有多少个像素，取较小的那个当厚度。
      final rowN = Int32List(bh);
      final colN = Int32List(bw);
      for (final k in px) {
        rowN[k ~/ w - minY]++;
        colN[k % w - minX]++;
      }
      var mr = 0, mc = 0;
      for (final v in rowN) {
        if (v > mr) mr = v;
      }
      for (final v in colN) {
        if (v > mc) mc = v;
      }
      if (math.min(mr, mc) > maxThick) continue;
      // 只把点撒在**脊线**上，不要整条响应带。
      //
      // 顶帽算子的响应是一条比线本身宽得多的带子（原值 − 邻域均值，
      // 在线两侧各拖出几个像素）。带子里的皮肤本来就红（雀斑的 R/G 与
      // 血丝同档，实测都是 1.55 上下），整条带子撒点等于把线旁边的雀斑
      // 一起削红——画面上是「红线淡了，脸颊多了一块发灰的斑」。
      // 取「响应 ≥ 峰值 75%」的那一薄层，撒出来的点正好压在线芯上，
      // 带宽回到与线同量级。
      var ridge = px;
      if (px.length >= 24) {
        final cut = vMax * 0.75;
        final thin = <int>[for (final k in px) if (score[k] >= cut) k];
        // 退化保护：一条几乎没有起伏的线（整段响应平坦）filter 完可能
        // 只剩几个点，那就当它本来就细，用原样。
        if (thin.length >= 6) ridge = thin;
      }
      out.add(_Line(
        px: ridge,
        w: w,
        peak: sPeak / px.length,
        threshold: threshold,
        channel: channel,
      ));
    }
    return out;
  }
}

class _Blob {
  final double x, y;
  final double radius;

  /// 平均异常量（0..1）。用来定这块该抹多重。
  final double peak;
  final double redness;

  /// 这一块的平均 B/G。褐色色沉用它判，见 [BlemishField.brownMargin]。
  final double bg;

  const _Blob({
    required this.x,
    required this.y,
    required this.radius,
    required this.peak,
    required this.redness,
    required this.bg,
  });

  /// 强度：异常越明显、块越小（越像痘而不是一片阴影），给得越狠。
  ///
  /// 上限刻意不到 1：完全换掉会出现「一块没有毛孔的平皮」，在手机上看
  /// 就是一枚补丁。留一成原色，纹理和血色都还在。
  double strengthOf(double threshold) {
    final t = (peak / math.max(threshold, 1e-4)).clamp(0.0, 3.0);
    return (0.45 + 0.55 * (t / 3.0)).clamp(0.0, 0.92);
  }

  BlemishSpot toSpot(int channel, double threshold) => BlemishSpot(
        x: x,
        y: y,
        radius: radius,
        strength: strengthOf(threshold),
        channel: channel,
      );
}

/// 一条细长的异常。像素下标原样留着，撒点的时候再按间距挑。
class _Line {
  final List<int> px;

  /// 分析图的宽度（`px` 里的下标要按它还原成 x / y）。
  final int w;
  final double peak;
  final double threshold;
  final int channel;

  const _Line({
    required this.px,
    required this.w,
    required this.peak,
    required this.threshold,
    required this.channel,
  });

  /// 沿线撒点。
  ///
  /// 用「与上一个落点的距离」控制间距，而不是「每隔 N 个像素落一次」：
  /// BFS 的遍历顺序在分叉处会来回跳，按下标取点会在拐角处堆出一坨、
  /// 到远处又断开（纹理上看起来像虚线）。
  List<BlemishSpot> toSpots(
    int srcH, {
    double step = BlemishField.lineStep,
    double radius = BlemishField.lineRadius,
  }) {
    final t = (peak / math.max(threshold, 1e-4)).clamp(0.0, 1.2);
    // 下限从 0.50 提到 0.66：`strength` 直接乘进纹理的 A 通道，0.5 的
    // 起点意味着滑杆拖到 100 也只有半量。实测 97 档时掩码峰值只有
    // 0.5–0.6，配合门控后实际混合量不到 0.5，红只降了 15%——看上去
    // 像没生效。线状瑕疵的带宽本来就窄，宁可蒙得实一点。
    final strength = (0.66 + 0.34 * t).clamp(0.0, 1.0);
    final out = <BlemishSpot>[];
    final picked = <int>[];
    for (final k in px) {
      final x = k % w, y = k ~/ w;
      // 与**所有**已落点比距离，不只与上一个比。
      //
      // 响应带比线本身宽（DoG 两侧各糊开几个像素），只跟上一点比时
      // BFS 会在带宽的两个边缘各走一遍，撒出来的点是两排交错——密度
      // 翻倍、文档体积也翻倍（实测一条 118 px 的线撒了 47 个点）。
      var tooClose = false;
      for (final p in picked) {
        final dx = x - (p % w), dy = y - (p ~/ w);
        if (dx * dx + dy * dy < step * step) {
          tooClose = true;
          break;
        }
      }
      if (tooClose) continue;
      picked.add(k);
      out.add(BlemishSpot(
        x: (x + 0.5) / w,
        y: (y + 0.5) / srcH,
        radius: radius,
        strength: strength,
        channel: channel,
      ));
    }
    return out;
  }
}

/// 往一张 RGBA 画布上「点」软圆。
///
/// 不用 Canvas 画：需要的是「同一位置取最大值」的叠加语义（两块瑕疵重叠
/// 时不该叠成 2.0），而 drawCircle 是 alpha 混合。自己写像素循环更短也更准。
class _TexCanvas {
  final int w, h;
  final Float32List r, g, b, a;

  _TexCanvas(this.w, this.h)
      : r = Float32List(w * h),
        g = Float32List(w * h),
        b = Float32List(w * h),
        a = Float32List(w * h);

  /// [BlemishSpot.channel]：0 = R（痘）1 = G（斑）2 = B（亮斑）
  /// 3 / 4 = A（线状：红血丝 / 双眼皮贴）。
  ///
  /// **两类线状占 A 的两个半区**（3 → `[0, 0.49]`、4 → `[0.51, 1]`）。
  ///
  /// 为什么必须分开：两个滑杆读的是同一张纹理的同一个通道时，拖「祛
  /// 双眼皮贴」会把**红血丝的点**也按胶带处理（胶带的做法是「用邻域
  /// 暗色填回去」）。真机实测：在一张只贴上眼皮胶带的图上把「祛双眼皮
  /// 贴」拖到 100，胶带本身一个像素没变，脸颊与眼角的 13 块亮斑却被
  /// 压暗了——那 13 块正是红血丝通道撒出来的点。反过来也一样：血丝的
  /// 点被胶带的「换像素」处理，等于凭空多了一个不认识的效果。
  ///
  /// 不加第二条采样器（那会在预览、导出、相框缩略图三处各留一个「忘了
  /// 传」的坑），改成把两类压进同一个通道的两个半区：0.5 是分界，
  /// 强度各占 0–0.5。着色器按半区分流（见 `adjust.frag` 的 `aVein` /
  /// `aTape`），8 位量化下每类仍有 128 级，够用。
  void dot(BlemishSpot spot) {
    // 斑点半径按短边归一化换算到纹理像素；外扩 [soft] 做柔边，硬边会在
    // 皮肤上留下一圈「贴纸」轮廓。
    final cx = spot.x * w;
    final cy = spot.y * h;
    // 覆盖半径要比斑点本身大一圈：正好等大时边缘那圈过渡色会留下一个
    // 淡淡的环，看上去像「痘被抠掉了一块」。
    // 点状：掩码只盖斑点本身。旧写法 rad×1.35、soft=rad×1.5+1.5，一颗
    // 半径 4 的痘会铺出直径 15 个分析像素的软圆（3000px 原图上接近
    // 90px），旁边没问题的皮肤一起被换掉——真机上就是一枚「补丁」。
    // 线状相反：细线必须撒得比线粗，双线性采样才不会把权重稀释成 0.1，
    // 所以保留原来的带宽。
    final isLine = spot.channel >= 3;
    final rad = isLine
        ? math.max(2.0, spot.radius / BlemishField.analysis * w * 1.35)
        : math.max(1.5, spot.radius / BlemishField.analysis * w * 1.05);
    final soft = isLine ? rad * 1.5 + 1.5 : rad * 0.55 + 1.0;
    final x0 = math.max(0, (cx - soft).floor());
    final x1 = math.min(w - 1, (cx + soft).ceil());
    final y0 = math.max(0, (cy - soft).floor());
    final y1 = math.min(h - 1, (cy + soft).ceil());
    final target = switch (spot.channel) {
      0 => r,
      1 => g,
      2 => b,
      _ => a,
    };
    for (var y = y0; y <= y1; y++) {
      for (var x = x0; x <= x1; x++) {
        final d = math.sqrt((x + 0.5 - cx) * (x + 0.5 - cx) +
            (y + 0.5 - cy) * (y + 0.5 - cy));
        final f = 1.0 - _smoothstep(rad * 0.55, soft, d);
        if (f <= 0) continue;
        final k = y * w + x;
        var v = f * spot.strength;
        // 线状两类各占 A 的一个半区（见 [dot] 的注释）。留 0.49–0.51
        // 的死区：A 是 8 位，`0.5` 落到第 128 级就是 0.50196，正好跨在
        // 分界线上，不留死区的话「满强度的血丝」会被判成「0 强度的胶带」。
        if (spot.channel == 3) {
          v *= 0.49;
        } else if (spot.channel == 4) {
          v = 0.51 + v * 0.49;
        }
        if (v > target[k]) target[k] = v;
      }
    }
  }

  Future<ui.Image> toImage() {
    final px = Uint8List(w * h * 4);
    for (var i = 0; i < w * h; i++) {
      px[i * 4] = (r[i] * 255).round().clamp(0, 255);
      px[i * 4 + 1] = (g[i] * 255).round().clamp(0, 255);
      px[i * 4 + 2] = (b[i] * 255).round().clamp(0, 255);
      // A 通道存线状瑕疵的权重，所以这里**不能写死 255**。
      //
      // 上传时这张图按「非预乘」处理（`decodeImageFromPixels` 的
      // rgba8888 走的是 kUnpremul）：修复画笔与液化那张偏移场同样把
      // 权重写在 A 里、偏移写在 RG 里，着色器直接读 `.rg`，真机上一直
      // 是对的——这就是这里敢用 A 装数据的依据。
      px[i * 4 + 3] = (a[i] * 255).round().clamp(0, 255);
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
        px, w, h, ui.PixelFormat.rgba8888, completer.complete);
    return completer.future;
  }
}

double _smoothstep(double a, double b, double x) {
  if (b <= a) return x < a ? 0.0 : 1.0;
  final t = ((x - a) / (b - a)).clamp(0.0, 1.0);
  return t * t * (3.0 - 2.0 * t);
}
