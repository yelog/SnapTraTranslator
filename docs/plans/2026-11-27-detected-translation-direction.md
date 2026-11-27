# 单词与句子自动翻译方向 Implementation Plan

> **For Claude:** REQUIRED SUB-SKILL: Use superpowers:executing-plans to implement this plan task-by-task.

**Goal:** 配置 `A → B` 时，单词和句子使用同一规则：原文是 A，译成 B；原文是 B，译成 A；原文是可辨识的第三种语言 C，从 C 译成 B。

**Architecture:** 将「这段原文是什么语言」与「这次请求该往哪个方向翻译」分开。前者在本机处理语言证据和不确定性；后者是纯函数，产生现有的 `LookupLanguagePair`。每次查询只决定一次方向，下游复用结果，不改全局配置，不新增翻译服务、网络请求或设置项。

**Tech Stack:** Swift、Foundation `Locale.Language`、NaturalLanguage `NLLanguageRecognizer` / `NLTokenizer`、Vision、现有 Apple Translation 和第三方服务、XCTest。

---

## 现状与证据

- `SnapTra Translator/LookupDirection.swift:117-155`：开启双向时，比较配置两端和原文的**书写系统**；只可能返回配置对或其反向。两端同为拉丁字母时直接返回配置对。`:254-256` 将所有表意文字计为 `Hans`，不能区分简体、繁体和日文汉字。
- `SnapTra Translator/AppModel.swift:1551-1559,1827,1948,2041,2207,3753-3771`：光标取词、划选、光标句段和框选 OCR 已经汇入同一个 resolver，不需要分别重写。关闭双向时，光标取词还有 `shouldLookup` 过滤；不能为了新功能把它删掉或加到原本不做过滤的句子入口。`SnapTra Translator/SettingsStore.swift:818-820` 中现有开关的默认值为 `true`。
- `SnapTra Translator/OCRService.swift:8-11,198-211,248,453,590-604` 和 `SnapTra Translator/AppModel.swift:515-519,1485-1490`：OCR 原本就拿到了整行，但只把词和位置传出；ASCII 与带重音的拉丁字母被当成两种 token。
- 本机分别编译并运行了现有 resolver、`OCRService.tokenTexts`，并用未加提示的 `NLLanguageRecognizer` 做了对照。下列都是测试文本，不是线上统计：

| 输入（配置 `en → zh-Hans`） | 当前结果 | 期望 / 含义 |
|---|---|---|
| `This library opens at nine.` | `en → zh-Hans` | 保持 |
| `这家图书馆今天开放。` | `zh-Hans → en` | 保持 |
| `La bibliothèque ferme à dix-huit heures.` | `en → zh-Hans` | `fr → zh-Hans`；本机 NL 首选 `fr` |
| `明日は図書館に行きます。` | `en → zh-Hans` | `ja → zh-Hans`；本机 NL 首选 `ja` |
| `這間圖書館今天沒有開放。` | `zh-Hans → en` | 严格区分简繁时为 `zh-Hant → zh-Hans` |
| `café` | 取词为 `["caf", "é"]` | 传给检测器和词典的都应是完整的 `café` |

仅改用 `dominantLanguage` 也不够：本机对孤立的 `Gift` 把瑞典语排第一（约 0.33），对简繁共用的 `你好` 把繁体排第一（约 0.80）。这些分数不是准确率，也不是跨系统版本的契约。

## Task 1：把路由规则变成可测试的纯函数

**Files:** `SnapTra Translator/LookupDirection.swift`；`SnapTra TranslatorTests/LookupDirectionTests.swift`。

1. 先写表驱动用例，直接传入**已识别语言**，不依赖系统模型或已安装的翻译包。覆盖下表：

   | 配置 | 识别结果 | 实际方向 |
   |---|---|---|
   | `en → zh-Hans` | `en-GB` / `zh-Hans` / `fr` / 未识别 | 依次为配置对 / 反向 / `fr → zh-Hans` / 配置对 |
   | `en → fr` | `fr` / `es` | `fr → en` / `es → fr`（同文字系统） |
   | `en → zh-Hans` | 确认的 `zh-Hant` | `zh-Hant → zh-Hans`（翻译服务是否支持另判） |
   | `zh-Hans → en` | `ja` | `ja → en`（不能写死第三语言总是译成中文） |
   | `en → en` | `en` / `de` | 同语直出 / `de → en`，不创建重复反向 |

