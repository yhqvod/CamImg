import 'package:camimg/theme/app_theme.dart';
import 'package:camimg/theme/theme_widgets.dart';
import 'package:flutter/material.dart';

import '../adjust/crop.dart';
import 'lr_slider.dart';
import 'quad_overlay.dart';

/// 裁剪与几何面板：比例、旋转、翻转、四边裁切。
///
/// 面板按「一节一件事」组织：比例 → 旋转翻转 → 几何校正（角度）→
/// 透视校正 → 裁切边距。每一节有小标题和分隔线，控件不再混在一堆里。
class CropControls extends StatelessWidget {
  const CropControls({
    super.key,
    required this.crop,
    required this.srcSize,
    required this.quarterTurns,
    required this.onChanged,
    required this.onFeedback,
    required this.onCommit,
    required this.onQuadEditing,
    required this.onFinishQuad,
    required this.quadAdjusting,
    this.onAutoLevel,
    this.onAutoVertical,
    this.onAutoQuad,
  });

  final CropSpec crop;

  /// 未旋转的源图尺寸。比例必须按「源图尺寸 + 旋转次数」算，
  /// 才能和渲染器使用同一套宽高比（见 [CropRatios.viewAspectOf]）。
  final Size srcSize;

  /// 当前 90° 旋转次数（0..3）。
  final int quarterTurns;
  final ValueChanged<CropSpec> onChanged;
  final ValueChanged<String?> onFeedback;
  final VoidCallback onCommit;

  /// 一键摆平：自动找出画面里最明显的水平线并拉正。
  final VoidCallback? onAutoLevel;

  /// 一键摆正：自动找出画面里最明显的竖直线并拉正。
  final VoidCallback? onAutoVertical;

  /// 自动吸附四角：找出画面里的四条边并求交点，填进四点透视。
  final VoidCallback? onAutoQuad;

  /// 请求进入「四角调整态」：预览退回未变形的图并显示可拖手柄。
  final VoidCallback onQuadEditing;

  /// 结束调整：预览切成拉正后的结果。
  final VoidCallback onFinishQuad;
  final bool quadAdjusting;

