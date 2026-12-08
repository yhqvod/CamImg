import 'package:camimg/theme/app_theme.dart';
import 'package:flutter/material.dart';

import '../models/photo.dart';
import 'edited_image.dart';

/// 网格缩略图：显示编辑后的效果（未编辑则等同原图），
/// ARW 自动提取内嵌预览，编辑保存后自动刷新。
class PhotoThumb extends StatelessWidget {
  final Photo photo;
  const PhotoThumb({super.key, required this.photo});

  @override
  Widget build(BuildContext context) {
    return EditedImage(
      photo: photo,
      maxDim: 400,
      fit: BoxFit.cover,
      placeholder: ColoredBox(
        color: appTheme.photoBg,
        child: Center(
          child: Icon(Icons.image_outlined,
              color: appTheme.faint, size: 22),
        ),
      ),
    );
  }
}
