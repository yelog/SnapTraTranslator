# SnapTra 图片翻译调研与本机实测

2026 年 12 月 16 日 · 代码基线 `a851051` · 重点考察英译简中、macOS 截图原位覆盖

**建议保留百度，优先验证本机局部回绘。** 已有能直接生成译图的开放权重模型，但本次没有找到同时证明了中文小字可靠、能在 Mac 上快速出图、许可适合产品分发的单一模型。对菜单、网页和文档，用 Vision 定位原字、翻译模型处理文字、Core Text 把译文画回原图，能把修改范围限制在文字框里。

**本机实测，五行英文约 0.38 秒出图。** 在 M2 Max 上，用 [腾讯 Hy-MT3-1.8B](https://huggingface.co/tencent/Hy-MT3-1.8B) 的 8 位 MLX 版本处理五行白底英文，从 OCR 到中文 PNG 的热运行中位数为 384 毫秒。相同样本换 Apple 系统翻译为 191 毫秒。前者是开放权重的文字模型，两套方案都用到了 Apple 框架。测试只用程序生成的样本，没有上传截图。尚未在 SnapTra 内与百度做同图测速。

## 1. 译图能还原到什么程度

独立测试程序生成了多张 1056 × 456 的下载设置界面样本。每张有五处文字，包含标题、正文、可用容量、链接和按钮。OCR 读取图片，程序按文字框估算字号、前景色和背景色，替换文字并导出原尺寸 PNG。绘制时使用系统字体，按框高和底色推断粗体、按钮居中等样式。没有直接读取用于生成原图的控件坐标或文案。

- **纯色背景**　同一布局切换深浅主题，并改变容量和进度条。模型加载后先跑一张，再测 10 张，耗时 311–341 毫秒。图标和进度条留在原图中，译文较短时保留原来的左边界或按钮中心。
- **渐变背景**　用单一颜色填掉原文字会留下明显矩形。对同一张横向渐变图，按列从文字框上下边缘取色补底后，色块消失。该次耗时 401 毫秒，只有一个样本。照片、磨砂玻璃、阴影和跨表格线区域仍需单独验证。
- **颜色管理**　第一次用默认色彩空间重建取样色，深色底从 RGB (37, 42, 49) 变成 (49, 56, 64)。显式统一为 sRGB 后，纯色样本边缘的取样值一致。真实截图需另验 Display P3。
- **保真边界**　对统一色彩空间后的 12 组原图和译图解码，逐像素比较。这 12 组包含首张、10 张深浅变体和一张未修复渐变。OCR 框外扩 4 像素后，框外共 4,924,915 个像素，RGB 变化为 0。渐变修复版另测，框外变化也为 0。这验证了裁剪范围，无法证明框内无残字、字体完全一致，或 OCR 漏掉的文字已翻译。

## 2. 哪些模型能直接交付译图

| 候选 | 能拿到什么 | 速度与质量证据 | 对 SnapTra 的判断 |
| --- | --- | --- | --- |
| [UniTranslator](https://huggingface.co/SeerRay-Lab/Unitranslator) | 输出译文和编辑图。Qwen2.5-VL-3B 加 FLUX.1-Kontext-dev，提供代码与研究权重 | [论文表 8](https://arxiv.org/pdf/2606.24333#page=19) 在 H800 环境报告 9.51 秒/图、约 50 GB 峰值显存，同表分步基线 3.22 秒/图。公布的定量方向不含中日韩 | 输入输出最接近现有百度流程。代码 Apache-2.0，权重另受 FLUX.1 Dev 非商用条款限制。适合研究对照 |
| [Qwen-Image-2.1 Image Translator LoRA](https://huggingface.co/ysharma/Qwen-Image-2.1-image-translator-LoRA) | 社区适配器。可自动翻译，也可指定最多 8 对替换文本。训练含中英日韩等 7 语种 | 作者在 A100 80 GB、1024 px 实测 40 步 19.9 秒，叠加 Turbo 6 步 3.9 秒、峰值 40.3 GiB。未完成 6、9、40 步的完整质量对照 | 适合研究中英短标题的改写效果。缺少快速版本质量证据，[基座研究许可](https://huggingface.co/Qwen/Qwen-Image-2.1/blob/main/LICENSE) 限非商用，商业用途需另取许可 |
| [Qwen-Image-Edit-2511](https://huggingface.co/Qwen/Qwen-Image-Edit-2511) 加 [LightX2V Lightning](https://huggingface.co/lightx2v/Qwen-Image-Edit-2511-Lightning) | 通用编辑模型与加速权重，均标 Apache-2.0。可用已核对的目标短语指导局部改字 | 40 步示例可降到 4 步。未找到同版本的 Mac 密集中文截图成图耗时和逐字准确性对照 | 如果要试可分发的生成式编辑，优先对少字海报做小范围实验。步数不能换算为秒数或正确率 |
| [VisTrans / PRIM](https://huggingface.co/yztian/VisTrans) | MIT 标注，获取文件需要接受访问条件。直接生成含译文的图片 | [论文](https://arxiv.org/html/2509.05146v1) 重点是窄文字图块和欧洲语言，PRIM 包括英译俄、法、罗马尼亚、德、捷克语 | 缺少整页中文 UI 和 Mac 延迟证据，不列入首轮 |
| [FlowTranslator](https://arxiv.org/pdf/2611.04303#page=9) | 论文方案。PP-OCRv5、商业豆包模型和 Z-Image-Turbo 组合，未核实完整开放实现 | 1,280 张英译中照片，在各方法共用文字框和目标译文时，OCR 回读精确匹配 40.08%，结构相似度 SSIM 0.9509。未报告可比单图时间 | 画面很像原图时，图中汉字仍可能错误。此项考察回绘，不能当作整套翻译准确率 |

**容易混淆的两类产品。** [TranslateGemma](https://huggingface.co/google/translategemma-4b-it#inputs-and-outputs) 和 [Index-Translate](https://github.com/bilibili/Index-Translate/blob/main/docs/image_translate_zh.md) 都能读图并输出翻译文字，仍需自行定位和回绘。[Qwen-MT-Image 2.0](https://help.aliyun.com/zh/model-studio/qwen-mt-image-api) 则是能直接出图的云 API，支持 55 种语言，要求可访问的输入 URL，返回同宽高 JPG 的临时 URL，输入宽高比在 1∶10 到 10∶1 之间。长条截图、二次下载、压缩和上传告知都要处理。未找到该服务对应的开放权重。

### 为什么把文字翻译和绘制分开

[IMTBench 表 2](https://arxiv.org/pdf/2603.10495#page=12) 的网页子集提供了一个有用对照。Qwen-Image 的文本得分 74.2，接近腾讯 77.2、有道 73.1。然而衡量「模型给出的译文是否真的出现在图里」的一致性得分分别是 **6.4、96.4、95.7**。这是评审模型打分，不能当成定位正确率。该实验没有测试百度、UniTranslator 或新版 Qwen 编辑权重。

对阅读工具来说，把一句话翻对但画错金额、快捷键或否定词，影响比字体稍有差异大得多。用排版引擎写入已经核对的字符串，可以单独检查漏译、越界和数字。背景修复模型只负责补背景，不需要生成汉字。

## 3. 同一台 Mac 上的速度

Apple M2 Max，96 GiB 统一内存，macOS 27.2.1。用 Swift 独立程序生成白底 Helvetica 27 px 英文。两组使用同样的 Vision 精确识别、英文纠错、文字框外扩 5 px 填白、苹方 26 px 绘制和 PNG 编码。每种尺寸跑 1 次后再重复相同图片 30 次。P50 取排序第 15 次，P95 取第 29 次，单位为毫秒。

| 输入 | Hy-MT3 全程 P50 / P95 | Apple 全程 P50 / P95 | Hy-MT3 分段 P50，识别 / 翻译 / 绘制编码 |
| --- | --- | --- | --- |
| 640 × 64，1 行 | 142 / 157 | 91 / 104 | 41 / 101 / 0.7 |
| 900 × 240，5 行 | 384 / 415 | 191 / 210 | 63 / 319 / 2.5 |
| 1280 × 480，10 行 | 699 / 724 | 357 / 547 | 86 / 604 / 6.1 |

**计时范围。** 从内存中的图像开始，到拿到 PNG 字节结束。Hy-MT3 包含 Swift 与常驻 Python 子进程之间的本地通信，不含 Python 导入和模型加载。两组都不含截屏、预览、用户确认、窗口上屏或磁盘写入。各段中位数相加不一定等于总耗时中位数。单一布局、重复文本和较高配置的 Mac 都限制了外推。

**冷启动风险。** 两个白底实验进程首次调用 Vision 分别花了 48.18 和 48.42 秒，后续独立界面实验中也出现过 0.22 秒的首次识别。首次慢的原因尚未隔离。Hy-MT3 白底实验还需约 0.77 秒导入、0.85 秒加载，首次翻译约 1.12 秒。SnapTra [已有识别超时和快速模式回退](../../SnapTra%20Translator/OCRRecognitionExecutor.swift#L163-L268)，测试程序直接等待 Vision。不能把 48 秒当作用户每次要等的时间，也不能拿热运行数据承诺首次体验。

**译文与资源。** [社区 MLX 8 位版](https://huggingface.co/netprojects/Hy-MT3-1.8B-MLX-8bit) 约 1.9 GB，许可证标注 Apache-2.0，白底实验 MLX 峰值约 2.10 GiB，不含应用其他内存。MLX 0.32.5，整批按换行送入，提示为软件界面，贪心解码。加载时 Transformers 对部分 RoPE 配置键给出未识别警告，短句生成成功，长上下文未验证。Apple 使用已安装语言包，逐行组成一批请求。

两组各 93 次白底处理均满足行数匹配、OCR 与输入相同、每行译文含中文且 PNG 非空。十行样本末句中的 *windows*，Apple 译成「窗户」，Hy-MT3 译成「窗口」。后者同时拿到了软件语境和整批上下文。这个差异可能来自上下文、提示或模型本身，单例无法区分，也不足以给两个模型排名。

## 4. 最值得参考的开源实现

| 项目 | 值得复用的思路 | 限制 |
| --- | --- | --- |
| [Mwoyeo](https://github.com/midagedev/mwoyeo/blob/main/README.zh-CN.md) · MIT | [Vision 分块，平底和渐变从周围补色，纹理区交给 Core ML MI-GAN，按原位、字号、字色回绘](https://github.com/midagedev/mwoyeo/blob/main/README.en.md#under-the-hood)。与本项目最接近 | 整体需要 macOS 26 和 Apple 芯片。[公开 0.15 秒](https://github.com/midagedev/mwoyeo/blob/main/tools/engine-bench/RESULTS.md) 只测三行 Apple 文字翻译，不能当整图速度 |
| [MI-GAN](https://github.com/Picsart-AI-Research/MI-GAN) | 提供 256 / 512 规格，适合仅修复纹理区域。[权重 MIT](https://github.com/Picsart-AI-Research/MI-GAN/blob/main/LICENSE-WEIGHTS)，[Core ML 转换示例](https://github.com/midagedev/mwoyeo/blob/main/tools/inpaint/convert_migan.py) 目标为 macOS 14 | 要求准确的字形掩膜。细线、图标和复杂纹理可能被补错，本次未跑该模型 |
| [OhMyShot](https://github.com/MMFoundation/OhMyShot/blob/main/Docs/ocr.md) | 按框外中位色填底，保留代码、文件名与独立数字。[性能记录](https://github.com/MMFoundation/OhMyShot/blob/main/Docs/perf.md#m2--translation-2026-10-08) 在 M3 Max 的 1520 × 1120 演示页上，从图像到浮层 659–684 毫秒 | 不同硬件和内容。复杂背景会露色块，长译文可能被缩短。仅参考设计和测量方式 |

另有 [AnyTrans](https://github.com/qzp2018/AnyTrans) 提供需要自行补齐翻译、擦除模块的框架。[TransAnyText](https://arxiv.org/abs/2608.16284) 用模型预测可渲染的 HTML 片段，再确定性排版，可借鉴其样式与文字分离的做法。两者都没有显示出比现有 Swift 代码更低的首期接入成本。

## 5. SnapTra 怎么接

**沿用现有图片窗口。** [当前百度适配](../../SnapTra%20Translator/SentenceTranslationService.swift) 接受最多 5 MiB 的图片，传入 Base64，设置 `paste=1`、`modelType=nmt`，检查非空译文。[上层流程](../../SnapTra%20Translator/AppModel.swift#L3273-L3346) 另需解码 `paste_img`。[原位窗口](../../SnapTra%20Translator/InPlaceTranslation.swift#L285-L342) 已能消费 `.ready(Data)`，按原框填满并裁剪。新本地路径直接交付原尺寸 PNG 即可。让百度的字段、认证和响应校验留在百度适配内。现有文字浮层只做明暗底色与布局，仍需增加局部擦除和回绘。

1. **先做常见界面。** [自动取段](../../SnapTra%20Translator/AppModel.swift#L2170-L2197) 已有行框和估算字号，可以复用。[手动框选](../../SnapTra%20Translator/AppModel.swift#L2252-L2295) 需要完整识别文字框。[自动整屏采集](../../SnapTra%20Translator/ScreenCaptureService.swift#L100-L110) 宽高各为原生的 60%，手动框选按原生倍率。对小字应比较原倍率局部重截，并检查内容是否已滚动或变更。
2. **按语义组织翻译。** 用现有[段落信息](../../SnapTra%20Translator/OCRService.swift#L16-L25)合并换行，菜单、表格和按钮独立编号。优先复用 [macOS 15+ 已安装的 Apple 批译](../../SnapTra%20Translator/AppModel.swift#L3400-L3437)做速度对照。需要开放权重或界面术语控制时再选 Hy-MT3。校验编号、数字、单位、URL 与快捷键，排不下时换行或退回文字卡，避免截断关键内容。
3. **按背景决定处理成本。** 纯色采样，平滑渐变插值，复杂纹理才试 MI-GAN。保留原图副本，限制绘制范围。遮挡图标、识别不全或修补置信度低时展示原文和独立译文，允许用户另选百度。
4. **保持现有隐私边界。** [仅在本机处理查询](../../SnapTra%20Translator/QueryPrivacy.swift#L3-L52) 当前连自定义回环地址也不信任。内置离线推理与可配置服务分开。外发图片仍逐次预览并确认，失败后不自动把图发给别家。此次 MLX 测试使用本机已有权重，不要求给应用增加 Python 或捆绑模型。

## 6. 什么结果值得切换默认方案

建议先做一轮 **60 张同图盲评**。菜单与设置、网页与 PDF、表格和混合代码、渐变与照片各 15 张。每类分配 8 张英译中、3 张中译英、2 张日译中和 2 张韩译中，覆盖浅色、深色和 Retina 小字。只用可外发的测试材料，在确认后用同一份裁图比较百度、Apple 回绘和 Hy-MT3 回绘。手动框选和自动取段再分开测真实流程。

| 验收项 | 建议的首轮判断条件，尚未验证 |
| --- | --- |
| 速度 | 普通界面 1–5 行热运行 P50 ≤ 0.5 秒、P95 ≤ 1 秒。从裁图就绪到实际上屏，另报冷启动、预览前耗时、超时率与回退率。人工确认等待单列 |
| 文字 | 数字、单位、金额、快捷键和否定词不能静默出错。人工核对漏译和错译，并比较输出图 OCR 回读与计划绘制的字符串 |
| 画面 | 同尺寸，纯色界面批准修改区外的像素不变。由人工检查残影、压线、错列、文字被截、字体过小及按钮偏移。复杂图单独评估 |
| 决策 | 在同一类截图中，人工可直接阅读的比例不低于百度且达到速度目标，再考虑设为默认。单列失败和降级样本，不能只统计成功出图的请求 |

**最先适合试用的场景是小块英文界面。** 本机方案已经能生成同尺寸译图，并保留文字框外的界面元素。照片、密集中文小字和反向翻译仍缺同图证据。在这些场景验证之前，保留现有百度入口最稳妥。
