import 'dart:async';
import 'dart:typed_data';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'adjust_schema.dart';
import 'adjustments.dart';
import 'brush_mask.dart';
import 'body_anchor.dart';
import 'face_anchor.dart';
import 'face_features.dart';
import 'face_warp.dart';
import 'mask.dart';

/// 绑定到着色器的 3D LUT 纹理（由 LutStore 缓存，调用方不要 dispose）。
class CubeLutBinding {
  final ui.Image image;
  final int size;
  final double strength;

  const CubeLutBinding({
    required this.image,
    required this.size,
    this.strength = 100,
  });
}

/// 加载调整着色器，并把 [Adjustments] 按 schema 顺序写入 uniform。
///
/// float 槽位：0/1 = 图片尺寸，2..52 = 51 个参数，53..55 = 3D LUT 配置，
/// 56..71 = 蒙版 0，72 = 采样朝向，73..120 = 蒙版 1–3（每组 16 个），
/// 121 = 画笔权重纹理朝向，122..125 = 四组蒙版的组合方式，
/// 126..137 = 四组蒙版的亮度范围（下限/上限/过渡），138..141 = 局部清晰度，
/// 142..158 = 后补的颜色分级 / 效果 / 细节 / 校准参数（尾段）。
/// 179 起是「第二批尾段」，人像与身形全部排在这里：181.. 美颜，身体美型，
/// 面部重塑，掩码区域效果，眉眼与鼻唇补充……**这一段只许往后追加**。
/// 眉妆几何（两条眉各三点 + 开关，13 个 float）是 v1.3.23 追加在最后的一段。
///
/// 这一段的长度会随着参数表增长，所以这里不写死数字：真正的槽位由
/// `AdjustSchema.faceBase` / `bodyBase` / `faceWarpBase` / `segFloat`
/// 现算（它们都从 `params.length` 推），写死的数字在这里只会过期。
/// 唯一必须手工同步的是 `shaders/adjust.frag` 里的声明顺序与注释编号——
/// 那两处不一致的表现是「滑杆在动、画面不动」，两边都不报错。
///
/// sampler 槽位：0 = 原图，1 = 曲线查找表，2 = 3D LUT，3 = 画笔权重，
/// 4 = 修复画笔偏移场，5 = 液化位移场，6 = 面部整形位移场，
/// 7 = 语义分割掩码（RGBA = 皮肤 / 头发 / 衣服 / 背景），
/// 8 = 瑕疵分布图（RGBA = 痘 / 斑 / 亮斑 / 未用）。
class AdjustShader {
  AdjustShader._(this._shader, this._identityLut, this._emptyBrush);

  final ui.FragmentShader _shader;
  final ui.Image _identityLut;

  /// 没有画笔蒙版时 sampler 3 也必须绑定有效纹理。
  ///
  /// 这里刻意用**全透明**而不是白色：着色器按 R 通道当蒙版权重，
  /// 绑白色等于「整幅图都在蒙版内」，一旦 mode 判断出错就是整张图被改，
  /// 而绑透明则退化成「这个蒙版不存在」，最坏情况只是没效果。
  final ui.Image _emptyBrush;

  /// 编译产物全局只加载一次；每次 [load] 都生成一个独立的 shader 实例。
  /// 照片库网格会有多个缩略图并发渲染，共用同一个实例会互相覆盖 uniform。
  static Future<ui.FragmentProgram>? _programFuture;

  /// 没有套用 LUT 时 sampler 2 也必须绑定有效纹理，用一张 1×1 占位图。
  static Future<ui.Image>? _identityFuture;
  static Future<ui.Image>? _emptyFuture;

  static Future<ui.FragmentProgram> program() =>
      _programFuture ??= ui.FragmentProgram.fromAsset('shaders/adjust.frag');

  static Future<ui.Image> get _identity =>
      _identityFuture ??= _createSolid(255);

  static Future<ui.Image> get _empty =>
      _emptyFuture ??= _createSolid(0);

  static Future<ui.Image> _createSolid(int value) {
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      Uint8List.fromList([value, value, value, value]),
      1,
      1,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    return completer.future;
  }

  static Future<AdjustShader> load() async {
    final prog = await program();
    final identity = await _identity;
    final empty = await _empty;
    return AdjustShader._(prog.fragmentShader(), identity, empty);
  }

