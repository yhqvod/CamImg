# 内嵌字体与许可

本项目**只随包分发两套字体**，均为 SIL Open Font License 1.1：
可以商用、可以嵌入 App 分发、可以修改，唯一限制是不许把字体本身当商品单独售卖。

| 文件 | 字体 | 版本 | 许可 | 用途 |
|---|---|---|---|---|
| `IBMPlexMono-{Regular,Medium,SemiBold}.ttf` | IBM Plex Mono | 2.3 | SIL OFL 1.1（`OFL-IBMPlexMono.txt`） | 「霓虹工作台」「蓝图」等 `mono` 主题的数字与拉丁字母 |
| `NotoSerif-{Regular,Bold}.ttf` | Noto Serif | 2.x | SIL OFL 1.1（`OFL-NotoSerif.txt`） | 「暖调胶片」「编辑部」等 `serif` 主题的数字与拉丁字母 |

来源：
- IBM Plex Mono — <https://github.com/google/fonts/tree/main/ofl/ibmplexmono>
- Noto Serif — <https://github.com/googlefonts/noto-fonts>

## 中文怎么办

两套字体都只有拉丁 / 数字字形，没有汉字。运行时会按
`AppTheme.kCjkFallback`（`sans-serif`）回退到系统无衬线中文字体：

- Android：Noto Sans CJK（思源黑体，SIL OFL 1.1）
- iOS / macOS：PingFang SC（随系统提供，仅作运行时渲染，不随本 App 分发）

这样不会出现豆腐块，也不需要把 10MB 级的中文字体打进 APK。

## 为什么不用 `monospace` / `serif` 这类通用族名

通用族名最终映射到哪套字体由厂商 ROM 决定：可能是 Droid Sans Mono，
也可能是厂商自有字体，既不可控也无从确认许可。改成内嵌字体后，
字体文件、许可、版权声明都在仓库里，可审计。

其余文字使用 Flutter / 平台默认字体（Android 为 Roboto，Apache-2.0），
同样允许商用。
