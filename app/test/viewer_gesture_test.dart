import 'package:camimg/models/photo.dart';
import 'package:camimg/pages/viewer_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 查看页的手势优先级：双指缩放时不能顺手翻页。
///
/// 真机上这个 bug 很烦——捏合到一半画面直接跳到下一张。这里直接钉死
/// 指针数与 PageView 物理策略的关系。
void main() {
  Photo photo(String name) => Photo(
        path: '/tmp/$name.jpg',
        type: PhotoType.jpeg,
        size: 1024,
        modified: DateTime(2026, 11, 13),
      );

  Future<void> pumpViewer(WidgetTester tester) async {
    await tester.pumpWidget(MaterialApp(
      home: ViewerPage(
        photos: [photo('a'), photo('b'), photo('c')],
        initialIndex: 0,
      ),
    ));
    // 首帧之后 EditedImage 会去解码不存在的文件，这里把异步错误吞掉，
    // 只关心手势层。
    await tester.pump(const Duration(milliseconds: 50));
  }

  PageView pageView(WidgetTester tester) =>
      tester.widget<PageView>(find.byType(PageView));

  testWidgets('单指时翻页可用', (tester) async {
    await pumpViewer(tester);
    expect(pageView(tester).physics, isA<PageScrollPhysics>());
  });

  testWidgets('两指按下 → 翻页被冻结；全部抬起 350ms 后恢复', (tester) async {
    await pumpViewer(tester);
    final first = await tester.startGesture(const Offset(200, 300));
    await tester.pump();
    final second = await tester.startGesture(const Offset(300, 300));
    await tester.pump();

    expect(pageView(tester).physics, isA<NeverScrollableScrollPhysics>(),
        reason: '双指缩放期间横向拖动不该翻页');

    await first.up();
    // 还剩一根手指：仍然锁着，避免「捏合结束先抬一指」被当成横滑。
    await tester.pump();
    expect(pageView(tester).physics, isA<NeverScrollableScrollPhysics>());

    await second.up();
    await tester.pump(const Duration(milliseconds: 400));
    expect(pageView(tester).physics, isA<PageScrollPhysics>(),
        reason: '手指都抬起后要恢复翻页');
  });

  testWidgets('双指期间横滑不会换页', (tester) async {
    await pumpViewer(tester);
    final a = await tester.startGesture(const Offset(150, 300));
    final b = await tester.startGesture(const Offset(400, 300));
    await tester.pump();
    // 两指一起往左拖（单指时这就是「下一张」）。
    await a.moveBy(const Offset(-120, 0));
    await b.moveBy(const Offset(-120, 0));
    await tester.pump();
    await a.up();
    await b.up();
    await tester.pump(const Duration(milliseconds: 400));

    // 页码没变：标题里仍是第一张的文件名。
    expect(find.text('a.jpg'), findsOneWidget);
    expect(find.text('b.jpg'), findsNothing);
  });
}
