import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camimg/adjust/adjust_schema.dart';
import 'package:camimg/adjust/adjust_shader.dart';
import 'package:camimg/adjust/adjustments.dart';
import 'package:camimg/adjust/body_anchor.dart';
import 'package:camimg/adjust/curve.dart';
import 'package:camimg/adjust/face_anchor.dart';
import 'package:camimg/adjust/face_warp.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dart:io';

import 'face_fixture.dart';

Future<ui.Image> _image(int w, int h, int Function(int x, int y, int c) fn) {
  final px = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      for (var c = 0; c < 4; c++) {
        px[(y * w + x) * 4 + c] = fn(x, y, c).clamp(0, 255);
      }
    }
  }
  final done = Completer<ui.Image>();
  ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888, done.complete);
  return done.future;
}

double _ell(double x, double y, double cx, double cy, double rx, double ry) {
  final q = math.sqrt(
      math.pow((x - cx) / rx, 2).toDouble() + math.pow((y - cy) / ry, 2).toDouble());
  return (1.0 - q).clamp(0.0, 1.0);
}

List<double> _hsv(double h, double s, double v) {
  final i = (h * 6).floor() % 6;
  final f = h * 6 - (h * 6).floor();
  final p = v * (1 - s), q = v * (1 - f * s), t = v * (1 - (1 - f) * s);
  switch (i) {
    case 0:
      return [v, t, p];
    case 1:
      return [q, v, p];
    case 2:
      return [p, v, t];
    case 3:
      return [p, q, v];
    case 4:
      return [t, p, v];
    default:
      return [v, p, q];
  }
}

/// 一张「什么判据都能找到目标」的人像场景：
/// 上部天空（换天空）、中央人脸（有眼白/深眉/红唇/几条暗纹/痘与斑）、
/// 下方衣服、四周色相环（HSL 分色）。
///
/// 只放肤色的话，暗纹类、唇色类、天空类、HSL 绿蓝紫都会假阴性——
/// 那些判据在图上根本找不到目标，看起来就像「滑杆坏了」。
Future<ui.Image> skinImage(int w, int h) => _image(w, h, (x, y, c) {
      if (c >= 3) return 255;
      final u = (x + 0.5) / w, v = (y + 0.5) / h;
      final noise = ((x * 7 + y * 13) % 11) - 5;
      final checker = ((x ~/ 4 + y ~/ 4) % 2) * 16;

      // 天空：上部 22%，满足换天空那三道判据（b-r、红绿比、蓝下限）。
      if (v < 0.22) return ([116, 168, 234][c] + noise).round();

      // 衣服
      if (v > 0.80) return ([92, 96, 112][c] + noise).round();

      final inFace = _ell(u, v, 0.50, 0.45, 0.30, 0.33);
      if (inFace > 0.35) {
        final eye = math.max(_ell(u, v, 0.40, 0.392, 0.052, 0.022),
            _ell(u, v, 0.60, 0.392, 0.052, 0.022));
        final pupil = math.max(_ell(u, v, 0.40, 0.392, 0.020, 0.018),
            _ell(u, v, 0.60, 0.392, 0.020, 0.018));
        final brow = (v > 0.350 && v < 0.374 &&
                ((u - 0.40).abs() < 0.078 || (u - 0.60).abs() < 0.078))
            ? 1.0
            : 0.0;
        final lip = _ell(u, v, 0.50, 0.532, 0.050, 0.022);
        final tooth = _ell(u, v, 0.50, 0.533, 0.030, 0.010);
        // 暗纹：额头两条、川字、眼周、鼻背、颈
        var wr = 0.0;
        if ((v - 0.320).abs() < 0.012 && (u - 0.44).abs() < 0.085) wr = 1;
        if ((v - 0.303).abs() < 0.005 && (u - 0.50).abs() < 0.026) wr = 1;
        if ((v - 0.365).abs() < 0.012 && (u - 0.362).abs() < 0.048) wr = 1;
        if ((v - 0.441).abs() < 0.012 && (u - 0.50).abs() < 0.032) wr = 1;
        if ((v - 0.690).abs() < 0.007) wr = 1;
        // 痘 / 斑 / 亮斑（与 blemish 掩码同一位置）
        final pock = math.max(_ell(u, v, 0.42, 0.42, 0.026, 0.026),
            _ell(u, v, 0.58, 0.44, 0.026, 0.026));
        final shine = _ell(u, v, 0.50, 0.36, 0.022, 0.022);
        // 眼袋：眼下两条比周围暗的软带，黑眼圈判据要有目标。
        final bag = math.max(_ell(u, v, 0.40, 0.420, 0.062, 0.024),
            _ell(u, v, 0.60, 0.420, 0.062, 0.024));

        var val = [206, 170, 150][c].toDouble();
        val *= 1.0 - 0.30 * ((u - 0.50).abs() + (v - 0.45).abs());
        val *= 1.0 - 0.18 * wr;
        val *= 1.0 - 0.22 * pock;
        val *= 1.0 - 0.16 * bag;
        val += 34 * shine;
        if (pupil > 0.4) val = [46, 40, 38][c].toDouble();
        if (eye > 0.4) val = [232, 234, 236][c].toDouble();
        if (brow > 0.5) val = [72, 58, 50][c].toDouble();
        if (lip > 0.4) val = [196, 104, 106][c].toDouble();
        if (tooth > 0.4) val = [244, 244, 240][c].toDouble();
        // 红血丝：一条从 (0.44,0.472) 到 (0.56,0.488) 的红细线。
        final veinY = 0.472 + (u - 0.44) * 0.133;
        if ((v - veinY).abs() < 0.006 && u > 0.44 && u < 0.56) {
          val = [198, 118, 116][c].toDouble();
        }
        return (val + noise + checker).round();
      }

      // 四周：色相环，保证 HSL 每个分色区间都有像素。
      final ang = math.atan2(v - 0.50, u - 0.50);
      final hue = ((ang / (2 * math.pi)) + 1.0) % 1.0;
      return (_hsv(hue, 0.80, 0.62)[c] * 255 + checker + noise).round();
    });

