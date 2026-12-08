import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import '../raw/exif_reader.dart';
import '../services/sftp_service.dart';
import 'builtin_templates.dart';
import 'frame_codec.dart';
import 'frame_template.dart';

/// 「按品牌自动识别」的模板 id 哨兵。
///
/// 批量里混着索尼和手机拍的图时，每张各用各的模板比统一套一个好看得多。
const String kAutoFrameId = 'auto';

/// 「无相框」在模板列表里的占位 id。
///
/// 空串不能直接拿来用——空串在别处是「还没选过」的意思，会被解析成兜底
/// 模板。放在这里是因为相框页与模板预览页都要认它。
const String kNoFrameId = '__none__';

/// 相框的全局偏好（`files/frame_prefs.json`）。
///
/// 为什么存全局而不是写进 `EditDoc`：同一批照片统一风格更常用，逐张记模板
/// 反而要复习一遍才敢导。某一张要特殊处理，在选择页临时换掉即可。
class FramePrefs {
  /// 上次选的模板 id。空串 = 还没选过，走自动识别 / 兜底。
  final String templateId;

  /// 导出时默认是否加相框。
  final bool enabled;

  /// 按 EXIF Make 自动选模板。
  final bool autoMatch;

  /// 选择页做的微调（留白 / 字号 / 底色）。
  final FrameAdjust adjust;

  /// `{custom}` 变量的值（地点、作品名之类）。
  final String custom;

  /// 逐张模板：`照片路径 → 模板 id`。
  ///
  /// 批量导出时「大部分用票根、其中两张用宝丽来」是常态，而模板 id 只有一个
  /// 字段装不下。存这里而不是塞进 `EditDoc`：相框是导出时的装饰，不是照片
  /// 的编辑结果，改一张照片的 XMP 不该带着相框跑。
  ///
  /// 会一直累积（用户每批都可能改几张），但每条只有一个路径字符串，量级
  /// 是几百条，所以设一个上限 [maxOverrides] 兜住，超了丢最早的。
  final Map<String, String> overrides;

  static const int maxOverrides = 200;

  const FramePrefs({
    this.templateId = '',
    this.enabled = false,
    this.autoMatch = true,
    this.adjust = FrameAdjust.none,
    this.custom = '',
    this.overrides = const {},
  });

  static const defaults = FramePrefs();

  bool get hasChoice => templateId.isNotEmpty;

  FramePrefs copyWith({
    String? templateId,
    bool? enabled,
    bool? autoMatch,
    FrameAdjust? adjust,
    String? custom,
    Map<String, String>? overrides,
  }) =>
      FramePrefs(
        templateId: templateId ?? this.templateId,
        enabled: enabled ?? this.enabled,
        autoMatch: autoMatch ?? this.autoMatch,
        adjust: adjust ?? this.adjust,
        custom: custom ?? this.custom,
        overrides: overrides ?? this.overrides,
      );

  /// 把这些逐张设置并进来（同路径覆盖），超上限丢最早的。
  ///
  /// 只合并不替换：用户这次批量没碰的照片，下次单独导出时还得记得上次的
  /// 选择——那正是「这台机器拍的一律宝丽来」想要的。
  Map<String, String> mergeOverrides(Map<String, String> patch) {
    final merged = <String, String>{...overrides};
    patch.forEach((path, id) {
      if (id.isEmpty) {
        merged.remove(path);
      } else {
        // 重新插入以获得「最新」的顺序，超上限时被丢掉的才是最旧的。
        merged.remove(path);
        merged[path] = id;
      }
    });
    if (merged.length <= maxOverrides) return merged;
    return Map.fromEntries(
      merged.entries.skip(merged.length - maxOverrides),
    );
  }

  Map<String, dynamic> toJson() => {
        'version': 1,
        'templateId': templateId,
        'enabled': enabled,
        'autoMatch': autoMatch,
        'adjust': adjust.toJson(),
        'custom': custom,
        if (overrides.isNotEmpty) 'overrides': overrides,
      };

