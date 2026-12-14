# SnapTra Translator · Mac App Store 中英文文案草案

2026 年 12 月 13 日 · 仅供审阅，未提交商店

第一部分按仓库的 `v1.3.10` 标签撰写。第二部分是下一版的更新说明，第三部分是同一新版的完整替换描述。后两部分待商店构建验证后使用，版本号以实际提交为准。仅复制对应语言的正文。

## 一、稳定版描述 · v1.3.10

### 简体中文

指向生词，轻按查义。遇到难句，双按框选。

SnapTra 常驻 Mac 菜单栏。读网页、论文或扫描版 PDF 时，把鼠标移到词上，就能在原文旁查释义。图片里无法选中的字也可以试着查。

默认用左 Control 键。

- 轻按一下，松开后词卡仍会保留。
- 按住并移动鼠标，连续查几个词。松开即可收起。
- 连按两下，拖出一个框，翻译框内的文字。

屏幕取词和框选翻译需要「屏幕录制」权限。文字识别在 Mac 上完成。查词时截取指针附近的小块画面，框选时截取框内画面。若改用自动取段，SnapTra 会在本机截取指针所在显示器的画面，用来定位文字。

需要 macOS 14 或更高版本。新安装时，macOS 14 默认将句子发给有道在线翻译。macOS 15 及以上默认使用 Apple 系统翻译，需要安装相应语言包。

在线词典、翻译和发音服务会收到相应文字。自定义模型会在你配置的地址接收文字。图片翻译默认关闭。配置并使用百度图片翻译时，框选或裁剪出的区域图片会发给所配置的接口。

查过的词、查询次数、时间和可用释义会保存在 Mac 上。可以在「学习」中查看或清空记录。

### English

Point at a word and tap a key to see its meaning. Double-tap to draw a box around a difficult sentence.

SnapTra lives in your Mac’s menu bar. Look up words beside the text as you read a web page, a paper or a scanned PDF. You can even try it on text you can’t select in an image.

The default shortcut is Left Control.

- Tap once to keep the word card open after you release the key.
- Hold and move the pointer to look up several words. Release to dismiss the card.
- Double-tap and drag to translate the text inside the box.

Screen lookup and region translation require Screen Recording permission. Text recognition runs on your Mac. SnapTra captures a small area around the pointer or the box you draw. If you switch to automatic paragraph detection, it captures the full display under the pointer locally to locate the text.

Requires macOS 14 or later. On a fresh install, macOS 14 sends sentences to Youdao for online translation by default. On macOS 15 or later, the default is Apple Translation, which requires the corresponding language packs.

Online dictionaries, translators and speech services receive the relevant text. Custom models receive text at the address you configure. Image translation is off by default. If you set up and use Baidu image translation, SnapTra sends the selected or cropped image to the configured endpoint.

SnapTra saves words, lookup counts, dates and available definitions on your Mac. You can view or clear these records in Learning.

## 二、待发布更新说明 · What’s New

### 简体中文

- 在「通用」里试查一个词。忘了快捷键，打开菜单栏就能看见当前按键和用法。
- 轻按没取到词时，可以直接框选或输入。按住连续查词经过空白时，不会弹出错误提示。
- 在词卡点「查看上下文」，自动翻译原词所在的句子或列表项。只识别到片段时也会翻译，可以框选完整内容重新翻译。框选翻译后，点「对照原文」检查并修改漏字。
- 新安装默认先向一个来源请求句译，需要时再对比其他来源。原来已启用多个句译服务的用户会保留并行请求。
- 新增「仅在本机处理查询」。使用百度图片翻译时，每次发送前都能查看图片和接收方，确认、取消或重新框选。
- 查词记录可以关闭。想记住的词可以单独收藏，按需保存例句，再从菜单栏一次复习最多 3 个词。

### English

- Try a lookup in General. The menu bar now shows your current shortcut and what each gesture does.
- If a tap misses a word, draw a box or type the text. During continuous lookup, moving across blank space won’t trigger an error message.
- Choose View Context to see the word highlighted in its sentence or list item with an automatic translation. Partial excerpts are translated too. Select the full passage to translate it again. After translating a region, use Review Original to check and correct the text.
- Fresh installs request one sentence translation first. Choose another service to compare. If you already had multiple sentence services enabled, they’ll continue to run in parallel.
- Enable “On-device queries only” to keep new queries on your Mac. When using Baidu image translation, preview the image and destination before each upload. Confirm, cancel or redraw the box.
- Turn off lookup history and still save favorites. Include an example if you like, then review up to three words at a time from the menu bar.

## 三、新版完整替换描述 · Description

### 简体中文

指向生词，轻按查义。遇到难句，双按框选。

“Please charge the battery.” 里的 charge 是「收费」还是「充电」？把鼠标指向这个词，轻按左 Control。点「查看上下文」，就能对照高亮的 charge 和自动生成的译文。原文不完整时，可以框选整句再译。

SnapTra 常驻 Mac 菜单栏，适合读网页、论文和扫描版 PDF。默认按住左 Control 并移动鼠标可以连续查词，双按则可框选一行或一段。没取到词时，可以重新框选，或从菜单栏打开「输入翻译…」。手动输入无需录屏权限。

