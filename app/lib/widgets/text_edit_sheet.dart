import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// 「点一行 → 弹层写文字」的统一入口。
///
/// 为什么不直接在面板里放 `TextField`：
///
/// 相框页和模板工作台的参数区都是**滚动区**。输入框拿到焦点后键盘一顶、
/// 面板一滚，Material 的选择手柄（那个泪滴）是由 `Overlay` 单独渲染的，
/// 它会跟着 `RenderEditable` 的旧位置留在原处——用户看到的就是「文本框的
/// 光标穿透到了整个页面」，手柄甚至能飘到上半屏的预览图上。
///
/// 常驻输入框没有办法保证它的 overlay 跟着滚走。那就干脆不在主页面里放：
/// 输入态只活在弹层内，关掉即销毁，手柄没有机会画到别处。
///
/// 另外面板里少一个常驻输入框，也少占一行高度（模板工作台的属性区本来
/// 就要滚到底才能改「透明度」）。
Future<String?> showTextEditSheet(
  BuildContext context, {
  required String title,
  required String initial,
  required String hint,
  List<String> chips = const [],
  int maxLines = 3,
}) {
  // 先把上一轮可能残留的焦点收掉：否则键盘不会重新量高度，弹层会顶在
  // 旧键盘高度上，出现半截悬空。
  FocusScope.of(context).unfocus();
  return showModalBottomSheet<String>(
    context: context,
    isScrollControlled: true,
    backgroundColor: appTheme.surface,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(
        top: Radius.circular(appTheme.hardEdges ? 2 : 16),
      ),
    ),
    builder: (_) => _TextSheet(
      title: title,
      initial: initial,
      hint: hint,
      chips: chips,
      maxLines: maxLines,
    ),
  );
}

class _TextSheet extends StatefulWidget {
  const _TextSheet({
    required this.title,
    required this.initial,
    required this.hint,
    this.chips = const [],
    this.maxLines = 3,
  });

  final String title;
  final String initial;
  final String hint;
  final List<String> chips;
  final int maxLines;

  @override
  State<_TextSheet> createState() => _TextSheetState();
}

class _TextSheetState extends State<_TextSheet> {
  late final TextEditingController _c;
  late final FocusNode _focus;

  @override
  void initState() {
    super.initState();
    _c = TextEditingController(text: widget.initial);
    _c.selection = TextSelection.collapsed(offset: widget.initial.length);
    _focus = FocusNode();
    // 等一帧再要焦点：`showModalBottomSheet` 的入场动画期间抢焦点会被
    // 路由的 focus scope 顶掉，表现成「弹出来了但键盘没起」。
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focus.requestFocus();
    });
  }

  @override
  void dispose() {
    _c.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// 把 `{变量}` 之类的片段插到光标处。追加到末尾看着简单，但「把日期放进
  /// 括号里」这种写法极常见，插到末尾还得自己再剪贴一次。
  void _insert(String token) {
    final v = _c.value;
    final sel = v.selection;
    final at = sel.isValid ? sel.end : v.text.length;
    final text = v.text.replaceRange(at, at, token);
    _c.value = TextEditingValue(
      text: text,
      selection: TextSelection.collapsed(offset: at + token.length),
    );
    _focus.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: t.text,
                      ),
                    ),
                  ),
                  TextButton(
                    // 刻意不叫「完成」：页面顶栏那个「完成」是保存整套模板，
                    // 两个同名按钮挨得近，用户会以为点了就存盘了。
                    onPressed: () => Navigator.pop(context, _c.text),
                    child: const Text('确定', style: TextStyle(fontSize: 13)),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              TextField(
                controller: _c,
                focusNode: _focus,
                maxLines: widget.maxLines,
                textInputAction: widget.maxLines == 1
                    ? TextInputAction.done
                    : TextInputAction.newline,
                onSubmitted: widget.maxLines == 1
                    ? (v) => Navigator.pop(context, v)
                    : null,
                style: TextStyle(color: t.text, fontSize: 13.5),
                decoration: InputDecoration(
                  isDense: true,
                  filled: true,
                  fillColor: t.chip,
                  hintText: widget.hint,
                  hintStyle: TextStyle(color: t.faint, fontSize: 12.5),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 8),
                    borderSide: BorderSide(color: t.border),
                  ),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
                ),
              ),
              if (widget.chips.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text('插入变量',
                    style: TextStyle(fontSize: 10.5, color: t.faint)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    for (final key in widget.chips)
                      GestureDetector(
                        onTap: () => _insert('{$key}'),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: t.surface,
                            borderRadius:
                                BorderRadius.circular(t.hardEdges ? 2 : 9),
                            border: Border.all(color: t.border),
                          ),
                          child: Text(
                            key,
                            style:
                                TextStyle(color: t.subtext, fontSize: 10.5),
                          ),
                        ),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 面板里的「点一下写文字」行：左边是现值（空则显示占位），右边铅笔。
///
/// 和上面的弹层配对使用，保证面板里一个常驻输入框都没有。
class EditTextRow extends StatelessWidget {
  const EditTextRow({
    super.key,
    required this.value,
    required this.placeholder,
    required this.onTap,
  });

  final String value;
  final String placeholder;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final t = appTheme;
    final empty = value.trim().isEmpty;
    return GestureDetector(
      onTap: onTap,
      behavior: HitTestBehavior.opaque,
      child: Container(
        constraints: const BoxConstraints(minHeight: 40),
        padding: const EdgeInsets.fromLTRB(10, 9, 8, 9),
        decoration: BoxDecoration(
          color: t.chip,
          borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 8),
          border: Border.all(color: t.border),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                empty ? placeholder : value.replaceAll('\n', '  '),
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 12.5,
                  color: empty ? t.faint : t.text,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Icon(Icons.edit_outlined, size: 15, color: t.faint),
          ],
        ),
      ),
    );
  }
}
