import 'dart:typed_data';

import 'adjustments.dart';
import 'crop.dart';
import 'curve.dart';
import 'body_anchor.dart';
import 'face_anchor.dart';
import 'face_features.dart';
import 'heal_warp.dart';
import 'mask.dart';
import 'seg_mask.dart';

/// 一张照片的完整非破坏性编辑状态。
class EditDoc {
  final Adjustments adjustments;
  final CurveSet curves;
  final CropSpec crop;
  final String filterId;
  final double strength;

  /// 套用带 3D LUT 的预设时，指向 LutStore 中的条目。
  final String? lutId;
  final double lutStrength;

  /// 局部调整蒙版，最多 [kMaxMasks] 个，按顺序依次叠加。
  ///
  /// 顺序有意义：后一个蒙版作用在前一个的结果之上，重叠处效果累加。
  final List<Mask> masks;

  /// 修复画笔的点涂（祛斑点）。按落笔顺序排列，后落的盖住先落的。
  final List<HealDab> dabs;

  /// 液化的推挤。按落笔顺序叠加位移。
  final List<WarpStamp> warps;

  /// 人脸锚点。五官类美颜（大眼 / 亮眼 / 黑眼圈 / 牙齿 / 红润 / 立体 /
  /// 瘦脸）靠它定位，所以要跟着文档一起存：**导出与预览必须用同一个
  /// 锚点**，否则会出现「预览里脸修好了、导出还是原样」。
  ///
  /// 裁剪 / 旋转之后画面坐标系变了，锚点就失效——`_apply` 里会把它清掉。
  final FaceAnchor? face;

  /// 身形锚点（肩线 / 腰线 / 裆线那一组）。身体美型的横向收窄与纵向拉伸
  /// 全按它算，所以和 [face] 一样必须跟文档一起存：预览与导出共用一个锚点。
  ///
  /// 它自带 `coverage`（full / half / none）：半身照拿不到腿，长裙拿不到裆线。
  /// 上层按它决定哪些滑杆要不要置灰，而不是「算不了也照算」。
  final BodyAnchor? body;

  /// 面部重塑用的 24 个解剖地标（见 [FaceFeatures]）。
  ///
  /// 为什么不直接存 478 点：那是 956 个浮点，每条编辑记录会胖十几 KB，
  /// 而真正驱动位移场的只有二十几个地标。
  ///
  /// 为什么要存：位移场由「地标 + 13 个参数」共同决定。不存地标，
  /// 缩略图 / 导出 / 重开编辑页就重建不出同一张位移场，「编辑页里瘦了、
  /// 导出还是原样」——这是比「效果弱一点」严重得多的错。
  final FaceFeatures? faceFeatures;

  /// 语义分割的类别图（[SegMask.size]×[SegMask.size]，每格一个类别码）。
  ///
  /// 为什么要存：磨皮 / 匀肤 / 美白 / 肤色冷暖 / 背景虚化 / 头发柔顺 /
  /// 衣服平整全都要它。编辑页里可以拿内存里那份，但相框页、批量导出、
  /// 编辑缩略图走的是 [EditRenderer.render]——那里既没有相机通道也没有
  /// [PortraitAnchor]，不存就会静默退化成「只有颜色判据」：
  /// 用户看到「预览里背景糊了、导出的背景是清楚的」。
  ///
  /// 为什么存类别图而不是 RGBA：类别图是每格 1 字节，RGBA 是 4 字节，
  /// 而两者可以无损互转（[SegMask.pack]）。落盘时再走 RLE，
  /// 典型一张半身照不到 1 KB。
  final Uint8List? segGrid;

  /// 瑕疵位置表（[BlemishField.encode] 的产物）。
  ///
  /// 和 segGrid 同一个理由：相框页、批量导出、编辑缩略图走的是
  /// [EditRenderer.render]，那里没有相机通道，检测不出来。不存的话
  /// 「编辑页里痘没了、导出还是有」——而这份数据一般不到 1 KB。
  ///
  /// 存**位置**而不是那张 256×256 的纹理：纹理 65 KB，位置表 400 字节，
  /// 而且纹理可以随时按位置表重建（[BlemishField.textureOf]）。
  final String? blemish;

