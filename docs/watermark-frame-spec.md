# 水印相框：详细需求与设计

> 版本：v3（2026-11-14）　状态：**P0 + P1 已实现并实机验通**（见 `docs/requirements.md` 第五十二、五十三轮；P1 = 拖拽摆放 + 九宫格吸附 + `.camframe` 导入导出 + 自建模板删除）
> 上位文档：`docs/beauty-watermark-plan.md` §3（原始构想）
> 本文档取代 §3 的细节，把它扩成可开发的需求
>
> **P0 落地时拍板的口径**（与下文建议一致）：① 品牌 logo 用**字标档**，图形档留 P2；
> ② 模板**存全局**，不写进 `EditDoc`；③ P0 只做参数级编辑，**拖拽摆放已在 P1（第五十三轮）补齐**；
> ④ 成品最长边**硬上限 8192**；⑤ 编辑页预览**不显示**相框。

---

## 0. 你的两点想法 → 我整理成什么

| 你说的 | 落成的设计 | 为什么这么做 |
|---|---|---|
| 「应该是一个大功能」 | 不是导出面板里的一个开关，而是**独立入口 + 模板体系 + 选择器 + 编辑器**，有自己的数据存储 | 一旦让用户自建模板，它就从「参数」升级成「资产」，得有自己的管理面 |
| 「预设模板不少于 8 套」 | **内置 10 套**（见 §2.2），覆盖极简 / 参数 / 复古 / 排版四类 | 8 套刚好卡线，10 套才有「怎么选都行」的从容感，且多出的两套成本很低（同一渲染器） |
| 「用户自己创作的模板」 | 完整 CRUD：新建（从内置复制）/ 编辑 / 重命名 / 删除 / 导入导出 JSON | 复制内置模板改是最省力的创作路径，比从白纸开始好 |
| 「模板信息要全」 | 模板不是几个开关，而是**图层化描述**：画布留白 + 文字 + logo + 色块 + 分隔线，每个图层有独立的位置/字号/颜色/透明度 | 「信息全」的本质是**表达力**够，能拼出任意版式，而不是给一堆预设开关 |
| 「预置各个品牌的 logo」 | 两档方案：**品牌字标**（默认，零风险）+ **图形 logo**（可选增强） | 图形商标打包分发有法律风险，字标是通行做法；见 §2.4 |
| 「预设模板自动识别」 | 读 EXIF 的 `Make` 自动匹配模板（索尼→原生参数、佳能→画廊标签…），可关闭 | 用户拍完不用挑，直接出片；同时参数自动填进模板（本来就要做） |
| 「用户编辑可以随意选用」 | 模板**不分来源**：内置和自建在同一列表、同样可编辑（内置的编辑时自动另存为副本） | 避免「内置的不能改」这种憋屈感 |
| 「要考虑性能，不要卡」 | 见 §4：模板元素缓存 + 逐张串行 + 预览用小图，给了可测的目标值 | 性能不能靠感觉验收，得写数字 |
| 「可以批量出图加相框」 | 批量导出复用现有进度条/取消机制，逐张处理；支持「按品牌自动选模板」 | 批量最容易 OOM，必须串行 + 及时释放 |

---

## 1. 产品定位与总目标

**一句话**：给照片加一层「出版级」的成品外观——留白、边框、参数、品牌标识，一次设置、批量应用。

**用户场景**（按优先级）：
1. 发朋友圈 / 小红书：白边 + 参数，显得专业（占 70%）
2. 交付客户：带作者署名与版权信息（20%）
3. 作品集 / 打印：留白 + 画廊标签（10%）

**总验收目标**：
- 选模板到导出 ≤ 3 次点击（不含编辑模板）
- 任意模板在 1024 与 6000 长成品上视觉一致（按短边比例）
- 批量 20 张 24MP 全程可取消、可看进度、不卡界面

---

## 2. 模板体系

### 2.1 核心架构决定：模板是**数据**，不是代码

这是整个功能的地基。两条路：

