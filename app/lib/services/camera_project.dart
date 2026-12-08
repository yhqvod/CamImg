import '../models/photo.dart';
import '../raw/exif_reader.dart';
import 'album_store.dart';

/// 一张照片的拍摄归属：哪台相机、哪一天拍的。
class CameraShot {
  final String path;
  final String camera;
  final DateTime taken;

  const CameraShot({
    required this.path,
    required this.camera,
    required this.taken,
  });
}

/// 一个自动工程：同一台相机在同一天拍的一组照片。
///
/// 相机每次开新的一天（或换卡）都会新建一个目录，所以「相机 + 拍摄日」
/// 基本等价于外拍时说的一个工程；id 由这两项决定，重复运行不会建出重复相册。
class CameraProject {
  final String id;
  final String name;
  final String camera;
  final DateTime day;
  final List<String> paths;

  const CameraProject({
    required this.id,
    required this.name,
    required this.camera,
    required this.day,
    required this.paths,
  });

  int get count => paths.length;

  /// 工程里最早的一张，用作封面候选。
  String get cover => paths.first;
}

/// 按相机自动建工程的纯逻辑 + 落地。
class CameraProjectPlanner {
  /// 完全读不到相机信息时的兜底名称。
  static const String unknownCamera = '未知相机';

  /// EXIF 里 Make 常常是 Model 的前缀（SONY / ILCE-7M4、Canon / Canon EOS R5），
  /// 直接拼起来会出现「SONY SONY ILCE-7M4」这种重复，所以先做一次归一化。
  ///
  /// 尼康更绕：Make 是 `NIKON CORPORATION`，Model 是 `NIKON Z 8`，整串前缀对不上，
  /// 所以退一步用品牌首词判断。
  static String cameraLabel(String? make, String? model) {
    final m = (make ?? '').trim();
    final d = (model ?? '').trim();
    if (d.isEmpty) return m.isEmpty ? unknownCamera : m;
    if (m.isEmpty) return d;
    final lowerModel = d.toLowerCase();
    final lowerMake = m.toLowerCase();
    if (lowerModel.startsWith(lowerMake) || lowerModel.contains(lowerMake)) {
      return d;
    }
    final brand = lowerMake.split(RegExp(r'\s+')).first;
    if (brand.isNotEmpty && lowerModel.contains(brand)) return d;
    return '$m $d';
  }

  /// EXIF 日期形如 `2026:11:12 10:20:30`，不是 ISO 格式，得自己拆。
  static DateTime? parseExifDate(String? raw) {
    final text = (raw ?? '').trim();
    if (text.length < 19) return null;
    final date = text.substring(0, 10).split(RegExp(r'[:\-/]'));
    if (date.length != 3) return null;
    final y = int.tryParse(date[0]);
    final mo = int.tryParse(date[1]);
    final d = int.tryParse(date[2]);
    if (y == null || mo == null || d == null) return null;
    if (mo < 1 || mo > 12 || d < 1 || d > 31) return null;
    final time = text.substring(11, 19).split(':');
    final h = time.length == 3 ? (int.tryParse(time[0]) ?? 0) : 0;
    final mi = time.length == 3 ? (int.tryParse(time[1]) ?? 0) : 0;
    final s = time.length == 3 ? (int.tryParse(time[2]) ?? 0) : 0;
    if (h < 0 || h > 23 || mi < 0 || mi > 59 || s < 0 || s > 59) return null;
    return DateTime(y, mo, d, h, mi, s);
  }

  static String dayKey(DateTime t) =>
      '${t.year}-${t.month.toString().padLeft(2, '0')}-${t.day.toString().padLeft(2, '0')}';

  /// FNV-1a 32 位：只用来生成稳定 id，不做安全用途。
  static int stableHash(String text) {
    var hash = 0x811C9DC5;
    for (final unit in text.codeUnits) {
      hash ^= unit & 0xFF;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash;
  }

  static String projectId(String camera, DateTime day) =>
      'cam_${stableHash('$camera|${dayKey(day)}').toRadixString(16).padLeft(8, '0')}';

  /// 同一年只显示月日，跨年补上年份，避免「11月12日」出现两份。
  static String projectName(String camera, DateTime day, {DateTime? now}) {
    final today = now ?? DateTime.now();
    final md = '${day.month}月${day.day}日';
    return day.year == today.year
        ? '$camera · $md'
        : '$camera · ${day.year}年$md';
  }

  /// 纯分组：按「相机 + 拍摄日」聚合，按日期倒序、同日内张数多的在前。
  ///
  /// [minPhotos] 用来过滤零散单张（比如只补拍了一张），默认不过滤。
  static List<CameraProject> group(
    List<CameraShot> shots, {
    int minPhotos = 1,
    DateTime? now,
  }) {
    final buckets = <String, List<CameraShot>>{};
    for (final s in shots) {
      final key = '${s.camera}|${dayKey(s.taken)}';
      buckets.putIfAbsent(key, () => <CameraShot>[]).add(s);
    }

    final projects = <CameraProject>[];
    for (final entry in buckets.entries) {
      final list = entry.value;
      if (list.length < minPhotos) continue;
      // 组内按拍摄时间正序：封面自然是最早拍的那张。
      list.sort((a, b) => a.taken.compareTo(b.taken));
      final first = list.first;
      final camera = first.camera;
      final day = DateTime(first.taken.year, first.taken.month, first.taken.day);
      projects.add(CameraProject(
        id: projectId(camera, day),
        name: projectName(camera, day, now: now),
        camera: camera,
        day: day,
        paths: list.map((s) => s.path).toList(growable: false),
      ));
    }

    projects.sort((a, b) {
      final byDay = b.day.compareTo(a.day);
      if (byDay != 0) return byDay;
      final byCount = b.count.compareTo(a.count);
      if (byCount != 0) return byCount;
      return a.camera.compareTo(b.camera);
    });
    return projects;
  }

  /// 读 EXIF 得到每张照片的相机与日期；读不到相机时归到「未知相机」。
  ///
  /// 日期优先用 EXIF 的拍摄时间，没有就退回文件修改时间（相机推送时会保留拍摄时间）。
  static Future<List<CameraShot>> readShots(
    List<Photo> photos, {
    Future<ExifData> Function(String path)? readExif,
  }) async {
    final reader = readExif ?? ExifReader.read;
    final shots = <CameraShot>[];
    for (final photo in photos) {
      final exif = await reader(photo.path);
      shots.add(CameraShot(
        path: photo.path,
        camera: cameraLabel(exif.make, exif.model),
        taken: parseExifDate(exif.dateTimeOriginal) ?? photo.modified,
      ));
    }
    return shots;
  }

  /// 落地：幂等建相册并把照片并进去（已存在的工程只补新增的照片）。
  static Future<CameraProjectResult> apply(
    List<CameraProject> projects, {
    AlbumStore? store,
  }) async {
    final albumStore = store ?? AlbumStore.instance;
    var created = 0;
    var photos = 0;
    for (final project in projects) {
      final result = await albumStore.ensure(project.id, project.name);
      if (result.created) created++;
      photos += await albumStore.addPhotos(project.id, project.paths);
    }
    return CameraProjectResult(created: created, photos: photos);
  }
}

class CameraProjectResult {
  final int created;
  final int photos;

  const CameraProjectResult({required this.created, required this.photos});
}
