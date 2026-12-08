import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:camimg/adjust/portrait_anchor.dart';
import 'package:camimg/adjust/seg_mask.dart';
import 'package:flutter_test/flutter_test.dart';

/// 分割掩码的**编码契约**测试。
///
/// 这一层的失败模式全是静默的：通道接反了，磨皮会去磨衣服；降采样取均值
/// 而不是众数，类别会算出 0.5 这种不存在的值；RLE 截断没判出来，
/// 背景虚化会糊住半张脸。三种都跑得通、都不报错。
void main() {
  group('降采样取众数', () {
    test('每个原像素映射到最近的输出格，类别不丢', () {
      // 8×8 的原图，左半 3（面部皮肤）右半 4（衣服）；
      // 降到 2×2 之后左半边应该全是 3、右半边全是 4。
      const w = 8;
      const h = 8;
      final src = Uint8List(w * h);
      for (var y = 0; y < h; y++) {
        for (var x = 0; x < w; x++) {
          src[y * w + x] = x < 4 ? 3 : 4;
        }
      }
      final grid = SegMask.reduce(src, w, h)!;
      expect(grid.length, SegMask.size * SegMask.size);
      final s = SegMask.size;
      expect(grid[0], 3, reason: '左上角该是面部皮肤');
      expect(grid[s - 1], 4, reason: '右上角该是衣服');
      expect(grid[(s - 1) * s], 3, reason: '左下角该是面部皮肤');
      expect(grid[s * s - 1], 4, reason: '右下角该是衣服');
    });

    test('众数：少数派不会把整格拉成非法值', () {
      // 源图边长取输出格数的 2 倍，每格正好 2×2。左上角那格放 1 个背景
      // + 3 个头发 → 整格必须是 1（头发）；取均值会得到 0.75，那个值不
      // 对应任何一类，打包后 R 通道会变成「五分之四的皮肤」。
      //
      // 写 `SegMask.size * 2` 而不是写死 384：格数改过两次（96→192→256），
      // 写死的乘法会在下一次改动时悄悄变成「每格 1×1」，于是这条测试
      // 测的不再是众数，而是原样拷贝——一样绿，但什么也没保住。
      final s = SegMask.size;
      final w = s * 2;
      final h = s * 2;
      final src = Uint8List(w * h)..fillRange(0, w * h, 1);
      src[0] = 0;
      final grid = SegMask.reduce(src, w, h)!;
      expect(grid[0], 1);
      for (final v in grid) {
        expect(v, 1, reason: '整张图都是头发');
      }
    });

    test('数据缺失或尺寸不对时返回 null，不抛异常', () {
      expect(SegMask.reduce(null, 8, 8), isNull);
      expect(SegMask.reduce(Uint8List(4), 8, 8), isNull);
      expect(SegMask.reduce(Uint8List(0), 0, 0), isNull);
    });
  });

  group('四通道打包', () {
    test('类别码落到正确的通道，皮肤分脸与身体两档', () {
      final grid = Uint8List.fromList([0, 1, 2, 3, 4, 5]);
      final rgba = SegMask.pack(grid);
      expect(rgba.length, 6 * 4);

      // 0 背景 → A
      expect(rgba.sublist(0, 4), [0, 0, 0, 255]);
      // 1 头发 → G
      expect(rgba.sublist(4, 8), [0, 255, 0, 0]);
      // 2 身体皮肤 → R = 200（比脸暗一档）
      expect(rgba.sublist(8, 12), [200, 0, 0, 0]);
      // 3 面部皮肤 → R = 255
      expect(rgba.sublist(12, 16), [255, 0, 0, 0]);
      // 4 衣服 → B
      expect(rgba.sublist(16, 20), [0, 0, 255, 0]);
      // 5 其他（配饰 / 牙齿）→ 全 0，谁也不碰
      expect(rgba.sublist(20, 24), [0, 0, 0, 0]);
    });

    test('背景与头发不会同时命中（通道互不串门）', () {
      // 这条守的是「磨皮去磨衣服」那一类错：
      // 任意一格最多只有一个通道非零，除了皮肤内部的两档。
      final grid = Uint8List.fromList([0, 1, 2, 3, 4, 5]);
      final rgba = SegMask.pack(grid);
      for (var i = 0; i < grid.length; i++) {
        final o = i * 4;
        final hits = [
          rgba[o] > 0,
          rgba[o + 1] > 0,
          rgba[o + 2] > 0,
          rgba[o + 3] > 0,
        ].where((x) => x).length;
        expect(hits, lessThanOrEqualTo(1), reason: '第 $i 格命中多个通道');
      }
    });
  });

  group('贴图上采样', () {
    /// 造一条 45° 的斜边界：左上背景(0)、右下头发(1)。
    ///
    /// 45° 的好处是理想等值线在输出纹理上正好是 `x_out = y_out`，于是
    /// 「边界偏了几个纹素」能算成一个标量，不用跟复杂曲线比对。
    Uint8List diagonal([int? side]) {
      final s = side ?? SegMask.size;
      final g = Uint8List(s * s);
      for (var y = 0; y < s; y++) {
        for (var x = 0; x < s; x++) {
          g[y * s + x] = x >= y ? 1 : 0;
        }
      }
      return g;
    }

    /// 逐行找 G 通道过半处（亚像素插值），返回它与理想 45° 线的偏差，
    /// 单位是输出纹理的纹素。
    ///
    /// 为什么用「位置误差」而不是「每行是否推进」：格数从 96 改到 192
    /// 之后，一格在 384 纹理上只占 2 个纹素，45° 线天然每两行才跨一个
    /// 纹素，于是推进率稳定在 0.5——那是几何正确，不是台阶。拿推进率
    /// 当判据会把正确实现判成最近邻（改格数时实测从 0.75 掉到 0.50）。
    ({double max, double mean}) edgeError(Uint8List tex) {
      const t = SegMask.texSize;
      var maxErr = 0.0;
      var sum = 0.0;
      var n = 0;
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
        sum += err;
        n++;
      }
      return (max: maxErr, mean: sum / n);
    }

    test('等值线落在正确位置', () {
      final tex = SegMask.packTexture(diagonal());
      const t = SegMask.texSize;
      expect(tex.length, t * t * 4);

      // 实测（texSize=512、192 格）：max 1.2 / mean 0.82 纹素；96 格在
      // 同一把尺子上是 max 6.4 / mean 3.3。512 纹理铺到 1080 宽画面上一
      // 纹素 2.11 屏幕像素，即 192 格边界偏 1.7 像素、96 格偏 13.5——后者
      // 就是换背景时剪影上那圈台阶，也是这次把格数翻倍的唯一理由。
      //
      // 阈值留两成余量：96 格在两把尺子上都远超（mean 3.3 对 1.0、
      // max 6.4 对 1.6），不会因为插值实现的微小改动而误绿。
      final e = edgeError(tex);
      expect(e.max, lessThan(1.6),
          reason: '边界最大偏 ${e.max.toStringAsFixed(2)} 纹素');
      expect(e.mean, lessThan(1.0),
          reason: '边界平均偏 ${e.mean.toStringAsFixed(2)} 纹素');
    });

    test('软边宽度落在 4–8 屏幕像素（不随格数漂移）', () {
      // 这条守的是一个差点漏掉的坑：格数从 96 翻到 192 时，一格的物理
      // 尺寸减半，而原先写死的 0.25–0.75 收紧是为「一格 4 纹素」设计的
      // 补丁。照搬过去会把软边从 7 像素压到 2.8——边界位置更准了，观感
      // 却从「柔和过渡」变成「剪纸」。
      //
      // 判据用**屏幕像素**而不是纹素：纹素数会随 texSize 变（把目标
      // 写成「1.8 个纹素」，texSize 从 384 提到 768 时软边会从 8.4px
      // 掉到 2.1px），屏幕像素不会。
      final tex = SegMask.packTexture(diagonal());
      const t = SegMask.texSize;
      var sum = 0.0;
      var n = 0;
      for (var y = 0; y < t; y++) {
        var lo = -1, hi = -1;
        for (var x = 0; x < t; x++) {
          final v = tex[(y * t + x) * 4 + 1];
          if (lo < 0 && v > 12) lo = x;
          if (v > 242) {
            hi = x;
            break;
          }
        }
        if (lo >= 0 && hi >= 0) {
          sum += (hi - lo).toDouble();
          n++;
        }
      }
      final px = sum / n * 1080 / t;
      expect(px, greaterThan(4.0),
          reason: '软边只有 ${px.toStringAsFixed(1)} 像素，换背景会像剪纸');
      expect(px, lessThan(8.5),
          reason: '软边宽到 ${px.toStringAsFixed(1)} 像素，边缘会毛');
    });

    test('格数翻倍把误差压到不足一半（尺子本身有效）', () {
      // 守的是「SegMask.size 这个旋钮真的在起作用」：若有人把它改回 96，
      // 或者把插值换成最近邻，这个比值都会立刻跑掉。
      final e96 = edgeError(SegMask.packTextureAt(diagonal(96), 96));
      final e192 = edgeError(SegMask.packTextureAt(diagonal(192), 192));
      expect(e192.max / e96.max, lessThan(0.5),
          reason: '96 格 ${e96.max.toStringAsFixed(2)} 纹素 → '
              '192 格 ${e192.max.toStringAsFixed(2)} 纹素，没收到一半');
    });

    test('区域内部不被插值稀释', () {
      final s = SegMask.size;
      final g = Uint8List(s * s)..fillRange(0, s * s, 3);
      final tex = SegMask.packTexture(g);
      final t = SegMask.texSize;
      final o = ((t ~/ 2) * t + t ~/ 2) * 4;
      expect(tex[o], 255, reason: '中心的面部皮肤被削成了半透明');
      expect(tex[o + 1], 0);
      expect(tex[o + 3], 0);
    });

    test('第 5 类「其他」在贴图上仍然全 0', () {
      final s = SegMask.size;
      final g = Uint8List(s * s)..fillRange(0, s * s, 5);
      final tex = SegMask.packTexture(g);
      for (var i = 0; i < tex.length; i++) {
        expect(tex[i], 0, reason: '第 $i 字节非零：牙齿/配饰被当成某个区域了');
      }
    });
  });

  group('RLE 存取', () {
    /// 造一张「大片同值 + 一条边界」的图，接近真实分割的形状。
    Uint8List sample() {
      final g = Uint8List(SegMask.size * SegMask.size);
      final s = SegMask.size;
      for (var y = 0; y < s; y++) {
        for (var x = 0; x < s; x++) {
          g[y * s + x] = y < s ~/ 3 ? 0 : (y < s * 2 ~/ 3 ? 3 : 4);
        }
      }
      return g;
    }

    test('往返后逐格一致', () {
      final g = sample();
      final back = SegMask.decode(SegMask.encode(g));
      expect(back, isNotNull);
      expect(back!.length, g.length);
      for (var i = 0; i < g.length; i++) {
        expect(back[i], g[i], reason: '第 $i 格不一致');
      }
    });

    test('大片同值压得很小（进得了 sidecar）', () {
      final g = sample();
      final text = SegMask.encode(g);
      // 三段纯色 + 两条边界，几百字节足够；超过 2 KB 就说明 RLE 没起作用。
      expect(text.length, lessThan(2048));
    });

    test('空、截断、非法值都返回 null', () {
      expect(SegMask.decode(null), isNull);
      expect(SegMask.decode(''), isNull);
      expect(SegMask.decode('不是base64'), isNull);
      // 只写了前 10 格就断了：留空的部分会被当成背景，那会让背景虚化
      // 糊住半张脸，所以必须判坏。
      final full = SegMask.encode(sample());
      expect(SegMask.decode(full.substring(0, 8)), isNull);
    });

    test('类别码越界也算坏数据', () {
      // 手工构造 [256, 9]：9 超出 0..5 的类别范围。
      final bad = SegMask.encode(Uint8List.fromList([9, 9]));
      // encode 本身不管合法性，decode 必须拒绝。
      expect(SegMask.decode(bad), isNull);
    });

    /// 手工拼一段**老格式**（无 2 字节边长头）的 RLE，模拟升级前的 sidecar。
    String legacyRle(Uint8List grid) {
      final out = BytesBuilder(copy: false);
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

    test('老 sidecar（96 格、无边长头）能读成 256 格', () {
      // 升级前存下的掩码没有那 2 字节头。不兼容的话，用户所有旧照片的
      // 换背景 / 磨皮 / 证件照会一起静默失效——不报错，只是效果没了。
      final s = SegMask.legacySize;
      final old = Uint8List(s * s);
      for (var y = 0; y < s; y++) {
        for (var x = 0; x < s; x++) {
          old[y * s + x] = x < s ~/ 2 ? 3 : 0;
        }
      }
      final grid = SegMask.decode(legacyRle(old));
      expect(grid, isNotNull, reason: '老格式没被认出来，旧照片的区域效果会全灭');
      expect(grid!.length, SegMask.size * SegMask.size);

      final n = SegMask.size;
      expect(grid[0], 3);
      expect(grid[n - 1], 0);
      expect(grid[(n - 1) * n], 3);
      expect(grid[n * n - 1], 0);

      // 上采样必须是最近邻：左半每一格都得原样是 3。插值会造出 0 与 3
      // 之间的数，那个值不对应任何真实类别。
      for (var y = 0; y < n; y++) {
        for (var x = 0; x < n ~/ 2; x++) {
          expect(grid[y * n + x], 3, reason: '($x,$y) 升采样后不是原类别');
        }
      }
    });

    test('带边长头的新数据被截断必须判坏', () {
      // 老格式靠「总格数是完全平方」推断边长，一段截断数据碰巧凑成另一个
      // 完全平方时会被当成合法掩码——背景虚化糊的位置全错，还不报错。
      // 新格式的边长头把这个洞堵死：格数必须与头里写的边长严丝合缝。
      final full = SegMask.encode(sample());
      final raw = base64Url.decode(full);
      expect(raw[0], 0, reason: '首字节该是格式标记');
      final cut =
          base64Url.encode(raw.sublist(0, raw.length - raw.length ~/ 3));
      expect(SegMask.decode(cut), isNull);
    });

    test('新格式的头不会把老版本 App 骗过去', () {
      // 反向兼容也重要：装了旧版的手机打开新文档时，宁可「没有掩码」
      // 也不能「按错位的掩码糊」。老 App 的第一个字节被当成 run 长度，
      // 而我们是 0，它那边 `n <= 0` 直接判坏 —— 正是想要的降级。
      final raw = base64Url.decode(SegMask.encode(sample()));
      expect(raw[0], 0, reason: 'RLE 的 run 长度恒 > 0，0 才不会与老数据混淆');
      expect(raw[1], SegMask.size ~/ 32);
    });
  });

  group('与人像锚点对接', () {
    test('没有分割结果时 segReduced / segPack 都是 null', () {
      const anchor = PortraitAnchor(
        facePoints: [],
        faceZ: [],
        faceBox: Rect.zero,
      );
      expect(anchor.segReduced(), isNull);
      expect(anchor.segPack(), isNull);
    });
  });
}
