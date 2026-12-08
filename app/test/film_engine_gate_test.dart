import 'dart:io';

import 'package:camimg/film/spektra_engine.dart';
import 'package:flutter_test/flutter_test.dart';

/// 真机上「胶片显影」一点就报错的守卫。
///
/// 症状（PLK110 / Adreno 840 / Vulkan 1.4，2026-11）：页面中央一行红字
/// `spk_engine_create 返回空指针 … Vulkan math probe: fma is not fused on a
/// GPU device`，胶片功能整块不可用。
///
/// 根因不在打包也不在资源：引擎启动时跑一个着色器探针核对 `fma()` 是否
/// 真的融合。Adreno（和 lavapipe 一样）把 `precise` 的 fma 收成 mul+add，
/// 残差全零；而原来的判据只允许 **CPU 设备**走「不融合 + Dekker 乘积」
/// 这条路，移动 GPU 直接被拒。放宽之后仍要守住两件事：部分 lane 融合
/// 继续拒绝，失败原因必须带出来（否则用户和日志都只看到「空指针」）。
void main() {
  final engineSource =
      File('../refs/spektra/main/engine/src/gpu/vulkan_gpu.cpp');
  final dartSource = File('lib/film/spektra_engine.dart');

  String mathProbe() {
    final src = engineSource.readAsStringSync();
    final start = src.indexOf('bool check_math_mode');
    expect(start, greaterThan(0), reason: '找不到 check_math_mode');
    // 到函数自己的收尾（4 空格缩进的 `}`）。按固定字数截会把下一节的
    // 存储范围探针也带进来，两边都判不清。
    final end = src.indexOf('\n    }\n', start);
    expect(end, greaterThan(start), reason: '找不到 check_math_mode 的收尾');
    return src.substring(start, end);
  }

  test('unfused fma 对 GPU 也放行（真机 Adreno 的前提）', () {
    final body = mathProbe();
    final branch = RegExp(r'if \(zero && !exact[^)]*\)').firstMatch(body);
    expect(branch, isNotNull, reason: '找不到「残差全零」的分支');
    expect(
      branch!.group(0),
      isNot(contains('VK_PHYSICAL_DEVICE_TYPE_CPU')),
      reason: '把 CPU 限定加回去，Adreno 真机上引擎会再次创建失败',
    );
  });

  test('unfused 分支必须置 fused_fma_ = 0（走 Dekker 双精度）', () {
    final body = mathProbe();
    expect(body, contains('fused_fma_ = 0;'));
    // 这个开关是着色器 specialization constant 的来源，删掉就等于在
    // 未融合的驱动上按融合算，低字会丢。
    expect(body, contains('Dekker'));
  });

  test('部分 lane 融合仍然拒绝启动', () {
    expect(mathProbe(), contains('fma is fused for some lanes'));
  });

  test('引擎创建失败时把 spk_last_error 的原因带进异常', () {
    final src = dartSource.readAsStringSync();
    final openStart = src.indexOf('static Future<SpektraEngine> _open');
    expect(openStart, greaterThan(0));
    final open = src.substring(openStart, openStart + 1200);
    expect(
      open,
      contains('lastError(nullptr)'),
      reason: '创建失败时没有句柄，但 g_error 是 thread_local，不读就只剩「空指针」',
    );
  });

  test('打开失败的 Future 不缓存，重试才有意义', () {
    final src = dartSource.readAsStringSync();
    expect(
      src,
      contains('_opening = null'),
      reason: '失败的 Future 留着，再点「胶片显影」拿到的还是同一个错误',
    );
  });

  test('异常文案不带 Dart 的 Bad state 前缀', () {
    final e = SpektraEngineException('spk_engine_create 返回空指针（资源目录 /x）');
    expect(e.toString(), isNot(contains('Bad state')));
    expect(e.toString(), contains('spk_engine_create'));
    expect(e.resourcesDir, isNull);
  });
}
