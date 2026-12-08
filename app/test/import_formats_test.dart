import 'dart:io';

import 'package:camimg/models/photo.dart';
import 'package:camimg/raw/raw_preview.dart';
import 'package:camimg/services/library_service.dart';
import 'package:camimg/services/media_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

/// 第 112 轮：PNG 导入「静默失败」的守卫。
///
/// 症状：同一张图存 PNG 走完系统文件选择器，界面提示「已导入 1 张」，
/// 但照片库里什么都没有。根因不在导入，在**两处白名单**——原生
/// `FilesBridge.PHOTO_EXT` 收 png 并把文件复制进接收目录，`LibraryService`
/// 只认 jpg/jpeg + RAW，刷新时把刚复制进去的 PNG 又跳过了。
///
/// 所以这组测试分两层：先钉住两个白名单逐项相等（防再次分叉），再拿
/// 真实临时目录跑一遍扫描（防集合对了但代码没用它）。
void main() {
  final kotlin = File(
      'android/app/src/main/kotlin/com/camimg/camimg/files/FilesBridge.kt');

  Set<String> nativeExts() {
    final src = kotlin.readAsStringSync();
    final body = RegExp(r'PHOTO_EXT\s*=\s*setOf\(([^)]*)\)').firstMatch(src);
    expect(body, isNotNull, reason: '找不到原生侧 PHOTO_EXT 白名单');
    return RegExp(r'"([a-z0-9]+)"')
        .allMatches(body!.group(1)!)
        .map((m) => m.group(1)!)
        .toSet();
  }

  Set<String> dartExts() => {
        ...LibraryService.commonExts.map((e) => e.substring(1)),
        ...RawPreview.extensions.map((e) => e.substring(1)),
      };

  test('原生导入白名单与照片库扫描白名单逐项一致', () {
    final n = nativeExts();
    final d = dartExts();
    expect(d.difference(n), isEmpty,
        reason: 'Dart 会扫到原生根本不放行的格式（或 Kotlin 少写了）');
    expect(n.difference(d), isEmpty,
        reason: '原生放行了 Dart 扫不到的格式 → 导入后静默消失');
  });

  test('PNG 必须同时出现在两侧白名单里', () {
    expect(nativeExts(), contains('png'));
    expect(LibraryService.commonExts, contains('.png'));
  });

  group('HEIC：先转码再入库', () {
    final src = kotlin.readAsStringSync();

    Set<String> setOf(String name) {
      final body =
          RegExp('$name\\s*=\\s*setOf\\(([^)]*)\\)').firstMatch(src);
      expect(body, isNotNull, reason: '找不到 $name');
      return RegExp(r'"([a-z0-9]+)"')
          .allMatches(body!.group(1)!)
          .map((m) => m.group(1)!)
          .toSet();
    }

    test('heic / heif 走转码集，绝不进扫描白名单', () {
      expect(setOf('TRANSCODE_EXT'), {'heic', 'heif'});
      // 这条是核心：heic 一旦进了 PHOTO_EXT（或 Dart 的 commonExts），
      // 文件会被原样拷进库，然后 Flutter 解不了 → 网格里一张打不开的空白。
      expect(setOf('PHOTO_EXT'), isNot(contains('heic')));
      expect(setOf('PHOTO_EXT'), isNot(contains('heif')));
      expect(LibraryService.commonExts, isNot(contains('.heic')));
      expect(LibraryService.commonExts, isNot(contains('.heif')));
    });

    test('转码集与扫描白名单不相交', () {
      final overlap = setOf('TRANSCODE_EXT').intersection(setOf('PHOTO_EXT'));
      expect(overlap, isEmpty,
          reason: '同一个扩展名走两条路径，$overlap 会被拷进来又转一遍');
    });

    test('转码产物一律写成 .jpg', () {
      expect(src, contains(r'uniqueFile(target, "$stem.jpg")'),
          reason: '产物若保留 .heic，照片库扫描会直接跳过它');
    });

    test('解码必须用软件位图，否则 compress() 会抛异常', () {
      // ImageDecoder 在 API 28+ 可能返回 hardware bitmap，对它压缩会
      // IllegalArgumentException —— 真机上表现为「HEIC 全部导入失败」。
      expect(src, contains('ALLOCATOR_SOFTWARE'));
    });

    test('按 Orientation 真的转像素，不是只改标签', () {
      // 全项目假设「解码出来的像素已经是正的」（导出时 ExifWriter 写死
      // Orientation=1）。只搬标签不转像素 → 竖拍照片导出后躺倒，
      // 而且因为标签是 6、内容也转了，看图软件会再转一次。
      expect(src, contains('Bitmap.createBitmap('),
          reason: '没有真正旋转像素');
      expect(src, contains('ExifInterface.ORIENTATION_ROTATE_90'));
      expect(src, contains('ExifInterface.ORIENTATION_ROTATE_270'));
      expect(src, contains('"1"'),
          reason: '转正之后 Orientation 必须归一为 1');
    });

    test('容器带 irot/imir 时不许再按 EXIF 转一次', () {
      // 实测：一张 irot=3 + Orientation=6 的 HEIC，ImageDecoder 解出来
      // 已经是 1271x921；再按 EXIF 转一次就转回竖的。而把 irot 改成 1
      // （与 EXIF 相反）后，输出与「90° 逆时针」的差是 1.7、与 EXIF 的
      // 差是 63.0 —— 说明解码器**只认容器属性、完全忽略 EXIF**。
      // 所以必须按容器有没有 irot/imir 决定要不要手动转。
      expect(src, contains('hasContainerTransform'));
      expect(src, contains('if (containerTurned)'));
    });

    test('irot 的 0° 不算「已处理方向」', () {
      // sips / 部分编码器对正着的图也写一个 irot=0。把「有盒子」当成
      // 「已转正」会让这类图的 EXIF 方向被丢掉。
      expect(src, contains('buf[p + 8].toInt() and 0x03'));
    });

    test('iprp 不是 FullBox，子节点不能多减 4 字节', () {
      // 这条踩过：把 iprp 当 FullBox 处理（+12）会让整棵 ipco 子树错位，
      // irot 永远找不到 → container 恒为 false → 方向被转两次。
      expect(src, contains('if (type == "meta") p + 12 else p + 8'));
      // 注意别写成 `isNot(contains('type == "meta" || type == "iprp"'))`：
      // 那串也出现在「哪些盒子有子节点」的判断里，是对的，会误报。
      expect(src, isNot(contains('if (type == "meta" || type == "iprp") p + 12')),
          reason: 'iprp 在 ISO 23008-12 里是普通 Box，不是 FullBox');
    });

    test('系统版本不够时要单独报原因', () {
      expect(src, contains('HEIF_MIN_SDK'));
      expect(src, contains('"heifBlocked"'));
    });
  });

  group('导入结果文案', () {
    test('全部是 HEIC 且系统太老，别说成「不是相机格式」', () {
      const r = PhotoImportResult([], ['a.heic', 'b.heic'], heifBlocked: 2);
      expect(r.toastMessage(), contains('Android 9'));
      expect(r.toastMessage(), isNot(contains('相机格式')));
    });

    test('部分成功时把 HEIC 的个数点出来', () {
      const r = PhotoImportResult(
        ['a.jpg', 'b.jpg'],
        ['c.heic', 'notes.txt'],
        heifBlocked: 1,
      );
      expect(r.toastMessage(), contains('已导入 2 张'));
      expect(r.toastMessage(), contains('跳过 2 个'));
      expect(r.toastMessage(), contains('1 个 HEIC'));
    });

    test('与 HEIC 无关时保持原来的说法', () {
      const r = PhotoImportResult(['a.jpg'], ['notes.txt']);
      expect(r.toastMessage(), '已导入 1 张，跳过 1 个（非相机格式或读取失败）');
      expect(const PhotoImportResult(['a.jpg'], []).toastMessage(),
          '已导入 1 张照片');
      expect(const PhotoImportResult([], []).toastMessage(), '没有选中照片');
      expect(const PhotoImportResult([], ['x.txt']).toastMessage(),
          '选中的 1 个文件都不是相机格式');
    });
  });

  group('真实目录扫描', () {
    late Directory tmp;

    setUp(() {
      tmp = Directory.systemTemp.createTempSync('camimg_import_formats_');
      for (final name in [
        'shot.jpg',
        'shot.jpeg',
        'screen.png',
        'raw.arw',
        'notes.txt',
        'noext',
      ]) {
        File('${tmp.path}/$name').writeAsBytesSync([1, 2, 3, 4]);
      }
    });

    tearDown(() {
      if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    });

    test('六类文件里扫出 jpg / jpeg / png / arw 四张', () async {
      final photos = await LibraryService().scan(tmp.path);
      final names = photos.map((p) => p.fileName).toSet();
      expect(names, {
        'shot.jpg',
        'shot.jpeg',
        'screen.png',
        'raw.arw',
      }, reason: 'PNG 被扫描漏掉就是「导入成功但照片库空白」');
      expect(names, isNot(contains('notes.txt')));
      expect(names, isNot(contains('noext')));
    });

    test('PNG 归为非 RAW（直接解码，不走内嵌预览）', () async {
      final photos = await LibraryService().scan(tmp.path);
      final png = photos.firstWhere((p) => p.fileName == 'screen.png');
      expect(png.isRaw, isFalse);
      expect(png.formatLabel, 'PNG');
    });
  });

  test('格式名按扩展名说，不把 PNG 写成 JPEG', () {
    Photo p(String name, PhotoType t) => Photo(
          path: '/sdcard/incoming/$name',
          type: t,
          size: 100,
          modified: DateTime(2026),
        );

    expect(p('a.png', PhotoType.jpeg).formatLabel, 'PNG');
    expect(p('a.PNG', PhotoType.jpeg).formatLabel, 'PNG');
    expect(p('a.jpg', PhotoType.jpeg).formatLabel, 'JPEG');
    expect(p('a.arw', PhotoType.raw).formatLabel, 'RAW');
  });

  test('信息面板与查看器不再硬编码 JPEG 字样', () {
    final info = File('lib/widgets/info_sheet.dart').readAsStringSync();
    final viewer = File('lib/pages/viewer_page.dart').readAsStringSync();
    expect(info, contains('photo.formatLabel'));
    expect(viewer, contains('_photo.formatLabel'));
    expect(viewer, isNot(contains('"RAW" : "JPEG"')));
  });
}