| 路线 | 做法 | 后果 |
|---|---|---|
| A. 每套模板写一段代码 | `switch (templateId) { case 'polaroid': ... }` | 加第 11 套就要改代码发版；**用户永远无法自建** |
| **B. 模板是图层 JSON，渲染器是解释器**（选定） | 一个通用渲染器读图层列表，按归一化坐标画 | 内置与自建走同一条路；加模板 = 加一段 JSON；导出/导入模板天然成立 |

模板结构：

```jsonc
{
  "id": "native_param",
  "name": "原生参数",
  "builtIn": true,          // 内置的编辑时自动另存
  "version": 1,
  "match": { "makes": ["sony"], "priority": 10 },   // 自动识别用
  "canvas": {
    "matteRatio": 0.055,     // 留白宽度 / 短边
    "color": "#FFFFFF",
    "radiusRatio": 0,        // 圆角 / 短边
    "shadow": false
  },
  "layers": [
    {
      "type": "text",
      "anchor": "bottomLeft",
      "offset": [0.055, 0.020],          // 相对短边
      "align": "left",
      "content": "{brandMark}",          // 变量，见 2.3
      "font": "mono",
      "sizeRatio": 0.022,
      "color": "#111111",
      "opacity": 1,
      "letterSpacingRatio": 0.08
    },
    {
      "type": "text",
      "anchor": "bottomRight",
      "offset": [0.055, 0.020],
      "align": "right",
      "content": "{model} · {focal} · {aperture} · {shutter} · {iso}",
      "font": "sans",
      "sizeRatio": 0.015,
      "color": "#666666"
    }
  ]
}
```

**图层类型**（够用且不复杂）：

| 类型 | 字段 | 用途 |
|---|---|---|
| `text` | content / anchor / offset / align / font / sizeRatio / color / opacity / letterSpacingRatio / lineHeightRatio / maxWidthRatio | 参数、品牌字标、标题 |
| `logo` | brand 或 imagePath / anchor / offset / heightRatio / color / opacity | 品牌标识、用户上传 logo |
| `rect` | anchor / offset / sizeRatio / color / opacity / radiusRatio | 信息条底色、色块 |
| `line` | from / to / widthRatio / color / opacity | 分隔线、装饰 |

**坐标系统（重要）**：所有尺寸与偏移都以**短边**为基准（`短边 × ratio`），anchor 决定从哪个角/边起算。这样横构图、竖构图、全景都能自动适应，不需要为每种比例单独调模板。

### 2.2 内置 10 套模板

| # | 名称 | 视觉 | 结构 | 适合 | 自动匹配 |
|---|---|---|---|---|---|
| 1 | **极简留白** | 四边等宽白边，无任何文字 | 画布 matte 5.5%，无图层 | 通用、二次创作 | 兜底（无匹配时） |
| 2 | **原生参数** | 白边 + 左下品牌字标、右下参数串 | matte 5.5%，两个 text | 索尼/松下用户发圈 | Sony |
| 3 | **胶片黑边** | 上下黑边（上 3%、下 9%），底部黄色字 `PORTRA` 风 | canvas 黑 + 2 text（黄/灰） | 复古、街拍 | Nikon / Fujifilm |
| 4 | **宝丽来** | 白边 + 下方大留白（18%），右下斜体日期 | matte 上/左右 6%、下 18%，1 text 斜体 | 人像、纪念 | — |
| 5 | **杂志留白** | 左侧 22% 留白，竖排小字参数，右侧照片 | 左 matte 22%，竖排 text + line | 作品集、编辑部风 | Leica |
| 6 | **细线内描边** | 无留白，照片内缩 4% 处 1px 白线，左下小字 | matte 0，rect（描边）+ text | 不改变构图比例 | — |
| 7 | **双色块** | 底部 12% 实色块（取照片主色），白字参数，左上 logo | rect + 2 text + logo | 社交平台、手机摄影 | Apple / 华为 / 小米 / vivo / OPPO |
| 8 | **画廊标签** | 上下白边，照片下居中两行（作品名 / 参数），衬线体 | matte 上 12% 下 14%，2 text 居中 | 打印、装框 | Canon |
| 9 | **品牌角标** | 无留白，右下角半透明 logo + 一行小字 | matte 0，logo + text（opacity 0.75） | 保持原构图加署名 | — |
| 10 | **旅行手账** | 底部 15% 白边，三行（地点/日期/参数），左侧竖线 | matte 下 15%，line + 3 text | 旅行、日记风 | — |

