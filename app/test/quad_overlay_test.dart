import 'package:camimg/adjust/crop.dart';
import 'package:camimg/widgets/quad_overlay.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 把 QuadOverlay 放进固定 400×300 的容器里；aspectRatio=1 时
/// contain 后的照片矩形是 (50,0)–(350,300)，右上角即局部 (350,0)。
Future<Rect> _pump(
  WidgetTester tester, {
  required void Function(List<Offset>) onCommit,
  void Function(String?)? onFeedback,
  List<Offset>? corners,
}) async {
  await tester.pumpWidget(MaterialApp(
    home: Center(
      child: SizedBox(
        width: 400,
        height: 300,
        child: QuadOverlay(
          corners: corners ?? CropSpec.fullQuad,
          aspectRatio: 1,
          onCommit: onCommit,
          onFeedback: onFeedback ?? (_) {},
        ),
      ),
    ),
  ));
  return tester.getRect(find.byType(QuadOverlay));
}

Offset _photoCorner(Rect r, int i) {
  const double left = 50;
  const double side = 300;
  const pts = [
    Offset(0, 0),
    Offset(1, 0),
    Offset(1, 1),
    Offset(0, 1),
  ];
  return Offset(r.left + left + pts[i].dx * side, r.top + pts[i].dy * side);
}

void main() {
  testWidgets('拖动右上角只提交一次，且坐标按照片矩形归一化', (tester) async {
    final committed = <List<Offset>>[];
    final r = await _pump(tester, onCommit: committed.add);
    final start = _photoCorner(r, 1) + const Offset(0, 3);
    await tester.dragFrom(start, const Offset(-90, 60));
    await tester.pumpAndSettle();

    expect(committed.length, 1);
    final q = committed.single;
    expect(CropSpec.isValidQuad(q), isTrue);
    // 右上角从 (1,0) 挪到约 (0.7,0.2)，其余三角不动
    expect(q[1].dx, inInclusiveRange(0.65, 0.75));
    expect(q[1].dy, inInclusiveRange(0.15, 0.25));
    expect(q[0], const Offset(0, 0));
    expect(q[2], const Offset(1, 1));
    expect(q[3], const Offset(0, 1));
  });

  testWidgets('拖成凹四边形时保留上一个合法形状，不提交非法值', (tester) async {
    final committed = <List<Offset>>[];
    final feedback = <String?>[];
    final r = await _pump(
      tester,
      onCommit: committed.add,
      onFeedback: feedback.add,
    );
    // 把右上角往左下拖到超过对角线，中途会多次触发非法判定。
    await tester.dragFrom(
      _photoCorner(r, 1) + const Offset(0, 3),
      const Offset(-320, 280),
      touchSlopY: 0,
    );
    await tester.pumpAndSettle();
    expect(feedback.any((s) => s != null && s.contains('凸四边形')), isTrue);
    expect(committed.length, 1);
    expect(CropSpec.isValidQuad(committed.single), isTrue);
    // 被钳在 0..1 内，不会把负坐标写进 sidecar
    for (final p in committed.single) {
      expect(p.dx, inInclusiveRange(0.0, 1.0));
      expect(p.dy, inInclusiveRange(0.0, 1.0));
    }
  });

  testWidgets('落在四边形内部起手不会误拖', (tester) async {
    final committed = <List<Offset>>[];
    final r = await _pump(tester, onCommit: committed.add);
    // 中心点离四个角都远于 46px 命中半径
    await tester.dragFrom(
      Offset(r.left + 200, r.top + 150),
      const Offset(40, 40),
    );
    await tester.pumpAndSettle();
    expect(committed, isEmpty);
  });

  testWidgets('外部传入新四边形时同步草稿', (tester) async {
    final committed = <List<Offset>>[];
    final r = await _pump(tester, onCommit: committed.add);
    const next = [
      Offset(0.2, 0),
      Offset(0.8, 0),
      Offset(1, 1),
      Offset(0, 1),
    ];
    await _pump(tester, onCommit: committed.add, corners: next);
    // 新草稿的右上角在 (0.8,0)；拖它应从这个位置出发
    await tester.dragFrom(
      Offset(r.left + 50 + 0.8 * 300, r.top + 3),
      const Offset(-30, 30),
    );
    await tester.pumpAndSettle();
    expect(committed.length, 1);
    expect(committed.single[1].dx, lessThan(0.8));
    expect(committed.single[0], const Offset(0.2, 0));
  });

  test('quadSummary 只在有明显透视差时才报数', () {
    expect(quadSummary(CropSpec.fullQuad), '四边平行，当前无透视修正');
    expect(
      quadSummary(const [
        Offset(0.25, 0),
        Offset(0.75, 0),
        Offset(1, 1),
        Offset(0, 1),
      ]),
      contains('透视量'),
    );
  });
}
