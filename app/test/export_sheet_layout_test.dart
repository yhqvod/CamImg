import 'package:camimg/models/photo.dart';
import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_store.dart';
import 'package:camimg/widgets/export_form.dart';
import 'package:camimg/widgets/export_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 导出面板的版式与信息层级回归（第五十五轮改版）。
///
/// 改版的判断标准只有三条，这里逐条钉住：
/// 1. 一打开就知道**会得到什么**（格式 · 长边 · 体积），不需要读设置；
/// 2. 三个「用途」一键设好最常用组合，细节收进「高级选项」；
/// 3. 相框是独立一行，能一眼看出有没有开、用的是哪套。
void main() {
  setUp(() {
    AppState.instance.storage = MemoryThemeStore();
    AppState.instance.resetForTest();
  });

  Future<void> openSheet(
    WidgetTester tester, {
    Size size = const Size(360, 720),
    double statusBar = 0,
    double gestureBar = 16,
    double scale = 1.0,
    bool withPhoto = false,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding =
        FakeViewPadding(top: statusBar, bottom: gestureBar);
    addTearDown(tester.view.reset);

    await tester.pumpWidget(MaterialApp(
      theme: appTheme.material,
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context)
            .copyWith(textScaler: TextScaler.linear(scale)),
        child: child!,
      ),
      home: Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showExportSheet(
                context,
                fileName: 'DSC05444.ARW',
                initial: const ExportOptions(),
                photo: withPhoto
                    ? Photo(
                        path: '/tmp/DSC05444.JPG',
                        type: PhotoType.jpeg,
                        size: 1,
                        modified: DateTime(2026, 11, 14),
                      )
                    : null,
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('打开'));
    await tester.pumpAndSettle();
  }

  testWidgets('默认面：只给用途、相框与折叠的高级选项', (tester) async {
    await openSheet(tester);
    expect(tester.takeException(), isNull);

    // 三条用途都在，且默认就是「原始尺寸」。
    expect(find.text('分享'), findsOneWidget);
    expect(find.text('原始尺寸'), findsOneWidget);
    expect(find.text('无损存档'), findsOneWidget);

    // 摘要写在标题下面：格式 · 长边。
    expect(
      find.textContaining('JPEG · 原始尺寸'),
      findsOneWidget,
      reason: '顶部没有一行「会得到什么」的摘要',
    );

    // 细节默认收起：格式卡、文件名后缀、质量滑杆都不该占屏。
    expect(find.text('TIFF'), findsNothing);
    expect(find.text('文件名后缀'), findsNothing);
    expect(find.byType(Slider), findsNothing);
  });

  testWidgets('点用途卡：摘要与体积跟着变', (tester) async {
    await openSheet(tester);

    await tester.tap(find.text('分享'));
    await tester.pumpAndSettle();
    expect(find.textContaining('长边 2048'), findsOneWidget);
    expect(find.textContaining('约 '), findsOneWidget,
        reason: '知道长边就该给出体积预估');

    await tester.tap(find.text('无损存档'));
    await tester.pumpAndSettle();
    expect(find.textContaining('TIFF 16 位'), findsWidgets);
    // 存档是原始尺寸，不知道源图多大，这时不硬编一个体积。
    expect(find.textContaining('约 '), findsNothing);
  });

  testWidgets('高级选项：PNG 收起质量与拍摄信息，TIFF 给出位深', (tester) async {
    await openSheet(tester);

    await tester.tap(find.text('高级选项'));
    await tester.pumpAndSettle();
    expect(find.text('JPEG'), findsOneWidget);
    expect(find.text('TIFF'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);

    await tester.tap(find.text('PNG'));
    await tester.pumpAndSettle();
    expect(find.text('质量'), findsNothing, reason: 'PNG 还留着拖不动的质量滑杆');
    expect(find.text('PNG 不支持 EXIF'), findsOneWidget);
    expect(find.text('PNG'), findsWidgets);

    await tester.tap(find.text('TIFF'));
    await tester.pumpAndSettle();
    expect(find.text('16 位'), findsOneWidget);
    expect(find.text('质量'), findsNothing);
  });

  testWidgets('相框单独一行：默认不加，打开后显示模板名', (tester) async {
    await openSheet(tester, withPhoto: true);
    expect(find.text('不加相框'), findsOneWidget);

    await tester.tap(find.byType(Switch).first);
    await tester.pumpAndSettle();
    // 打开后：不再显示「不加相框」，并且多出「调整」入口。
    // （具体模板名要读偏好文件，widget 测试里平台通道不响应，不在这里断言。）
    expect(find.text('不加相框'), findsNothing);
    expect(find.text('调整'), findsOneWidget);
  });

  testWidgets('导出按钮钉在底部、整块在屏幕内', (tester) async {
    await openSheet(tester,
        size: const Size(360, 420), statusBar: 24, gestureBar: 16);
    expect(tester.takeException(), isNull);

    final button = find.widgetWithText(FilledButton, '导出到相册');
    expect(button, findsOneWidget);
    final rect = tester.getRect(button);
    expect(rect.bottom, lessThanOrEqualTo(420 - 16 + 0.5));
    expect(rect.bottom, greaterThan(420 - 16 - 80));
  });

  testWidgets('键盘弹起后，面板顶部仍在状态栏之下', (tester) async {
    await openSheet(tester,
        size: const Size(360, 640), statusBar: 30, gestureBar: 16);
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    final top = tester.getTopLeft(find.text('导出到相册').first).dy;
    expect(top, greaterThanOrEqualTo(30), reason: '键盘弹起后 0.9×屏高 比可用高度大，面板顶进了状态栏');
    expect(top, lessThanOrEqualTo(340));
  });

  testWidgets('窄屏 + 2.0 倍字号：展开高级也不溢出', (tester) async {
    await openSheet(tester,
        size: const Size(320, 560), statusBar: 24, gestureBar: 16, scale: 2.0);
    expect(tester.takeException(), isNull);

    await tester.tap(find.text('高级选项'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  group('体积估算', () {
    test('JPEG 2048 长边落在几百 KB 到 2 MB 之间', () {
      final bytes = approxBytes(const ExportOptions(maxDim: 2048, quality: 85));
      expect(bytes, isNotNull);
      expect(bytes!, greaterThan(300 * 1024));
      expect(bytes, lessThan(2 * 1024 * 1024));
    });

    test('TIFF 16 位是 8 位的两倍', () {
      const base = ExportOptions(format: 'tiff', maxDim: 2048);
      final b8 = approxBytes(base.copyWith(tiffBits: 8))!;
      final b16 = approxBytes(base.copyWith(tiffBits: 16))!;
      expect(b16, closeTo(b8 * 2, 1));
    });

    test('原始尺寸不猜体积', () {
      expect(approxBytes(const ExportOptions(maxDim: 0)), isNull);
    });
  });
}