**视觉差异化检查**：10 套里有 3 套改变画布（黑白留白）、3 套改版式（竖排/居中/左线）、2 套不加边（内描边/角标）、2 套带色块。覆盖足够，不会出现「看起来都差不多」。

**实现成本**：模板 1、6、9 只有 0–2 个图层，成本极低；最复杂的是 5（竖排 + 左侧留白）和 10（三行 + 竖线），也都是一次性调试。

### 2.3 变量替换

模板文字里用 `{变量}`，渲染时替换：

| 变量 | 来源 | 示例 |
|---|---|---|
| `{make}` / `{model}` | EXIF Make / Model | `SONY` / `ILCE-7M4` |
| `{brandMark}` | 由 Make 映射成规范品牌字标（大写短名） | `SONY` / `Canon` / `NIKON` |
| `{lens}` | EXIF LensModel | `FE 24-70mm F2.8 GM II` |
| `{focal}` | 焦距（有 35mm 等效则两者都给） | `35mm` |
| `{aperture}` | 光圈 | `f/2.8` |
| `{shutter}` | 快门（自动格式化：`1/250s` / `2s`） | `1/250s` |
| `{iso}` | ISO | `ISO 400` |
| `{date}` / `{time}` | 拍摄时间 | `2026-11-14` / `14:20` |
| `{filename}` | 文件名去扩展名 | `DSC05442` |
| `{author}` / `{copyright}` | 导出面板已填 | `Evan Yang` |
| `{custom}` | 模板自定义字段（用户在编辑器里填） | `深圳 · 大鹏` |

**缺失处理**：EXIF 没有的字段渲染成空串，并**整段塌缩多余分隔符**——`SONY ·  · f/2.8` 要变成 `SONY · f/2.8`，不能留 `· ·`。这是很多工具做不到、但一眼就能看出的粗糙点。

### 2.4 品牌 Logo

两档，可同时存在：

| 档 | 做法 | 优点 | 缺点 | 建议 |
|---|---|---|---|---|
| **A. 品牌字标**（默认） | 用等宽/衬线字体渲染规范短名：`SONY` `Canon` `NIKON` `FUJIFILM` `LEICA` `LUMIX` `OM SYSTEM` `HASSELBLAD` `Apple` `HUAWEI` `XIAOMI` | 零依赖、零版权风险、任意缩放不糊、可着色 | 不是官方图形标 | **先做这个** |
| **B. 图形 logo**（增强） | 代码内手绘单色矢量 Path（每个 1–2KB） | 更像「官方水印」 | 逐个描点工作量大；商标打包分发有法律风险 | 只对 4–6 个大牌做，且默认关闭 |

**关于商标**：品牌 logo 用于「标明拍摄器材」通常属于说明性使用，但**随软件分发**属于另一回事。我的建议：
1. 默认用字标（几乎无风险）；
2. 图形 logo 作为可选资源，App 内明确写「商标归各品牌所有，仅用于标注拍摄器材」；
3. 若要商业发行，请法务确认后再开图形档。

**预置品牌清单**（字标档，12 个）：Sony / Canon / Nikon / Fujifilm / Leica / Panasonic(LUMIX) / Olympus(OM SYSTEM) / Hasselblad / Apple / HUAWEI / Xiaomi / vivo。

### 2.5 自动识别规则

用户在设置里可开关「按品牌自动选模板」。开启时，选中照片后按 EXIF `Make` 匹配：

