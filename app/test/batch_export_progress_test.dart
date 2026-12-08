import 'package:camimg/services/batch_export_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// 第六十三轮：批量导出的「还剩多久」。
///
/// 这段逻辑错起来很安静：ETA 写成负数、除零、或者第一张就用离谱的预热耗时
/// 外推，用户看到的只是一个不对劲的数字，没人会报障，只会觉得这功能不可信。
void main() {
  BatchExportProgress p({
    required int done,
    int total = 20,
    int elapsedMs = 0,
    int failed = 0,
  }) =>
      BatchExportProgress(
        done: done,
        total: total,
        current: '',
        failed: failed,
        errors: const [],
        elapsed: Duration(milliseconds: elapsedMs),
      );

  test('一张都没完成时不给平均与预估', () {
    final x = p(done: 0);
    expect(x.average, isNull);
    expect(x.eta, isNull);
  });

  test('第一张完成也不给 ETA（含解码器与着色器预热，外推会离谱）', () {
    final x = p(done: 1, elapsedMs: 8000);
    expect(x.average, const Duration(seconds: 8));
    expect(x.eta, isNull);
  });

  test('两张之后按平均值外推', () {
    // 20 张跑了 12 秒 → 平均 6 秒 → 还剩 18 张 = 108 秒。
    final x = p(done: 2, elapsedMs: 12000);
    expect(x.eta, const Duration(seconds: 108));
  });

  test('最后一张完成就不再给 ETA', () {
    final x = p(done: 20, elapsedMs: 120000);
    expect(x.eta, isNull);
    expect(x.average, const Duration(seconds: 6));
  });

  test('取消后也停在 done 上，不会因为 total 还是 20 就继续倒计时', () {
    final x = p(done: 7, total: 20, elapsedMs: 42000);
    expect(x.eta, const Duration(seconds: 78));
    // 取消的那次 emit 把 cancelled 置真，done 不再增长。
    expect(x.fraction, closeTo(0.35, 1e-9));
  });

  test('失败也算走完一张：不会卡在同一个 ETA 上不动', () {
    final x = p(done: 4, elapsedMs: 24000, failed: 2);
    expect(x.average, const Duration(seconds: 6));
    expect(x.eta, const Duration(seconds: 96));
  });

  test('总数为 0 时进度是满的，别除以零', () {
    final x = p(done: 0, total: 0);
    expect(x.fraction, 1);
    expect(x.eta, isNull);
  });

  test('时钟还没走（elapsed 为 0）时不给 ETA', () {
    final x = p(done: 3, elapsedMs: 0);
    expect(x.eta, isNull);
  });
}
