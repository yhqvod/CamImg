import 'package:flutter/material.dart';

/// 一行「小图标 + 说明文字」，图标对齐**第一行文字的中线**。
///
/// 直接 `Row(crossAxisAlignment: start)` 塞 Icon 和 Text 时，图标贴在最顶上，
/// 而文字设了 `height: 1.35` 后行盒比字号高——行盒顶部到字形中心有
/// 大半个行距，于是文字看起来整体往下掉了半截（用户截图圈出来的地方）。
///
/// 这里给图标套一个**与行盒等高**的盒子再居中：图标中线落在第一行文字的
/// 盒中线上。文字折成两行时，图标依然只跟第一行走（而不是飘到中间）。
///
/// 行盒高度 = 字号 × 行高，这是 Flutter 设了 `TextStyle.height` 后的确定值，
/// 不依赖字体度量，换字号也不用重新调偏移。
class HintLine extends StatelessWidget {
  const HintLine({
    super.key,
    required this.icon,
    required this.text,
    required this.color,
    this.iconSize = 12,
    this.fontSize = 10.5,
    this.lineHeight = 1.35,
    this.gap = 4,
    this.opticalNudge = 0.145,
    this.maxLines,
  });

  final IconData icon;
  final String text;
  final Color color;
  final double iconSize;
  final double fontSize;
  final double lineHeight;
  final double gap;

  /// 图标相对行盒中心的下压量，单位是「字号」。见 build 里的说明。
  final double opticalNudge;

  /// 最多几行，null 表示不限。
  ///
  /// 人像面板的提示行必须**定高**：它夹在滑杆与项行之间，文案一换行就把
  /// 项行往下推、整个面板高度跟着跳，切项时肉眼可见地抖一下。定行数 +
  /// 省略号把高度钉死。
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          height: fontSize * lineHeight,
          child: Center(
            // 用 Transform 而不是 Padding：Padding 会改变盒子高度，Center 之后
            // 只挪了一半。中文字形在 em 框里天然偏低（字面大致占
            // baseline+0.88em 到 baseline-0.12em，墨迹中心比 em 中心低约
            // 0.1 个字高），图标严格居中时看上去比文字高一截——正是用户圈
            // 出来的那条。按字号比例下压同样距离，换字号自动跟随。
            child: Transform.translate(
              offset: Offset(0, fontSize * opticalNudge),
              child: Icon(icon, size: iconSize, color: color),
            ),
          ),
        ),
        SizedBox(width: gap),
        Expanded(
          child: Text(
            text,
            maxLines: maxLines,
            overflow:
                maxLines == null ? null : TextOverflow.ellipsis,
            style: TextStyle(
              color: color,
              fontSize: fontSize,
              height: lineHeight,
              // 行距**均匀**分配（默认按上/下伸部比例分配，中文字形会被压到
              // 行盒下半截）。这样字形墨迹就落在行盒中心，图标 Center 一下
              // 就与文字齐平，不用写死像素偏移，换字号也不跑。
              leadingDistribution: TextLeadingDistribution.even,
            ),
          ),
        ),
      ],
    );
  }
}
