/// 桌面三栏布局的判据。数字来自 refs/spektra-macos-ui.md 的逐像素实测，
/// 不是随手取的整数——改这里之前先改那份规格文档。
library;

import 'package:camimg/desktop/desktop_shell.dart';
import 'package:camimg/film/film_catalog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    FilmCatalog.overrideForTest(null);
  });

  /// 默认测试视窗是 800×600 的手机，装不下三栏；按实测桌面窗口设。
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
    expect(widthOf(DesktopMetrics.topBar), null); // 顶栏用 height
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

  testWidgets('左栏有五个分组 tab 和可折叠参数节', (tester) async {
    await pumpShell(tester);

    for (final label in ['MAIN', 'FILM', 'PRINT', 'ADVANCED']) {
      expect(find.text(label), findsOneWidget);
    }
    for (final label in ['曝光', '白平衡', '颗粒']) {
      expect(find.text(label), findsOneWidget);
    }
    // 默认展开两节，滑杆标签可见。
    expect(find.text('胶片曝光'), findsOneWidget);
    expect(find.text('色温'), findsOneWidget);
  });

  testWidgets('右栏用真实胶片目录并按筛选切换', (tester) async {
    final catalog = FilmCatalog([
      FilmStock(id: 'a', name: '测试胶片', shortName: 'TF', kind: 'colour negative',
          stage: 'filming', type: 'negative', swatch: '#808080'),
      FilmStock(id: 'b', name: '测试相纸', shortName: 'TP', kind: 'colour paper',
          stage: 'printing', type: 'negative', swatch: '#f0e6d2'),
    ]);
    await pumpShell(tester, catalog: catalog);

    expect(find.text('2 个胶片'), findsOneWidget);
    // 卡片名在右栏一次；选中的那支还会在画布状态行再出现一次。
    expect(find.text('测试胶片'), findsNWidgets(2));
    expect(find.text('测试相纸'), findsOneWidget);

    await tester.tap(find.text('胶片'));
    await tester.pumpAndSettle();
    expect(find.text('1 个胶片'), findsOneWidget);
    expect(find.text('测试相纸'), findsNothing);
  });

  testWidgets('画布不加载引擎，只显示布局占位', (tester) async {
    await pumpShell(tester);
    expect(find.text('把照片拖到这里'), findsOneWidget);
    expect(find.textContaining('胶片渲染请在安卓设备上进行'), findsOneWidget);
  });
}
