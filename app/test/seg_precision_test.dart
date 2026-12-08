import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:camimg/adjust/portrait_anchor.dart';
import 'package:camimg/adjust/seg_mask.dart';
import 'package:flutter_test/flutter_test.dart';

/// 第二步「分割精度」的契约。
///
/// 两步都是真金白银的信息增益，不是调系数：
///
/// 1. 存储格数 192 → **256**（模型原生输出），众数降采样不再吃掉细结构；
/// 2. 分割单独吃一张长边 1280 的图（人脸/身体点仍用 640），
///    模型仍然是 256 输出，但下采样前的边界细节多一倍。
///
/// 这一层出错全是静默的：只改 [SegMask.size] 不改桥，高分辨率图送不到
/// 原生；只改桥不改存储，发丝在落盘那一步又被众数抹掉。所以既测数据，
/// 也用源码守卫钉住整条链路。
void main() {
  group('原生判断一格不丢', () {
    test('存储边长就是模型输出的 256', () {
      expect(SegMask.size, 256,
          reason: '降到 192 会把一格宽的发丝、下颌拐角众数掉');
    });

    test('一格宽的斜线：256 格逐条保住，192 格会断', () {
      const n = 256;
      final src = Uint8List(n * n);
      for (var y = 0; y < n; y++) {
        src[y * n + y] = 1; // 1 像素宽斜线（头发）
      }

      final kept = <int>[];
      for (final side in [256, 192]) {
        final grid = SegMask.reduceTo(src, n, n, side)!;
        var n1 = 0;
        for (var i = 0; i < grid.length; i++) {
          if (grid[i] == 1) n1++;
        }
        kept.add(n1);
      }
      // 实测 256 格保留 256 个判断；192 格众数后只剩百来个。
      expect(kept[0], n, reason: '256 格不该再丢任何一像素判断');
      expect(kept[1] / kept[0], lessThan(0.8),
          reason: '192 格 ${kept[1]} / 256 格 ${kept[0]}：尺子没量出差别');
    });

    test('256×256 原生掩码进锚点后逐格一致', () {
      final n = SegMask.size;
      final raw = Uint8List(n * n)..fillRange(0, n * n, 3);
      raw[0] = 0;
      raw[n * n - 1] = 1;
      final anchor = PortraitAnchor(
        facePoints: const [],
        faceZ: const [],
        faceBox: Rect.zero,
        seg: raw,
        segW: n,
        segH: n,
      );
      final grid = anchor.segReduced()!;
      expect(grid.length, n * n);
      for (var i = 0; i < grid.length; i++) {
        expect(grid[i], raw[i], reason: '第 $i 格被降采样改写了');
      }
    });

    test('上一版的 192 格 sidecar 升到 256 格而不是被判坏', () {
      final old = Uint8List(192 * 192)..fillRange(0, 192 * 192, 3);
      for (var y = 0; y < 192; y++) {
        for (var x = 0; x < 96; x++) {
          old[y * 192 + x] = 0;
        }
      }
      final back = SegMask.decode(SegMask.encode(old));
      expect(back, isNotNull, reason: '旧 sidecar 读不出来会让区域效果全灭');
      expect(back!.length, SegMask.size * SegMask.size);
      expect(back[0], 0);
      expect(back[SegMask.size - 1], 3);
    });
  });

  group('贴图边界确实更准', () {
    /// 与 seg_mask_test 同款尺子：45° 斜边过半处的最大误差（纹素）。
    double edgeError(Uint8List tex) {
      const t = SegMask.texSize;
      var maxErr = 0.0;
      for (var y = 0; y < t; y++) {
        var x = 0;
        while (x < t && tex[(y * t + x) * 4 + 1] < 128) {
          x++;
        }
        if (x >= t) continue;
        final a = x == 0 ? 0 : tex[(y * t + x - 1) * 4 + 1];
        final b = tex[(y * t + x) * 4 + 1];
        final frac = b == a ? 0.0 : (128 - a) / (b - a);
        final err = (x - 1 + frac + 0.5 - y).abs();
        if (err > maxErr) maxErr = err;
      }
      return maxErr;
    }

    Uint8List diagonal(int s) {
      final g = Uint8List(s * s);
      for (var y = 0; y < s; y++) {
        for (var x = 0; x < s; x++) {
          g[y * s + x] = x >= y ? 1 : 0;
        }
      }
      return g;
    }

    test('256 格的等值线误差明显小于 192 格', () {
      final e192 = edgeError(SegMask.packTextureAt(diagonal(192), 192));
      final e256 = edgeError(SegMask.packTextureAt(diagonal(256), 256));
      expect(e256 / e192, lessThan(0.8),
          reason: '192 格 ${e192.toStringAsFixed(2)} → '
              '256 格 ${e256.toStringAsFixed(2)}，边界没变准');
    });
  });

  group('高分辨率分割输入链路', () {
    final bridge = File('lib/services/media_bridge.dart').readAsStringSync();
    final edit = File('lib/pages/edit_page.dart').readAsStringSync();
    final id = File('lib/pages/id_photo_page.dart').readAsStringSync();
    final native = File(
      'android/app/src/main/kotlin/com/camimg/camimg/perception/'
      'PortraitPerception.kt',
    ).readAsStringSync();

    String codeOnly(String s) => s
        .split('\n')
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');

    test('桥把第二张图单独送过去，老调用仍可不带', () {
      final b = codeOnly(bridge);
      expect(b, contains('Uint8List? segRgba'), reason: '桥没有可选的高分辨率参数');
      expect(b, contains("'segRgba':? segRgba"),
          reason: '参数没写进通道调用');
    });

    test('编辑页与证件照都准备了 1280 长边的分割图', () {
      for (final src in [codeOnly(edit), codeOnly(id)]) {
        expect(src, contains('const segLong = 1280.0'),
            reason: '调用方没有准备高分辨率图');
        expect(src, contains('segRgba: segRgba'), reason: '高分辨率图没传下去');
      }
    });

    test('原生只把高分辨率图喂分割，不喂人脸与身体', () {
      final k = codeOnly(native);
      expect(k, contains('seg().segment(segImage)'),
          reason: '分割还在用 640 那张图');
      expect(k, contains('Bitmap.createBitmap(segW, segH'),
          reason: '没有按传来的尺寸重建位图');
      expect(k, contains('ByteBuffer.wrap(segRgba)'),
          reason: '高分辨率字节没有拷进位图');
      expect(k, contains('face().detect(image)'), reason: '人脸点被换图了');
      expect(k, contains('pose().detect(image)'), reason: '身体点被换图了');
    });
  });
}
