/// 桌面工作台判据：布局照参考实测；工作区必须铺**手机端真实页面**，
/// 不许再用抽象三栏参数堆冒充修图软件。
library;

import 'package:camimg/desktop/desktop_shell.dart';
import 'package:camimg/film/film_catalog.dart';
import 'package:camimg/models/photo.dart';
import 'package:camimg/pages/edit_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    FilmCatalog.overrideForTest(null);
  });

  Future<void> pumpShell(WidgetTester tester) async {
    tester.view.physicalSize = const Size(
      DesktopMetrics.windowWidth,
      DesktopMetrics.windowHeight,
    );
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
      home: DesktopShell(catalog: FilmCatalog(const [])),
    ));
    await tester.pump();
  }

  test('实测规格不能被随手改小', () {
    expect(DesktopMetrics.windowWidth, 1496);
    expect(DesktopMetrics.windowHeight, 1050);
    expect(DesktopMetrics.topBar, 42);
    expect(DesktopMetrics.photoRail, 232);
    expect(DesktopMetrics.minWindowWidth, lessThan(DesktopMetrics.windowWidth));
    expect(DesktopMetrics.minWindowHeight, lessThan(DesktopMetrics.windowHeight));
  });

  testWidgets('左侧照片栏 + 上下条，尺寸钉在实测值', (tester) async {
    await pumpShell(tester);
    final sized = tester.widgetList<SizedBox>(find.byType(SizedBox)).toList();
    expect(
      sized.any((s) => s.width == DesktopMetrics.photoRail),
      isTrue,
      reason: '照片栏宽度必须是 ${DesktopMetrics.photoRail}',
    );
    expect(sized.any((s) => s.height == DesktopMetrics.topBar), isTrue);
    expect(sized.any((s) => s.height == DesktopMetrics.statusBar), isTrue);
  });

  testWidgets('顶栏是手机那四个入口，没有自造的「冲洗」页签', (tester) async {
    await pumpShell(tester);
    expect(find.text('导入照片'), findsOneWidget);
    for (final label in ['图库', '编辑', '胶片显影', '接收']) {
      expect(find.text(label), findsOneWidget, reason: '缺少入口「$label」');
    }
    expect(find.text('冲洗'), findsNothing);
  });

  testWidgets('切页签时照片栏宽度恒定，工作区不再变形', (tester) async {
    await pumpShell(tester);
    double railWidth() {
      for (final s in tester.widgetList<SizedBox>(find.byType(SizedBox))) {
        if (s.width == DesktopMetrics.photoRail) return s.width!;
      }
      return 0;
    }
    expect(railWidth(), DesktopMetrics.photoRail);
    for (final label in ['编辑', '胶片显影', '接收', '图库']) {
      await tester.tap(find.text(label));
      await tester.pump();
      expect(railWidth(), DesktopMetrics.photoRail,
          reason: '切到「$label」后照片栏不能消失，否则工作区宽度跳变');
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
    // 图库页有常驻动画，pumpAndSettle 会超时；通道调用只需一帧。
    await tester.pump();
    await tester.pump();

    expect(calls, contains('importPhotos'),
        reason: '导入按钮必须打到安卓那套 files 通道，不能是装饰');
    expect(find.text('导入中…'), findsNothing,
        reason: '取消后必须回到未忙碌状态，否则按钮永久禁用');
    expect(tester.takeException(), isNull);
  });

  /// Lightroom 式布局的判据：量的是**预览槽真实高度**，不是看代码里
  /// 有没有写 Row。手机端面板按可用高度 6/10 撑开，桌面宽窗口下预览只剩
  /// 三百多像素，竖版照片会更小——这正是要修的病。
  testWidgets('桌面编辑页面板在右侧，预览区吃满高度；手机端保持底部面板', (tester) async {
    tester.view.physicalSize = const Size(
      DesktopMetrics.windowWidth,
      DesktopMetrics.windowHeight,
    );
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);
    TestWidgetsFlutterBinding.ensureInitialized();

    // 用不存在的文件：加载会失败并显示错误文字，但布局骨架照常构建，
    // 不需要真图或原生通道就能量尺寸。
    final photo = Photo(
      path: '/nonexistent/desktop-layout.jpg',
      type: PhotoType.jpeg,
      size: 1,
      modified: DateTime(2026),
    );

    Future<Size> slotSize({required bool desktop}) async {
      await tester.pumpWidget(MaterialApp(
        home: EditPage(photo: photo, desktopPanelSide: desktop),
      ));
      await tester.pump();
      await tester.pump();
      final slot = tester.renderObject<RenderBox>(
        find.byKey(const ValueKey('camimg.previewSlot')),
      );
      return slot.size;
    }

    final mobile = await slotSize(desktop: false);
    final desktop = await slotSize(desktop: true);

    expect(
      desktop.height,
      greaterThan(mobile.height * 1.8),
      reason: 'Lightroom 式布局必须让预览高度至少翻倍，'
          '手机端 ${mobile.height.toStringAsFixed(0)}，桌面端 ${desktop.height.toStringAsFixed(0)}',
    );

    // 桌面端面板是右侧竖栏：宽度钉在 330，且和预览槽并排。
    final panel = tester.renderObject<RenderBox>(
      find.byKey(const ValueKey('camimg.adjustPanel')),
    );
    expect(panel.size.width, EditPage.desktopPanelWidth);
    final panelCenter = tester.getCenter(find.byKey(const ValueKey('camimg.adjustPanel')));
    final slotCenter = tester.getCenter(find.byKey(const ValueKey('camimg.previewSlot')));
    expect(panelCenter.dx, greaterThan(slotCenter.dx),
        reason: '参数面板必须在预览区右侧，不能又回到下方');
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
    await tester.tap(find.text('接收'));
    await tester.pump();
    expect(calls, contains('status'),
        reason: '接收页必须查询真实服务器状态，不能是静态假卡片');
  });
}
