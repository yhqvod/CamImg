import 'package:camimg/services/haptics.dart';
import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// 震动开关：默认开、可关、写盘、重启后保留。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final state = AppState.instance;

  setUp(() {
    state.resetForTest();
    Haptics.resetForTest();
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });

  /// 记录 App 发往平台的震动调用。
  List<String> captureHaptics() {
    final calls = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        calls.add('${call.arguments}');
      }
      return null;
    });
    return calls;
  }

  test('默认开启', () {
    expect(state.haptics, isTrue);
    expect(Haptics.enabled, isTrue);
  });

  test('打开时滑杆回调会震动一次（节流内只震一次）', () async {
    final calls = captureHaptics();
    Haptics.tick();
    Haptics.tick();
    Haptics.tick();
    await Future<void>.delayed(Duration.zero);
    expect(calls.length, 1, reason: '55ms 内多次拖动只应震一次');
  });

  test('落到默认值用更重的反馈，且不被节流吞掉', () async {
    final calls = captureHaptics();
    Haptics.tick(); // 先占掉节流窗口
    Haptics.snap();
    await Future<void>.delayed(Duration.zero);
    expect(calls.length, 2);
    expect(calls.last, contains('mediumImpact'));
  });

  test('关掉之后完全静音', () async {
    final calls = captureHaptics();
    await state.setHaptics(false);
    expect(state.haptics, isFalse);
    Haptics.tick();
    Haptics.tap();
    await Future<void>.delayed(Duration.zero);
    expect(calls, isEmpty);
  });

  test('开关写入偏好文件，重启后读得回来', () async {
    final store = MemoryThemeStore();
    state.storage = store;
    await state.setHaptics(false);
    expect(store.value?.haptics, isFalse);

    // 模拟重启：换成同一份存储重新加载。
    state.resetForTest();
    state.storage = store;
    await state.load();
    expect(state.haptics, isFalse);
  });

  test('老版本偏好文件没有 haptics 字段时按默认开启', () async {
    final store = MemoryThemeStore()
      ..value = const ThemePrefs(
          theme: 'quietDarkroom', appearance: 'system');
    state.resetForTest(haptics: false);
    state.storage = store;
    await state.load();
    expect(state.haptics, isTrue);
  });
}