2. 在现有 `LookupLanguagePairResolver` 中增加下列路由核。传入的是已消歧的有效标识；没有足够证据传 `nil`。配置命中保留其原始标识，不因为忽略地区做匹配就丢失请求端的用户选择。

   ```swift
   static func route(configured pair: LookupLanguagePair, identifiedSource id: String?) -> LookupLanguagePair {
       guard let id, !id.isEmpty, id != "und" else { return pair }
       let detected = Locale.Language(identifier: id)
       guard let code = detected.languageCode else { return pair }
       func matches(_ identifier: String) -> Bool {
           let configured = Locale.Language(identifier: identifier)
           return configured.languageCode == code && configured.script == detected.script
       }
       if matches(pair.sourceIdentifier) { return pair }
       if matches(pair.targetIdentifier) { return pair.reversed() }
       return .fixed(sourceIdentifier: id, targetIdentifier: pair.targetIdentifier)
   }
   ```

3. 双向关闭时沿用现有固定方向及入口过滤，根本不调用新检测器；开启时不以「配置两端脚本不同」为前提。把旧测试 `testSupportsBidirectionalDetectionReturnsFalseForSameScript` 限定为旧脚本启发式的测试，或替换成真正验证 `en ↔ fr` 的路由测试。

## Task 2：本地语言识别，保留对短词和混排的保守行为

**Files:** `SnapTra Translator/LookupDirection.swift`；`SnapTra TranslatorTests/LookupDirectionTests.swift`。

1. 检测器接收原文、可选的所在行/句或来源语言提示，以及配置对；输出可用的语言标识或 `nil`。先复用 `filteredObservedText` 清理 URL、账号和纯数字，**只清理识别用的副本**。保留原文给翻译、复制和词典。纯噪声没有语言证据，不生成第三语言。
2. 对有足够文本的句子，用本地 `NLLanguageRecognizer.languageHypotheses(withMaximum:)`。不把 `languageConstraints` 限制在 A/B 或 Apple 已安装语言包；否则第三种语言从一开始就不可能出现。结合首选得分、领先第二名的幅度、文本长度和脚本相容性接受或拒绝候选。保留已有的中英混排主导文字和近似平局回退行为；不要把 0.55 的**脚本占比**用作识别模型的置信门槛。
3. 取词时优先尊重词自身的明确证据；对 `pain`、`Gift` 等共形词，优先利用书写系统相容的所在句消歧。法语句中的 `pain` 用 `fr`，英语句中的 `pain` 用 `en`。中文句中独立的拉丁词不能仅因所在句是中文就作为中文发送。无上下文时，明确假名等可以支持第三语言；仅有拉丁或西里尔字母不能唯一指认一种语言。只在证据支持时才选第三语言；歧义仍在时，优先相容的配置端，无法区分则用配置正向。
4. 中文单列边界：明确的简繁按 `Hans/Hant` 区分（含 `zh-CN`、`zh-TW` 等地区别名）。只有 `你好` 等共用字时，不能凭模型首选宣称是繁体；结合上下文，若已能判断中文而无法区分字形，优先配置的中文端。日文含汉字同理，含假名的上下文能消除仅看命中词的歧义。可用繁简字形转换作辅助证据，不把转换或汉字计数单独当作语种判定。
5. 用可替换的候选生成函数（测试时返回固定候选、分数与上下文）验证边界；用一小组真实句子、短词和混排样本校准门槛。系统模型单独作冒烟验证，不把某个 macOS 版本的浮点分数写成断言。先不引入全局缓存；选中原文后再做检测，长段截取代表性文本，避免在主线程为每个 OCR token 或每个翻译源重复运行模型，保持现有查询取消语义。

## Task 3：让词和句子的入口提供正确证据

**Files:** `SnapTra Translator/OCRService.swift`；`SnapTra Translator/AppModel.swift`；`SnapTra TranslatorTests/OCRParagraphGroupingTests.swift`；`SnapTra TranslatorTests/SentenceReadingCardTests.swift`。

