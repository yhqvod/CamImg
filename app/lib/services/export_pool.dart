/// 固定并发的任务池。
///
/// 为什么不用「分块 + Future.wait」：那会把一批切死，块尾常常只剩一个任务在
/// 跑，二十张里能空出四五个尾巴。这里改成「谁闲谁领下一个」，并发数恒定，
/// 只在最后几张自然收敛。
///
/// 为什么不用 `Isolate.run` 包住整段导出：导出的重活在引擎侧（图片解码、
/// `Picture.toImage` 的栅格化、PNG 编码）与原生侧（JPEG 重压缩）。Dart 侧
/// 挪到别的 isolate 只会把 `ui.Image` 挡在 isolate 边界外，一分钱省不下来。
/// 真正能重叠的是「A 在等原生压缩时，B 先把下一张渲出来」。
library;

/// 并发跑 [count] 个任务，最多 [parallelism] 个同时在飞。
///
/// 返回 **true 表示被 [shouldStop] 提前叫停**（已经领走的任务仍会跑完——
/// 渲染与写盘都没有中途放弃的接口，硬断会留下半个文件）。
///
/// [work] 自己负责吞异常：池子不替调用方决定「一张失败要不要中止整批」，
/// 批量导出的语义是「跳过这张，接着导下一张」。
Future<bool> runPool({
  required int count,
  required int parallelism,
  required Future<void> Function(int index) work,
  bool Function()? shouldStop,
}) async {
  if (count <= 0) return false;
  final workers = parallelism < 1 ? 1 : (parallelism > count ? count : parallelism);

  var next = 0;
  var stopped = false;

  Future<void> worker() async {
    while (true) {
      if (stopped) return;
      if (shouldStop != null && shouldStop()) {
        stopped = true;
        return;
      }
      // 领取与自增必须在同一个同步块里：中间插一个 await，两个 worker
      // 就会领到同一张，后果是同一张导出两遍、另一张被跳过。
      final i = next++;
      if (i >= count) return;
      await work(i);
    }
  }

  await Future.wait(List.generate(workers, (_) => worker()));
  return stopped;
}
