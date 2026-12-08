import 'package:flutter_test/flutter_test.dart';

import 'package:camimg/models/photo.dart';
import 'package:camimg/raw/exif_reader.dart';
import 'package:camimg/services/camera_project.dart';

CameraShot _shot(String path, String camera, DateTime taken) =>
    CameraShot(path: path, camera: camera, taken: taken);

void main() {
  group('相机名归一化', () {
    test('Make 是 Model 前缀时不重复拼接', () {
      expect(CameraProjectPlanner.cameraLabel('Canon', 'Canon EOS R5'),
          'Canon EOS R5');
      expect(CameraProjectPlanner.cameraLabel('NIKON CORPORATION', 'NIKON Z 8'),
          'NIKON Z 8');
    });

    test('Make 与 Model 互不包含时拼接', () {
      // 索尼机身的 Model 里不含品牌（ILCE-7M4），补上品牌更好认。
      expect(CameraProjectPlanner.cameraLabel('SONY', 'ILCE-7M4'), 'SONY ILCE-7M4');
      expect(CameraProjectPlanner.cameraLabel('FUJIFILM', 'X-T5'), 'FUJIFILM X-T5');
    });

    test('只有一边时用有的那一半，都没有则落到未知相机', () {
      expect(CameraProjectPlanner.cameraLabel('SONY', null), 'SONY');
      expect(CameraProjectPlanner.cameraLabel(null, 'ILCE-7M4'), 'ILCE-7M4');
      expect(CameraProjectPlanner.cameraLabel('', '   '),
          CameraProjectPlanner.unknownCamera);
      expect(CameraProjectPlanner.cameraLabel(null, null),
          CameraProjectPlanner.unknownCamera);
    });
  });

  group('EXIF 日期解析', () {
    test('冒号分隔的标准格式能解析', () {
      final t = CameraProjectPlanner.parseExifDate('2026:11:12 10:20:30');
      expect(t, DateTime(2026, 11, 12, 10, 20, 30));
    });

    test('非法或缺失的格式返回 null', () {
      expect(CameraProjectPlanner.parseExifDate(null), isNull);
      expect(CameraProjectPlanner.parseExifDate(''), isNull);
      expect(CameraProjectPlanner.parseExifDate('2026:11:12'), isNull);
      expect(CameraProjectPlanner.parseExifDate('abcd:ef:gh 00:00:00'), isNull);
      expect(CameraProjectPlanner.parseExifDate('2026:13:12 10:20:30'), isNull);
      expect(CameraProjectPlanner.parseExifDate('2026:11:12 99:20:30'), isNull);
    });
  });

  group('按相机 + 拍摄日分组', () {
    final day1 = DateTime(2026, 11, 12, 9, 0);
    final day2 = DateTime(2026, 11, 11, 15, 30);

    test('同一台相机同一天归到一个工程', () {
      final projects = CameraProjectPlanner.group([
        _shot('/a/1.ARW', 'ILCE-7M4', day1),
        _shot('/a/2.ARW', 'ILCE-7M4', day1.add(const Duration(hours: 2))),
        _shot('/a/3.ARW', 'ILCE-7M4', day2),
      ]);
      expect(projects.length, 2);
      final today = projects.firstWhere((p) => p.camera == 'ILCE-7M4' && p.day.day == 12);
      expect(today.count, 2);
      // 组内按拍摄时间正序，封面自然是最早的一张。
      expect(today.paths.first, '/a/1.ARW');
    });

    test('同一天不同相机拆成两个工程', () {
      final projects = CameraProjectPlanner.group([
        _shot('/a/1.jpg', 'ILCE-7M4', day1),
        _shot('/b/1.jpg', 'X-T5', day1),
      ]);
      expect(projects.length, 2);
      expect(projects.map((p) => p.camera).toSet(), {'ILCE-7M4', 'X-T5'});
    });

    test('日期倒序、同日张数多的在前', () {
      final projects = CameraProjectPlanner.group([
        _shot('/a/1.jpg', 'X-T5', day2),
        _shot('/b/1.jpg', 'ILCE-7M4', day1),
        _shot('/b/2.jpg', 'ILCE-7M4', day1),
      ]);
      expect(projects.first.day, DateTime(2026, 11, 12));
      expect(projects.last.camera, 'X-T5');
    });

    test('minPhotos 能过滤掉零散单张', () {
      final shots = [
        _shot('/a/1.jpg', 'ILCE-7M4', day1),
        _shot('/a/2.jpg', 'ILCE-7M4', day1),
        _shot('/b/1.jpg', 'X-T5', day2),
      ];
      expect(CameraProjectPlanner.group(shots).length, 2);
      expect(CameraProjectPlanner.group(shots, minPhotos: 2).length, 1);
    });
  });

  group('工程 id 与名称', () {
    test('同一相机同一天 id 稳定，换天或换机就不同', () {
      final day = DateTime(2026, 11, 12, 9, 0);
      final a = CameraProjectPlanner.projectId('ILCE-7M4', day);
      final b = CameraProjectPlanner.projectId('ILCE-7M4', DateTime(2026, 11, 12, 23, 0));
      final c = CameraProjectPlanner.projectId('ILCE-7M4', DateTime(2026, 11, 13));
      final d = CameraProjectPlanner.projectId('X-T5', day);
      expect(a, b, reason: '同一天不同时刻应归到同一个 id');
      expect(a, isNot(c));
      expect(a, isNot(d));
      expect(a, startsWith('cam_'));
    });

    test('分组产出的 id 与直接计算一致，可重复运行', () {
      final day = DateTime(2026, 11, 12, 9, 0);
      final shots = [_shot('/a/1.jpg', 'ILCE-7M4', day)];
      final p1 = CameraProjectPlanner.group(shots).single;
      final p2 = CameraProjectPlanner.group(shots).single;
      expect(p1.id, p2.id);
      expect(p1.id, CameraProjectPlanner.projectId('ILCE-7M4', day));
    });

    test('名称同年只显示月日，跨年补年份', () {
      final now = DateTime(2026, 11, 12);
      expect(
        CameraProjectPlanner.projectName('ILCE-7M4', DateTime(2026, 11, 12), now: now),
        'ILCE-7M4 · 11月12日',
      );
      expect(
        CameraProjectPlanner.projectName('ILCE-7M4', DateTime(2025, 3, 4), now: now),
        'ILCE-7M4 · 2025年3月4日',
      );
    });
  });

  group('读 EXIF 组装拍摄记录', () {
    Photo photo(String path, DateTime modified) => Photo(
          path: path,
          type: PhotoType.jpeg,
          size: 1024,
          modified: modified,
        );

    test('优先用 EXIF 拍摄时间，缺相机时归到未知相机', () async {
      final shots = await CameraProjectPlanner.readShots(
        [
          photo('/a/1.jpg', DateTime(2026, 1, 1)),
          photo('/a/2.jpg', DateTime(2026, 1, 2)),
        ],
        readExif: (path) async => path.endsWith('1.jpg')
            ? const ExifData(make: 'SONY', model: 'ILCE-7M4', dateTimeOriginal: '2026:11:12 10:00:00')
            : const ExifData(),
      );
      expect(shots[0].camera, 'SONY ILCE-7M4');
      expect(shots[0].taken, DateTime(2026, 11, 12, 10));
      expect(shots[1].camera, CameraProjectPlanner.unknownCamera);
      // 没有 EXIF 日期时退回文件修改时间。
      expect(shots[1].taken, DateTime(2026, 1, 2));
    });

    test('EXIF 相机型号相同但 Make 不同，按归一化后的名字分组', () async {
      final shots = await CameraProjectPlanner.readShots(
        [photo('/a/1.jpg', DateTime(2026, 11, 12)), photo('/a/2.jpg', DateTime(2026, 11, 12))],
        readExif: (path) async => path.endsWith('1.jpg')
            ? const ExifData(make: 'Canon', model: 'Canon EOS R5', dateTimeOriginal: '2026:11:12 08:00:00')
            : const ExifData(model: 'Canon EOS R5', dateTimeOriginal: '2026:11:12 09:00:00'),
      );
      final projects = CameraProjectPlanner.group(shots);
      expect(projects.length, 1);
      expect(projects.single.name, contains('Canon EOS R5'));
    });
  });
}
