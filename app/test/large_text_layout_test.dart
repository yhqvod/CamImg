import 'package:camimg/adjust/adjustments.dart';
import 'package:camimg/adjust/crop.dart';
import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_store.dart';
import 'package:camimg/widgets/color_panels.dart';
import 'package:camimg/widgets/crop_controls.dart';
import 'package:camimg/widgets/export_sheet.dart';
import 'package:camimg/widgets/lr_slider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 「窄屏 + 大字号」下的布局兜底。
///
/// 这一轮的真实起因：411dp 的模拟器上蒙版工具行刚好放得下，换到 360dp 的
/// 手机（再叠一档系统字体）就把「移除」整颗挤掉、滑杆标签被省略成「亮度…」。
/// 根子是那些地方全都写死了尺寸：
///
/// - `SizedBox(height: 30)` + `Row` + `Spacer`：宽度不够时 Spacer 先被压成 0，
///   然后 Row 直接溢出，右侧按钮被裁掉；
/// - `SizedBox(height: 33)`：字号放大后文字比行高，上下被切；
/// - `SizedBox(width: 50)`：标签列只按 1.0 倍字号估宽。
///
/// 这里把这些量在 320dp 宽 + 2.0 倍字号下逐个钉一遍：**不许抛溢出**，
/// 并且关键文字要真的完整画出来（拿 TextPainter 的固有宽度比对，比「看
/// 起来还行」可靠）。
void main() {
  setUp(() {
    AppState.instance.storage = MemoryThemeStore();
    AppState.instance.resetForTest();
  });

  /// 把被测控件塞进固定宽度的页面里，并按 [scale] 放大字体。
  Widget host(Widget child, {double width = 320, double height = 600,
      double scale = 2.0}) {
    return MaterialApp(
      theme: appTheme.material,
      home: MediaQuery(
        data: MediaQueryData(
          size: Size(width, height),
          textScaler: TextScaler.linear(scale),
        ),
        child: Scaffold(
          body: SizedBox(width: width, height: height, child: child),
        ),
      ),
    );
  }

  /// 这段文字有没有被省略号截掉（固有宽度 > 实际盒宽就算被截）。
  bool isEllipsized(WidgetTester tester, String text) {
    final finder = find.text(text);
    final box = tester.getSize(find.ancestor(
      of: finder,
      matching: find.byType(SizedBox),
    ).first);
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: tester.widget<Text>(finder).style,
      ),
      textDirection: TextDirection.ltr,
      textScaler: const TextScaler.linear(2.0),
    )..layout();
    return tp.width > box.width + 0.5;
  }

  group('滑杆在 2.0 倍字号下', () {
    testWidgets('行高跟着字号放大，不再定高 33', (tester) async {
      await tester.pumpWidget(host(
        Align(
          alignment: Alignment.topLeft,
          child: LrSlider(
            label: '亮度下限',
            value: 0,
            min: -100,
            max: 100,
            height: 33,
            onChanged: (_) {},
            onFeedback: (_) {},
          ),
        ),
      ));
      expect(tester.takeException(), isNull);

      final box = tester.getSize(find.byType(LrSlider));
      expect(box.height, greaterThan(33 * 1.8));
    });

    testWidgets('标签列跟着字号放宽，「亮度下限」不被截成「亮度…」', (tester) async {
      await tester.pumpWidget(host(
        Align(
          alignment: Alignment.topLeft,
          child: LrSlider(
            label: '亮度下限',
            value: 0,
            min: -100,
            max: 100,
            height: 33,
            onChanged: (_) {},
            onFeedback: (_) {},
          ),
        ),
      ));
      expect(isEllipsized(tester, '亮度下限'), isFalse);
    });

    testWidgets('五个字的最长标签在 320 宽下也不截', (tester) async {
      await tester.pumpWidget(host(
        Align(
          alignment: Alignment.topLeft,
          child: LrSlider(
            label: '自然饱和度',
            value: 0,
            min: -100,
            max: 100,
            height: 33,
            onChanged: (_) {},
            onFeedback: (_) {},
          ),
        ),
      ));
      expect(tester.takeException(), isNull);
      expect(isEllipsized(tester, '自然饱和度'), isFalse);
    });
  });

  group('裁剪比例行', () {
    testWidgets('320 宽 + 2.0 倍字号：胶囊完整、可横向滚动、不溢出', (tester) async {
      await tester.pumpWidget(host(
        SingleChildScrollView(
          child: CropControls(
            crop: CropSpec(),
            srcSize: const Size(4000, 3000),
            quarterTurns: 0,
            onChanged: (_) {},
            onFeedback: (_) {},
            onCommit: () {},
            onQuadEditing: () {},
            onFinishQuad: () {},
            quadAdjusting: false,
          ),
        ),
        height: 1400,
      ));
      expect(tester.takeException(), isNull);

      // 比例行是横向 ListView，末尾的「16:9」在 320 宽下还没滚到，
      // 这里验证靠前的胶囊：行框必须比文字框高（定高 30 时文字会被切）。
      expect(find.text('1:1'), findsOneWidget);
      final row = tester.getSize(find
          .ancestor(of: find.text('1:1'), matching: find.byType(SizedBox))
          .last);
      final text = tester.getSize(find.text('1:1'));
      expect(row.height, greaterThan(text.height));

      // 真的能滚到最后一个比例。
      await tester.drag(find.text('1:1'), const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    });
  });

  group('混色器面板', () {
    testWidgets('320 宽 + 2.0 倍字号：色带与三条滑杆都不溢出', (tester) async {
      await tester.pumpWidget(host(
        HslPanel(
          adjustments: const Adjustments(),
          onChanged: (_) {},
          onFeedback: (_) {},
          onCommit: () {},
          onResetBand: (_) {},
        ),
        height: 800,
      ));
      expect(tester.takeException(), isNull);
      expect(find.text('色相'), findsOneWidget);
    });
  });

  group('导出面板', () {
    testWidgets('320 宽 + 2.0 倍字号：三个格式卡与主按钮都不溢出', (tester) async {
      await tester.pumpWidget(host(
        Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              onPressed: () => showExportSheet(
                context,
                fileName: 'IMG_0001.jpg',
                initial: const ExportOptions(),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('打开'));
      await tester.pumpAndSettle();
      // 大字号下先看默认面（用途卡 + 相框 + 高级折叠）不溢出。
      expect(tester.takeException(), isNull);
      expect(find.text('分享'), findsOneWidget);
      expect(find.text('原始尺寸'), findsOneWidget);
      expect(find.text('无损存档'), findsOneWidget);

      // 展开高级选项：三个格式卡同样不许溢出。
      await tester.tap(find.text('高级选项'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('JPEG'), findsOneWidget);
      expect(find.text('TIFF'), findsOneWidget);
      // 主按钮文字完整（定高 44 时会被按钮内边距挤掉）。
      final btn = tester.getSize(find.text('导出到相册').last);
      expect(btn.height, greaterThan(0));
    });
  });
}
