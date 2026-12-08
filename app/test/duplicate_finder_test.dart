import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

import 'package:camimg/models/photo.dart';
import 'package:camimg/services/duplicate_finder.dart';

Photo _photo(File file, {DateTime? modified}) => Photo(
      path: file.path,
      type: PhotoType.jpeg,
      size: file.lengthSync(),
      modified: modified ?? DateTime(2026, 11, 12),
    );

void main() {
  late Directory dir;

  setUp(() => dir = Directory.systemTemp.createTempSync('camimg_dup'));
  tearDown(() {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  File write(String name, List<int> bytes) {
    final f = File('${dir.path}/$name');
    f.writeAsBytesSync(bytes);
    return f;
  }

  test('大小和内容相同会归为一组，默认保留最新那张', () async {
    final bytes = List<int>.generate(200000, (i) => i % 251);
    final newest = write('a.jpg', bytes)
      ..setLastModifiedSync(DateTime(2026, 11, 12, 10));
    final older = write('b.jpg', bytes)
      ..setLastModifiedSync(DateTime(2026, 11, 11, 10));

    final groups = await DuplicateFinder.find([
      _photo(newest, modified: DateTime(2026, 11, 12, 10)),
      _photo(older, modified: DateTime(2026, 11, 11, 10)),
    ]);

    expect(groups.length, 1);
    expect(groups.first.count, 2);
    expect(groups.first.keep.path, newest.path);
    expect(groups.first.removable.single.path, older.path);
    expect(groups.first.wastedBytes, bytes.length);
  });

  test('大小相同但内容不同不会误判', () async {
    final a = write('a.jpg', List<int>.filled(100000, 1));
    final b = write('b.jpg', List<int>.filled(100000, 2));

    expect(await DuplicateFinder.find([_photo(a), _photo(b)]), isEmpty);
  });

  test('大小不同直接跳过，不做无谓读取', () async {
    final a = write('a.jpg', List<int>.filled(100000, 7));
    final b = write('b.jpg', List<int>.filled(100001, 7));

    expect(await DuplicateFinder.find([_photo(a), _photo(b)]), isEmpty);
  });

  test('三张重复只留一张，可省空间按两张算', () async {
    final bytes = List<int>.generate(120000, (i) => (i * 7) % 253);
    final files = [
      write('a.jpg', bytes)..setLastModifiedSync(DateTime(2026, 11, 10)),
      write('b.jpg', bytes)..setLastModifiedSync(DateTime(2026, 11, 12)),
      write('c.jpg', bytes)..setLastModifiedSync(DateTime(2026, 11, 11)),
    ];

    final groups = await DuplicateFinder.find([
      _photo(files[0], modified: DateTime(2026, 11, 10)),
      _photo(files[1], modified: DateTime(2026, 11, 12)),
      _photo(files[2], modified: DateTime(2026, 11, 11)),
    ]);

    expect(groups.length, 1);
    expect(groups.first.count, 3);
    expect(groups.first.keep.path, files[1].path, reason: '应该保留 11-12 那张');
    expect(groups.first.wastedBytes, bytes.length * 2);
  });

  test('只有一张照片时不产生分组', () async {
    final a = write('a.jpg', List<int>.filled(50000, 3));
    expect(await DuplicateFinder.find([_photo(a)]), isEmpty);
  });

  test('文件不存在或读不了时跳过，不影响其它组', () async {
    final bytes = List<int>.generate(80000, (i) => i % 97);
    final a = write('a.jpg', bytes);
    final b = write('b.jpg', bytes);
    final gone = File('${dir.path}/missing.jpg');

    final groups = await DuplicateFinder.find([
      _photo(a),
      _photo(b),
      Photo(
        path: gone.path,
        type: PhotoType.jpeg,
        size: bytes.length,
        modified: DateTime(2026, 11, 12),
      ),
    ]);

    expect(groups.length, 1);
    expect(groups.first.count, 2);
  });
}
