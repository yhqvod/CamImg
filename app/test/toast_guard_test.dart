import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 「删了照片，底部提示一直不走」这一类 bug 的静态守卫。
///
/// 根因不在某一行写错，而在于用了 `SnackBar`：它的自动关闭计时器由
/// `ScaffoldMessenger` 内部维护，实测会因为一次状态异常而**再也不建**，
/// 之后这个页面上的所有提示都常驻。照片库和大图页的所有提示因此改成了
/// `InlineToastBar`（计时器归 State 的 `Timer` 管，到点必走）。
///
/// 这条测试盯的是「别再换回 SnackBar」。它不能证明提示真的会消失，但能
/// 保证那个**已经知道会坏**的机制不会悄悄回来——换回去时没人会记得这段历史。
void main() {
  final files = {
    'lib/pages/gallery_page.dart': '照片库（删除 / 导入 / 批量操作都在这里提示）',
    'lib/pages/viewer_page.dart': '大图页（删除、导出、分享）',
  };

  for (final entry in files.entries) {
    test('${entry.key} 不用 SnackBar —— ${entry.value}', () {
      final src = File(entry.key).readAsStringSync();
      // 只看代码行：注释里会解释「当初为什么用 SnackBar」，那是要留下的
      // 来龙去脉，不该被这条守卫当成违规。
      final code = src
          .split('\n')
          .where((l) => !l.trimLeft().startsWith('//'))
          .join('\n');
      expect(code.contains('showSnackBar'), isFalse,
          reason: 'SnackBar 的计时器会「一坏到底」，删除提示会常驻；'
              '改用 InlineToastBar，计时器由 State 的 Timer 管');
      expect(code.contains('SnackBar('), isFalse,
          reason: '同上：连构造都不该出现，避免有人只换了一半');
      // 有提示就一定得有一段「到点自己收起」的代码。
      expect(code.contains('InlineToastBar('), isTrue,
          reason: '提示条本体要挂到界面上，不然用户看不到任何反馈');
      expect(code.contains('Timer('), isTrue,
          reason: '自己拿 Timer 托底，这是换掉 SnackBar 的全部意义');
      expect(code.contains('_toastTimer?.cancel()'), isTrue,
          reason: '新提示要顶掉旧计时器；不 cancel 的话上一条会在中途把新的一条收走');
    });
  }
}
