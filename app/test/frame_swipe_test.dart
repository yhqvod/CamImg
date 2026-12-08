import 'dart:io';

import 'package:camimg/widgets/swipe_turn.dart';
import 'package:flutter_test/flutter_test.dart';

Duration ms(int v) => Duration(milliseconds: v);

void main() {
  group('横滑判定', () {
    test('位移不足起步线：不算横滑', () {
      final s = SwipeTracker()..begin(1, const Offset(400, 800));
      expect(s.move(1, const Offset(396, 800), ms(8)), isFalse,
          reason: '4px 的手抖不该进入跟手');
      expect(s.end(ms(16)), SwipeTurn.none);
    });

    test('纵向为主：不算横滑', () {
      final s = SwipeTracker()..begin(1, const Offset(400, 800));
      // 斜着划：横 40、竖 60。照片本身是竖长的，斜划很常见。
      expect(s.move(1, const Offset(440, 860), ms(8)), isFalse);
      expect(s.end(ms(16)), SwipeTurn.none);
    });

    test('左滑过阈值：下一套', () {
      final s = SwipeTracker()..begin(1, const Offset(400, 800));
      expect(s.move(1, const Offset(340, 800), ms(8)), isTrue);
      expect(s.dx, -60, reason: '跟手位移要如实反映手指');
      expect(s.end(ms(320)), SwipeTurn.next);
    });

    test('右滑过阈值：上一套', () {
      final s = SwipeTracker()..begin(1, const Offset(400, 800));
      s.move(1, const Offset(460, 800), ms(8));
      expect(s.end(ms(320)), SwipeTurn.prev);
    });

    test('拖了一半又慢慢缩回去：不切', () {
      final s = SwipeTracker()..begin(1, const Offset(400, 800));
      s.move(1, const Offset(370, 800), ms(10)); // 过 slop
      s.move(1, const Offset(430, 800), ms(200));
      s.move(1, const Offset(425, 800), ms(400)); // 松手前几乎回到原位
      expect(s.end(ms(420)), SwipeTurn.none);
    });

    test('位移刚过半但够快：轻扫也切', () {
      final s = SwipeTracker()..begin(1, const Offset(400, 800));
      s.move(1, const Offset(390, 800), ms(10)); // 过 slop，起手
      // 20ms 内再走 20px（合计 30px，约 1500px/s）。
      s.move(1, const Offset(370, 800), ms(30));
      expect(s.end(ms(30)), SwipeTurn.next);
    });

    test('位移过半但慢慢挪：不切', () {
      final s = SwipeTracker()..begin(1, const Offset(400, 800));
      s.move(1, const Offset(390, 800), ms(10));
      s.move(1, const Offset(370, 800), ms(400));
      expect(s.end(ms(400)), SwipeTurn.none);
    });

    test('第二根手指落下（cancel）之后不再切', () {
      final s = SwipeTracker()..begin(1, const Offset(400, 800));
      s.move(1, const Offset(320, 800), ms(8));
      s.cancel();
      expect(s.dx, 0, reason: '作废后跟手位移必须归零，否则画面停在偏移位置');
      expect(s.active, isFalse);
      expect(s.end(ms(320)), SwipeTurn.none);
    });

    test('别的指针的 move 被忽略', () {
      final s = SwipeTracker()..begin(1, const Offset(400, 800));
      expect(s.move(2, const Offset(200, 800), ms(8)), isFalse,
          reason: '第二根手指的移动不能驱动换模板');
      expect(s.end(ms(16)), SwipeTurn.none);
    });

    test('end 之后状态清空', () {
      final s = SwipeTracker()..begin(1, const Offset(400, 800));
      s.move(1, const Offset(300, 800), ms(8));
      s.end(ms(200));
      expect(s.pointer, isNull);
      expect(s.dx, 0);
      expect(s.active, isFalse);
    });
  });

  group('页面接线（源码守卫）', () {
    // 相框页要真照片、真 EXIF、真磁盘才起得来，widget 测试搭不动。这里守
    // 的是「判定器有没有真的接到预览区上」——判定逻辑本身由上面那组守。
    final src = File('lib/pages/frame_page.dart').readAsStringSync();
    final code = src
        .split('\n')
        .where((l) => !l.trimLeft().startsWith('//'))
        .join('\n');

    String body(String signature, String until) {
      final i = code.indexOf(signature);
      expect(i, greaterThan(0), reason: '找不到 $signature');
      final j = code.indexOf(until, i);
      expect(j, greaterThan(i), reason: '$signature 之后找不到 $until');
      return code.substring(i, j);
    }

    test('预览区挂上了原始指针回调', () {
      final stage = body('Widget _stage() {', 'Widget _swipeBadge()');
      expect(stage.contains('onPointerMove: _onStageMove'), isTrue,
          reason: '不接 move 就收不到横滑，滑动会一点反应都没有');
      expect(stage.contains('onPointerUp: _onStageUp'), isTrue,
          reason: '松手不做判定，滑到哪算哪、永远不切');
      expect(stage.contains('onPointerCancel: _onStageCancel'), isTrue,
          reason: '来电/返回手势打断后不清理，画面会停在偏移位置');
    });

    test('跟手位移真的用上了', () {
      final stage = body('Widget _stage() {', 'Widget _swipeBadge()');
      expect(stage.contains('valueListenable: _swipeDx'), isTrue);
      expect(stage.contains('Transform.translate'), isTrue,
          reason: '算了位移却不平移，滑动过程没有任何反馈');
      expect(stage.contains('panEnabled: _zoomed'), isTrue,
          reason: '缩放为 1 时还让 IV 自己平移，会与换模板各挪一点');
    });

    test('松手真的切模板', () {
      final up = body('void _onStageUp(PointerUpEvent e) {', 'void _onStageCancel');
      expect(up.contains('_swipe.end('), isTrue);
      expect(up.contains('_stepTemplate(turn)'), isTrue,
          reason: '判定结果没交给 _stepTemplate，滑动只会回弹');
    });

    test('放大状态不换模板，捏合时不抢横滑', () {
      final down = body('void _onStageDown(PointerDownEvent e) {', 'void _onStageMove');
      expect(down.contains('_pinch.pointers > 1'), isTrue,
          reason: '双指落下必须放弃横滑，否则捏合的横向分量会连着换好几套');
      expect(down.contains('_zoomed'), isTrue,
          reason: '放大后横拖是看边角，不能当成换模板');
    });

    test('切换走的是同一条 _applySelection，「滑到的就是实际用的」', () {
      final step = body('void _stepTemplate(SwipeTurn turn) {',
          'void _applyIndex(int index) {');
      expect(step.contains('_applyIndex(target)'), isTrue,
          reason: '另写一套赋值会绕过整批/单张的写入规则，导出用的还是旧模板');

      final apply = body('void _applyIndex(int index) {', 'String? _swipeTargetLabel');
      expect(apply.contains('_applySelection(id)'), isTrue,
          reason: '全屏翻页也走它，这里不应用就是「预览换了、结果没换」');
      expect(apply.contains('_schedulePreview()'), isTrue);
      expect(apply.contains('_scheduleFull()'), isFalse,
          reason: '缩略图不随选中变化，全量重算白算二十多张');
      expect(apply.contains('_remember('), isTrue, reason: '滑动换模板也要能撤销');
    });
  });
}