Future<ui.Image> segImage(int w, int h) => _image(w, h, (x, y, c) {
      final u = (x + 0.5) / w, v = (y + 0.5) / h;
      final skin = _ell(u, v, 0.50, 0.45, 0.34, 0.40);
      final hair = math.max(_ell(u, v, 0.50, 0.10, 0.45, 0.22),
          1.0 - _ell(u, v, 0.50, 0.50, 0.50, 0.52));
      final cloth = _ell(u, v, 0.50, 0.95, 0.45, 0.22);
      final bg = (1.0 - math.max(skin, math.max(hair, cloth))).clamp(0.0, 1.0);
      final v4 = [skin, hair.clamp(0.0, 1.0), cloth, bg];
      return (v4[c] * 255).round();
    });

Future<ui.Image> blemishImage(int w, int h) => _image(w, h, (x, y, c) {
      final u = (x + 0.5) / w, v = (y + 0.5) / h;
      final spots = [
        (0.42, 0.42, 0.030, 0), // 痘（R）
        (0.58, 0.44, 0.030, 1), // 斑（G）
        (0.50, 0.36, 0.026, 2), // 亮斑（B）
      ];
      double val = 0;
      for (final (su, sv, sr, ch) in spots) {
        if (c != ch) continue;
        final d = math.sqrt(math.pow(u - su, 2) + math.pow(v - sv, 2));
        val = math.max(val, (1.0 - d / sr).clamp(0.0, 1.0));
      }
      if (c == 3) {
        // 线状两类共用一个通道的两个半区：血丝 0~0.49、胶带 0.51~1。
        final inWin = ((u - 0.44) / 0.03).clamp(0.0, 1.0) *
            ((0.56 - u) / 0.03).clamp(0.0, 1.0);
        final vein = (1.0 - ((v - 0.48) - (u - 0.50) * 0.5).abs() / 0.012)
            .clamp(0.0, 1.0) * inWin;
        final tape = (1.0 - ((v - 0.386) - (u - 0.60) * 0.10).abs() / 0.010)
            .clamp(0.0, 1.0) *
            ((u - 0.56) / 0.03).clamp(0.0, 1.0) *
            ((0.64 - u) / 0.03).clamp(0.0, 1.0);
        val = math.max(vein * 0.35, tape * 0.85);
      }
      return (val * 255).round();
    });

Future<ui.Image> toothImage(int w, int h) => _image(w, h, (x, y, c) {
      final u = (x + 0.5) / w, v = (y + 0.5) / h;
      if (c != 0) return 0;
      return (_ell(u, v, 0.50, 0.532, 0.055, 0.020) * 255).round();
    });

Future<ui.Image> makeupImage(int w, int h) => _image(w, h, (x, y, c) {
      final u = (x + 0.5) / w, v = (y + 0.5) / h;
      double val;
      switch (c) {
        case 0: // 眼区
          val = math.max(_ell(u, v, 0.40, 0.392, 0.055, 0.024),
              _ell(u, v, 0.60, 0.392, 0.055, 0.024));
        case 1: // 眼线（同区更窄）
          val = math.max(_ell(u, v, 0.40, 0.386, 0.050, 0.010),
              _ell(u, v, 0.60, 0.386, 0.050, 0.010));
        case 2: // 唇
          val = _ell(u, v, 0.50, 0.532, 0.048, 0.020);
        default: // 面颊
          val = math.max(_ell(u, v, 0.36, 0.470, 0.070, 0.045),
              _ell(u, v, 0.64, 0.470, 0.070, 0.045));
      }
      return (val * 255).round();
    });

