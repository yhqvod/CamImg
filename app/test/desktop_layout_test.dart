/// 桌面工作台的判据：布局数字照 refs/spektra-macos-ui.md 实测，功能必须
/// 指向安卓那套真实流程（导入 → 冲洗 → 导出），不许退回假滑杆。
library;

import 'package:camimg/desktop/desktop_shell.dart';
import 'package:camimg/film/film_catalog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    FilmCatalog.overrideForTest(null);
  });

  Future<void> pumpShell(WidgetTester tester, {FilmCatalog? catalog}) async {
    tester.view.physicalSize = const Size(
      DesktopMetrics.windowWidth,
      DesktopMetrics.windowHeight,
    );
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: DesktopShell(catalog: catalog ?? FilmCatalog(const [])),
    ));
    await tester.pumpAndSettle();
  }

  testWidgets('三栏宽度与上下条高度钉在实测值', (tester) async {
    await pumpShell(tester);

    final sized = tester.widgetList<SizedBox>(find.byType(SizedBox)).toList();
    double? widthOf(double w) {
      for (final s in sized) {
        if (s.width == w) return w;
      }
      return null;
    }

    expect(widthOf(DesktopMetrics.leftRail), DesktopMetrics.leftRail);
    expect(widthOf(DesktopMetrics.rightRail), DesktopMetrics.rightRail);
    expect(
      sized.any((s) => s.height == DesktopMetrics.topBar),
      isTrue,
      reason: '顶栏高度必须是 ${DesktopMetrics.topBar}',
    );
    expect(
      sized.any((s) => s.height == DesktopMetrics.statusBar),
      isTrue,
      reason: '状态栏高度必须是 ${DesktopMetrics.statusBar}',
    );
  });

  test('实测规格不能被随手改小', () {
    expect(DesktopMetrics.windowWidth, 1496);
    expect(DesktopMetrics.windowHeight, 1050);
    expect(DesktopMetrics.topBar, 42);
    expect(DesktopMetrics.leftRail, 370);
    expect(DesktopMetrics.canvasWidth, 584);
    expect(DesktopMetrics.rightRail, 498);
    expect(DesktopMetrics.minWindowWidth, lessThan(DesktopMetrics.windowWidth));
    expect(DesktopMetrics.minWindowHeight, lessThan(DesktopMetrics.windowHeight));
  });

  testWidgets('顶栏挂真实导入与导出入口，不是装饰按钮', (tester) async {
    await pumpShell(tester);
    expect(find.text('导入照片'), findsOneWidget);
    expect(find.text('导出'), findsOneWidget);
    expect(find.text('图库'), findsOneWidget);
    expect(find.text('冲洗'), findsOneWidget);
    expect(find.text('编辑'), findsOneWidget);
  });

  testWidgets('右栏用真实胶片目录并按筛选与搜索切换', (tester) async {
    final catalog = FilmCatalog([
      FilmStock(id: 'a', name: '测试胶片', shortName: 'TF', kind: 'colour negative',
          stage: 'filming', type: 'negative', swatch: '#808080'),
      FilmStock(id: 'b', name: '测试相纸', shortName: 'TP', kind: 'colour paper',
          stage: 'printing', type: 'negative', swatch: '#f0e6d2'),
    ]);
    await pumpShell(tester, catalog: catalog);

    expect(find.text('2 个胶片'), findsOneWidget);
    expect(find.text('测试相纸'), findsOneWidget);

    await tester.tap(find.text('胶片'));
    await tester.pumpAndSettle();
    expect(find.text('1 个胶片'), findsOneWidget);
    expect(find.text('测试相纸'), findsNothing);

    await tester.enterText(find.byType(TextField).last, '不存在的胶片');
    await tester.pumpAndSettle();
    expect(find.text('0 个胶片'), findsOneWidget);
  });

  testWidgets('切换顶栏页签时三栏宽度恒定，不再整块变形', (tester) async {
    await pumpShell(tester);

    double railWidth() {
      final sized = tester.widgetList<SizedBox>(find.byType(SizedBox)).toList();
      for (final s in sized) {
        if (s.width == DesktopMetrics.leftRail) return s.width!;
      }
      return 0;
    }

    expect(railWidth(), DesktopMetrics.leftRail);
    for (final label in ['图库', '编辑', '冲洗']) {
      await tester.tap(find.text(label));
      // 图库页有常驻动画（加载指示），pumpAndSettle 会超时；布局只需一帧。
      await tester.pump();
      expect(railWidth(), DesktopMetrics.leftRail,
          reason: '切到「$label」后左栏不能被拆掉，否则画布宽度会跳变');
    }
  });

  testWidgets('点导入按钮真的调用文件通道；取消导入不崩也不留假状态', (tester) async {
    final calls = <String>[];
    TestWidgetsFlutterBinding.ensureInitialized();
    final channel = MethodChannel('com.camimg.camimg/files');
    channel.setMockMethodCallHandler((call) async {
      calls.add(call.method);
      return null; // 用户在文件面板点取消
    });
    final sftp = MethodChannel('com.camimg.camimg/sftp');
    sftp.setMockMethodCallHandler((call) async {
      if (call.method == 'getIncomingDir') return '/tmp/camimg-none';
      return null;
    });
    addTearDown(() {
      channel.setMockMethodCallHandler(null);
      sftp.setMockMethodCallHandler(null);
    });

    await pumpShell(tester);
    await tester.tap(find.text('导入照片'));
    await tester.pumpAndSettle();

    expect(calls, contains('importPhotos'),
        reason: '导入按钮必须打到安卓那套 files 通道，不能是装饰');
    expect(find.text('导入中…'), findsNothing,
        reason: '取消后必须回到未忙碌状态，否则按钮永久禁用');
    expect(tester.takeException(), isNull);
  });

  testWidgets('桌面保留手机端相机接收页签，点击走真实 sftp 通道', (tester) async {
    final calls = <String>[];
    TestWidgetsFlutterBinding.ensureInitialized();
    final sftp = MethodChannel('com.camimg.camimg/sftp');
    sftp.setMockMethodCallHandler((call) async {
      calls.add(call.method);
      switch (call.method) {
        case 'getIncomingDir': return '/tmp/camimg-incoming';
        case 'status': return <String, dynamic>{};
        case 'isRunning': return false;
        default: return null;
      }
    });
    addTearDown(() => sftp.setMockMethodCallHandler(null));

    await pumpShell(tester);
    expect(find.text('接收'), findsOneWidget,
        reason: '手机上的「相机 WiFi 传图」必须在桌面也有一席之地');
    await tester.tap(find.text('接收'));
    await tester.pump();
    expect(calls, contains('status'),
        reason: '接收页必须查询真实服务器状态，不能是静态假卡片');
  });

  testWidgets('画布指向真实冲洗入口，不再写「只呈现布局」', (tester) async {
    await pumpShell(tester);
    expect(find.textContaining('从图库选择照片'), findsOneWidget);
    expect(find.textContaining('直接冲洗'), findsOneWidget);
    expect(find.text('把照片拖到这里'), findsNothing);
  });
}
