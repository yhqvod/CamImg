import 'package:camimg/theme/app_theme.dart';
import 'package:flutter/material.dart';

/// 「LUT / 预设文件」入口图标：一个方框里写着 LUT 三个字母。
///
/// 之前用的是通用的「文件夹打开」图标，用户完全看不出这个按钮是干什么的
/// （截图反馈：「应该换成带 lut 字样的图，不然让人很难理解」）。
/// 现画的字形比系统图标明确，而且跟着主题前景色走，深浅主题都看得清。
class LutIcon extends StatelessWidget {
  const LutIcon({super.key, this.size = 22, this.color});

  final double size;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    // 必须先建立主题依赖再读全局令牌。
    //
    // [LutIcon] 在调用方一直是 `const LutIcon(...)` 的常量实例，主题切换时
    // Flutter 判定 widget 未变化会跳过重建，于是这里会把「首帧的墨色」永久
    // 缓存住 —— 表现就是深色工具栏上画了一条几乎看不见的深色线。
    // 依赖 Theme / IconTheme 后主题一换就会重建，颜色始终和同排图标一致。
    final themed = Theme.of(context);
    final ic = IconTheme.of(context);
    final c = color ?? ic.color ?? themed.iconTheme.color ?? appTheme.text;
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: Container(
          width: size,
          height: size * 0.86,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            border: Border.all(color: c, width: 1.3),
            borderRadius: BorderRadius.circular(appTheme.hardEdges ? 1 : 3.5),
          ),
          // 字母必须压进框里：FittedBox 保证窄屏/大字体下也不溢出。
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 1.5),
              child: Text(
                'LUT',
                style: TextStyle(
                  color: c,
                  fontSize: size * 0.36,
                  height: 1.05,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
