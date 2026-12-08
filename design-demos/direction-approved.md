# 方向选择记录

## 展示过的方向（2026-11-21）
- 方向一 · 八台可调参的仪器（Halide 式专业相机工具）：`design-demos/dir-1.html`，截图 `design-demos/shots/dir-1-final.png`
- 方向二 · 八种纸上的样片（编辑式阅读）：`design-demos/dir-2.html`，截图 `design-demos/shots/dir-2-final.png`
- 方向三 · 八种光（原研哉「让位」内核）：`design-demos/dir-3.html`，截图 `design-demos/shots/dir-3-final.png`
- 总览对比：`design-demos/shots/overview.png`
- 六张候选方向卡：`design-demos/directions.md`
- 打磨记录：`design-demos/polish-log.md`

## 用户选择原话
> 方案一

## 选定方向
**方向一 · 八台可调参的仪器**。中央命题：修图就是调参，8 套主题＝8 台专业仪器；上半照片、下半刻度参数；一屏只有一个强调焦点；差异落在刻度形态与强调色。

## 执行范围
- 已完成：产出完整可落地的 8 套主题规范稿 `design-demos/direction1-final.html`
  （每套：大手机预览 + 8 种刻度拓扑特写 + 17 色 token hex + 9 形态值 + 4 项对比度实测，
  8/8 全部达标）。
- **已实施（2026-11-21，v1.3.55+72）**：用户确认「就按这个方案实施，需要兼容白天夜晚双色模式」。
  - 16 组深浅色板逐项验证全过（`design-demos/tokens_direction1_dual.py`）；
  - `app/lib/theme/app_theme.dart` 落地原生色 + 8 条手调镜像，`forBrightness()` 查表切换；
  - `app/lib/widgets/lr_slider.dart` 实现 8 种刻度拓扑；
  - 全量测试 1226 全绿、analyze 零 error/warning；APK `dist/CamImg-v1.3.55-release.apk`；
  - 刻度验收图 `design-demos/shots/slider-matrix.png`（16 行，8 签名 × 双明度）；
  - 真机未验：交付时 `adb devices` 为空，待手机连接后装包。

## 品味表态
用户只说「方案一」，未附加风格评价。无额外偏好入库。
