# SnapTra 权限引导可行性报告

2026 年 12 月 16 日 · macOS 可行性评估 · 仓库基线 `0635511`

**建议做一张可关闭的 SnapTra 权限提示卡，先在直装版试用。首版以找到应用、打开开关和「＋」添加为主。暂缓把图标直接拖进权限列表的功能。**

用户从菜单栏应用跳到系统设置后，原来的说明容易被挡住。把图标、准确名称和下一步留在设置窗口旁，对已有条目和缺少条目的用户都有帮助。拖拽只在缺条目时节省查找应用的操作，还依赖系统版本。刚发布的 macOS 27.3 已改变部分授权流程。

| 决策项 | 建议 | 主要依据 |
| --- | --- | --- |
| 修正系统弹窗与打开设置的时机、补充手动路径 | 优先做，两版共用 | 现有实现会主动跳转，未检查是否打开成功 |
| 在系统设置下方显示图标和操作提示 | 小范围试用，先覆盖屏幕取词 | 两个渠道都要用到，能保留用户当前任务的上下文 |
| 把图标直接拖进列表 | 仅在旧版实测通过且有需求后考虑 | 新版接收行为变化，用户仍需确认权限 |
| 自动判断条目是否存在、指向具体开关 | 不做 | 现有权限检测只知道进程能否访问，窗口位置也无法说明列表内容 |

## 1. Skydive 的哪些做法可以借鉴

