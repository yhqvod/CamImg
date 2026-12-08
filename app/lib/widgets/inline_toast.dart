import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 页内轻提示条。**不用 `SnackBar`**，两个原因都是实测出来的：
///
/// 1. `ScaffoldMessenger` 的自动关闭计时是在它 `build` 里「动画已完成、
///    且当前没有计时器」才建的。计时器一旦因为某种状态没被建起来（或残留了
///    一个已经 fire 的实例），之后这个 messenger 的**所有**提示都不会自己
///    关——删除元素后那条 4 秒的提示挂了 20 秒还在，用户唯一的出路是杀 App。
///    自己拿 `Timer` 管，到点必走。
/// 2. floating SnackBar 会压在参数面板最后一行上，而相框页/模板工作台的
///    面板本来就要滚到底才能改到最下面的滑杆。
///
/// 计时留在宿主页面的 `State` 里（一个 `Timer` + 自增序号），这里只负责画。
class InlineToastBar extends StatelessWidget {
  const InlineToastBar({
    super.key,
    required this.text,
    this.actionLabel = '撤销',
    this.onAction,
    this.seq = 0,
  });

  /// null 表示当前没有提示。
  final String? text;
  final String actionLabel;
  final VoidCallback? onAction;

  /// 同一句话连弹两次时，`AnimatedSwitcher` 认 key 才知道这是新的一条。
  final int seq;

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    final body = text;
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 160),
      child: body == null
          ? const SizedBox(key: ValueKey('toast-none'))
          : Align(
              key: ValueKey('toast-$seq'),
              alignment: Alignment.bottomCenter,
              child: Container(
                constraints: const BoxConstraints(minHeight: 34, maxWidth: 460),
                margin: const EdgeInsets.fromLTRB(6, 0, 6, 6),
                padding: const EdgeInsets.fromLTRB(12, 6, 4, 6),
                decoration: BoxDecoration(
                  color: t.bar,
                  borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 17),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: t.barInk.text),
                      ),
                    ),
                    if (onAction != null)
                      GestureDetector(
                        onTap: onAction,
                        behavior: HitTestBehavior.opaque,
                        child: Container(
                          constraints: const BoxConstraints(
                              minHeight: 30, minWidth: 46),
                          alignment: Alignment.center,
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            actionLabel,
                            style: TextStyle(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: readableOn(t.accent, t.bar, min: 4.5),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
  }
}