译文里少了一个「不」？框选翻译后，点「对照原文」检查识别结果，改字后重新翻译。新安装默认先用一个服务翻译句子。启用多个服务后，按需点「对比」查看其他译文。升级前已启用多个句译服务时，会保留并行请求。

想记住一个词，就把它收藏起来。例句由你选择是否保存。菜单栏的「复习 3 个词」会优先选取到期的收藏词。查词记录默认保存在 Mac 上，可以在「设置 → 服务 → 学习」中关闭或清空。收藏单独管理。

权限和数据

- 屏幕取词和框选翻译需要「屏幕录制」权限。文字识别在本机完成。查词截取指针附近，框选截取框内区域。点「查看上下文」后，SnapTra 可能在原词周围扩大截取范围，尝试补全原文。自动取段会在本机截取指针所在显示器的画面来定位文字。
- 需要 macOS 14 或更高版本。新安装时，macOS 14 默认将句子发给有道在线翻译。macOS 15 及以上默认使用 Apple 系统翻译，需要相应语言包。
- 在线词典、翻译、发音和自定义模型会收到相应文字。「查看上下文」会自动把识别结果（包括不完整的片段）发送给首选句译服务，或按并行设置发送给多个服务。重新框选或提交修改后也会自动发送，无需再次确认。截图仅在本机处理。
- 图片翻译默认关闭。使用百度图片翻译时，每次确认预览后，才会把框选或裁剪出的区域图片发给所配置的接口。
- 在「设置 → 服务」开启「仅在本机处理查询」后，新的查询暂停使用在线服务、自定义模型和图片上传，发音使用系统语音。本机不支持的语种可能无法翻译。词典和语言包下载仍可能联网。

### English

Point at a word and tap a key to see its meaning. Double-tap to draw a box around a difficult sentence.

What does “charge” mean in “Please charge the battery”? Point at the word and tap Left Control. Choose View Context to see the word highlighted in the original text alongside an automatic translation. If the sentence is missing or incomplete, draw a box around the whole sentence to translate it.

SnapTra lives in your Mac’s menu bar as you read web pages, papers and scanned PDFs. By default, hold Left Control and move the pointer to look up several words. Double-tap to draw a box around a line or paragraph. If a lookup misses, redraw the box or choose Type to Translate… from the menu bar. Typed input needs no Screen Recording permission.

Did the translation miss a “not”? After translating a region, choose Review Original to check the recognized text, correct it and translate again. Fresh installs request one sentence translation first. If you enable more services, use Compare to try another. If you had multiple sentence services enabled before upgrading, they’ll continue to run in parallel.

Save a word as a favorite and decide whether to include an example. Review 3 Words in the menu bar starts with favorites due for review. Lookup history is stored on your Mac by default. Turn it off or clear it in Settings → Service → Learning. Favorites are managed separately.

Permissions and data

- Screen lookup and region translation require Screen Recording permission. Text recognition runs on your Mac. SnapTra captures the area near the pointer or the box you draw. When you choose View Context, SnapTra may capture a wider area around the word to find the full passage. Automatic paragraph detection captures the full display under the pointer locally to locate the text.
- Requires macOS 14 or later. On a fresh install, macOS 14 sends sentences to Youdao for online translation by default. On macOS 15 or later, the default is Apple Translation, which requires the corresponding language packs.
- Online dictionaries, translators, speech services and custom models receive the relevant text. View Context automatically sends the recognized text, even a partial excerpt, to your first available enabled translator or to all of them in parallel mode. Selecting a new area or submitting edits also sends the text without another prompt. Screenshots for View Context stay on your Mac.
- Image translation is off by default. When you use Baidu image translation, SnapTra sends the selected or cropped image to the configured endpoint only after you confirm each preview.
- In Settings → Service, enable “On-device queries only” to pause online services, custom models and image uploads for new queries. Speech uses the system voice. Translation may be unavailable for unsupported languages. Dictionary and language pack downloads can still use the network.

## 提交前核对 · 内部备注

- 用实际签名的商店版核对首次安装与升级、手势、授权、服务请求、图片确认和记录开关。逐项删去未随包交付或尚未验证的内容，同步检查截图和隐私说明。
- `v1.3.10` 可清空记录，关闭自动记录的开关属于后续版本。不要把新版的联网限制、上下文翻译或图片预览写入旧版描述。
- 商店版仅宣传屏幕识别和已交付的手动输入。直接读取其他应用的选区、剪贴板回退和写回选区属于直装渠道。暂不承诺商店包导出结果、自动选准词义或具体响应速度。

核对依据包括 [产品评审](2026-12-12-product-ux-review.md)、[变更记录](../../CHANGELOG.md)、[中文指南](../../README.zh-CN.md)、[英文指南](../../README.md)、[中文隐私说明](../privacy-zh.html) 和 [英文隐私说明](../privacy.html)。稳定版范围按 `v1.3.10` 标签中的 `UpdateChecker.swift`、`SettingsStore.swift`、`AppModel.swift` 和 `LearningSettingsView.swift` 核对，未在此草案中推定商店当前上架版本。
