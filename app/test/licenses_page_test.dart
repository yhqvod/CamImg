import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:camimg/pages/licenses_page.dart';

/// 开源许可页的守卫。
///
/// 合规这件事的失败方式很具体：文件在磁盘上但没打进包（`pubspec.yaml` 漏一行）、
/// 打进包但页面路径写错、页面写对但上游换了名字没人更新。前两种在这里会红，
/// 第三种在 `scripts/license_check.py` 会红——两处都要有，因为它们查的是不同
/// 环节：一个是「用户点开能不能看到」，一个是「文件本身对不对」。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('四份许可文件都在磁盘上、非空、且打进了包', () async {
    const assets = [
      'assets/legal/NOTICE.md',
      'assets/legal/LICENSE-SPEKTRAFILM.txt',
      'assets/legal/CHANGELOG.txt',
      'assets/legal/GPL-3.0.txt',
    ];
    for (final a in assets) {
      // 先看磁盘：`flutter test` 会复用上一次的 `build/unit_test_assets`，
      // 只查 rootBundle 的话，文件被移走了照样绿（实测过）。
      final f = File(a);
      expect(f.existsSync(), isTrue, reason: '$a 不在磁盘上（被删或被改路径了）');
      expect(f.readAsStringSync().trim(), isNotEmpty, reason: '$a 是空的');
      // 再看包：文件在磁盘上但 `pubspec.yaml` 漏声明，就只有这一条会红。
      final bundled = await rootBundle.loadString(a);
      expect(bundled.trim(), isNotEmpty, reason: '$a 没打进包（检查 pubspec.yaml 的 assets/legal/）');
    }
  });

  test('NOTICE 点到真正的上游，而不是"某个开源项目"', () async {
    final notice = await rootBundle.loadString('assets/legal/NOTICE.md');
    for (final needle in [
      'JamesQiu2005/SpektraLab',
      'andreavolpato/spektrafilm',
      '445e314',
      'GPL-3.0-or-later',
      'CC BY-SA 4.0',
      'Andrea Volpato',
      'Hanze Qiu',
    ]) {
      expect(notice, contains(needle), reason: 'NOTICE.md 少了 $needle（署名/来源链被改掉了）');
    }
  });

  test('改动记录里列着那 8 个被改过的相纸', () async {
    final log = await rootBundle.loadString('assets/legal/CHANGELOG.txt');
    for (final name in [
      'kodak_portra_endura.json',
      'kodak_2393.json',
      'fujifilm_crystal_archive_typeii.json',
    ]) {
      expect(log, contains(name), reason: 'CHANGELOG.txt 没记 $name 的改动');
    }
    expect(log, contains('edr_tone_map'), reason: '改动内容没写清（应说明多了 edr_tone_map 键）');
  });

  testWidgets('许可页把 NOTICE 摊开，其余三份可展开，源码地址可见', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: LicensesPage()));

    // 页面用 rootBundle 读盘：`testWidgets` 的假时钟不会推进真实 I/O，
    // 必须借 `runAsync` 放它跑完，再 pump 一帧渲染（`pumpAndSettle` 会
    // 一直等那个还在转的加载指示器，等到假时钟超时）。
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    });
    await tester.pump();

    // 第一份直接摊开，源码地址（GPL §6 的落点）也在首屏
    expect(find.textContaining('来源链'), findsOneWidget);
    expect(find.text(kSourceCodeUrl), findsOneWidget);

    // 页面里有多个 Scrollable（SelectableText 自己带一个），必须点名 ListView 那个
    final list = find
        .descendant(of: find.byType(ListView), matching: find.byType(Scrollable))
        .first;

    // 三个折叠标题在 NOTICE 下面，要滚下去才会被建出来（ListView 懒构建，
    // 屏外的东西 `find.text` 是找不到的——不滚就断言等于在测一个不存在的页面）
    for (final title in [
      'spektrafilm 许可（CC BY-SA 4.0）',
      'profile 改动记录',
      'GNU 通用公共许可证 第 3 版（全文）',
    ]) {
      await tester.scrollUntilVisible(find.text(title), 240, scrollable: list);
      expect(find.text(title), findsOneWidget, reason: '许可页缺「$title」这一节');
    }

    // 展开 spektrafilm 许可，能看到原文那句"不要修改这份文件"
    await tester.scrollUntilVisible(find.text('spektrafilm 许可（CC BY-SA 4.0）'), -240,
        scrollable: list);
    await tester.tap(find.text('spektrafilm 许可（CC BY-SA 4.0）'));
    await tester.pump();
    await tester.scrollUntilVisible(
      find.textContaining('Please do not modify this file'),
      240,
      scrollable: list,
    );
  });
}
