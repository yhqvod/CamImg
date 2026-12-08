/// 一个手动相册：只保存照片路径引用，不复制文件。
///
/// 照片被删除时引用会由 AlbumStore 的 removePhotos 清理，
/// 因此相册天然是「轻量指针集合」，删照片不会残留死链。
class Album {
  final String id;
  final String name;
  final DateTime createdAt;
  final List<String> photoPaths;

  /// 手动指定的封面。为空时菜单里用第一张照片兜底。
  final String? coverPath;

  const Album({
    required this.id,
    required this.name,
    required this.createdAt,
    this.photoPaths = const [],
    this.coverPath,
  });

  int get count => photoPaths.length;
  bool contains(String path) => photoPaths.contains(path);

  /// 实际用于展示的封面：手动封面优先，其次相册第一张。
  String? get effectiveCover =>
      coverPath ?? (photoPaths.isEmpty ? null : photoPaths.first);

  Album copyWith({
    String? name,
    List<String>? photoPaths,
    String? coverPath,
    bool clearCover = false,
  }) =>
      Album(
        id: id,
        name: name ?? this.name,
        createdAt: createdAt,
        photoPaths: photoPaths ?? this.photoPaths,
        coverPath:
            clearCover ? null : (coverPath ?? this.coverPath),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'createdAt': createdAt.toIso8601String(),
        'photoPaths': photoPaths,
        if (coverPath != null) 'coverPath': coverPath,
      };

  factory Album.fromJson(Map<dynamic, dynamic> json) {
    final cover = json['coverPath'];
    return Album(
      id: (json['id'] as String?) ?? 'album',
      name: (json['name'] as String?) ?? '未命名相册',
      createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ??
          DateTime.now(),
      photoPaths: ((json['photoPaths'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList(),
      coverPath: (cover is String && cover.isNotEmpty) ? cover : null,
    );
  }
}
