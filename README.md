# SnapTra Translator

[English](README.md) | [简体中文](README.zh-CN.md) | [日本語](README.ja.md) | [한국어](README.ko.md)

Point at a word, tap a key, and read its meaning next to the original. Hold the same key to look up several words, or double-tap to draw a box around a sentence. SnapTra runs in the macOS menu bar and works with text in images and scanned PDFs.

> **Development version.** This guide describes the code in this repository. The first-use guide, per-upload image confirmation, on-device query switch, sentence context, source comparison and favorites may be missing from released builds. Check the release notes for the version you install before using sensitive material.

## Choose a download

| Edition | What you can do | Permission for that task |
| --- | --- | --- |
| [Mac App Store](https://apps.apple.com/app/snaptra-translator/id6757981764) | Look up words on screen and translate a region | Screen Recording for screen capture |
| [GitHub direct download](https://github.com/yelog/SnapTraTranslator/releases) | All screen features, plus reading selected text in compatible apps | Accessibility for direct access to selections. Screen Recording for OCR |

SnapTra requires macOS 14 or later. Apple Translation requires macOS 15 or later and installed language packs. **On a fresh install, sentence translation uses Apple on macOS 15 or later and sends text to Youdao on macOS 14.** Check your configured services after an upgrade.

## Try it while reading

1. Choose **Screen Lookup** in General and allow Screen Recording. Pick your languages. For a same-language lookup, you can use dictionary definitions alone.
2. Point at **charge** in *Please charge the battery.* Tap **Left Control ⌃** once. The card stays open when you release the key. You can turn off automatic word pronunciation before trying it.
3. Hold **Left Control** and move the pointer to look up nearby words. Release to dismiss. Double-tap to draw a box around a line. Automatic paragraph detection is an alternative in General.
4. Choose **View Context** on the word card to see the word highlighted in its sentence or list item, along with an automatic translation. If only part of the text appears, choose **Select Area…** to translate the full passage. After a region translation, use **Review Original** to check for OCR errors. **Type to Translate…** in the menu bar needs no Screen Recording permission.

The menu shows your current shortcut and enabled gestures. In General, choose Shift, Control, Option, Command or Fn. In the direct edition, select text in another app, point to the selection and press the shortcut. Optional clipboard fallback uses ⌘C if Accessibility cannot read it. **Image Translation** overlays the translation on screen without changing the document. In the direct edition, **Replace Selection with Translation (Beta)** tries to paste into an editable selection in the original app. Check the result there before retrying.

**Copying text from a translated image** — With local image rendering, the pointer turns into an I-beam over translated text. Drag to select text, release the mouse button, then press ⌘C to copy. You can also right-click to copy the selection, a block, or all translations. For Baidu images and plain-text fallbacks, drag to select the full translation and press ⌘C to copy it.

## What stays on your Mac and what can leave it

| Action | Data handled by SnapTra |
| --- | --- |
| Screen lookup and OCR | SnapTra recognizes text on this Mac. Word lookup captures the area near the pointer. When you choose **View Context**, SnapTra may capture a wider area around the word to find its sentence or list item. Manual selection captures the rectangle you draw. Automatic paragraph detection can capture the full display under the pointer locally to locate the line or paragraph. |
| View Context | Once recognition finishes, SnapTra automatically sends the resulting text, even a partial excerpt, to the first available enabled translation service or to all of them in parallel mode. The same applies when you reselect an area or submit edits. There’s no second prompt. Screenshots stay on your Mac. Check **Service → Sentence** for recipients. |
| Dictionaries, translation and speech | The system dictionary, offline dictionaries and system voice work locally. Enabled online services receive the word, passage or text to speak. A custom model receives text at its configured endpoint. Comparing sources may send text to additional services. |
| Sentence translation models | In **Service → Sentence**, enter a model ID or click **Choose Model…** to search the list. SnapTra requests the list from the configured service only when you open or refresh it. The request uses your configured credentials and contains no text to translate. |
| [Magpie](https://github.com/yetone/magpie) | Start Magpie, enable it in **Service → Sentence**, then choose a model or routing group. The default gateway at `http://127.0.0.1:3425/v1` needs no key on this Mac. For a shared gateway, enter its URL and gateway key. Magpie may forward text to external providers. |
| Image translation | Off by default. Choose **General → Sentence Display → Image Translation**, then enable one option under **Service → Sentence**. **Local image rendering** recognizes text and draws the translation in place on your Mac. It works best on solid or gradient backgrounds. With Apple Translation, both the image and text stay on this Mac. |
| Text translation for local rendering | **Text translation** lists enabled sentence services, including Magpie, in the same order as the list above. Local rendering uses just the service you choose and its settings, regardless of sentence priority or parallel requests. If you disable it, choose another service manually. With **On-device queries only**, you must enable and select Apple Translation. |
| What image translation sends | If you select Magpie for local rendering, SnapTra automatically sends recognized text to your configured gateway without prompting each time. The screenshot stays on your Mac. Magpie may forward text to external providers. For text services other than Apple and Magpie, review the text and destination each time. Only the text is sent after you confirm. With Baidu, check the image preview and destination before each upload. You can cancel or reselect the area. |
| On-device queries only | In **Settings → Service**, switch this on to pause online dictionaries, translation services, custom models and image uploads. Speech uses the system voice. Translation may be unavailable without local support. Update checks and downloads can still use the network. |
| Service speed tests | Opening settings does not start a network speed test. When you run a test, SnapTra uses the fixed sample `hello`. Tests can contact multiple providers. |
| Lookup history and favorites | History is on by default. SnapTra stores words, counts, dates and available definitions locally. In **Service → Learning**, turn recording off, clear history or export it as TXT, Anki TSV or CSV. Favorites are saved separately by choice. Include an excerpt only if you want to save it. Use **Review 3 Words** to revisit favorites. |

The language picker includes Simplified and Traditional Chinese, English, Japanese, Korean, French, German, Spanish, Italian, Portuguese, Russian, Arabic, Thai and Vietnamese. Coverage depends on the service and language pair.

## Troubleshooting

- If screen lookup fails, check **System Settings → Privacy & Security → Screen Recording**. Return to SnapTra to recheck. For selected text, check the edition, Accessibility permission and support in the source app.
- For missing Apple translations, download the languages in **System Settings → General → Language & Region → Translation Languages**.
- If nothing happens, check the shortcut in the menu bar or choose another key. **General → Advanced → Debug OCR Region** shows the capture area.

<details>
<summary>Screenshots from an earlier version</summary>

<p>
  <img src="docs/Xnip2026-01-19_10-55-57.png" alt="Settings" width="64%" />
</p>
<p>
  <img src="docs/Xnip2026-01-19_00-02-09.png" alt="Translation bubble" width="49%" />
  <img src="docs/Xnip2026-01-19_00-06-14.png" alt="Dictionary definitions" width="49%" />
</p>
</details>

## Build and test

```bash
open "SnapTra Translator.xcodeproj"
xcodebuild -project "SnapTra Translator.xcodeproj" -scheme "SnapTra Translator" -configuration Debug build
xcodebuild -project "SnapTra Translator.xcodeproj" -scheme "SnapTra Translator" -configuration Release build
xcodebuild -project "SnapTra Translator.xcodeproj" -scheme "SnapTra Translator" test
xcodebuild -project "SnapTra Translator.xcodeproj" -scheme "SnapTra Translator" clean
```

Use the `SnapTra Translator Direct` scheme to test selected text. Debug and direct builds run outside the sandbox. The App Store Release build is sandboxed and can use a different preferences location.

## License

MIT License
