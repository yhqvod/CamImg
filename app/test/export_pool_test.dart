import 'package:camimg/models/export_options.dart';
import 'package:camimg/models/photo.dart';
import 'package:camimg/services/batch_export_service.dart';
import 'package:camimg/services/export_pool.dart';
import 'package:flutter_test/flutter_test.dart';

/// 第六十四轮：批量导出的并发池。
///
/// 这段代码一旦错，错得很隐蔽：两路 worker 领到同一张 → 相册里出现两份、
/// 另一张静默消失；取消标志读错 → 用户按了「停止」还在继续导。
void main() {
  group('runPool', () {
    test('每张恰好跑一次，不重不漏', () async {
      final seen = <int>[];
      final stopped = await runPool(
        count: 7,
        parallelism: 3,
        work: (i) async {
          await Future<void>.delayed(Duration(milliseconds: 5 - i % 5));
          seen.add(i);
        },
      );
      expect(stopped, isFalse);
      expect(seen..sort(), [0, 1, 2, 3, 4, 5, 6]);
    });

    test('同时在飞的数量不超过 parallelism', () async {
      var running = 0;
      var peak = 0;
      await runPool(
        count: 12,
        parallelism: 2,
        work: (i) async {
          running++;
          if (running > peak) peak = running;
          await Future<void>.delayed(const Duration(milliseconds: 4));
          running--;
        },
      );
      expect(peak, 2);
    });

    test('parallelism 大于任务数时退化成任务数', () async {
      var running = 0;
      var peak = 0;
      await runPool(
        count: 2,
        parallelism: 8,
        work: (i) async {
          running++;
          if (running > peak) peak = running;
          await Future<void>.delayed(const Duration(milliseconds: 4));
          running--;
        },
      );
      expect(peak, 2);
    });

    test('叫停之后不再领新的，但已领的会跑完', () async {
      final started = <int>[];
      final finished = <int>[];
      var stop = false;
      final stopped = await runPool(
        count: 100,
        parallelism: 2,
        shouldStop: () => stop,
        work: (i) async {
          started.add(i);
          await Future<void>.delayed(const Duration(milliseconds: 5));
          finished.add(i);
          if (i == 0) stop = true; // 第一张跑完之后才有「停止」这个动作
        },
      );
      expect(stopped, isTrue);
      // 两路各领一张就收手，不会一路领到 100。
      expect(started.length, 2);
      // 领走的必须跑完——半张图写进相册比慢更糟。
      expect(finished.length, started.length);
    });

    test('任务异常不被池子吞掉', () async {
      await expectLater(
        runPool(
          count: 4,
          parallelism: 2,
          work: (i) async {
            if (i == 2) throw StateError('boom');
          },
        ),
        throwsStateError,
      );
    });

    test('0 个任务直接返回，不起 worker', () async {
      var calls = 0;
      final stopped = await runPool(
        count: 0,
        parallelism: 2,
        work: (_) async => calls++,
      );
      expect(stopped, isFalse);
      expect(calls, 0);
    });

    test('parallelism 传 0 也要能跑（当 1 处理）', () async {
      var calls = 0;
      await runPool(count: 3, parallelism: 0, work: (_) async => calls++);
      expect(calls, 3);
    });
  });

  group('defaultParallelism', () {
    List<Photo> photos(int n) => List.generate(
          n,
          (i) => Photo(
            path: '/x/p$i.jpg',
            type: PhotoType.jpeg,
            size: 1000,
            modified: DateTime(2026, 11, 15),
          ),
        );

    test('默认串行：2 路实测比串行慢 29%（模拟器 20 张 24MP + 相框）', () {
      // 串行 9 分 9 秒（27.5 秒/张）vs 2 路 11 分 48 秒（35.4 秒/张）。
      // 栅格线程只有一条，两个 worker 只是把任务排到同一条队上，还多占了
      // 一份内存。这条断言就是防止有人「凭直觉」把它改回 2。
      const o = ExportOptions();
      expect(BatchExportService.defaultParallelism(photos(20), o), 1);
      expect(BatchExportService.defaultParallelism(photos(2), o), 1);
      // 16 位 TIFF 本来更该串行（单张峰值 664MB），也一起守住。
      expect(
        BatchExportService.defaultParallelism(
            photos(20), const ExportOptions(format: 'tiff', tiffBits: 16)),
        1,
      );
    });
  });
}
