/// 桌面工作台的判据：布局数字照 refs/spektra-macos-ui.md 实测，功能必须
/// 指向安卓那套真实流程（导入 → 冲洗 → 导出），不许退回假滑杆。
library;

import 'package:camimg/desktop/desktop_shell.dart';
import 'package:camimg/film/film_catalog.dart';
import 'package:flutter/material.dart';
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

  testWidgets('画布指向真实冲洗入口，不再写「只呈现布局」', (tester) async {
    await pumpShell(tester);
    expect(find.textContaining('从图库选择照片'), findsOneWidget);
    expect(find.textContaining('直接冲洗'), findsOneWidget);
    expect(find.text('把照片拖到这里'), findsNothing);
  });
}