```
make 含 "sony"           → 原生参数
make 含 "canon"          → 画廊标签
make 含 "nikon"/"fuji"   → 胶片黑边
make 含 "leica"          → 杂志留白
make 含 "apple"/"huawei"/"xiaomi"/"vivo"/"oppo"/"samsung" → 双色块
其余 / 读不到             → 极简留白
```

匹配逻辑放在**模板数据里**（`match.makes` + `priority`），不在代码里写死——这样用户自建模板也能声明「我适合索尼」，优先级高于内置即可。

**批量时尤其有用**：一次选 50 张（混着索尼和手机拍的），勾上「按品牌自动」，每张各用各的模板。

**不覆盖用户显式选择**：一旦用户手动选过某个模板，自动识别只对「还没选过」的照片生效（避免每次打开都被改回去）。

### 2.6 画幅自适应

| 情况 | 处理 |
|---|---|
| 横构图 / 竖构图 | 所有 ratio 基于短边，anchor 决定方向，天然自适应 |
| 全景（5:1） | 短边很窄 → 字号按短边算会变小，需提供「字号线宽下限」（≥ 8px 成品） |
| 正方形 | 正常 |
| 极小尺寸（< 800px） | 模板缩略图仍然可用，但字体可能 < 6px，提示「尺寸过小，水印可能不可读」 |

---

## 3. 渲染管线

```
ui.Image（已调色成品）
   ↓ FrameCompositor.compose()
   ├─ 1. 算画布尺寸：w' = w + 2·matte·S，h' = h + 上下 matte·S   （S = 短边）
   ├─ 2. 新建 PictureRecorder，画底（matte 色）+ 照片
   ├─ 3. 逐图层：text → TextPainter layout → drawParagraph
   │            logo → 缓存的 ui.Image → drawImageRect
   │            rect / line → drawRect / drawLine
   └─ 4. picture.toImage(w', h')
   ↓
ExportEncoder.encode()（现有：色域转换 + ICC + JPEG/PNG/TIFF）
```

**为什么不改 shader**：文字排版（换行、字距、字重）shader 做不了；且水印不能在调色预览里盖住画面。

**与色域的先后**：合成在**色域转换之前**（水印文字按 sRGB 画，随后整体转 P3）。这样水印的白色在 P3 下仍然是白，且省一次转换。若反过来（先转 P3 再画 sRGB 文字），文字会偏色。

---

## 4. 性能设计

### 4.1 可测目标

| 场景 | 目标 | 说明 |
|---|---|---|
| 打开模板选择器（10 套缩略图首次生成） | ≤ 600ms | 之后进缓存，再开 < 100ms |
| 拖动模板参数（字号/边距）时预览刷新 | ≤ 80ms | 预览用 480px 小图 |
| 单张 24MP 加框导出（不含调色渲染） | ≤ 1.2s | 合成部分 ≤ 0.4s |
| **批量 20 张 24MP** | ≤ 50s | 2.5s/张，串行 |
| 33MP + 留白导出峰值内存 | ≤ 700MB | 现在无框是 664MB，留白会到 ~700MB |
| UI 主线程卡顿 | 无 > 100ms 的掉帧 | 重活 await，不阻塞 |

### 4.2 瓶颈在哪（先说清楚，再谈优化）

| 环节 | 耗时占比（估） | 能否优化 |
|---|---|---|
| 调色渲染（shader） | 40% | 已有，不属本功能 |
| **文字排版（TextPainter.layout）** | **15%** | ✅ 可缓存：同模板同尺寸只排一次 |
| **logo 绘制** | 5% | ✅ 可缓存：按 (brand,color,高度档) 缓存 ui.Image |
| 画布合成（drawImage） | 10% | 基本是 GPU 拷贝，难优化 |
| **PNG/JPEG 编码** | 25% | 半可控：PNG 慢，JPEG 走原生 |
| 写盘 + MediaStore | 5% | 固定开销 |

结论：**缓存排版与 logo** 是最高性价比的优化，能砍掉约 20% 的重复开销；批量时更明显。

### 4.3 优化手段