  const EditDoc({
    this.adjustments = Adjustments.zero,
    this.curves = CurveSet.linear,
    this.crop = CropSpec.identity,
    this.filterId = 'none',
    this.strength = 100,
    this.lutId,
    this.lutStrength = 100,
    this.masks = const [],
    this.dabs = const [],
    this.warps = const [],
    this.face,
    this.body,
    this.faceFeatures,
    this.segGrid,
    this.blemish,
  });

  static const zero = EditDoc();

  /// 第一个蒙版。旧代码与「只有一个蒙版」的场景继续用它。
  Mask? get mask => masks.isEmpty ? null : masks.first;

  bool get hasMask => masks.isNotEmpty;

  bool get isDefault =>
      adjustments.isDefault &&
      curves.isDefault &&
      crop.isIdentity &&
      filterId == 'none' &&
      lutId == null &&
      masks.isEmpty &&
      dabs.isEmpty &&
      warps.isEmpty;

  /// [clearLut] / [clearMask] 用于把可空字段显式清空（copyWith 的 `??` 做不到）。
  ///
  /// 蒙版有三种写法，优先级从高到低：`clearMask`（清空全部）→ `masks`（整串替换）
  /// → `mask`（替换第一个，没有则追加）。
  EditDoc copyWith({
    Adjustments? adjustments,
    CurveSet? curves,
    CropSpec? crop,
    String? filterId,
    double? strength,
    String? lutId,
    double? lutStrength,
    bool clearLut = false,
    List<Mask>? masks,
    Mask? mask,
    bool clearMask = false,
    List<HealDab>? dabs,
    List<WarpStamp>? warps,
    FaceAnchor? face,
    bool clearFace = false,
    BodyAnchor? body,
    bool clearBody = false,
    FaceFeatures? faceFeatures,
    bool clearFaceFeatures = false,
    Uint8List? segGrid,
    bool clearSegGrid = false,
    String? blemish,
    bool clearBlemish = false,
  }) =>
      EditDoc(
        adjustments: adjustments ?? this.adjustments,
        curves: curves ?? this.curves,
        crop: crop ?? this.crop,
        filterId: filterId ?? this.filterId,
        strength: strength ?? this.strength,
        lutId: clearLut ? null : (lutId ?? this.lutId),
        lutStrength: lutStrength ?? this.lutStrength,
        masks: _resolveMasks(masks, mask, clearMask),
        dabs: dabs == null ? this.dabs : List<HealDab>.unmodifiable(dabs),
        warps: warps == null ? this.warps : List<WarpStamp>.unmodifiable(warps),
        face: clearFace ? null : (face ?? this.face),
        body: clearBody ? null : (body ?? this.body),
        faceFeatures: clearFaceFeatures
            ? null
            : (faceFeatures ?? this.faceFeatures),
        segGrid: clearSegGrid ? null : (segGrid ?? this.segGrid),
        blemish: clearBlemish ? null : (blemish ?? this.blemish),
      );

  List<Mask> _resolveMasks(List<Mask>? next, Mask? first, bool clear) {
    if (clear) return const [];
    if (next != null) return List<Mask>.unmodifiable(next.take(kMaxMasks));
    if (first != null) {
      final list = [...masks];
      if (list.isEmpty) {
        list.add(first);
      } else {
        list[0] = first;
      }
      return List<Mask>.unmodifiable(list);
    }
    return masks;
  }

  Map<String, dynamic> toJson() => {
        'adjustments': adjustments.toJson(),
        'curves': curves.toJson(),
        'crop': crop.toJson(),
        'filterId': filterId,
        'strength': strength,
        if (lutId != null) 'lutId': lutId,
        'lutStrength': lutStrength,
        if (masks.isNotEmpty) 'masks': masks.map((m) => m.toJson()).toList(),
        if (dabs.isNotEmpty) 'dabs': dabs.map((d) => d.toJson()).toList(),
        if (warps.isNotEmpty) 'warps': warps.map((w) => w.toJson()).toList(),
        if (face != null) 'face': face!.toJson(),
        if (body != null) 'body': body!.toJson(),
        if (faceFeatures != null) 'ff': faceFeatures!.toJson(),
        if (segGrid != null) 'sg': SegMask.encode(segGrid!),
        if (blemish != null && blemish!.isNotEmpty) 'bm': blemish,
      };