Future<ui.Image> wrinkleImage(int w, int h) => _image(w, h, (x, y, c) {
      final u = (x + 0.5) / w, v = (y + 0.5) / h;
      double line(double y0, double halfW) =>
          (1.0 - ((v - y0).abs() / halfW)).clamp(0.0, 1.0);
      switch (c) {
        case 0: // 额/川字：中线一小段 + 两侧各一段（着色器按 |x|/fd 分）
          final mid = line(0.305, 0.005) *
              ((u - 0.488) / 0.024).clamp(0.0, 1.0) *
              ((0.512 - u) / 0.024).clamp(0.0, 1.0);
          final side = line(0.320, 0.005) *
              (math.max(((u - 0.395) / 0.045).clamp(0.0, 1.0) *
                        ((0.440 - u) / 0.045).clamp(0.0, 1.0),
                        ((u - 0.560) / 0.045).clamp(0.0, 1.0) *
                        ((0.605 - u) / 0.045).clamp(0.0, 1.0)));
          return (math.max(mid, side) * 255).round();
        case 1: // 眼周：左右各一段，必须两端都收口
          // 两侧窗口的斜坡必须比区间窄：都写 0.030 时平顶宽度
          // = 0.400-0.340-2*0.030 = 0，峰值退化成一条零宽尖峰，双线性
          // 采样后恒为 0（矩阵里表现为「眼周纹拉满零变化」）。
          final l = line(0.365, 0.006) *
              ((u - 0.340) / 0.020).clamp(0.0, 1.0) *
              ((0.400 - u) / 0.020).clamp(0.0, 1.0);
          final r2 = line(0.365, 0.006) *
              ((u - 0.600) / 0.020).clamp(0.0, 1.0) *
              ((0.660 - u) / 0.020).clamp(0.0, 1.0);
          return (math.max(l, r2) * 255).round();
        case 2: // 鼻背
          return (line(0.44, 0.008) * 255).round();
        default: // 颈/唇：唇上一段 + 颈线
          final lip = line(0.532, 0.006) *
              ((u - 0.47) / 0.03).clamp(0.0, 1.0) *
              ((0.53 - u) / 0.03).clamp(0.0, 1.0);
          return (math.max(lip, line(0.690, 0.008)) * 255).round();
      }
    });

class Deps {
  final ui.Image seg, blemish, tooth, makeup, wrinkle;
  const Deps(this.seg, this.blemish, this.tooth, this.makeup, this.wrinkle);
}

Future<Uint8List> renderWith(
  ui.Image img,
  ui.Image lut,
  Adjustments adj,
  Deps d,
) async {
  final f = syntheticFeatures();
  final warp = await FaceWarpRaster.build(
    features: f,
    aspect: img.width / img.height,
    read: adj.get,
  );
  final r = f.rect();
  final s = (await AdjustShader.load()).configure(
    img,
    lut,
    adj,
    faceWarp: warp,
    faceWarpRect: warp == null
        ? null
        : ui.Rect.fromLTRB(r.$1.dx, r.$1.dy, r.$2.dx, r.$2.dy),
    segMask: d.seg,
    blemish: d.blemish,
    tooth: d.tooth,
    makeup: d.makeup,
    wrinkle: d.wrinkle,
    face: const FaceAnchor(x: 0.50, y: 0.40, eye: 0.20),
    body: const BodyAnchor(
      coverage: 'full',
      cx: 0.50,
      topY: 0.28,
      chinY: 0.62,
      shoulderY: 0.70,
      waistY: 0.78,
      hipY: 0.84,
      crotchY: 0.88,
      kneeY: 0.94,
      bottomY: 1.0,
      headH: 0.34,
      headW: 0.24,
      shoulderHalf: 0.34,
      waistHalf: 0.26,
      hipHalf: 0.30,
      conf: 0.9,
    ),
    features: syntheticFeatures(),
  );
  final rec = ui.PictureRecorder();
  final canvas = ui.Canvas(rec);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, img.width.toDouble(), img.height.toDouble()),
    ui.Paint()..shader = s,
  );
  final pic = rec.endRecording();
  final out = await pic.toImage(img.width, img.height);
  final data = await out.toByteData(format: ui.ImageByteFormat.rawRgba);
  out.dispose();
  pic.dispose();
  warp?.dispose();
  return data!.buffer.asUint8List();
}

