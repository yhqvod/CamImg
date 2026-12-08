/// 桌面工作台判据：Lightroom 式骨架（顶栏四入口 + 底部胶片条 +
/// 编辑页左导航器/右折叠调整组 + 中央大预览），工作区仍铺手机端真实页面。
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
    expect(DesktopMetrics.filmstrip, 92);
    expect(DesktopMetrics.minWindowWidth, lessThan(DesktopMetrics.windowWidth));
    expect(DesktopMetrics.minWindowHeight, lessThan(DesktopMetrics.windowHeight));
  });

  testWidgets('底部胶片条恒在，切页签不消失也不变形', (tester) async {
    await pumpShell(tester);
    double stripHeight() {
      for (final s in tester.widgetList<SizedBox>(find.byType(SizedBox))) {
        if (s.height == DesktopMetrics.filmstrip) return s.height!;
      }
      return 0;
    }

    expect(stripHeight(), DesktopMetrics.filmstrip);
    for (final label in ['编辑', '胶片显影', '接收', '图库']) {
      await tester.tap(find.text(label));
      await tester.pump();
      expect(stripHeight(), DesktopMetrics.filmstrip,
          reason: '切到「$label」后胶片条不能消失，否则工作区高度跳变');
    }
  });

  testWidgets('顶栏是手机那四个入口，没有自造的「冲洗」页签', (tester) async {
    await pumpShell(tester);
    expect(find.text('导入照片'), findsOneWidget);
    for (final label in ['图库', '编辑', '胶片显影', '接收']) {
      expect(find.text(label), findsOneWidget, reason: '缺少入口「$label」');
    }
    expect(find.text('冲洗'), findsNothing);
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

  /// Lightroom 骨架判据：左侧导航器 + 右侧调整组一起把预览区夹在中间，
  /// 且预览高度不再被底部面板吃掉。量的是真实 RenderBox，不是看代码。
  testWidgets('桌面编辑页：左右折叠栏 + 中央大预览，手机端保持原布局', (tester) async {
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

    Future<Size> slotSize({required bool lightroom}) async {
      await tester.pumpWidget(MaterialApp(
        home: EditPage(photo: photo, lightroom: lightroom),
      ));
      await tester.pump();
      await tester.pump();
      final slot = tester.renderObject<RenderBox>(
        find.byKey(const ValueKey('camimg.previewSlot')),
      );
      return slot.size;
    }

    final mobile = await slotSize(lightroom: false);
    final desktop = await slotSize(lightroom: true);

    expect(
      desktop.height,
      greaterThan(mobile.height * 1.8),
      reason: 'Lightroom 骨架必须让预览高度至少翻倍，'
          '手机端 ${mobile.height.toStringAsFixed(0)}，桌面端 ${desktop.height.toStringAsFixed(0)}',
    );

    // 桌面端左侧导航器与右侧调整组宽度钉死，中间预览被夹在两者之间。
    final sized = tester.widgetList<SizedBox>(find.byType(SizedBox)).toList();
    expect(sized.any((s) => s.width == EditPage.desktopNavWidth), isTrue,
        reason: '缺少左侧导航器栏');
    expect(sized.any((s) => s.width == EditPage.desktopPanelWidth), isTrue,
        reason: '缺少右侧调整组栏');
    expect(find.text('导航器'), findsOneWidget);
    expect(find.text('直方图'), findsOneWidget);
  });
}