  factory EditDoc.fromJson(dynamic json) {
    if (json is! Map) return zero;
    return EditDoc(
      adjustments: Adjustments.fromJson(json['adjustments']),
      curves: json['curves'] == null
          ? CurveSet.linear
          : CurveSet.fromJson(json['curves']),
      crop: json['crop'] == null
          ? CropSpec.identity
          : CropSpec.fromJson(json['crop']),
      filterId: (json['filterId'] as String?) ?? 'none',
      strength: (json['strength'] as num?)?.toDouble() ?? 100,
      lutId: json['lutId'] as String?,
      lutStrength: (json['lutStrength'] as num?)?.toDouble() ?? 100,
      masks: _masksFromJson(json),
      dabs: _listFromJson(json['dabs'], HealDab.fromJson),
      warps: _listFromJson(json['warps'], WarpStamp.fromJson),
      face: json['face'] is Map ? FaceAnchor.fromJson(json['face'] as Map) : null,
      body: BodyAnchor.fromJson(json['body']),
      faceFeatures: _featuresFromJson(json['ff']),
      segGrid: SegMask.decode(json['sg'] as String?),
      blemish: json['bm'] as String?,
    );
  }

  /// 读面部地标。坏掉的记录只丢掉这一项，不影响整份文档——
  /// 位移场会退回解析式几何，而不是让用户打不开这张照片。
  static FaceFeatures? _featuresFromJson(dynamic raw) {
    if (raw is! Map) return null;
    try {
      return FaceFeatures.fromJson(raw);
    } catch (_) {
      return null;
    }
  }

  /// 读点涂 / 推挤列表。老 sidecar 没有这两个键，读成空列表即可。
  static List<T> _listFromJson<T>(
    dynamic raw,
    T Function(Map<dynamic, dynamic>) parse,
  ) {
    if (raw is! List) return const [];
    return List<T>.unmodifiable(raw.whereType<Map>().map(parse));
  }

  /// 读蒙版列表。`masks` 数组是当前格式；老 sidecar 存的是单数 `mask`，
  /// 直接并成只有一个元素的列表，保证旧编辑记录升级后不丢蒙版。
  static List<Mask> _masksFromJson(Map json) {
    final list = json['masks'];
    if (list is List) {
      return List<Mask>.unmodifiable(
        list.whereType<Map>().take(kMaxMasks).map(Mask.fromJson),
      );
    }
    final single = json['mask'];
    if (single is Map) return List<Mask>.unmodifiable([Mask.fromJson(single)]);
    return const [];
  }

  @override
  bool operator ==(Object other) =>
      other is EditDoc &&
      other.adjustments == adjustments &&
      other.curves == curves &&
      other.crop == crop &&
      other.filterId == filterId &&
      other.strength == strength &&
      other.lutId == lutId &&
      other.lutStrength == lutStrength &&
      _sameMasks(other.masks, masks) &&
      _sameList(other.dabs, dabs) &&
      _sameList(other.warps, warps) &&
      other.face == face &&
      other.body == body &&
      other.faceFeatures == faceFeatures &&
      _sameBytes(other.segGrid, segGrid) &&
      other.blemish == blemish;

