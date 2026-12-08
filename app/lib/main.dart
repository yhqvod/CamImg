import 'package:flutter/material.dart';

import 'pages/gallery_page.dart';
import 'pages/profile_page.dart';
import 'theme/app_theme.dart';
import 'theme/theme_widgets.dart';

void main() {
  runApp(const CamImgApp());
  // 主题与外观存在本机文件里；读回来后 AnimatedBuilder 会重建整个 App。
  AppState.instance.load();
}

class CamImgApp extends StatefulWidget {
  const CamImgApp({super.key});

  @override
  State<CamImgApp> createState() => _CamImgAppState();
}

class _CamImgAppState extends State<CamImgApp> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // 启动时先把系统当前明度告诉 AppState，「跟随系统」才有正确初值。
    AppState.instance.updateSystemBrightness(
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangePlatformBrightness() {
    AppState.instance.updateSystemBrightness(
      WidgetsBinding.instance.platformDispatcher.platformBrightness,
    );
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: AppState.instance,
      builder: (context, _) {
        final state = AppState.instance;
        return MaterialApp(
          // 不能给 MaterialApp 换 key：那会连 Navigator 一起重建，
          // 在主题二级页选完就会被弹回「我的」。主题颜色由各页面自己监听刷新。
          title: 'CamImg',
          debugShowCheckedModeBanner: false,
          theme: state.theme.material,
          home: HomePage(),
        );
      },
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  @override
  Widget build(BuildContext context) {
    final state = AppState.instance;
    // 接收已移入「我的」，底栏只剩两项；旧的内存索引做一次夹取更安全。
    final index = state.tabIndex > 1 ? 1 : state.tabIndex;
    return Scaffold(
      body: IndexedStack(
        index: index,
        children: const [
          GalleryPage(),
          ProfilePage(),
        ],
      ),
      bottomNavigationBar: ThemedBottomBar(
        index: index,
        onTap: (i) => setState(() => state.selectTab(i)),
      ),
    );
  }
}
