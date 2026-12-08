import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// 编辑时的轻震动反馈。
///
/// 开关在「我的 → 调整时震动」，状态存在 [AppState]（跟主题同一个偏好文件）。
/// 拖动滑杆时每次回调都震一下会变成嗡嗡嗡，所以默认按 55ms 节流——
/// 手感上仍然「跟着手指走」，但不会糊成一片。
class Haptics {
  Haptics._();

  static DateTime? _last;

  /// 是否启用。读全局设置，关掉时所有调用都是空操作。
  static bool get enabled => AppState.instance.haptics;

  /// 滑杆 / 色轮这类连续操作。**只应在取值真的变了的时候调用**——
  /// 手指按住不动时拖动事件仍会持续上报同一个值，按时间节流也会一直嗡。
  static void tick({int minGapMs = 55}) {
    if (!enabled) return;
    final now = DateTime.now();
    final last = _last;
    if (last != null && now.difference(last).inMilliseconds < minGapMs) {
      return;
    }
    _last = now;
    HapticFeedback.selectionClick();
  }

  /// 落到默认值 / 中性点时用更重的反馈，和普通调节区分开。
  /// 不参与节流：这是「一格一格」的终点提示，每次落点都该有。
  static void snap() {
    if (!enabled) return;
    _last = DateTime.now();
    HapticFeedback.mediumImpact();
  }

  /// 点按类操作用的稍重反馈（例如重置、切换开关）。
  static void tap() {
    if (!enabled) return;
    HapticFeedback.lightImpact();
  }

  /// 仅供测试：清掉节流计时。
  static void resetForTest() => _last = null;
}