1. **排版缓存**：key = `模板id|内容(已替换)|字号Px|字体|最大宽度Px`，LRU 64 条。批量同模板同尺寸时，除第一张外全部命中。
2. **logo 缓存**：key = `brand|color|高度Px(取整到档)`,LRU 32 条。高度取整到 8px 一档，避免每个尺寸都新画一张。
3. **缩略图复用**：模板选择器的预览用**照片库已有的缩略图**（不重新渲染），只做合成，单张 < 20ms。
4. **逐张串行**：批量时**绝不并行**。33MP 一张就要 130MB+，并行 2 张必 OOM。
5. **及时释放**：每张处理完 `dispose()` 渲染图、合成图、模板缓存以外的临时对象；已加 `try/finally`。
6. **预览降级**：拖动参数时先出 480px 预览，松手 200ms 后再出 1024px 的，避免连续拖动时反复渲染大图。
7. **进度与取消**：复用 `BatchExportProgress`，每张回调一次；取消信号在每张开始前检查。

### 4.4 批量时序

```
for (photo in photos) {
  if (cancelled) break;
  emit(photo.name);
  render  ← 调色（GPU，已有）
  compose ← 加框（GPU + 缓存的排版/logo）
  encode  ← 色域 + PNG/JPEG/TIFF（异步）
  save    ← MediaStore
  dispose ← 立即释放
}
```

**不做的事**：不预渲染全部、不并发多张、不在内存里攒结果。

### 4.5 性能验收方法

不能靠「感觉不卡」，按这三条量：

1. `adb shell dumpsys gfxinfo com.camimg.camimg` → 批量导出期间主线程掉帧率 < 5%
2. 日志打印每个阶段耗时（`[FrameCompose] layout=..ms draw=..ms total=..ms`），批量 20 张后取 p95
3. 内存：`dumpsys meminfo` 采样峰值（要写进验收表）

---

## 5. UI 设计

### 5.1 入口与整体流程

```
照片查看页 / 照片库多选
   ↓ 「加相框」（新入口，图标 Icons.filter_frames）
模板选择页（网格 + 缩略预览）
   ├─ 选中 → 底部参数区（边距/字号/颜色/文字）→ 「导出」
   └─ 「编辑此模板」→ 模板编辑器 → 保存为我的模板
```

**为什么单独一页**：模板选择需要看 10 套缩略图（一屏放不下，要滚动），塞进导出面板会挤爆。导出面板只保留「是否加框 + 当前模板名 + 编辑按钮」。

### 5.2 模板选择页

```
┌────────────────────────────┐
│ ← 相框模板        [按品牌自动] │
├────────────────────────────┤
│ ┌──────┐ ┌──────┐ ┌──────┐ │
│ │ 预览 │ │ 预览 │ │ 预览 │ │  ← 每格是「当前照片 + 该模板」
│ │ 极简 │ │ 原生 │ │ 胶片 │ │
│ └──────┘ └──────┘ └──────┘ │
│ ┌──────┐ ┌──────┐ ┌──────┐ │
│ │ 宝丽来│ │ 杂志 │ │ 双色 │ │
│ └──────┘ └──────┘ └──────┘ │
│ ... 我的模板 ... [+ 新建]    │
├────────────────────────────┤
│ 边距 ●───  字号 ●───  颜色 ⬤ │
│ [编辑模板]        [导出 N 张] │
└────────────────────────────┘
```

- 每格缩略图用**当前照片**渲染（不是示意图），用户看得到真效果
- 「我的模板」与内置同列，内置的角上带小锁标（点编辑时提示「将另存为我的模板」）
- 底部参数区只放**高频三项**（边距/字号/颜色），其余进编辑器

### 5.3 模板编辑器

分「布局 / 文字 / 颜色」三个 tab：

| tab | 内容 |
|---|---|
| 布局 | 画布留白（4 边独立或联动）、图层列表、选中图层的 anchor + 偏移 |
| 文字 | 内容（带变量插入按钮）、字体、字号、字距、行距、对齐 |
| 颜色 | 画布色、文字色、块色、透明度 |