  /// 字节数组按内容比。同一份掩码在内存里通常是同一个对象（换照片才重建），
  /// 所以先试 identical——9216 字节逐字节比在每帧的 shouldRepaint 里不划算。
  static bool _sameBytes(Uint8List? a, Uint8List? b) {
    if (identical(a, b)) return true;
    if (a == null || b == null || a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _sameMasks(List<Mask> a, List<Mask> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _sameList<T>(List<T> a, List<T> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        adjustments,
        curves,
        crop,
        filterId,
        strength,
        lutId,
        lutStrength,
        Object.hashAll(masks),
        Object.hashAll(dabs),
        Object.hashAll(warps),
        face,
        body,
        faceFeatures,
        // 只混长度：整张逐字节算 hash 太贵，而「相等 ⇒ 长度相同」已经够用，
        // 冲突多一点只是偶尔多一次重绘。
        segGrid?.length ?? 0,
        blemish?.length ?? 0,
      );
}

/// 历史记录中的一步（Lightroom 的「历史记录」面板）。
class HistoryEntry {
  final String label;
  final DateTime time;
  final EditDoc doc;

  const HistoryEntry({required this.label, required this.time, required this.doc});

  Map<String, dynamic> toJson() => {
        'label': label,
        'ts': time.millisecondsSinceEpoch,
        'doc': doc.toJson(),
      };

  factory HistoryEntry.fromJson(dynamic json) => HistoryEntry(
        label: (json['label'] as String?) ?? '编辑',
        time: DateTime.fromMillisecondsSinceEpoch(
          (json['ts'] as num?)?.toInt() ?? 0,
        ),
        doc: EditDoc.fromJson(json['doc']),
      );
}

/// 命名版本（Lightroom 的「版本」功能）。
class VersionEntry {
  final String name;
  final DateTime time;
  final EditDoc doc;

  const VersionEntry({required this.name, required this.time, required this.doc});

  Map<String, dynamic> toJson() => {
        'name': name,
        'ts': time.millisecondsSinceEpoch,
        'doc': doc.toJson(),
      };

  factory VersionEntry.fromJson(dynamic json) => VersionEntry(
        name: (json['name'] as String?) ?? '版本',
        time: DateTime.fromMillisecondsSinceEpoch(
          (json['ts'] as num?)?.toInt() ?? 0,
        ),
        doc: EditDoc.fromJson(json['doc']),
      );
}

/// 每张照片的 sidecar 记录：编辑状态 + 历史 + 版本 + 评分/旗标。
class PhotoRecord {
  final EditDoc doc;
  final int rating;
  final bool flagged;
  final bool rejected;
  final List<HistoryEntry> history;
  final int historyIndex;
  final List<VersionEntry> versions;

  const PhotoRecord({
    this.doc = EditDoc.zero,
    this.rating = 0,
    this.flagged = false,
    this.rejected = false,
    this.history = const [],
    this.historyIndex = -1,
    this.versions = const [],
  });

  static const empty = PhotoRecord();

  PhotoRecord copyWith({
    EditDoc? doc,
    int? rating,
    bool? flagged,
    bool? rejected,
    List<HistoryEntry>? history,
    int? historyIndex,
    List<VersionEntry>? versions,
  }) =>
      PhotoRecord(
        doc: doc ?? this.doc,
        rating: rating ?? this.rating,
        flagged: flagged ?? this.flagged,
        rejected: rejected ?? this.rejected,
        history: history ?? this.history,
        historyIndex: historyIndex ?? this.historyIndex,
        versions: versions ?? this.versions,
      );

  Map<String, dynamic> toJson() => {
        'schema': 1,
        'doc': doc.toJson(),
        'rating': rating,
        'flagged': flagged,
        'rejected': rejected,
        'history': history.map((e) => e.toJson()).toList(),
        'historyIndex': historyIndex,
        'versions': versions.map((e) => e.toJson()).toList(),
      };

  factory PhotoRecord.fromJson(dynamic json) {
    if (json is! Map) return empty;
    return PhotoRecord(
      doc: EditDoc.fromJson(json['doc']),
      rating: (json['rating'] as num?)?.toInt() ?? 0,
      flagged: json['flagged'] == true,
      rejected: json['rejected'] == true,
      history: (json['history'] as List? ?? [])
          .map((e) => HistoryEntry.fromJson(e))
          .toList(),
      historyIndex: (json['historyIndex'] as num?)?.toInt() ?? -1,
      versions: (json['versions'] as List? ?? [])
          .map((e) => VersionEntry.fromJson(e))
          .toList(),
    );
  }
}
