import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camimg/adjust/tooth_field.dart';
import 'package:flutter_test/flutter_test.dart';

import 'face_fixture.dart';

/// 牙齿掩码的验收。
///
/// 这里只能证明「判据挑中的是牙」，证明不了「美白之后的观感对不对」——
/// 后者要真机并排看。但下面这几条只要有一条红了，观感一定错：牙龈被算成
/// 牙（笑开时一片糊白）、唇红被算进去（嘴上糊一层白）、闭嘴照片还硬涂
/// （拖滑杆画面凭空变亮）。
///
/// # 素材为什么把嘴画得那么大
///
/// `innerLipScale: 4` 让内唇占 0.08 画面高。真人张嘴笑大概只有 0.02–0.05。
/// 不是偷懒——分析分辨率固定 256，0.02 在 320 高的分析图上只有 6 个像素，
/// 开运算会整块吃掉，测出来的失败原因是「素材太小」而不是「判据错了」，
/// 那种红是最难查的一类。判据本身与嘴的绝对大小无关（全部是相对亮度 +
/// 彩度），放大素材不会让判据变宽松。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const w = 400, h = 500;
  // 内唇四点（innerLipScale: 4）：上 0.495、下 0.575、左右 0.36 / 0.64。
  const toothBand = 0.525; // 牙带的下沿
  const gumBand = 0.545; // 牙龈的上沿

  const quad = [
    Offset(0.500, 0.495),
    Offset(0.640, 0.535),
    Offset(0.500, 0.575),
    Offset(0.360, 0.535),
  ];

  /// 合成一张「张嘴笑」的嘴：唇红包着内唇；内唇上段是牙、中段是暗缝、
  /// 下段是牙龈。
  ///
  /// 为什么非要分三段：真实开口笑里牙只占上沿，下面还有牙龈与舌。判据
  /// 如果只按「多边形内亮就白」，牙龈会一起被提亮——那是这类效果最
  /// 常见的翻车方式，而单测若只画一片白牙就永远测不出来。
  Future<ui.Image> mouthImage({bool teeth = true, bool gum = true}) {
    return _makeImage(w, h, (x, y) {
      final u = (x + 0.5) / w, v = (y + 0.5) / h;
      if (!_inQuad(quad, u, v)) {
        // 唇红：比肤色暗、明显偏红。
        if (u > 0.355 && u < 0.645 && v > 0.480 && v < 0.590) {
          return const _Rgb(176, 92, 98);
        }
        return const _Rgb(224, 192, 176);
      }
      if (v < toothBand) {
        return teeth ? const _Rgb(234, 230, 222) : const _Rgb(52, 40, 44);
      }
      if (v > gumBand) {
        return gum ? const _Rgb(140, 66, 72) : const _Rgb(52, 40, 44);
      }
      return const _Rgb(64, 50, 52);
    });
  }

  /// 读掩码纹理在某个归一化 uv 上的权重。
  Future<double> weightAt(ui.Image tex, double u, double v) async {
    final bytes = await tex.toByteData(format: ui.ImageByteFormat.rawRgba);
    final px = bytes!.buffer.asUint8List();
    final x = (u * tex.width).floor().clamp(0, tex.width - 1);
    final y = (v * tex.height).floor().clamp(0, tex.height - 1);
    return px[(y * tex.width + x) * 4] / 255.0;
  }

  test('牙面被选中，牙龈与唇红不被选中', () async {
    final img = await mouthImage();
    final field =
        await ToothField.detect(image: img, face: syntheticFeatures(innerLipScale: 4));
    expect(field, isNotNull, reason: '张嘴露牙的正脸图必须检出掩码');

    // 牙：牙带中心。
    expect(await weightAt(field!.texture, 0.50, 0.510), greaterThan(0.55),
        reason: '牙面必须拿到接近满权重，否则「牙齿」拖满也不白');
    // 牙龈：内唇下段。它是这组里唯一「在嘴里面、但不是牙」的东西。
    expect(await weightAt(field.texture, 0.50, 0.560), lessThan(0.30),
        reason: '牙龈不能算牙——算进去就是笑开时一片糊白');
    // 唇红：多边形之外。
    expect(await weightAt(field.texture, 0.50, 0.487), lessThan(0.10),
        reason: '唇红必须为 0，这是内唇多边形存在的唯一理由');
    // 尺寸与画面同比例：着色器直接拿画面 uv 采样。
    expect(field.texture.width / field.texture.height, closeTo(w / h, 0.02));
    expect(field.coverage, greaterThan(0.05));
  });

  test('闭嘴照片返回 null（不硬涂）', () async {
    // 内唇里全是口腔暗部，没有牙可见。
    final img = await mouthImage(teeth: false, gum: false);
    final field =
        await ToothField.detect(image: img, face: syntheticFeatures(innerLipScale: 4));
    expect(field, isNull,
        reason: '没有牙就不该产出掩码，否则「牙齿」会把舌头和口腔提亮');
  });

  test('缺内唇四点时返回 null（退回椭圆判据）', () async {
    final img = await mouthImage();
    // 旧文档 / 外部构造的 FaceFeatures 没有这四个点，是 Offset.zero。
    final field = await ToothField.detect(
        image: img, face: syntheticFeatures(innerLip: false));
    expect(field, isNull, reason: '四点全零时不能把多边形画到画面左上角');
  });

  test('侧脸到内唇只剩一条缝时也返回 null', () async {
    final img = await mouthImage();
    final field = await ToothField.detect(
        image: img, face: syntheticFeatures(innerLipScale: 0.02));
    expect(field, isNull, reason: '退化的多边形算出来是一条沿唇线的白线');
  });
}

class _Rgb {
  final int r, g, b;
  const _Rgb(this.r, this.g, this.b);
}

bool _inQuad(List<Offset> poly, double x, double y) {
  var pos = false, neg = false;
  for (var i = 0; i < poly.length; i++) {
    final a = poly[i];
    final b = poly[(i + 1) % poly.length];
    final cross = (b.dx - a.dx) * (y - a.dy) - (b.dy - a.dy) * (x - a.dx);
    if (cross > 0) pos = true;
    if (cross < 0) neg = true;
    if (pos && neg) return false;
  }
  return true;
}

Future<ui.Image> _makeImage(int w, int h, _Rgb Function(int x, int y) paint) {
  final px = Uint8List(w * h * 4);
  for (var y = 0; y < h; y++) {
    for (var x = 0; x < w; x++) {
      final c = paint(x, y);
      final i = (y * w + x) * 4;
      px[i] = c.r;
      px[i + 1] = c.g;
      px[i + 2] = c.b;
      px[i + 3] = 255;
    }
  }
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(px, w, h, ui.PixelFormat.rgba8888, completer.complete);
  return completer.future;
}