  @override
  Widget build(BuildContext context) {
    final t = appTheme;

    // 数值列宽度本面板统一：「角度」是 ±45 一位小数（最长「+45.0」），
    // 比「±100」还宽一点。各写各的会让轨道右端差几像素，拇指落不到同一条线。
    final valueWidth = sliderValueWidth(const [
      (min: -45.0, max: 45.0, decimals: 1),
      (min: -100.0, max: 100.0, decimals: 0),
      (min: 0.0, max: 45.0, decimals: 0),
    ]);

    Widget edge(String label, double value, void Function(double) set) =>
        LrSlider(
          label: label,
          value: value,
          min: 0,
          max: 45,
          center: 0,
          valueWidth: valueWidth,
          onChanged: (v) => set(v),
          onFeedback: onFeedback,
          onChangedEnd: onCommit,
          height: 33,
        );

    // 角度和它的两个「自动」按钮是一件事：先把画面摆平，再谈透视。
    // 放在同一节里，用户不用在面板上下找。
    final angleSection = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LrSlider(
          label: '角度',
          value: crop.angle,
          min: -45,
          max: 45,
          center: 0,
          decimals: 1,
          valueWidth: valueWidth,
          onChanged: (v) => onChanged(crop.copyWith(angle: v)),
          onFeedback: onFeedback,
          onChangedEnd: onCommit,
          height: 33,
        ),
        if (onAutoLevel != null || onAutoVertical != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 2),
            child: Row(
              children: [
                if (onAutoLevel != null) ...[
                  ThemedOutlineButton(
                    label: '自动水平',
                    icon: Icons.horizontal_rule,
                    dense: true,
                    onTap: onAutoLevel,
                  ),
                  const SizedBox(width: 6),
                ],
                if (onAutoVertical != null)
                  ThemedOutlineButton(
                    label: '自动竖直',
                    icon: Icons.vertical_align_center,
                    dense: true,
                    onTap: onAutoVertical,
                  ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '自动找线拉正',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.right,
                    style: TextStyle(fontSize: 9.5, color: t.faint),
                  ),
                ),
              ],
            ),
          ),
      ],
    );

    // 两套透视方式互斥：滑块只能生成对称梯形，四点是它的超集。
    // 切换时把另一套清零，避免 sidecar 里存着两个互相矛盾的值。
    final perspectiveSection = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ThemedSegmented(
          labels: const ['滑块校正', '四点校正'],
          icons: const [Icons.tune, Icons.crop_free],
          index: crop.hasQuad ? 1 : 0,
          onChanged: (i) {
            if (i == 0) {
              onChanged(crop.copyWith(clearCorners: true));
              onCommit();
            } else {
              if (!crop.hasQuad) {
                onChanged(crop.copyWith(
                  corners: CropSpec.fullQuad,
                  perspectiveV: 0,
                  perspectiveH: 0,
                ));
              }
              onQuadEditing();
            }
          },
        ),
        const SizedBox(height: 8),
        if (crop.hasQuad) ...[
          // 三个按钮 + 右侧摘要原来挤在一个定高 Row 里，360dp 的手机上
          // 摘要会把按钮压到换行之外（Release 里直接看不见）。改成
          // Wrap 自动换行，摘要单独占一行，绝不裁切。
          Wrap(
            spacing: 6,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (quadAdjusting)
                ThemedOutlineButton(
                  label: '完成调整',
                  icon: Icons.check,
                  selected: true,
                  dense: true,
                  onTap: onFinishQuad,
                )
              else
                ThemedOutlineButton(
                  label: '调整四角',
                  icon: Icons.open_with,
                  dense: true,
                  onTap: onQuadEditing,
                ),
              ThemedOutlineButton(
                label: '四角复位',
                icon: Icons.restart_alt,
                dense: true,
                onTap: () {
                  onChanged(crop.copyWith(corners: CropSpec.fullQuad));
                  onCommit();
                },
              ),
              if (onAutoQuad != null)
                ThemedOutlineButton(
                  label: '自动吸附',
                  icon: Icons.center_focus_strong,
                  dense: true,
                  onTap: onAutoQuad!,
                ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(
              quadSummary(crop.corners!),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 9.5, color: t.subtext),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(left: 2, top: 5, bottom: 2),
            child: Text(
              quadAdjusting
                  ? '调整中：预览保持原图便于对齐，可连续拖动多个角；点「完成调整」看结果'
                  : '拖动画面四个角框住倾斜的墙面；可随时再调整',
              style: TextStyle(fontSize: 9.5, color: t.faint, height: 1.4),
            ),
          ),
        ] else ...[
          LrSlider(
            label: '垂直透视',
            value: crop.perspectiveV,
            min: -100,
            max: 100,
            center: 0,
            decimals: 0,
            valueWidth: valueWidth,
            onChanged: (v) => onChanged(
                crop.copyWith(perspectiveV: v, clearCorners: true)),
            onFeedback: onFeedback,
            onChangedEnd: onCommit,
            height: 33,
          ),
          LrSlider(
            label: '水平透视',
            value: crop.perspectiveH,
            min: -100,
            max: 100,
            center: 0,
            decimals: 0,
            valueWidth: valueWidth,
            onChanged: (v) => onChanged(
                crop.copyWith(perspectiveH: v, clearCorners: true)),
            onFeedback: onFeedback,
            onChangedEnd: onCommit,
            height: 33,
          ),
          // 径向畸变独立于透视：正值画面外鼓（桶形），负值内收（枕形）。
          LrSlider(
            label: '镜头畸变',
            value: crop.distortion,
            min: -100,
            max: 100,
            center: 0,
            decimals: 0,
            valueWidth: valueWidth,
            onChanged: (v) => onChanged(crop.copyWith(distortion: v)),
            onFeedback: onFeedback,
            onChangedEnd: onCommit,
            height: 33,
          ),
          Padding(
            padding: const EdgeInsets.only(left: 2, top: 2, bottom: 2),
            child: Text(
              '正值边缘外鼓（桶形）· 负值边缘内收（枕形）；广角镜头通常用负值拉直',
              style: TextStyle(fontSize: 9.5, color: t.faint, height: 1.4),
            ),
          ),
        ],
      ],
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          // 横向能滚，但高度得按字号放大，否则大字体下比例胶囊里的字被切。
          height: MediaQuery.textScalerOf(context).scale(30),
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: CropRatios.all.length,
            separatorBuilder: (_, __) => const SizedBox(width: 6),
            itemBuilder: (context, i) {
              final (label, ratio) = CropRatios.all[i];
              final selected = crop.ratioLabel == label;
              final sel = t.selectedColors;
              return GestureDetector(
                onTap: () {
                  // 「自由」只解除比例约束，不动已经框好的范围——否则用户
                  // 刚调好的构图会被一次点击抹掉，看起来就像画面自己跳了一下。
                  if (ratio == -1) {
                    onChanged(crop.copyWith(ratioLabel: label));
                    onCommit();
                    return;
                  }
                  // 以当前裁剪框的中心为锚点重新按比例取框：换比例时构图不跳，
                  // 只在必要时平移回画面内（绝不缩放，缩放会破坏比例）。
                  final anchor = crop.rect.center;
                  onChanged(crop.copyWith(
                    rect: CropRatios.centeredFor(
                      srcSize: srcSize,
                      quarterTurns: quarterTurns,
                      ratio: ratio,
                      anchor: anchor,
                    ),
                    ratioLabel: label,
                  ));
                  onCommit();
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 11),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: selected ? sel.fill : t.chip,
                    borderRadius: BorderRadius.circular(t.hardEdges ? 2 : 15),
                    border: Border.all(
                      color: selected ? sel.border : t.border,
                      width: 1,
                    ),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      color: selected ? sel.text : t.subtext,
                      fontSize: 11,
                      fontWeight:
                          selected ? FontWeight.w600 : FontWeight.normal,
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        const SizedBox(height: 4),
        // 旋转 / 翻转 / 重置：五格等宽，图标在上文字在下。
        // 之前用 spaceEvenly 排，「水平翻转」被挤成两行。
        Row(
          children: [
            ThemedIconAction(
              icon: Icons.rotate_left,
              label: '左转',
              onTap: () {
                onChanged(crop.rotatedCcw().copyWith(
                  rect: const Rect.fromLTWH(0, 0, 1, 1),
                  ratioLabel: '原图',
                ));
                onCommit();
              },
            ),
            ThemedIconAction(
              icon: Icons.rotate_right,
              label: '右转',
              onTap: () {
                onChanged(crop.rotatedCw().copyWith(
                  rect: const Rect.fromLTWH(0, 0, 1, 1),
                  ratioLabel: '原图',
                ));
                onCommit();
              },
            ),
            ThemedIconAction(
              icon: Icons.flip,
              label: '水平翻转',
              onTap: () {
                onChanged(crop.flippedH());
                onCommit();
              },
            ),
            ThemedIconAction(
              icon: Icons.swap_vert,
              label: '垂直翻转',
              onTap: () {
                onChanged(crop.flippedV());
                onCommit();
              },
            ),
            ThemedIconAction(
              icon: Icons.restart_alt,
              label: '重置',
              onTap: () {
                onChanged(CropSpec.identity);
                onCommit();
              },
            ),
          ],
        ),
        const SizedBox(height: 8),
        ThemedSectionHeader(
          title: '几何校正',
          trailing: crop.hasGeometry
              ? GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: () {
                    onChanged(crop.copyWith(
                      angle: 0,
                      perspectiveV: 0,
                      perspectiveH: 0,
                      distortion: 0,
                      clearCorners: true,
                    ));
                    onCommit();
                  },
                  child: Text(
                    '复位',
                    style: TextStyle(fontSize: 10.5, color: t.highlight),
                  ),
                )
              : null,
        ),
        angleSection,
        const SizedBox(height: 6),
        ThemedSectionHeader(title: '透视校正'),
        perspectiveSection,
        if (!crop.hasQuad &&
            (crop.angle != 0 ||
                crop.perspectiveV != 0 ||
                crop.perspectiveH != 0))
          Padding(
            padding: const EdgeInsets.only(left: 2, top: 1, bottom: 3),
            child: Text(
              '已自动收边，梯形外侧不会露出空白',
              style: TextStyle(fontSize: 9.5, color: t.faint),
            ),
          ),
        const SizedBox(height: 6),
        ThemedSectionHeader(title: '裁切边距'),
        edge('左边', crop.rect.left * 100,
            (v) => onChanged(crop.copyWith(
                rect: Rect.fromLTRB(
                    (v / 100).clamp(0, crop.rect.right - 0.05), crop.rect.top,
                    crop.rect.right, crop.rect.bottom)))),
        edge('右边', (1 - crop.rect.right) * 100,
            (v) => onChanged(crop.copyWith(
                rect: Rect.fromLTRB(
                    crop.rect.left, crop.rect.top,
                    (v / 100).clamp(crop.rect.left + 0.05, 1.0),
                    crop.rect.bottom)))),
        edge('上边', crop.rect.top * 100,
            (v) => onChanged(crop.copyWith(
                rect: Rect.fromLTRB(
                    crop.rect.left, (v / 100).clamp(0, crop.rect.bottom - 0.05),
                    crop.rect.right, crop.rect.bottom)))),
        edge('下边', (1 - crop.rect.bottom) * 100,
            (v) => onChanged(crop.copyWith(
                rect: Rect.fromLTRB(
                    crop.rect.left, crop.rect.top, crop.rect.right,
                    (v / 100).clamp(crop.rect.top + 0.05, 1.0))))),
      ],
    );
  }
}