- [Skydive 官方说明](https://help.openai.com/en/articles/20001745-using-skydive-on-your-mac)把屏幕录制和控制其他应用分开。后者先找 Skydive、打开开关，找不到才从引导窗口拖入。文档未承诺录屏页也能这样操作，也未公开浮窗定位的实现。
- [Switchboard 的操作说明](https://switchboardmac.com/docs/guides/troubleshooting-permissions/)更接近用户描述的布局。首次先让系统提示，进入设置后在窗口底部保留说明，授权后收起。值得借鉴的是让用户知道该找谁、下一步做什么、何时可以返回。
- [Apple 的录屏说明](https://support.apple.com/zh-cn/guide/mac-help/mchld6aa7d23/mac)和[无障碍说明](https://support.apple.com/zh-cn/guide/mac-help/mh43185/mac)都给出开关及「＋」添加步骤。[macOS 14 的录屏手册](https://support.apple.com/zh-cn/guide/mac-help/mchld6aa7d23/14.0/mac/14.0)也有这条路径。可将其作为不依赖拖拽的基础操作。

### 版本差异直接影响设计

[macOS 27.3 正式版](https://developer.apple.com/news/releases/release-20261214e/)于 12 月 14 日发布。[Apple 的变更公告](https://developer.apple.com/news/?id=oqng0zjk)说明，原来的设备控制与数据访问拆分成两项，新申请可能要从列表选择应用、限定可访问的应用，或每次询问。已有授权保留，部分应用体验可能不同。**只在已授权的开发机上升级验证，容易错过新用户遇到的步骤。**

| 权限页面 | macOS 14、15、26、27.0–27.2 | macOS 27.3 及尚未验证的新版本 |
| --- | --- | --- |
| 录屏与系统录音 | 找到 SnapTra 后打开录屏开关。缺条目用「＋」，验证过的版本可另提供拖入列表 | 保留开关和「＋」选择应用。若要试拖拽，单独验证点「＋」后拖入**文件选择窗口**，不能与直拖列表混为一谈 |
| 读取其他应用的选区，仅直装版 | 较早版本找「辅助功能」，27.0–27.2 留意「设备控制和数据访问」。按[系统版本](https://getdroppy.app/docs/troubleshooting)和语言显示名称 | 先验证 SnapTra 的请求被归到哪个页面。普通跨应用控制优先核对「系统与 App 保护覆盖」，按系统提示选择需要翻译的来源应用。不要引导用户默认开放整台 Mac |

证据强度有区别。[Apple 对分应用授权的说明](https://support.apple.com/zh-cn/149699)明确了可选范围，但未声明所有录屏列表均禁用拖放。[开发者对 27.3 测试版的观察](https://pdfu.dev/tcc-ondrag)发现隐私列表不再接收应用拖入。[WorkMonitor 的分版本指引](https://workmonitor.ai/docs/resources/macos-permissions)在 27.3 改为录屏点「＋」再拖入选择窗口，辅助功能不再展示拖拽面板。两者足以支持保守设计，不能替代 SnapTra 正式签名包实测。

## 2. 放到 SnapTra，哪些用户会受益

| 用户要做的事 | 实际需要 | 推荐行为 |
| --- | --- | --- |
| 指针取词、框选翻译、自动识别段落 | 商店版和直装版都需录屏 | 只解释录屏。提醒用户选择带屏幕画面的项目，仅录音无法取词 |
| 翻译另一应用中选中的文字 | 仅直装版提供。读取选区本身无需录屏 | 用户主动开启时再解释来源应用的访问权限，选区读取和写回分别验证 |
| 手动输入或跳过引导 | 上述两项都不需要 | 始终保留入口。拒绝后不反复跳设置 |

这与[当前通用设置](../../SnapTra%20Translator/SettingsWindowView.swift#L290-L305)、[首次使用引导](../../SnapTra%20Translator/ReadingGuide.swift#L113-L145)、[选区开关](../../SnapTra%20Translator/ReadingGuide.swift#L293-L319)和[渠道限制](../../SnapTra%20Translator/UpdateChecker.swift#L8-L31)一致。应用显示名应取当前包的实际名称，默认是 **SnapTra Translator**。

**尚无证据表明「列表里找不到应用」是高频问题。** 本次查看了 [29 条公开 Issue 的标题](https://github.com/yelog/SnapTraTranslator/issues?q=is%3Aissue)，没有直接指向这一障碍的标题。历史上也有[已经读屏却没有弹窗](https://github.com/yelog/SnapTraTranslator/issues/28)和[误报需要语言包](https://github.com/yelog/SnapTraTranslator/issues/31)的反馈。不要把所有查词失败都引向权限页，或据此预估授权率提升。

## 3. 建议用户看到的流程

1. **先让用户选任务。** 点「开启屏幕取词」后发起原生请求。系统有提示时让用户直接处理，不同时覆盖一张提示卡。若没弹窗或用户曾拒绝，在原位置保留「打开系统设置」和「输入翻译…」。避免用固定延迟推断用户已经看完提示。
2. **用户选择打开设置后显示帮助。** 系统设置位于前台、窗口位置明确时，在窗口下方留出间隙显示 SnapTra 自己的提示卡。始终写明目标页面，保留关闭按钮，不假设用户已到达目标页。下方放不下可移到侧面，仍会遮挡就退回应用内说明。
3. **让用户自己判断是否已列出。** 先提示开开关，再提供「找不到应用」的操作。首版图标仅供辨认。只有在证明确能拖入的环境才呈现可拖动样式。键盘和 VoiceOver 用户可走同一条「＋」路径。
4. **用户回来后复检并试一次。** 检测到权限后收起卡片，请用户试词或翻译一段选区。若系统要求重新打开 SnapTra，按系统提示操作。当前[引导默认选择屏幕取词](../../SnapTra%20Translator/ReadingGuide.swift#L97-L101)，重开后要提示选区用户切回「翻译选中文本」。等待、取消、拖放结束和授权成功都不直接标记首启完成。

**建议文案，按页面择一显示**

> **SnapTra Translator · 屏幕取词**
>
> 在「录屏与系统录音」中打开 SnapTra Translator。找不到时，点列表下方的「＋」并选择这个应用。

> **SnapTra Translator · 翻译选中文本**
>
> 按系统提示添加 SnapTra Translator。如果可以选择应用，只选你要从中翻译文字的应用。

旧版录屏页拖放验证通过后，可把提示改为「找不到时，把左侧图标拖到权限列表，再确认开关已打开。也可以点『＋』添加。」

## 4. 工程可行性和边界

**原生实现可行，建议复用现有权限管理并单独创建小窗。** [permission-guide](https://github.com/builtby-win/permission-guide) 展示了窗口跟随方案，[FloatingPermissions](https://github.com/flewgg/FloatingPermissions) 展示了应用包拖拽和鼠标穿透处理。首版只涉及两项权限，直接用 AppKit 即可，无需引入第三方依赖。

| 环节 | 现有实现和建议 |
| --- | --- |
| 申请与跳转 | [PermissionManager](../../SnapTra%20Translator/PermissionManager.swift#L37-L83) 录屏请求后立即打开设置，辅助功能请求后约 0.8 秒仍未获准就跳转。[Apple 说明 AX 提示异步返回](https://developer.apple.com/documentation/applicationservices/1459186-axisprocesstrustedwithoptions)。拆开申请和打开设置，处理打开失败。现有两个 URL 锚点只能尽力跳转，始终提供「系统设置 → 隐私与安全性 → 目标页」作为备用路径 |
| 卡片归属 | 用独立的非激活 `NSPanel`，普通浮窗层级，可直接首击拖动。复用[窗口创建经验](../../SnapTra%20Translator/OverlayWindowController.swift#L228-L248)，避免照搬截屏浮层的屏保层级、全桌面展示或[切换应用即关闭的逻辑](../../SnapTra%20Translator/AppModel.swift#L3931-L3957)。用户从[翻译失败卡片](../../SnapTra%20Translator/OverlayView.swift#L637-L641)点击检查时也可复用同一入口 |
| 窗口跟随 | 仅本次引导期间，用 `NSWorkspace` 识别前台系统设置进程，以 `CGWindowListCopyWindowInfo` 过滤其可见普通窗口，读取边界，按[现有多屏坐标转换](../../SnapTra%20Translator/SelectedTextProbeExecutor.swift#L38-L74)定位。[Apple 说明窗口标题可能受限](https://developer.apple.com/videos/play/wwdc2019/701/)。不用标题、截图或辅助功能定位，不读取设置内容。窗口不明确、最小化、切换应用或桌面、超时或用户关闭时停止跟随。不能靠边界判断用户是否切到了别的设置页 |
| 拖拽数据 | 使用 [NSDraggingItem](https://developer.apple.com/documentation/appkit/nsdraggingitem/init%28pasteboardwriter%3A%29) 和 [AppKit 拖动会话](https://developer.apple.com/documentation/appkit/nsdraggingsession)，传入当前运行的 `Bundle.main.bundleURL as NSURL`。图标仅作预览。禁用移动和删除操作，拖动期间固定卡片位置。若从磁盘映像或临时副本启动，先提示从正式安装位置重新打开 |
| 复检与结束 | [现有完整检查](../../SnapTra%20Translator/PermissionManager.swift#L85-L112)在用户申请过录屏且预检未通过时会尝试 1×1 截图。不要周期性调用它。引导中如需自动收起，限时、低频只查当前权限的 `CGPreflightScreenCaptureAccess()` 或 `AXIsProcessTrusted()`。回前台复用[已有复检和首启判断](../../SnapTra%20Translator/Snap_TranslateApp.swift#L203-L222)，保留用户跳过和获得可用结果两种结束方式 |

**27.3 上优先排查选区读取。** [当前查词入口](../../SnapTra%20Translator/AppModel.swift#L1355-L1371)依赖全局 `accessibility` 布尔值。按来源应用授权后，需验证全局值会不会提前挡住已允许的应用，或把未允许的应用显示为就绪。用一个已允许和一个未允许的来源分别试译，再单独验证[替换选区的事件发送检查](../../SnapTra%20Translator/SelectedTextReplacementService.swift#L31-L36)。遇到受限来源时提供手输，不能把剪贴板回退当作绕过拒绝的办法。

商店版的 [Debug](../../SnapTra%20Translator.xcodeproj/project.pbxproj#L521-L542) 未启用沙盒，[Release](../../SnapTra%20Translator.xcodeproj/project.pbxproj#L561-L582) 才启用，且和[直装版](../../SnapTra%20Translator.xcodeproj/project.pbxproj#L642-L663)使用相同 Bundle ID。应分开验证两个签名包，还要覆盖换渠道、旧副本残留。按 [App Review Guidelines 2.4.5、2.5.1 和 5.1.1(iv)](https://developer.apple.com/app-store/review/guidelines/) 保持沙盒、使用公开 API、尊重拒绝。卡片标明由 SnapTra 提供，不遮挡系统按钮、不仿冒系统授权框、不代点开关。公开 API 可用不代表审核一定通过。

## 5. 已验证什么，下一步如何决定

**本机验证边界** · macOS 27.2.1，Swift 6.4.4，最低目标 macOS 14。非激活面板、窗口边界查询和事件式拖动源的最小代码通过类型检查。临时非沙盒测试应用能用自身 URL 创建拖动项，独立粘贴板写入并读回相同的 `public.file-url`。回读时出现 `sandbox_extension_consume failed: 1` 警告，原因未确认。两个现有设置链接都能解析到系统设置应用。以上没有验证具体落点、跨进程接收、沙盒签名包或授权生效。未操作真实权限、未做跨版本真机测试。

| 阶段 | 工程粗估 | 验收标准与取舍 |
| --- | --- | --- |
| 验证系统差异 | 1–2 人日 | 优先在 27.3 全新授权环境和 27.2.x 对照，记录两页的原生请求、跳转落点、「＋」、直接拖入、选择窗口拖入、返回与重启。区分「接收文件」「应用已列出」「权限生效」「查词成功」 |
| 完善原生流程，试用文字提示卡 | 2–3 人日 | 先在直装版检查首装、已拒绝、已列出但关闭、未列出、撤销、取消、无权限手输。小屏、多屏、全屏、切桌面和系统认证弹窗前不遮挡、不抢焦点。定位失败仍能完成操作 |
| 可选拖拽与双渠道回归 | 追加 2–4 人日 | 补测 14、15、26 和商店签名 Release。任何系统或权限页无法稳定接收，就只给标准添加路径。商店版不出现选区授权入口 |

估算假设已有签名和测试环境，不含等待审核、招募用户或重做 27.3 按应用授权逻辑。首轮可安排 8 名直装版新用户，每组 4 人，分别使用现有流程和提示卡。观察独立完成首次取词的人数、往返设置次数、从点击到首个有效结果的用时，单独记下语言包等待。再用未列出应用的环境比较「＋」和拖拽。样本用于定位障碍，不推算转化率。

**投入条件** · 若大多数受阻者已经能找到应用，只需开开关或重新打开 SnapTra，就保留简短提示。只有观察到多名用户卡在查找应用、拖拽能减少求助且不造成误授权时，才值得长期维护对应版本的拖拽路径。
