import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:camimg/frame/brand_marks.dart';
import 'package:camimg/frame/builtin_templates.dart';
import 'package:camimg/frame/frame_renderer.dart';
import 'package:camimg/raw/exif_reader.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 相框模板里的横线必须真的水平，竖线必须真的垂直。
///
/// 用户的原话是「明信片模板里面的横线怎么都歪来歪去的」。量出来是这样：
/// 同一张 1100×1900 的渲染图上，三条地址线在 x=620 处分别是 1705 / 1751 /
/// 1797，到 x=780 变成 1694 / 1745 / 1797 —— 第一条右端翘起 **22px**，
/// 第二条 13px，第三条才是平的。原因是三条线的 `toY` 各写了一个不同的值
/// （0.882 / 0.914 / 0.946），而 `fromY` 是齐的。
///
/// 同类错误在另外两套模板里也有：
/// - 影院存根的上齿孔 `toY: 1.045`（左端 1.030），齿孔斜着跨过照片下沿；
/// - 风景票的表格上下线各差 0.005，表格是平行四边形。
///
/// 所以守卫分两层：
/// 1. **静态层**（快，覆盖全部 34 条线）：解析模板源码里的四点坐标，任何
///    「已经接近水平/垂直、却又不完全水平/垂直」的线都算错。
/// 2. **渲染层**（慢，只验明信片）：真的渲染一张，逐列量线的中心 y，
///    断言同一条线在左右两侧高度一致。静态层看不懂 `rotation`、
///    也算不出照片坐标换算，只能靠这一层兜底。
void main() {
  group('模板线层：静态守卫', () {
    final src = File('lib/frame/builtin_templates.dart').readAsStringSync();

    /// 从一个 `FrameLineLayer(` 的开始位置取出括号内的整段。
    String blockAt(int start) {
      var depth = 0;
      for (var i = start; i < src.length; i++) {
        if (src[i] == '(') depth++;
        if (src[i] == ')') {
          depth--;
          if (depth == 0) return src.substring(start, i + 1);
        }
      }
      fail('括号没配平：${src.substring(start, start + 40)}');
    }

    /// 这条线属于哪套模板：往回找最近的 `id: 'xxx'`。
    String templateOf(int at) {
      final head = src.substring(0, at);
      final m = RegExp(r"id: '([a-z0-9_]+)'").allMatches(head).lastOrNull;
      return m?.group(1) ?? '?';
    }

    /// 源码行号，报错时能直接跳过去。
    int lineOf(int at) => '\n'.allMatches(src.substring(0, at)).length + 1;

    ({double fromX, double fromY, double toX, double toY}) points(
        String block, int at) {
      double read(String key, double fallback) {
        final m = RegExp('$key:\\s*(-?[0-9.]+)').firstMatch(block);
        return m == null ? fallback : double.parse(m.group(1)!);
      }

      // 缺省值与 `FrameLineLayer` 的构造默认值一致。
      return (
        fromX: read('fromX', 0.1),
        fromY: read('fromY', 0.9),
        toX: read('toX', 0.9),
        toY: read('toY', 0.9),
      );
    }

    test('没有「本该水平却斜一点」的横线', () {
      final bad = <String>[];
      for (final m in RegExp('FrameLineLayer\\(').allMatches(src)) {
        final block = blockAt(m.start);
        final p = points(block, m.start);
        final dx = (p.toX - p.fromX).abs();
        final dy = (p.toY - p.fromY).abs();
        // 只审「明显是横线」的：跨度够长。
        if (dx < 0.02) continue;
        // 斜率小于 3° 却不为 0 —— 手写坐标时的笔误，不是设计。
        // 真要做斜线（手写划线之类）至少要 3° 以上，那时斜率 > 0.05。
        if (dy > 0 && dy / dx < 0.05) {
          bad.add('${templateOf(m.start)} @${lineOf(m.start)}  '
              '(${p.fromX}, ${p.fromY}) → (${p.toX}, ${p.toY})  '
              'dy=${dy.toStringAsFixed(4)}');
        }
      }
      expect(bad, isEmpty,
          reason: '这些横线的两端不在同一高度（斜率 < 3°，肉眼就是「歪了一点」）：\n'
              '${bad.join('\n')}');
    });

    test('没有「本该垂直却斜一点」的竖线', () {
      final bad = <String>[];
      for (final m in RegExp('FrameLineLayer\\(').allMatches(src)) {
        final block = blockAt(m.start);
        final p = points(block, m.start);
        final dx = (p.toX - p.fromX).abs();
        final dy = (p.toY - p.fromY).abs();
        if (dy < 0.02) continue;
        if (dx > 0 && dx / dy < 0.05) {
          bad.add('${templateOf(m.start)} @${lineOf(m.start)}  '
              '(${p.fromX}, ${p.fromY}) → (${p.toX}, ${p.toY})  '
              'dx=${dx.toStringAsFixed(4)}');
        }
      }
      expect(bad, isEmpty, reason: bad.join('\n'));
    });

    test('明信片的三条地址线等距', () {
      final p = RegExp(r"id: 'postcard'").firstMatch(src);
      expect(p, isNotNull);
      final seg = src.substring(p!.start);
      final ys = <double>[];
      for (final m in RegExp('FrameLineLayer\\(').allMatches(seg)) {
        final block = blockAt(p.start + m.start);
        // 地址线：从左半（0.555）横跨到右半（0.952），且不是照片坐标。
        if (!block.contains('fromX: 0.555')) continue;
        final pt = points(block, 0);
        ys.add(pt.fromY);
      }
      expect(ys.length, 3, reason: '明信片应有且只有三条地址线');
      ys.sort();
      final gap1 = ys[1] - ys[0];
      final gap2 = ys[2] - ys[1];
      expect((gap1 - gap2).abs(), lessThan(0.001),
          reason: '行距一处 0.024 一处 ${gap2.toStringAsFixed(3)}，写起来像手抖');
    });
  });

  group('明信片：渲染后逐列量线', () {
    testWidgets('三条地址线在左右两侧同一高度', (tester) async {
      await tester.runAsync(() async {
        // 图要够大：线宽 0.0014×短边，600px 宽时只有 0.9px，抗锯齿后
        // 左右两侧量出来的中心能差 1px 以上，那是采样误差不是歪。
        final photo = await _solid(1200, 1800);
        final image = await FrameCompositor.compose(
          photo: photo,
          template: BuiltinFrames.postcard,
          vars: FrameVars.fromExif(
            const ExifData(
              make: 'SONY',
              model: 'ILCE-7M4',
              dateTimeOriginal: '2026:11:15 17:42:08',
            ),
            fileName: 'DSC05442.ARW',
            custom: '深圳',
          ),
        );
        final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
        expect(data, isNotNull);
        final bytes = data!.buffer.asUint8List(
            data.offsetInBytes, data.lengthInBytes);
        final w = image.width;
        final h = image.height;

        int argb(int x, int y) {
          final i = (y * w + x) * 4;
          return (bytes[i] << 24) |
              (bytes[i + 1] << 16) |
              (bytes[i + 2] << 8) |
              bytes[i + 3];
        }

        /// 纸上的浅褐线（#D2C9B6 压在纸 #FCF9F2 上）。
        ///
        /// 不能按精确色号判：线宽不足 2px 时全列被抗锯齿摊开，没有一个
        /// 像素是纯 #D2C9B6。这里按「比纸暗、比正文浅」这一档取——
        /// 正文 #8A8072 的 r 只有 138，邮票红块 185，都在带外。
        bool isInk(int x, int y) {
          final c = argb(x, y);
          final r = (c >> 16) & 0xFF, g = (c >> 8) & 0xFF, b = c & 0xFF;
          return r >= 205 && r <= 247 && g >= 195 && g <= 244 && b >= 175;
        }

        /// 某一列上所有线的中心 y（自下而上扫，跳过空段）。
        List<double> lineCentersAt(int x) {
          final out = <double>[];
          for (var y = (h * 0.70).round(); y < h; y++) {
            if (!isInk(x, y)) continue;
            var sum = y.toDouble();
            var n = 1;
            var yy = y + 1;
            while (yy < h && isInk(x, yy)) {
              sum += yy;
              n++;
              yy++;
            }
            out.add(sum / n);
            y = yy;
          }
          return out;
        }

        // 采样点必须落在地址线上：线从 0.555w 画到 0.952w，
        // 取 0.62 / 0.78 / 0.91 三处，都不碰股票的白框与左侧留言区。
        final xs = [(w * 0.62).round(), (w * 0.78).round(), (w * 0.91).round()];
        final cols = [for (final x in xs) lineCentersAt(x)];
        for (final c in cols) {
          expect(c.length, greaterThanOrEqualTo(3),
              reason: '某一列只量到 ${c.length} 条线，取景不对');
        }

        // 三条地址线：每列取最后三条（最靠下的三条），逐条比较高度。
        for (var k = 1; k <= 3; k++) {
          final ys = [for (final c in cols) c[c.length - k]];
          final spread = ys.reduce(math.max) - ys.reduce(math.min);
          expect(spread, lessThanOrEqualTo(1.0),
              reason: '第 $k 条地址线左右端差 ${spread.toStringAsFixed(1)}px：$ys');
        }

        // 竖分割线：上下两端超出地址线的余量要一样，否则一头长一头短。
        var vx = -1;
        for (var x = (w * 0.40).round(); x < (w * 0.60).round(); x++) {
          var n = 0;
          for (var y = (h * 0.70).round(); y < h; y++) {
            if (isInk(x, y)) n++;
          }
          if (n > (h * 0.05)) {
            vx = x;
            break;
          }
        }
        expect(vx, greaterThan(0), reason: '没找到竖分割线');
        /// 这一行是不是一条**横贯全宽**的横线（照片下沿那条细线）。
        /// 不排掉的话，它会冒充竖线的上端——第一版就是被它顶到 1891，
        /// 测出「上余 157、下余 69」这种假的不对称。
        bool rowIsFullWidthLine(int y) {
          var hit = 0, total = 0;
          for (var x = (w * 0.10).round(); x < (w * 0.90).round(); x += 4) {
            total++;
            if (isInk(x, y)) hit++;
          }
          return total > 0 && hit / total > 0.6;
        }

        var top = h, bottom = 0;
        for (var y = 0; y < h; y++) {
          if (!isInk(vx, y)) continue;
          if (rowIsFullWidthLine(y)) continue;
          if (y < top) top = y;
          if (y > bottom) bottom = y;
        }
        final middle = cols[1];
        final lineTop = middle[middle.length - 3];
        final lineBottom = middle.last;
        final above = lineTop - top;
        final below = bottom - lineBottom;
        expect((above - below).abs(), lessThanOrEqualTo(2.0),
            reason: '竖线上余 ${above.toStringAsFixed(0)}px、下余 '
                '${below.toStringAsFixed(0)}px，不对称');

        photo.dispose();
        image.dispose();
      });
    });
  });
}

Future<ui.Image> _solid(int w, int h) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawRect(
    Rect.fromLTWH(0, 0, w.toDouble(), h.toDouble()),
    Paint()..color = const Color(0xFF3E4A52),
  );
  final picture = recorder.endRecording();
  final image = await picture.toImage(w, h);
  picture.dispose();
  return image;
}