  /// [brush] 是画笔蒙版的权重纹理（[BrushRaster.build] 的产物），
  /// 生命周期仍归调用方；传 null 表示「没有画笔」，此时画笔蒙版整组关闭。
  ///
  /// [faceWarp] 是面部整形位移场（[FaceWarpRaster.build] 的产物），
  /// [faceWarpRect] 是它覆盖的画面 uv 矩形。两者都给才生效；缺一个就
  /// 写 `uFaceWarpOn = 0`，着色器退回解析式的大眼 / 瘦脸。
  ///
  /// [segMask] 是语义分割掩码（[PortraitAnchor.segPack] 的产物），
  /// RGBA 分别是皮肤 / 头发 / 衣服 / 背景的权重。**给 null 就是没有掩码**：
  /// 磨皮退回纯颜色判据，背景虚化 / 头发柔顺 / 衣服平整整组关闭。
  ui.FragmentShader configure(
    ui.Image image,
    ui.Image curveLut,
    Adjustments adj, {
    CubeLutBinding? cube,
    List<Mask> masks = const [],
    bool flipImageY = false,
    ui.Image? brush,
    ui.Image? heal,
    ui.Image? warp,
    ui.Image? faceWarp,
    ui.Rect? faceWarpRect,
    ui.Image? segMask,
    ui.Image? blemish,
    ui.Image? tooth,
    ui.Image? makeup,
    ui.Image? wrinkle,
    FaceAnchor? face,
    BodyAnchor? body,
    FaceFeatures? features,
    Mask? peekMask,
    int peekColor = 0x4A9EFF,
  }) {
    final s = _shader
      ..setFloat(0, image.width.toDouble())
      ..setFloat(1, image.height.toDouble());

    final params = AdjustSchema.params;
    for (var i = 0; i < params.length; i++) {
      // 前 51 项按 schema 顺序写在 2..52；后补的参数写在着色器末尾的
      // 尾段（142 起）。详见 AdjustSchema.floatIndexOf。
      s.setFloat(AdjustSchema.floatIndexOf(params[i].key),
          adj.get(params[i].key));
    }

    // 肩颈四项（v1.3.48）：原槽位改存左侧值，右侧值写末尾新增的四格。
    // 没有单侧覆盖时两边都是基础值，老预设的观感一格不变。
    // 取值必须走 FaceWarpGeometry 的同一套约定，自己写一遍 `.L/.R`
    // 判断的话，提示行和画面会按两套规则理解单侧值。
    final bs = AdjustSchema.bodySideBase;
    for (final (key, at) in const [
      ('slimNeck', AdjustSchema.bodySideSlimNeckAt),
      ('neckLength', AdjustSchema.bodySideNeckLengthAt),
      ('swanNeck', AdjustSchema.bodySideSwanNeckAt),
      ('rightShoulder', AdjustSchema.bodySideRightShoulderAt),
    ]) {
      s
        ..setFloat(AdjustSchema.floatIndexOf(key),
            FaceWarpGeometry.sideValueOf(adj.get, key, -1))
        ..setFloat(bs + at,
            FaceWarpGeometry.sideValueOf(adj.get, key, 1));
    }

    final extra = AdjustSchema.floatCount;
    s
      ..setFloat(extra, cube == null ? 0 : cube.size.toDouble())
      ..setFloat(extra + 1, cube?.strength ?? 100)
      ..setFloat(extra + 2, cube == null ? 0 : 1);

    // 局部蒙版：最多 kMaxMasks 组，按序叠在全局调整之上。
    // 先紧凑化——停用 / 没涂过的画笔不占槽位，否则「相减」会扣到一个
    // 权重恒为 0 的空组上，效果凭空消失。没给出的槽位一律写「关闭」，
    // 否则上一帧的残留值会漏到这一帧。
    final effective = effectiveMasks(masks, hasBrush: brush != null);
    for (var i = 0; i < kMaxMasks; i++) {
      final m = i < effective.length ? effective[i] : null;
      final a = m?.adjust ?? MaskAdjust.zero;
      final base = AdjustSchema.maskBase(i);
      s
        ..setFloat(base, m == null ? 0.0 : _modeOf(m))
        ..setFloat(base + 1, m != null && m.inverted ? 1.0 : 0.0)
        ..setFloat(base + 2, m?.strength ?? 0.0)
        ..setFloat(base + 3, m?.cx ?? 0.5)
        ..setFloat(base + 4, m?.cy ?? 0.5)
        ..setFloat(base + 5, m?.angle ?? 90.0)
        ..setFloat(base + 6, m?.size ?? 0.3)
        ..setFloat(base + 7, m?.feather ?? 50.0)
        ..setFloat(base + 8, m?.aspect ?? 1.0)
        ..setFloat(base + 9, a.exposure)
        ..setFloat(base + 10, a.contrast)
        ..setFloat(base + 11, a.highlights)
        ..setFloat(base + 12, a.shadows)
        ..setFloat(base + 13, a.saturation)
        ..setFloat(base + 14, a.temperature)
        ..setFloat(base + 15, a.tint)
        // 第 0 个恒开新组：即使 sidecar 被手改成 subtract 也按 add 处理，
        // 免得整个蒙版效果凭空消失。
        ..setFloat(AdjustSchema.combineFloat(i),
            i == 0 || m == null ? 0.0 : m.combine.index.toDouble())
        // 亮度范围：不填时写 0 / 1 / 0 = 全通过，老文档自然不受影响。
        ..setFloat(AdjustSchema.lumFloat(i), m?.lumMin ?? 0.0)
        ..setFloat(AdjustSchema.lumFloat(i) + 1, m?.lumMax ?? 1.0)
        ..setFloat(AdjustSchema.lumFloat(i) + 2, m?.lumFeather ?? 0.0)
        ..setFloat(AdjustSchema.maskClarityFloat(i), a.clarity)
        // 颜色范围：mode != 5 时着色器根本不读这四个值，写默认即可。
        // 空槽位写「全色相 / 无饱和度门」，避免上一帧的值漏过来。
        ..setFloat(AdjustSchema.colorFloat(i), m?.hueLo ?? 0.0)
        ..setFloat(AdjustSchema.colorFloat(i) + 1, m?.hueHi ?? 1.0)
        ..setFloat(AdjustSchema.colorFloat(i) + 2, m?.hueFeather ?? 0.0)
        ..setFloat(AdjustSchema.colorFloat(i) + 3, m?.satMin ?? 0.0);
    }

    // 采样朝向：离屏渲染产物（裁剪/几何的输出）纹理行序与解码图相反
    s.setFloat(AdjustSchema.flipYFloat, flipImageY ? 1 : 0);
    s.setFloat(AdjustSchema.brushFlipYFloat, kBrushTextureFlipY ? 1 : 0);

    // 人脸锚点：没有（或不可信）时写 uFaceOn = 0，整组五官效果关闭。
    // 空槽位一律写默认值，否则上一帧的锚点会漏到这一帧——换一张照片后
    // 「黑眼圈」会停在上一张脸的位置上。
    final fb = AdjustSchema.faceBase;
    final hasFace = face != null && face.isValid;
    s
      ..setFloat(fb + AdjustSchema.faceXAt, hasFace ? face.x : 0.5)
      ..setFloat(fb + AdjustSchema.faceYAt, hasFace ? face.y : 0.5)
      ..setFloat(fb + AdjustSchema.faceEyeAt, hasFace ? face.eye : 0.0)
      ..setFloat(fb + AdjustSchema.faceOnAt, hasFace ? 1.0 : 0.0);

    // 身形锚点：没有（或不可信）时写 uBodyCov = 0，整组身形效果关闭。
    // 半身照写 0.5：肩颈和腰能算，腿类在着色器里按 crotch = -1 自己跳过。
    final bb = AdjustSchema.bodyBase;
    final hasBody = body != null && body.isValid;
    final cov = !hasBody
        ? 0.0
        : (body.isFull ? 1.0 : 0.5);
    // 下巴线：没有身形时退回**面部下巴点**。
    //
    // 读这个槽位的只有颈纹（「下巴以下」的那个半平面），而头肩像、
    // 半身像里脖子明明在画面里，pose 却经常给不出可信的肩线
    // （uBodyCov = 0）。原先写 0 会让颈纹整项关闭——真机上滑杆拉到 93
    // 零像素变化。身形那一整段仍由 uBodyCov 门控，写进来的下巴值
    // 不会把塑形误打开。
    final neckRef = hasBody ? body.chinY : (features?.chin.dy ?? 0.0);
    s
      ..setFloat(bb + AdjustSchema.bodyCxAt, hasBody ? body.cx : 0.5)
      ..setFloat(bb + AdjustSchema.bodyTopAt, hasBody ? body.topY : 0.0)
      ..setFloat(bb + AdjustSchema.bodyChinAt, neckRef)
      ..setFloat(bb + AdjustSchema.bodyShoulderAt, hasBody ? body.shoulderY : 0.0)
      ..setFloat(bb + AdjustSchema.bodyWaistAt, hasBody ? body.waistY : 0.0)
      ..setFloat(bb + AdjustSchema.bodyHipAt, hasBody ? body.hipY : -1.0)
      ..setFloat(bb + AdjustSchema.bodyCrotchAt, hasBody ? body.crotchY : -1.0)
      ..setFloat(bb + AdjustSchema.bodyKneeAt, hasBody ? body.kneeY : -1.0)
      ..setFloat(bb + AdjustSchema.bodyBottomAt, hasBody ? body.bottomY : 1.0)
      ..setFloat(bb + AdjustSchema.bodyHeadAt, hasBody ? body.headH : 0.16)
      ..setFloat(bb + AdjustSchema.bodyShoulderHalfAt, hasBody ? body.shoulderHalf : 0.0)
      ..setFloat(bb + AdjustSchema.bodyWaistHalfAt, hasBody ? body.waistHalf : 0.0)
      ..setFloat(bb + AdjustSchema.bodyHipHalfAt, hasBody ? body.hipHalf : 0.0)
      ..setFloat(bb + AdjustSchema.bodyCoverageAt, cov);

    // 面部整形位移场：两个都给了才开。矩形写「左上右下」四个独立 float
    // 而不是 vec2 —— vec 类型会按 4 对齐，紧跟其后的标量会被顶偏一位。
    final wp = AdjustSchema.faceWarpBase;
    final hasWarp = faceWarp != null && faceWarpRect != null;
    s
      ..setFloat(wp + AdjustSchema.faceWarpOnAt, hasWarp ? 1.0 : 0.0)
      ..setFloat(wp + AdjustSchema.faceWarpLAt, hasWarp ? faceWarpRect.left : 0.0)
      ..setFloat(wp + AdjustSchema.faceWarpTAt, hasWarp ? faceWarpRect.top : 0.0)
      ..setFloat(wp + AdjustSchema.faceWarpRAt, hasWarp ? faceWarpRect.right : 0.0)
      ..setFloat(wp + AdjustSchema.faceWarpBAt, hasWarp ? faceWarpRect.bottom : 0.0);

    // 分割掩码：一张纹理同时喂四块区域，所以只开关一个标志。
    s.setFloat(AdjustSchema.segFloat, segMask == null ? 0.0 : 1.0);

    // 眉妆几何：六个点（两条眉各眉头 / 眉峰 / 眉尾）。没有地标就写
    // `uBrowOn = 0`，整段眉妆跳过——眉形猜不出位置，猜出来的只会画到
    // 额头上。点一律写**画面 uv**，与 uFaceX / uFaceY 同一套坐标。
    final bp = AdjustSchema.browBase;
    final hasBrow = features != null && features.isValid;
    s.setFloat(bp + AdjustSchema.browOnAt, hasBrow ? 1.0 : 0.0);
    final pts = hasBrow
        ? [
            features.browHeadLeft,
            features.browLeft,
            features.browTailLeft,
            features.browHeadRight,
            features.browRight,
            features.browTailRight,
          ]
        : const [ui.Offset(0.5, 0.5), ui.Offset(0.5, 0.5), ui.Offset(0.5, 0.5),
                 ui.Offset(0.5, 0.5), ui.Offset(0.5, 0.5), ui.Offset(0.5, 0.5)];
    for (var i = 0; i < 6; i++) {
      final at = bp + AdjustSchema.browLHAt + i * 2;
      s
        ..setFloat(at, pts[i].dx)
        ..setFloat(at + 1, pts[i].dy);
    }

    // 眼部几何：九个 float。没有特征点就置 on = 0，眼白 / 虹膜 / 双眼皮 /
    // 眼神光四项跳过——这四项没有几何就必然画错地方（把眼白涂到眉骨上）。
    //
    // 半宽取内/外眼角的水平距离，半高取上下睑点；睑点退化时用眼距的
    // 0.18 兜底（真人眼裂高约等于眼宽的 0.36，半高就是 0.18 倍眼宽）。
    final eb = AdjustSchema.eyeGeomFloat;
    final fe = features;
    final hasEyeGeom = fe != null && fe.isValid;
    final eyeSpan = hasEyeGeom ? (fe.eyeRight - fe.eyeLeft).distance : 0.0;
    double halfW(double a, double b) => (a - b).abs() * 0.5;
    final eyeLCx = hasEyeGeom ? fe.eyeLeft.dx : 0.0;
    final eyeLCy = hasEyeGeom ? fe.eyeLeft.dy : 0.0;
    final eyeLHw = hasEyeGeom ? halfW(fe.eyeOuterLeft.dx, fe.eyeInnerLeft.dx) : 0.0;
    final eyeLHh = hasEyeGeom
        ? math.max((fe.lidBottomLeft.dy - fe.lidTopLeft.dy).abs() * 0.5,
            eyeSpan * 0.18)
        : 0.0;
    final eyeRCx = hasEyeGeom ? fe.eyeRight.dx : 0.0;
    final eyeRCy = hasEyeGeom ? fe.eyeRight.dy : 0.0;
    final eyeRHw = hasEyeGeom ? halfW(fe.eyeOuterRight.dx, fe.eyeInnerRight.dx) : 0.0;
    final eyeRHh = hasEyeGeom
        ? math.max((fe.lidBottomRight.dy - fe.lidTopRight.dy).abs() * 0.5,
            eyeSpan * 0.18)
        : 0.0;

    // 蒙版叠加预览：0 = 关闭，1..4 = 第几个**有效**蒙版。
    // 蒙版会被紧凑化（停用的、没涂过的画笔不占槽位），所以不能直接用
    // 文档下标，得先在这一份有效列表里找回它的位置。
    var peek = 0.0;
    if (peekMask != null) {
      final at = effective.indexWhere((m) => identical(m, peekMask));
      if (at >= 0) peek = at + 1.0;
    }
    s
      ..setFloat(AdjustSchema.peekFloat, peek)
      ..setFloat(AdjustSchema.peekColorBase, ((peekColor >> 16) & 0xFF) / 255)
      ..setFloat(AdjustSchema.peekColorBase + 1, ((peekColor >> 8) & 0xFF) / 255)
      ..setFloat(AdjustSchema.peekColorBase + 2, (peekColor & 0xFF) / 255)
      // 眼部几何九项（见下方计算）：只在有人脸特征时才算得出。
      ..setFloat(eb + AdjustSchema.eyeGeomOnAt, hasEyeGeom ? 1 : 0)
      ..setFloat(eb + AdjustSchema.eyeLCxAt, eyeLCx)
      ..setFloat(eb + AdjustSchema.eyeLCyAt, eyeLCy)
      ..setFloat(eb + AdjustSchema.eyeLHwAt, eyeLHw)
      ..setFloat(eb + AdjustSchema.eyeLHhAt, eyeLHh)
      ..setFloat(eb + AdjustSchema.eyeRCxAt, eyeRCx)
      ..setFloat(eb + AdjustSchema.eyeRCyAt, eyeRCy)
      ..setFloat(eb + AdjustSchema.eyeRHwAt, eyeRHw)
      ..setFloat(eb + AdjustSchema.eyeRHhAt, eyeRHh);

    return s
      ..setImageSampler(0, image)
      ..setImageSampler(1, curveLut)
      ..setImageSampler(2, cube?.image ?? _identityLut)
      ..setImageSampler(3, brush ?? _emptyBrush)
      // 修复画笔 / 液化 / 面部整形：没有内容时绑 1×1 全透明，着色器按 A
      // 通道门控，退化成恒等变换（偏移量再大也乘 0）。
      ..setImageSampler(4, heal ?? _emptyBrush)
      ..setImageSampler(5, warp ?? _emptyBrush)
      ..setImageSampler(6, faceWarp ?? _emptyBrush)
      // 掩码没有内容时也绑全透明占位：着色器按 uSegOn 门控，
      // 绑什么都一样，但 sampler 不绑会拿到未定义内容。
      ..setImageSampler(7, segMask ?? _emptyBrush)
      // 瑕疵图同理：没有检测结果就置 0 并绑占位图，着色器整段跳过。
      ..setFloat(AdjustSchema.blemishFloat, blemish == null ? 0 : 1)
      ..setImageSampler(8, blemish ?? _emptyBrush)
      // 牙齿掩码：没有就置 0，着色器退回「嘴部椭圆 + 颜色判据」。
      ..setFloat(AdjustSchema.toothFloat, tooth == null ? 0 : 1)
      ..setImageSampler(9, tooth ?? _emptyBrush)
      // 妆区图：没有就是「画不出眼睑/唇形」，妆容与祛妆整段跳过。
      ..setFloat(AdjustSchema.makeupFloat, makeup == null ? 0 : 1)
      ..setImageSampler(10, makeup ?? _emptyBrush)
      // 纹路图：没跑检测（或图上没纹）就置 0，九项祛纹跳过，
      // 而不是拿一张全 0 图白采样九次。
      ..setFloat(AdjustSchema.wrinkleFloat, wrinkle == null ? 0 : 1)
      ..setImageSampler(11, wrinkle ?? _emptyBrush);


  }

  static double _modeOf(Mask m) {
    if (m.isBrush) return 3;
    if (m.isLuminance) return 4;
    if (m.isColor) return 5;
    return m.isRadial ? 2 : 1;
  }
}
