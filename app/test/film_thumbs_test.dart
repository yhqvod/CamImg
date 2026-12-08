/// 胶片小样调度器的规则测试。
///
/// 真正的小样渲染要靠 Android 上的 `libspektralab_engine.so`，桌面跑不起来，
/// 所以这里测的是**什么时候渲哪一支**——而那几条规则一旦被改坏，用户看到
/// 的就是「拖滑杆一顿一顿」「点了胶片没反应」「二十几张永远填不满」。
///
/// 每条断言都验过「摘掉实现会红」，不是写来实现刚好通过的。
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:camimg/film/film_thumbs.dart';

Future<void> _until(
  bool Function() predicate, {
  int timeoutMs = 2000,
}) async {
  final deadline = DateTime.now().add(Duration(milliseconds: timeoutMs));
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等待超时');
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}

void main() {
  group('ThumbQueue', () {
    test('按给定顺序逐支渲，渲好的不重来', () async {
      final seen = <String>[];
      final queue = ThumbQueue(
        render: (stock) async {
          seen.add(stock);
        },
        tick: Duration.zero,
      );

      queue.setOrder(['a', 'b', 'c']);
      queue.start();
      await _until(() => queue.done.length == 3);
      expect(seen, ['a', 'b', 'c']);

      // 再 start 一次（页面重建会走到这里）不能把三支重渲一遍。
      queue.start();
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(seen, ['a', 'b', 'c']);
      queue.dispose();
    });

    test('主链路在渲的时候一张都不发', () async {
      var busy = true;
      final seen = <String>[];
      final queue = ThumbQueue(
        render: (stock) async {
          seen.add(stock);
        },
        isBusy: () => busy,
        tick: const Duration(milliseconds: 1),
      );

      queue.setOrder(['a']);
      queue.start();
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(seen, isEmpty, reason: '主预览还在渲，小样不该抢 worker');

      busy = false;
      await _until(() => queue.done.isNotEmpty);
      expect(seen, ['a']);
      queue.dispose();
    });

    test('一支失败只放弃这一支，后面继续', () async {
      final queue = ThumbQueue(
        render: (stock) async {
          if (stock == 'b') throw StateError('这一支渲不出来');
        },
        tick: Duration.zero,
      );

      queue.setOrder(['a', 'b', 'c']);
      queue.start();
      await _until(() => queue.done.length == 2 && queue.failed.length == 1);
      expect(queue.done, {'a', 'c'});
      expect(queue.failed, {'b'});
      // 失败的不再进队，否则队列会永远卡在同一支上。
      expect(queue.needs('b'), isFalse);
      queue.dispose();
    });

    test('换顺序之后下一张跟新队首走', () async {
      final seen = <String>[];
      late ThumbQueue queue;
      queue = ThumbQueue(
        render: (stock) async {
          seen.add(stock);
          if (seen.length == 1) {
            // 用户在第一张渲完后点了第四支：它应该插到最前面。
            queue.setOrder(['d', 'c', 'a', 'b']);
          }
        },
        tick: Duration.zero,
      );

      queue.setOrder(['a', 'b', 'c', 'd']);
      queue.start();
      await _until(() => queue.done.length == 4);
      // d 渲完之后剩下的顺序是 c（d 后面）、b；a 已经渲过被跳过。
      expect(seen, ['a', 'd', 'c', 'b']);
      queue.dispose();
    });

    test('pause 之后停手，start 接着渲', () async {
      var blocked = false;
      final seen = <String>[];
      late ThumbQueue queue;
      queue = ThumbQueue(
        render: (stock) async {
          seen.add(stock);
          if (blocked) {
            // 模拟页面切走：这一支渲完就不该再有下一支。
            queue.pause();
          }
        },
        tick: Duration.zero,
      );

      blocked = true;
      queue.setOrder(['a', 'b', 'c']);
      queue.start();
      await _until(() => seen.length == 1);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(seen, ['a']);

      blocked = false;
      queue.start();
      await _until(() => queue.done.length == 3);
      expect(seen, ['a', 'b', 'c']);
      queue.dispose();
    });

    test('换源图之后所有胶片重新算', () async {
      var run = 0;
      final queue = ThumbQueue(
        render: (stock) async {
          run++;
        },
        tick: Duration.zero,
      );

      queue.setOrder(['a', 'b']);
      queue.start();
      await _until(() => queue.done.length == 2);
      expect(run, 2);

      queue.reset();
      expect(queue.done, isEmpty);
      queue.setOrder(['a', 'b']);
      queue.start();
      await _until(() => queue.done.length == 2);
      expect(run, 4);
      queue.dispose();
    });
  });

  group('接线守卫', () {
    // 这几条读源码而不是跑行为：它们要防的是「以后有人图省事把缩略图塞回
    // 主会话」这类改动，而那种改动在 Dart 层跑得通、只会让真机变卡/漏内存。
    String source(String path) {
      final file = File(path);
      expect(file.existsSync(), isTrue, reason: '找不到 $path');
      return file.readAsStringSync();
    }

    test('每支胶片的临时会话必须释放', () {
      final src = source('lib/film/film_worker.dart');
      final start = src.indexOf("case 'thumb':");
      expect(start, greaterThan(0), reason: 'worker 里没有 thumb 分支');
      final end = src.indexOf("case 'close':", start);
      final body = src.substring(start, end);
      expect(
        body.contains('one.dispose()'),
        isTrue,
        reason: '临时会话不释放，25 支胶片就是 25 个会话常驻，真机会 OOM',
      );
      expect(
        body.contains('finally'),
        isTrue,
        reason: '释放必须写在 finally 里：渲染抛异常时也要回收',
      );
      expect(
        body.contains('session'),
        isFalse,
        reason: 'thumb 不许碰主会话——那是用户正在调的那支胶片',
      );
    });

    test('缩略图用中性配方，不带用户参数', () {
      final src = source('lib/film/film_developer.dart');
      final start = src.indexOf('Future<ui.Image?> renderStockThumb');
      expect(start, greaterThan(0), reason: '找不到 renderStockThumb');
      final body = src.substring(start, (start + 1400).clamp(0, src.length));
      expect(
        body.contains('FilmSettings.fromSchema(info.schema)'),
        isTrue,
        reason: '小样必须从引擎 schema 的默认值起：'
            '换成空表就等于用一套猜出来的默认，画面和主预览对不上',
      );
      expect(
        body.contains('_settings'),
        isFalse,
        reason: '把当前 _settings 传给小样，会让 25 张跟着每个滑杆重算',
      );
      expect(
        body.contains('withFilm(stock'),
        isTrue,
        reason: '小样必须按目标胶片配相纸，否则黑白胶片会配上彩色相纸',
      );
    });

    test('胶片卡片画的是小样而不是色块', () {      final src = source('lib/pages/film_page.dart');
      expect(
        src.contains('thumb: _thumbs[films[i].id]'),
        isTrue,
        reason: '胶片卡片没拿到小样，等于这功能没接上',
      );
      expect(
        src.contains('RawImage(image: thumb, fit: BoxFit.cover)'),
        isTrue,
        reason: '卡片里必须真的把这张图画出来',
      );
      // 色块保留成占位是对的，但不能是唯一显示的东西。
      expect(
        src.contains('else if (stock.iso != null)'),
        isTrue,
        reason: '没渲好之前应当回退到原来的 ISO 色卡，而不是空白',
      );
    });

    test('胶片栏只画当前分类，不再一次铺 121 支', () {
      final src = source('lib/pages/film_page.dart');
      final start = src.indexOf('List<Widget> _filmPickers');
      final end = src.indexOf('List<Widget> _printPickers', start);
      expect(start, greaterThan(0), reason: '找不到 _filmPickers');
      expect(end, greaterThan(start), reason: '找不到 _printPickers');
      final body = src.substring(start, end);
      expect(
        body.contains('final films = _films;'),
        isTrue,
        reason: '卡片列表必须取过滤后的这一份，否则分类胶囊只是个装饰',
      );
      expect(
        body.contains('itemCount: films.length'),
        isTrue,
        reason: '列表长度要跟着分类走',
      );
      expect(
        body.contains('papersFor'),
        isFalse,
        reason: '相纸归打印栏：混在胶片栏会把分类胶囊挤出面板可视区',
      );
      expect(
        src.contains('f.collectionZh == _filmCategory'),
        isTrue,
        reason: '分类过滤必须真的按归属筛，而不是把整张表都画出来',
      );
      // 小样队列也得跟着分类走：拿全表算窗口，会给看不见的分类渲小样，
      // 白白占掉 worker 与内存。
      final windowStart = src.indexOf('List<String> _windowOrder');
      final windowEnd = src.indexOf('Future<void> _renderThumb', windowStart);
      expect(windowStart, greaterThan(0), reason: '找不到 _windowOrder');
      final window = src.substring(windowStart, windowEnd);
      expect(
        window.contains('final films = _films;'),
        isTrue,
        reason: '小样窗口必须按过滤后的列表算',
      );
    });

    test('相纸画在打印栏，和参考应用的入口一致', () {
      final src = source('lib/pages/film_page.dart');
      expect(
        src.contains('if (_panel == FilmPanel.print) ..._printPickers(t)'),
        isTrue,
        reason: '打印栏没有相纸入口，用户只能回胶片栏找',
      );
      final start = src.indexOf('List<Widget> _printPickers');
      final body = src.substring(start, (start + 1800).clamp(0, src.length));
      expect(body.contains('papersFor'), isTrue, reason: '打印栏里要真的列出相纸');
      expect(
        body.contains('_dev.setPrint'),
        isTrue,
        reason: '点了相纸得真的换相纸，不能只是画出来',
      );
    });
  });
}
