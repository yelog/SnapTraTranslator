# SnapTra Translator

**English** · [简体中文](README.zh-CN.md) · [日本語](README.ja.md) · [한국어](README.ko.md)

Point at a word and tap a key to see its meaning right where you’re reading. SnapTra runs in the macOS menu bar and uses on-device OCR to read words and passages even in images and scanned PDFs.

[Mac App Store](https://apps.apple.com/app/snaptra-translator/id6757981764) · [Download from GitHub](https://github.com/yelog/SnapTraTranslator/releases) · [Changelog](CHANGELOG.md)

![SnapTra looks up “sunset” and highlights it in the original sentence above its Chinese translation](docs/screenshots/lookup.gif)

*English to Simplified Chinese · [Word card](docs/screenshots/word.webp) · [Sentence in context](docs/screenshots/context.webp)*

## Downloads and permissions

Requires **macOS 14 or later**. This guide shows the development build. Features may vary by release.

| Task | Edition | Permission |
| --- | --- | --- |
| Open **Type to Translate…** from the menu bar | Both | No Screen Recording or Accessibility access needed |
| Look up a word on screen, translate a region or translate an image | Both | Screen Recording |
| Read selected text directly from a compatible app | GitHub only | Accessibility |

On a fresh install, **sentence translation** uses Apple Translation on macOS 15 or later and requires the relevant language packs. **On macOS 14, SnapTra sends sentences to Youdao by default.** After upgrading, check **Service → Sentence** for your current providers.

## Look up your first word

In **Settings → General**, follow the prompts to allow Screen Recording. SnapTra reads words aloud by default. For a quiet start, uncheck **Word** under **Pronunciation**.

Point at **sunset** in the sentence below and tap **Left Control ⌃** once.

> Please charge the battery before sunset.

Choose **View Context** on the word card. SnapTra highlights *sunset* in the original and translates the whole sentence. Try *charge* next. See how the sentence makes it clear that the word refers to a battery.

| Default gesture | Result |
| --- | --- |
| Tap Left Control | The card stays open. Listen to the pronunciation, copy the word or save it. |
| Hold Left Control and move the pointer | Look up one word after another. Release to dismiss. |
| Double-tap Left Control and drag a rectangle | Translate the enclosed text. Use **Review Original** to check what OCR picked up. |

The menu bar shows your current key and gestures. In **General**, you can switch to Shift, Option, Command or Fn. Set **Translation Range → Under Cursor** to detect the paragraph automatically on a double-tap.

## More ways to use SnapTra

- **Type or paste text.** Open **Type to Translate…** from the menu bar. Enter a word for dictionary results or a sentence for translation. Press Return to submit or Shift + Return for a new line.
- **Translate a selection.** In the GitHub edition, select text in a supported app, point at it and press the shortcut. **Clipboard Fallback** tries ⌘C if direct access fails. **Replace Selection with Translation (Beta)** attempts to paste into an editable selection. Check the original document before retrying.
- **Save and review words.** Click the bookmark to save a word, or right-click it to include the excerpt. Choose **Review 3 Words** in the menu bar to revisit favorites. Lookup history is stored separately on your Mac by default. In **Service → Learning**, turn recording off, clear history or export it as TXT, Anki TSV or CSV.

### Read and copy translations on an image

Choose **General → Sentence Display → Image Translation**. Under **Service → Sentence**, enable **Local image rendering** and choose a provider under **Text translation**. Double-tap the shortcut and draw a box. SnapTra places the translation over the original without changing the document. Solid colors and gradients work best.

![SnapTra displays the translation over the selected paragraphs, with part of the first sentence selected for copying](docs/screenshots/image-translation.webp)

When the pointer becomes an I-beam, drag to select text, release and press ⌘C. Right-click to copy a block or all translations. With Baidu image translation or a plain-text fallback, dragging selects the entire translation.

## What leaves your Mac?

For local lookups, turn on **Settings → Service → On-device queries only**. SnapTra uses local dictionaries, Apple Translation and the system voice. It pauses online services, custom models and image uploads. If local support is missing, translation may be unavailable. Update checks and downloads can still use the network.

- **Screen capture and OCR** run locally. SnapTra captures the area near the pointer, a wider area for context if needed, or the rectangle you draw. Automatic paragraph detection can capture the entire display under the pointer to locate the paragraph.
- **Online dictionaries, translation and speech** receive the relevant text. **View Context** automatically sends even partial excerpts to your chosen sentence translation service. Reselecting an area or submitting edits also starts translation without a second prompt. **Compare on demand** starts with the first available provider and sends text to others when you choose them. **Request in parallel** uses all available enabled providers.
- **Image translation** is off by default. Local rendering keeps screenshots on your Mac and uses one provider. Apple processes text locally. Magpie receives text automatically and may forward it. Other text providers require confirmation each time. With Baidu, review the image and destination before confirming each upload.

[Read the privacy policy](https://snaptra.yelog.org/privacy.html)

<details>
<summary>Translation models, Magpie and speed tests</summary>

Under **Service → Sentence**, enter a model ID or search with **Choose Model…**. SnapTra requests the model list only when you open or refresh it. The request uses your configured credentials and includes no text to translate. A speed test uses the sample `hello` and may contact multiple providers.

To use [Magpie](https://github.com/yetone/magpie), start the gateway, enable Magpie and choose a model or routing group. The default local gateway at `http://127.0.0.1:3425/v1` needs no key. For a shared gateway, enter the URL and gateway key.

Local image rendering uses the provider you select regardless of sentence priority or parallel requests. If you disable that provider, choose another one. With **On-device queries only**, enable and select Apple Translation.

</details>

<details>
<summary>Troubleshooting</summary>

- **No word card?** Check your key in the menu bar and Screen Recording access under **System Settings → Privacy & Security**. SnapTra checks again when you return. **General → Advanced → Debug OCR Region** shows the capture area.
- **Missing part of a sentence?** Choose **Select Area…** to capture the whole sentence. If selected text is unavailable, check the edition, Accessibility permission and whether the source app supports reading selections.
- **Apple Translation unavailable?** Install the language packs in **System Settings → General → Language & Region → Translation Languages**.
- **Which languages are available?** The language picker includes Simplified and Traditional Chinese, English, Japanese, Korean, French, German, Spanish, Italian, Portuguese, Russian, Arabic, Thai and Vietnamese. Coverage depends on the service and language pair.

</details>

<details>
<summary>Build and test from source</summary>

Open `SnapTra Translator.xcodeproj` in Xcode and press ⌘R. Use the `SnapTra Translator Direct` scheme to try selected text. Debug and direct builds run outside the sandbox. The App Store Release build is sandboxed and may use a different preferences location.

```bash
xcodebuild -project "SnapTra Translator.xcodeproj" -scheme "SnapTra Translator" -configuration Debug build
xcodebuild -project "SnapTra Translator.xcodeproj" -scheme "SnapTra Translator" test
```

</details>

## License

MIT License