  factory FramePrefs.fromJson(dynamic json) {
    if (json is! Map) return defaults;
    final rawOverrides = json['overrides'];
    final overrides = <String, String>{};
    if (rawOverrides is Map) {
      rawOverrides.forEach((k, v) {
        if (k is String && k.isNotEmpty && v is String && v.isNotEmpty) {
          overrides[k] = v;
        }
      });
    }
    return FramePrefs(
      templateId: (json['templateId'] as String?) ?? '',
      enabled: json['enabled'] == true,
      autoMatch: json['autoMatch'] != false,
      adjust: FrameAdjust.fromJson(json['adjust']),
      custom: (json['custom'] as String?) ?? '',
      overrides: overrides,
    );
  }
}

/// 模板与偏好的读写。
///
/// 内置模板在代码里（随包发布，不占用户可清理空间），用户模板在
/// `files/frame_templates.json`，两者在列表里不分来源——内置的也能「另存为
/// 我的模板」，避免「内置的不能改」这种憋屈感。
class FrameStore {
  FrameStore._();
  static final instance = FrameStore._();

  FramePrefs? _prefs;
  List<FrameTemplate>? _userTemplates;

  Future<String> _dir() async {
    final incoming = await SftpService().getIncomingDir();
    if (incoming == null) throw StateError('无法获取应用目录');
    return Directory(incoming).parent.path;
  }

  Future<String> _prefsPath() async => '${await _dir()}/frame_prefs.json';

  Future<String> _templatesPath() async =>
      '${await _dir()}/frame_templates.json';

  // ————————————————————————— 偏好 —————————————————————————

  Future<FramePrefs> load() async {
    final cached = _prefs;
    if (cached != null) return cached;
    try {
      final file = File(await _prefsPath());
      if (!await file.exists()) return _prefs = FramePrefs.defaults;
      return _prefs = FramePrefs.fromJson(jsonDecode(await file.readAsString()));
    } catch (_) {
      return _prefs = FramePrefs.defaults;
    }
  }

  Future<void> save(FramePrefs prefs) async {
    _prefs = prefs;
    try {
      final file = File(await _prefsPath());
      await file.writeAsString(jsonEncode(prefs.toJson()));
    } catch (_) {
      // 存不下不影响本次导出，内存缓存继续用。
    }
  }

  // ————————————————————————— 模板 —————————————————————————

  /// 用户模板（读不懂的整条跳过，不让一条坏数据毁掉整个列表）。
  ///
  /// 顺手修一类历史包袱：1.0.x 时代「保存」内置模板写的是内置 id，这些记录
  /// 会在 [all] 里把内置模板顶掉——我们改了内置版式，用户却永远看到改版前
  /// 那一套。这里给它们换一个新 id 保住用户的手工调整，内置模板重新可见。
  Future<List<FrameTemplate>> userTemplates() async {
    final cached = _userTemplates;
    if (cached != null) return cached;
    try {
      final file = File(await _templatesPath());
      if (!await file.exists()) return _userTemplates = [];
      final json = jsonDecode(await file.readAsString());
      final raw = json is Map ? json['templates'] : json;
      final out = <FrameTemplate>[];
      var migrated = false;
      if (raw is List) {
        for (final item in raw) {
          try {
            final t = FrameTemplate.fromJson(item);
            if (t.id.isEmpty) continue;
            if (BuiltinFrames.byId(t.id) != null) {
              migrated = true;
              out.add(t.copyWith(
                id: 'user_${DateTime.now().microsecondsSinceEpoch}_${out.length}',
                name: t.name.endsWith('副本') ? t.name : '${t.name} 副本',
                builtIn: false,
              ));
            } else {
              out.add(t.copyWith(builtIn: false));
            }
          } catch (_) {
            // 单条坏数据跳过。
          }
        }
      }
      _userTemplates = out;
      // 只在这条路径上补写一次：读的时候就写文件有点脏，但不写的话每次
      // 冷启动都要重新迁移一遍，时间戳 id 也会一直变。
      if (migrated) {
        try {
          await file.writeAsString(jsonEncode({
            'version': 1,
            'templates': out.map((t) => t.toJson()).toList(),
          }));
        } catch (_) {
          // 写不进去也无所谓：内存里已经迁移过了，下次再试。
        }
      }
      return out;
    } catch (_) {
      return _userTemplates = [];
    }
  }

