/// CamImg macOS 入口。与 lib/main.dart（安卓/iOS）完全分开：
/// 构建时用 `flutter build macos -t lib/main_macos.dart` 指定，测试不碰这个文件。
library;

import 'package:flutter/material.dart';

import 'desktop/desktop_shell.dart';
import 'film/film_catalog.dart';
import 'theme/app_theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  AppState.instance.updateSystemBrightness(
    WidgetsBinding.instance.platformDispatcher.platformBrightness,
  );
  await AppState.instance.load();
  // 桌面版固定深色，但不写回手机端共享的主题偏好。深浅解析放在 DesktopShell。
  final catalog = await FilmCatalog.load();
  runApp(CamImgDesktopApp(catalog: catalog));
}

class CamImgDesktopApp extends StatefulWidget {
  const CamImgDesktopApp({super.key, required this.catalog});

  final FilmCatalog catalog;

  @override
  State<CamImgDesktopApp> createState() => _CamImgDesktopAppState();
}

class _CamImgDesktopAppState extends State<CamImgDesktopApp> {
  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final t = AppState.instance.theme;
        return MaterialApp(
          title: 'CamImg',
          debugShowCheckedModeBanner: false,
          theme: t.material,
          home: DesktopShell(catalog: widget.catalog),
        );
      },
    );
  }
}