交互：**直接拖图层**调整位置（比输入数字直观），拖动时显示辅助线（九宫格吸附）。小图实时预览。

### 5.4 导出面板的变化

现有面板加一处：

```
[✓] 加相框   当前：原生参数  [更换]
```

不在这里展开参数——保持导出面板简洁，参数在模板选择页调。

---

## 6. 数据存储

| 内容 | 位置 | 格式 |
|---|---|---|
| 内置模板 | 代码内 `lib/frame/builtin_templates.dart` | Dart const，随包发布 |
| 用户模板 | `files/frame_templates.json` | `{ "version": 1, "templates": [...] }` |
| 当前选择与偏好 | `files/frame_prefs.json` | `{ "templateId": "...", "autoMatch": true, "overrides": {...} }` |
| 用户上传 logo | `files/logos/<sha1>.png` | 原图，不缩放（渲染时按需缩放并缓存） |
| 模板导入导出 | 复用 `FilesBridge.saveFile/pickFile`，扩展名 `.camframe` | 单个模板的 JSON |

**版本策略**：`frame_templates.json` 带 `version`，读不懂的字段忽略、缺字段用默认值（与 sidecar 的宽松解析一致）。模板结构变更时升 version，老模板自动迁移。

**与照片的关系**：模板选择**存全局**（跟随"输出规格"），不写进 `EditDoc`。理由同上次：同一批照片统一风格更常用；如果某张要特殊处理，导出时临时改即可。

---

## 7. 分期与工作量

| 期 | 内容 | 人天 |
|---|---|---|
| **P0** | 模板数据模型 + 通用渲染器 + **8 套内置** + 模板选择页（含实拍预览）+ 导出接入 + 批量串行 + 排版/logo 缓存 | 8–10 |
| **P1** | 模板编辑器（拖拽 + 九宫格吸附）+ 用户模板 CRUD + 导入导出 + 补到 10 套 + 品牌字标 12 个 + 自动识别 | 6–8 |
| **P2** | 图形 logo（4–6 个大牌）+ 用户上传 PNG logo + 模板分享 | 4 |

**P0 一定要包含批量与缓存**——因为「批量卡不卡」是这条功能的生死线，不能等到 P1 再补。

---

## 8. 风险

| 风险 | 概率 | 影响 | 应对 |
|---|---|---|---|
| 33MP + 留白峰值内存超限 | 中高 | 低端机 OOM | 成品尺寸上限提示；或延后到「分块导出」完成后放开 |
| 品牌图形 logo 的商标合规 | 中 | 无法上架 | 默认字标；图形档默认关闭并附声明 |
| 竖排文字（杂志模板）实现麻烦 | 中 | 一套模板延期 | 用逐字 drawParagraph 堆叠实现，或改用横排改版式 |
| 模板图层多了之后编辑器难用 | 中 | 用户放弃自建 | P0 不给编辑器，先验证「选择够用」；编辑器只做拖拽 + 三个 tab |
| 批量时某张 EXIF 缺失导致模板排版错乱 | 低 | 个别图难看 | 变量缺失塌缩 + 整段宽度不足时截断（见 §2.3） |
| 缓存占内存 | 低 | 内存涨 | LRU 上限（排版 64 条 / logo 32 条），单条尺寸有上限 |

---

## 9. 需要你拍板（P0 已按建议口径执行，以下保留供 P1 复盘）

1. **品牌 logo 用哪档**？我建议默认**字标**（零风险、零成本），图形 logo 作为可选项后期加。如果你手里已有品牌图形的使用许可，可以直接上图形档。
2. **模板存全局还是跟照片**？我建议全局（批量统一风格），单张特殊需求在导出时临时改。
3. **P0 是否就要「模板编辑器」**？我建议不要——先把「10 套够不够用」验证了，再决定编辑器的复杂度。
4. **成品要不要限制最大尺寸**？33MP + 留白会推到 700MB 峰值，是否给个「最长边 ≤ 8000」的硬上限。
5. **要不要在编辑页预览里看到相框**？我建议**不显示**（会干扰调色判断），只在模板选择页和导出预览里看。

