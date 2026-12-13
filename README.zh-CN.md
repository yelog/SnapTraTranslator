# SnapTra Translator

[English](README.md) | [简体中文](README.zh-CN.md) | [日本語](README.ja.md) | [한국어](README.ko.md)

读到生词，鼠标指过去，轻按一个键就在原文旁看释义。按住同一个键可以连续查词，双按可以框选难句。SnapTra 常驻 macOS 菜单栏，图片和扫描版 PDF 中无法选中的文字也能查。

> **开发版说明**　本文介绍当前仓库中的代码。已发布版本可能尚未包含首次试词、每次上传图片前确认、仅在本机处理查询、看本句、按需对比来源和收藏复习。处理敏感材料前，请核对所装版本的更新说明和服务设置。

## 选择下载版本

| 版本 | 适合的任务 | 对应权限 |
| --- | --- | --- |
| [Mac App Store 版](https://apps.apple.com/cn/app/snaptra-translator/id6757981764) | 屏幕取词、框选翻译 | 截取屏幕需要「屏幕录制」 |
| [GitHub 直装版](https://github.com/yelog/SnapTraTranslator/releases) | 包含屏幕取词和框选，还能直接翻译其他应用中选中的文字，取决于来源应用是否支持 | 读取选区需要「辅助功能」，使用 OCR 时才需要「屏幕录制」 |

最低系统要求为 macOS 14。Apple 系统翻译需要 macOS 15 或更高版本，并安装对应语言包。**新装时，macOS 15 及以上默认用 Apple 系统句译，macOS 14 默认把句子发给有道在线翻译。** 从旧版升级后，请以「服务」中的实际配置为准。

## 试着读一句

1. 打开「通用」，选择「屏幕取词」并允许屏幕录制。选好源语言和目标语言。两者相同时，可以选择只查释义。
2. 鼠标指向 *Please **charge** the battery.* 中的 **charge**，轻按 **左 Control ⌃**。松开后词卡仍会保留。想安静试用，可以先关闭查词后自动朗读。
3. 按住 **左 Control** 移动鼠标，连续查几个词，松开即可收起。双按默认进入框选，拖出一行就能翻译。也可在「通用」中改为自动取段。
4. 在保留的词卡点「看本句」，结合上下文判断词义。在句卡点「对照原文」，发现漏字可直接修改。没取到词时可以重新框选，也可以从菜单栏打开「输入翻译…」，手动输入无需录屏权限。

菜单栏会显示当前按键和已启用的手势。「通用」里可改用 Shift、Control、Option、Command 或 Fn。直装版用户可以在其他应用中选中文字，将指针移到选区上按快捷键。开启「剪贴板回退」后，辅助功能读不到选区时会尝试 ⌘C。「原位显示（不改文档）」只在屏幕上覆盖译文。直装版的「用译文替换选区（Beta）」会尝试向原应用中的可编辑选区粘贴，请先回到原应用核对结果，避免重复粘贴。

## 查询内容会去哪里

| 操作 | 数据处理方式 |
| --- | --- |
| 屏幕取词和 OCR | 文字识别在本机进行。查词截取指针附近的小块区域，框选只截取选中区域。自动取段可能在本机截取指针所在显示器的整个画面，用于定位文字行或段落。 |
| 查词、翻译和发音 | 系统词典、离线词典和系统语音在本机工作。启用的在线服务会收到相应单词、句段或朗读文本。自定义模型按配置的地址接收文字。对比译文时，其他服务也可能收到原文。从词卡查看上下文，如需在线翻译，会先展示片段和接收方。 |
| 图片翻译 | 默认关闭。配置并启用后，每次上传前都会显示预览和接收方。确认后，框选或裁剪出的区域图片会发往配置的百度图片翻译接口。可以取消或重新框选。 |
| 仅在本机处理查询 | 在「设置 → 服务」开启后，暂停在线词典、在线翻译、自定义模型和图片上传，改用系统语音。本机能力不足时可能无法翻译。更新检查和下载仍可能联网。 |
| 服务测速 | 打开设置不会自动联网测速。主动测速使用固定样本文本 `hello`，可能访问多家服务。 |
| 查询记录与收藏 | 默认在本机记录查过的词、次数、时间和可用释义。在「服务 → 学习」可以关闭记录、清空记录，或导出 TXT、Anki TSV、CSV。收藏单独保存，例句由你主动选择是否保存。可从菜单栏点「复习 3 个词」回顾收藏。 |

语言选项包括简体中文、繁体中文、英语、日语、韩语、法语、德语、西班牙语、意大利语、葡萄牙语、俄语、阿拉伯语、泰语和越南语。实际可用范围取决于服务和语言对。

## 常见问题

- 屏幕取词失败时，到「系统设置 → 隐私与安全性 → 屏幕录制」检查权限，返回 SnapTra 后会自动复检。选中文本翻译失败时，检查下载渠道、辅助功能权限和来源应用是否支持读取选区。
- 缺少 Apple 译文时，在「系统设置 → 通用 → 语言与地区 → 翻译语言」安装对应语言包。
- 快捷键没有反应时，先在菜单栏核对当前按键，也可以换一个修饰键。「通用 → 高级设置 → 调试 OCR 区域」可查看取词范围。

<details>
<summary>早期版本截图</summary>

<p>
  <img src="docs/Xnip2026-01-19_10-55-57.png" alt="设置界面" width="64%" />
</p>
<p>
  <img src="docs/Xnip2026-01-19_00-02-09.png" alt="翻译气泡" width="49%" />
  <img src="docs/Xnip2026-01-19_00-06-14.png" alt="词典释义" width="49%" />
</p>
</details>

## 构建与测试

```bash
open "SnapTra Translator.xcodeproj"
xcodebuild -project "SnapTra Translator.xcodeproj" -scheme "SnapTra Translator" -configuration Debug build
xcodebuild -project "SnapTra Translator.xcodeproj" -scheme "SnapTra Translator" -configuration Release build
xcodebuild -project "SnapTra Translator.xcodeproj" -scheme "SnapTra Translator" test
xcodebuild -project "SnapTra Translator.xcodeproj" -scheme "SnapTra Translator" clean
```

测试选中文本翻译时，请使用 `SnapTra Translator Direct` 方案。Debug 和直装版在沙盒外运行，App Store 的 Release 构建启用沙盒，偏好设置的存储位置可能不同。

## 许可证

MIT License