  Future<void> _writeUserTemplates(List<FrameTemplate> list) async {
    _userTemplates = list;
    try {
      final file = File(await _templatesPath());
      await file.writeAsString(jsonEncode({
        'version': 1,
        'templates': list.map((t) => t.toJson()).toList(),
      }));
    } catch (_) {
      // 同上：内存里生效即可。
    }
  }

  /// 全部模板：内置在前，用户模板在后。同 id 时用户模板优先（自建覆盖内置）。
  Future<List<FrameTemplate>> all() async {
    final user = await userTemplates();
    final ids = user.map((t) => t.id).toSet();
    return [
      ...BuiltinFrames.all.where((t) => !ids.contains(t.id)),
      ...user,
    ];
  }

  /// 按 id 找模板，找不到回落到兜底模板。
  Future<FrameTemplate> resolve(String? id) async {
    final fallback = BuiltinFrames.byId(BuiltinFrames.fallbackId)!;
    if (id == null || id.isEmpty) return fallback;
    for (final t in await all()) {
      if (t.id == id) return t;
    }
    return fallback;
  }

  /// 按品牌自动挑模板：命中的里优先取 priority 大的，都没命中回落极简留白。
  Future<FrameTemplate> autoPick(ExifData? exif) async {
    final list = await all();
    FrameTemplate? best;
    for (final t in list) {
      if (!t.matchesMake(exif?.make)) continue;
      if (best == null || t.matchPriority > best.matchPriority) best = t;
    }
    return best ?? BuiltinFrames.byId(BuiltinFrames.fallbackId)!;
  }

  /// 把一套模板变成「我的模板」的草稿：新 id、新名字、不落盘。
  ///
  /// 刻意不在这里写文件——编辑器可能在用户点返回时被丢弃，提前写会留下
  /// 一堆「XX 副本」的孤儿模板（用户根本没保存过）。
  FrameTemplate draftCopy(FrameTemplate source, {String? name}) =>
      source.copyWith(
        id: 'user_${DateTime.now().microsecondsSinceEpoch}',
        name: name ?? '${source.name} 副本',
        builtIn: false,
      );

  Future<void> saveUserTemplate(FrameTemplate template) async {
    final list = await userTemplates();
    final next = [...list.where((t) => t.id != template.id), template];
    await _writeUserTemplates(next);
  }

  Future<void> deleteUserTemplate(String id) async {
    final list = await userTemplates();
    await _writeUserTemplates(list.where((t) => t.id != id).toList());
  }

  // ————————————————————————— 导入 / 导出 —————————————————————————

  /// 导入一套 `.camframe`。
  ///
  /// id 一律重新分配：同一个文件在别人机器上可能已有一份同 id 的模板，
  /// 直接覆盖会静默毁掉用户自己改过的版本。名字撞了加序号。
  Future<FrameTemplate> importTemplate(Uint8List bytes) async {
    final parsed = FrameCodec.decodeBytes(bytes);
    final list = await userTemplates();
    final taken = list.map((t) => t.name).toSet();
    var name = parsed.name.trim();
    if (name.isEmpty || name == '未命名' || name == '未命名模板') {
      name = '导入的模板';
    }
    if (taken.contains(name)) {
      var i = 2;
      while (taken.contains('$name $i')) {
        i++;
      }
      name = '$name $i';
    }
    final copy = parsed.copyWith(
      id: 'user_${DateTime.now().microsecondsSinceEpoch}',
      name: name,
      builtIn: false,
    );
    await _writeUserTemplates([...list, copy]);
    return copy;
  }

  /// 导出成 `.camframe` 的字节。内置模板也能导——只想把「原生参数」发给
  /// 朋友时，不必先另存一份副本。
  Uint8List exportBytes(FrameTemplate template, {String? author}) =>
      FrameCodec.encodeBytes(template, author: author);

  /// 测试与「恢复默认」用。
  void resetCache() {
    _prefs = null;
    _userTemplates = null;
  }
}