---

## 附：实际落地清单（P0，2026-11-14）

```
新增（已实现）
  lib/frame/frame_template.dart        模板 / 画布 / 四类图层 / 微调层 + JSON 宽松解析
  lib/frame/builtin_templates.dart     10 套内置模板（纯常量）
  lib/frame/brand_marks.dart           14 个变量替换 + 分隔符塌缩 + 27 条品牌字标
  lib/frame/frame_renderer.dart        图层解释器（排版缓存 64 条 / 主色取样 / 8192 上限）
  lib/frame/frame_store.dart           frame_prefs.json + frame_templates.json
  lib/frame/frame_export.dart          单张与批量共用的合成入口
  lib/pages/frame_picker_page.dart     模板选择页（真实预览 + 大图 + 微调）
  lib/pages/frame_editor_page.dart     参数级模板编辑器（P1 加拖拽）
  test/frame_test.dart                 22 条：序列化 / 变量 / 塌缩 / 几何 / 合成 / 缓存

修改（已接入）
  lib/export/export_encoder.dart       无需改动（合成在 encode 之前完成）
  lib/models/export_options.dart       frameEnabled / frameTemplateId / frameAdjust / frameCustom
  lib/services/batch_export_service.dart  逐张合成（串行，合成后取成品尺寸写 EXIF）
  lib/pages/edit_page.dart             单张导出同样合成
  lib/pages/viewer_page.dart           菜单「加相框」
  lib/pages/gallery_page.dart          多选栏「相框」
  lib/widgets/export_sheet.dart        加相框开关 +「更换」
  lib/widgets/batch_export_sheet.dart  同上

P1 追加（第五十三轮，已实现）
  lib/frame/frame_codec.dart          .camframe 编解码（format 校验 / 裸模板兼容 / 文件名清洗）
  lib/frame/frame_renderer.dart       layerBounds() 图层包围盒 + snapPlacement() 九宫格吸附
  lib/frame/frame_template.dart       placedLayer() 统一改位置 + 各图层 copyWith
  lib/frame/frame_store.dart          importTemplate / exportBytes / draftCopy
  lib/pages/frame_editor_page.dart    画布钉顶部 + 拖动 + 虚线九宫格 + 图层选择
  lib/pages/frame_picker_page.dart    菜单导入导出 + 长按删除 + 单张重算预览

仍未做（P1 收尾 / P2）
  · 品牌图形 logo（user 自带 PNG，imagePath 字段已留、渲染未接）
  · 批量 20 张 24MP 的实测耗时
  · 模板编辑器的绝对坐标摆放（现为「九宫格格子 + 朝内偏移」）
```

## 附：原始改动文件清单（规划稿）

```
新增
  lib/frame/frame_template.dart        模板/图层数据模型 + JSON
  lib/frame/builtin_templates.dart     10 套内置模板
  lib/frame/frame_renderer.dart        图层解释器 + 排版/logo 缓存
  lib/frame/frame_store.dart           用户模板与偏好读写
  lib/frame/brand_marks.dart           品牌字标映射 + 变量替换
  lib/pages/frame_picker_page.dart     模板选择页
  lib/pages/frame_editor_page.dart     模板编辑器（P1）
  lib/widgets/frame_preview.dart       缩略预览
  test/frame_template_test.dart        序列化/变量/塌缩
  test/frame_perf_test.dart            缓存命中与耗时基线

修改
  lib/export/export_encoder.dart       合成钩子（在色域转换之前）
  lib/export/export_options.dart       加 frameTemplateId / useAutoMatch
  lib/services/batch_export_service.dart  逐张合成
  lib/pages/viewer_page.dart           加「加相框」入口
  lib/pages/gallery_page.dart          多选栏加「加相框」
  pubspec.yaml                         如需 assets/logos（P2）
```
