import 'dart:io';

import 'package:flutter/material.dart';

import '../models/photo.dart';
import '../services/library_service.dart';
import '../services/sftp_service.dart';
import '../theme/app_theme.dart';
import 'photo_thumb.dart';

/// 从「所有照片」里挑一张当相册封面。
///
/// 以前只能在本相册里多选一张再点「设为封面」——想拿别的相册的照片当门面
/// 就做不到。这里给一个独立的全库选择器，选中即返回照片路径。
Future<String?> showAlbumCoverPicker(BuildContext context) {
  return showModalBottomSheet<String>(
    context: context,
    backgroundColor: appTheme.surface,
    isScrollControlled: true,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(appTheme.radius > 8 ? appTheme.radius : 2),
      ),
    ),
    builder: (_) => const AlbumCoverPicker(),
  );
}

class AlbumCoverPicker extends StatefulWidget {
  const AlbumCoverPicker({super.key});

  @override
  State<AlbumCoverPicker> createState() => _AlbumCoverPickerState();
}

class _AlbumCoverPickerState extends State<AlbumCoverPicker> {
  List<Photo> _photos = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    List<Photo> photos = const [];
    try {
      final dir = await SftpService().getIncomingDir();
      if (dir != null) photos = await LibraryService().scan(dir);
    } catch (_) {
      photos = const [];
    }
    if (!mounted) return;
    setState(() {
      _photos = photos;
      _loading = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    return SafeArea(
      top: false,
      child: Container(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.78,
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Text('选择封面',
                    style: TextStyle(
                        color: t.text,
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        letterSpacing: t.mono ? 0.5 : 0)),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('从全部照片里挑一张',
                      style: TextStyle(color: t.subtext, fontSize: 10.5)),
                ),
                IconButton(
                  tooltip: '关闭',
                  onPressed: () => Navigator.pop(context),
                  icon: Icon(Icons.close, size: 18, color: t.subtext),
                ),
              ],
            ),
            const SizedBox(height: 6),
            if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
              )
            else if (_photos.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Center(
                  child: Text('还没有照片',
                      style: TextStyle(color: t.faint, fontSize: 12)),
                ),
              )
            else
              Flexible(
                child: GridView.builder(
                  padding: EdgeInsets.zero,
                  gridDelegate:
                      const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 4,
                    mainAxisSpacing: 4,
                    crossAxisSpacing: 4,
                  ),
                  itemCount: _photos.length,
                  itemBuilder: (context, i) {
                    final photo = _photos[i];
                    return GestureDetector(
                      onTap: () => Navigator.pop(context, photo.path),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(t.hardEdges ? 0 : 5),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            _thumb(photo, t),
                            if (photo.isRaw)
                              Positioned(
                                left: 3,
                                bottom: 3,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 4, vertical: 1),
                                  decoration: BoxDecoration(
                                    color: const Color(0x99000000),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                  child: const Text('RAW',
                                      style: TextStyle(
                                          color: Colors.white, fontSize: 8)),
                                ),
                              ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _thumb(Photo photo, AppTheme t) {
    // RAW 必须走 PhotoThumb（要从 ARW 里抽内嵌预览）；JPEG 直接用原图，
    // 不必为选封面把每张都烘焙一遍。
    if (photo.isRaw) return PhotoThumb(photo: photo);
    return Image.file(
      File(photo.path),
      fit: BoxFit.cover,
      cacheWidth: 300,
      errorBuilder: (_, _, _) => ColoredBox(
        color: t.chip,
        child: Icon(Icons.image_not_supported_outlined,
            size: 16, color: t.faint),
      ),
    );
  }
}