/// 参数 → 它依赖的父参数。
///
/// 这些项单独拉满**必然**零变化：着色器里那一行被父参数门控着，父参数是 0
/// 时整段都在 `if` 外面。真机上用户先拖的就是这些子滑杆，于是「数字在动、
/// 画面不动」，看起来像功能坏了（第 115 轮用户原话：「好多功能滑杆拉到底
/// 都没变化」）。
const Map<String, List<String>> parentOf = {
  // 颜色分级：色相要先把浓度拉起来，否则没有颜色可转
  'gradeHueH': ['gradeSatH'],
  'gradeHueS': ['gradeSatS'],
  'gradeHueM': ['gradeSatM'],
  'gradeBalance': ['gradeSatH', 'gradeSatS'],
  // 效果类：子参数只改「怎么磨 / 怎么虚 / 怎么加」，不改「要不要」
  'vignetteFeather': ['vignette'],
  'grainSize': ['grain'],
  'grainFrequency': ['grain'],
  'sharpenRadius': ['sharpen'],
  'sharpenDetail': ['sharpen'],
  'sharpenMasking': ['sharpen'],
  'colorNoiseDetail': ['colorNoise'],
  'colorNoiseSmooth': ['colorNoise'],
  'skinDetail': ['skinSmooth'],
  // 身形
  'legThigh': ['lengthenLeg'],
  'legShank': ['lengthenLeg'],
  // 背景
  'bgFocus': ['bgBlur'],
  'bgShadow': ['bgSwap'],
  'bgEdge': ['bgSwap'],
  // 妆容
  'browArch': ['browTint'],
  'browWeight': ['browTint'],
  'browTone': ['browTint'],
  'eyeShadowHue': ['eyeShadow'],
  'contactHue': ['contactLens'],
  'catchAngle': ['catchLight'],
  'lipHue': ['lipTint'],
  // 天空
  'skyTone': ['skyAmt'],
  'skyDepth': ['skyAmt'],
};

/// 矩阵的已知限制：G 通道那条测试线在 256×256 纹理上窄到采样不稳。
/// 同一张纹理的 R / B / A 通道各有守卫（抬头纹 / 脸颊纹 / 颈纹），
/// 「通道能不能通到着色器」这件事已经由它们证明了。
const Set<String> deviceLimited = {'crowFeet'};

int changedBytes(List<int> a, List<int> b) {
  var n = 0;
  for (var i = 0; i < a.length; i += 4) {
    var d = 0;
    for (var c = 0; c < 3; c++) {
      final t = (a[i + c] - b[i + c]).abs();
      if (t > d) d = t;
    }
    if (d > 2) n++;
  }
  return n;
}

void main() {
  testWidgets('依赖项在父参数开启时必须改像素', (tester) async {
    await tester.runAsync(() async {
      const w = 256, h = 340;
      final img = await skinImage(w, h);
      final lut = await CurveSet.linear.buildLut();
      final deps = Deps(
        await segImage(256, 256),
        await blemishImage(256, 256),
        await toothImage(256, 256),
        await makeupImage(256, 256),
        await wrinkleImage(256, 256),
      );
      for (final e in parentOf.entries) {
        if (deviceLimited.contains(e.key)) continue;
        final child = AdjustSchema.byKey[e.key]!;
        // 色相类滑杆跨度是 360：取「最大值」正好绕回起点，等于没转
        // （gradeHueH 的 def=0、max=360，两者是同一个红色）。这类取中点。
        final span = (child.max - child.min).abs();
        final v = span >= 300.0
            ? (child.min + child.max) / 2
            : ((child.max - child.def).abs() >= (child.min - child.def).abs()
                ? child.max
                : child.min);
        var parentOn = Adjustments.zero;
        for (final p in e.value) {
          parentOn = parentOn.withValue(p, 60);
        }
        final base = await renderWith(img, lut, parentOn, deps);
        final out =
            await renderWith(img, lut, parentOn.withValue(e.key, v), deps);
        final n = changedBytes(base, out);
        expect(n, greaterThan(0),
            reason: '${e.key}（${child.label}）在 ${e.value.join('+')}=60 时拉满仍零变化');
      }
    });
  }, timeout: const Timeout(Duration(minutes: 10)));

  test('联动表必须覆盖上面每一个依赖项', () {
    final src = File('lib/pages/edit_page.dart').readAsStringSync();
    final start = src.indexOf('_modifierMaster = {');
    final end = src.indexOf('};', start);
    expect(start, greaterThan(0), reason: '找不到 _modifierMaster');
    final block = src.substring(start, end);
    for (final k in parentOf.keys) {
      expect(block.contains("'$k'"), isTrue,
          reason: '$k 缺父参数联动：拖它的时候父参数还是 0，用户看到的就是「拉了没反应」');
    }
  });
}
