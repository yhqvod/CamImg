import 'package:flutter_test/flutter_test.dart';

import 'package:camimg/models/album.dart';
import 'package:camimg/services/album_store.dart';

Album _album(String id, {List<String> photos = const [], String? cover}) => Album(
      id: id,
      name: '相册 $id',
      createdAt: DateTime(2026, 11, 12),
      photoPaths: photos,
      coverPath: cover,
    );

void main() {
  test('封面写进 JSON 后能完整往返', () {
    final a = _album('a', photos: ['/p/1.jpg', '/p/2.jpg'], cover: '/p/2.jpg');
    final back = Album.fromJson(a.toJson());
    expect(back.coverPath, '/p/2.jpg');
    expect(back.photoPaths, a.photoPaths);
  });

  test('旧数据没有 coverPath 时读成 null，不影响其它字段', () {
    final back = Album.fromJson(<String, dynamic>{
      'id': 'old',
      'name': '旧相册',
      'createdAt': '2026-11-01T10:00:00.000',
      'photoPaths': ['/p/1.jpg'],
    });
    expect(back.coverPath, isNull);
    expect(back.name, '旧相册');
    expect(back.photoPaths, ['/p/1.jpg']);
  });

  test('空字符串封面按未设置处理', () {
    final back = Album.fromJson(<String, dynamic>{
      'id': 'x',
      'name': 'x',
      'photoPaths': ['/p/1.jpg'],
      'coverPath': '',
    });
    expect(back.coverPath, isNull);
  });

  test('默认封面取第一张，手动封面优先，空相册没有封面', () {
    expect(_album('a', photos: ['/p/1.jpg', '/p/2.jpg']).effectiveCover,
        '/p/1.jpg');
    expect(
        _album('b', photos: ['/p/1.jpg'], cover: '/p/9.jpg').effectiveCover,
        '/p/9.jpg');
    expect(_album('c').effectiveCover, isNull);
  });

  test('clearCover 能清空封面，普通 copyWith 不动封面', () {
    final a = _album('a', photos: ['/p/1.jpg'], cover: '/p/1.jpg');
    expect(a.copyWith(name: '新名字').coverPath, '/p/1.jpg');
    expect(a.copyWith(clearCover: true).coverPath, isNull);
    expect(a.copyWith(clearCover: true).name, a.name);
  });

  test('相册排序：上移、下移、越界都正确', () {
    final list = [_album('a'), _album('b'), _album('c')];

    expect(AlbumStore.reordered(list, 'b', -1).map((e) => e.id).toList(),
        ['b', 'a', 'c']);
    expect(AlbumStore.reordered(list, 'b', 1).map((e) => e.id).toList(),
        ['a', 'c', 'b']);
    // 边界不动
    expect(AlbumStore.reordered(list, 'a', -1).map((e) => e.id).toList(),
        ['a', 'b', 'c']);
    expect(AlbumStore.reordered(list, 'c', 1).map((e) => e.id).toList(),
        ['a', 'b', 'c']);
    // 找不到也不炸
    expect(AlbumStore.reordered(list, 'zzz', 1).map((e) => e.id).toList(),
        ['a', 'b', 'c']);
  });

  test('排序返回新列表，不改原列表', () {
    final list = [_album('a'), _album('b')];
    final next = AlbumStore.reordered(list, 'b', -1);
    expect(list.map((e) => e.id).toList(), ['a', 'b']);
    expect(next.map((e) => e.id).toList(), ['b', 'a']);
  });

  group('拖拽排序（movedTo 用目标索引，与 onReorderItem 对齐）', () {
    List<String> ids(List<Album> l) => l.map((e) => e.id).toList();

    test('往后拖：索引是「移除后插入的位置」，不再自己减一', () {
      final list = [_album('a'), _album('b'), _album('c')];
      expect(ids(AlbumStore.movedTo(list, 0, 2)), ['b', 'c', 'a']);
      expect(ids(AlbumStore.movedTo(list, 0, 1)), ['b', 'a', 'c']);
    });

    test('往前拖', () {
      final list = [_album('a'), _album('b'), _album('c')];
      expect(ids(AlbumStore.movedTo(list, 2, 0)), ['c', 'a', 'b']);
      expect(ids(AlbumStore.movedTo(list, 1, 0)), ['b', 'a', 'c']);
    });

    test('原地拖、oldIndex 越界都原样返回', () {
      final list = [_album('a'), _album('b'), _album('c')];
      expect(ids(AlbumStore.movedTo(list, 1, 1)), ['a', 'b', 'c']);
      expect(ids(AlbumStore.movedTo(list, -1, 0)), ['a', 'b', 'c']);
      expect(ids(AlbumStore.movedTo(list, 5, 0)), ['a', 'b', 'c']);
    });

    test('newIndex 超出末尾时按末尾处理，不抛异常', () {
      final list = [_album('a'), _album('b'), _album('c')];
      expect(ids(AlbumStore.movedTo(list, 0, 9)), ['b', 'c', 'a']);
    });

    test('不改动传入的列表', () {
      final list = [_album('a'), _album('b'), _album('c')];
      AlbumStore.movedTo(list, 2, 0);
      expect(ids(list), ['a', 'b', 'c']);
    });

    test('拖拽后落盘的顺序能被 load 读回（序列化往返）', () {
      final list = [_album('a'), _album('b'), _album('c')];
      final next = AlbumStore.movedTo(list, 0, 2);
      final json = next.map((e) => e.toJson()).toList();
      final back = json.map(Album.fromJson).toList();
      expect(ids(back), ['b', 'c', 'a']);
    });
  });
}