1. 在现有取词测试中先加 `café`、`bibliothèque`、`mañana` 整词断言，再调整 `tokenKind` 和拉丁词细分，使 Unicode 拉丁字母与组合重音留在同一个词里；保留 ASCII CamelCase、数字/符号分隔和中英相邻词的现有测试。不要用「所有字母都是 Latin」替换旧判断。
2. `recognizedWords` 已有 `candidate.string`。给 `RecognizedWord` 和 `OcrWordCandidate` 传递可选行文本，选择命中词后才用于本地检测；不再截屏，不逐词跑模型，不把周围文字发给查词服务。同一语言判断逻辑用于选中的单个词和只包含一个词的 OCR 行，不能仅按入口名称决定是否有足够证据。
3. 划选、段落、原位/框选文字翻译采用实际原文决定语言对。`resolveManualImageTranslationLanguagePair`（`AppModel.swift:3024`）去掉旧的异脚本前置条件；已有 OCR 文本可用时直接复用，框选图片 OCR 失败或为空时保留配置回退。百度图片 v2 的请求目前使用 `from: "auto"`（`SentenceTranslationService.swift:2045`），保持协议不变，只要求 `to` 与本次路由一致。
4. 句子卡双击取词：开启自动时以**全局配置** A/B 作路由基准，将所点的原文/译文一侧的语言作为消歧提示，不拿临时的 `C → B` 替代用户配置。例：全局 `en → zh-Hans`、卡片 `fr → zh-Hans`，点击中文译文中的中文词应是 `zh-Hans → en`，不是 `zh-Hans → fr`。关闭时保留现有按点击侧正反查词的语义（`AppModel.swift:200-210`）。
5. `AppModel.swift:2439-2469,2725-2749`：不改手动交换方向的语义；对同一份原文，明确的手动选择优先，不被自动识别撤销。**实际编辑了原文**时，使旧的有效语言对失效，下次提交重判，而非沿用上一句的源语。回归场景：把英文句子改成法语再提交，不再把法语按英语发送。

## Task 4：下游复用和验收

**Files:** `SnapTra Translator/AppModel.swift`；`SnapTra Translator/SettingsWindowView.swift`；`SnapTra Translator/Localizable.xcstrings`；回归覆盖 `SnapTra TranslatorTests/LookupDirectionTests.swift`、`SnapTra TranslatorTests/OCRParagraphGroupingTests.swift`、`SnapTra TranslatorTests/SentenceReadingCardTests.swift`。必要时补充 `SnapTra TranslatorTests/OCRRecognitionExecutorTests.swift` 中的多语图片样本。

1. 单词的主翻译、词典来源过滤、原文发音、生词本，以及句子的原生/第三方请求和弹窗方向，沿用查询级 `LookupLanguagePair`。例如 `fr → zh-Hans` 不应查询只收英语词头的 ECDICT。不要让翻译服务各自决定目标语言，也不要用某个翻译源的支持列表限制识别语种。
2. `AppModel.swift:3773-3785,3802-3815` 分开两个问题：弹窗按实际源和目标显示名称；设置页启动时只检查配置的正反向（若不同）。第三语言的 Apple 包在**这次查询**按有效语言对检查。缺包或不支持时，维持该语言对，显示已有失败状态，其他已启用、支持该方向的服务独立返回；不自动启用在线源，不伪装成英语来重试。
3. 保留 `bidirectionalTranslationEnabled` 的键、默认值及用户现有选择；只更新设置说明，例如「原文是目标语言时反向翻译；其他可识别语言均译为目标语言」。手动交换只影响当前查询。
4. 先用不同脚本和同脚本的样本截图确认 Vision 输出是否完整。准确模式已启用自动语言检测，但首选识别列表来自配置源语；快速恢复模式按系统支持范围工作（`OCRRecognitionExecutor.swift:263-273,323-337`）。只有截图样本证实识别阶段缺字时，再单独调整自动模式的 Vision 语言提示并实测延迟；不要把 A/B 变成第三语言的白名单、默认枚举所有语言包或对每次取词做二次 OCR。
5. 在仓库根目录执行（这是实施后的验收命令，本次分析未运行应用测试）：

   ```bash
   xcodebuild -project 'SnapTra Translator.xcodeproj' -scheme 'SnapTra Translator' \
     -destination 'platform=macOS' \
     -only-testing:'SnapTra TranslatorTests/OCRTokenClassifierTests' \
     -only-testing:'SnapTra TranslatorTests/OCRParagraphGroupingTests' \
     -only-testing:'SnapTra TranslatorTests/SentenceReadingCardTests' test
   ```

   期望 `** TEST SUCCEEDED **`；纯路由/检测策略测试不使用网络和真实语言包。手动抽查同一段法语的划选、光标 OCR 和框选路径；分别验证自动开启/关闭、大段中英混排、无可用原生语言包、手动换向和更换原文。通过标准是**传给各服务的源/目标实参一致且正确**，而不仅是某一服务碰巧给出了可读的译文。
