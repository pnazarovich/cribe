<div align="center">

<img src="docs/images/icon.png" width="112" alt="Cribe icon">

# Cribe

**Dictation for Mac in Russian, Ukrainian and English.**<br>
Tap a key, speak, and finished text appears at your cursor.<br>
Speech is recognized on your Mac. Audio is never sent anywhere.

[![Latest release](https://img.shields.io/github/v/release/pnazarovich/cribe?color=5b5bd6)](https://github.com/pnazarovich/cribe/releases/latest)
[![CI](https://github.com/pnazarovich/cribe/actions/workflows/ci.yml/badge.svg)](https://github.com/pnazarovich/cribe/actions/workflows/ci.yml)
![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)
![Apple Silicon](https://img.shields.io/badge/Apple%20Silicon-M1%2B-black)
[![MIT](https://img.shields.io/badge/license-MIT-green)](LICENSE)

### [⬇︎ Download Cribe](https://github.com/pnazarovich/cribe/releases/latest)

Free and open source · [How to install](#install) · [Русская версия](README.md)

<img src="docs/images/demo.gif" width="760" alt="Dictation demo: words scroll in the capsule, then the finished text appears in a note">

</div>

## How it works

| Key | What it does |
| :---: | --- |
| **right ⌘** | start dictating; tap again to stop and insert the text |
| **right ⌥** | the same, with translation |
| **Esc** | cancel the recording, nothing is inserted |

There is no key to hold. Only a lone tap counts, so `⌘C` and other shortcuts keep working. You can
switch to the left ⌘ and ⌥ or set your own shortcut.

## Features

### 🎙 Three languages in any combination

<img align="right" src="docs/images/menu.jpg" width="300" alt="Cribe menu with language checkboxes">

Tick the languages you speak: one, two or all three. There is no need to switch before each
dictation, Cribe hears which one you are using.

Mixing Russian and Ukrainian works too: Ukrainian words inside a Russian sentence stay Ukrainian.

### 💻 English terms come out in English

Say «сделай коммит и запушь в гитхаб» and you get «Сделай commit и запушь в GitHub». The dictionary
and AI cleanup take care of it. The dictionary runs on your Mac and understands Russian and
Ukrainian case endings.

### ✨ Finished text, not a transcript

AI cleanup adds punctuation, removes filler words and follows commands like "new line". The words
stay yours: it is told not to rewrite your sentences. In our measurements with a ChatGPT sign-in it
usually takes one to two seconds; translation takes longer.

Cleanup is optional. Without it, Cribe inserts what it recognized, with dictionary replacements.

<br clear="right">

### 🌍 Translation as you speak

Speak your language and the translation lands in the field. Choose from 20 languages, including
English, Polish, German, Spanish and French. The original is kept in History.

### 📚 A dictionary that learns from your edits

<img src="docs/images/dictionary.jpg" width="640" alt="Dictionary editor with terms and their spoken variants">

Add a project name or a surname and Cribe suggests how it might sound. Fix a term after it was
inserted, and Cribe may ask whether to remember it. Nothing is added without your consent.

### 🗂 Your dictations stay at hand

<img src="docs/images/history.jpg" width="640" alt="Dictation history with a translation, its original and a re-recognize button">

History keeps your last 20 dictations to copy, edit or translate. If something was misheard,
recognize it again: audio of the last three recordings, up to five minutes each, stays on
your Mac.

<img align="right" src="docs/images/cards.jpg" width="340" alt="Dictation cards in the corner of the screen">

No text field in focus? The text becomes a card in the corner of the screen. Drag it into any field
when you are ready.

### And also

- A space is added before the text when the field already has some.
- You can start the next dictation before the previous one is finished.
- While recording you see a waveform or your words scrolling by, whichever you prefer.
- Optional auto-stop ends the recording after two seconds of silence.
- A second engine, GigaAM v3, is available for pure Russian.
- Cribe checks for updates by itself, and you install them right from the menu.

<br clear="right">

## Cribe and Wispr Flow

[Wispr Flow](https://wisprflow.ai) is one of the best-known dictation apps. The main differences:

| | **Cribe** | **Wispr Flow** |
| --- | --- | --- |
| **Where speech is recognized** | ✅ on your Mac | [in the cloud](https://wisprflow.ai/data-controls) |
| **Works offline** | ✅ yes, without AI cleanup and translation | [no](https://docs.wisprflow.ai/articles/3834764683-why-vpns-or-security-tools-can-block-wispr-flow) |
| **Price** | ✅ free¹ | free plan with a limit, [Pro at $15 a month](https://wisprflow.ai/pricing) or $144 a year |
| **Word limit** | ✅ none¹ | [about 2,000 words a week](https://docs.wisprflow.ai/articles/7140488640-trial-end-value-summary-in-wispr-flow) on the free plan for Mac |
| **Account** | ✅ not needed; AI cleanup uses ChatGPT or an OpenAI key | [required](https://docs.wisprflow.ai/articles/2772472373-what-is-flow) |
| **Source code** | ✅ open, MIT | proprietary |
| **Russian and Ukrainian in one sentence** | ✅ yes, when both languages are ticked; AI cleanup keeps Ukrainian words | [possible but less reliable](https://docs.wisprflow.ai/articles/4048537120): language is detected per dictation |
| **Translation** | ✅ one key, while you dictate | [of selected text](https://docs.wisprflow.ai/articles/4816967992-how-to-use-command-mode), by command, on a paid plan |
| **Languages** | Russian, Ukrainian, English | ✅ [100+](https://docs.wisprflow.ai/articles/3191899797-use-flow-with-multiple-languages) |
| **Platforms** | Mac with Apple Silicon | ✅ [Mac, Windows, Linux, iPhone, Android](https://wisprflow.ai/whats-new) |
| **Meeting notes, editing text by voice** | no | ✅ [notes](https://wisprflow.ai/pricing), [voice editing](https://docs.wisprflow.ai/articles/4816967992-how-to-use-command-mode) |
| **Styles, snippets, team features** | no | ✅ [yes](https://wisprflow.ai/features) |

<sub>¹ AI cleanup and translation use your ChatGPT account's limits or are billed to your OpenAI key.
Wispr Flow details come from its website as of December 17, 2026 and may have changed. We have not
compared recognition accuracy.</sub>

**Choose Cribe** if you work on a Mac, speak Russian or Ukrainian with English terms, and do not want
your voice sent to the cloud.

**Choose Wispr Flow** if you need a phone, Windows, other languages, meeting notes or a shared team
dictionary.

## Install

**You need** a Mac with Apple Silicon (M1 or newer), macOS 14 or newer, and about 600 MB for the
recognition model.

**1. Download the app.** Open the [latest release](https://github.com/pnazarovich/cribe/releases/latest)
and click the `Cribe-….dmg` file under Assets.

**2. Move it to Applications.** Open the downloaded file and drag Cribe onto the Applications folder.

**3. Launch Cribe** from Applications. macOS asks whether to open an app downloaded from the internet;
click Open. Cribe is signed and notarized by Apple.

**4. Go through the first setup.** The window opens by itself:

| Step | Why |
| --- | --- |
| **Microphone** («Микрофон») | to hear you |
| **Accessibility** («Универсальный доступ») | to react to the ⌘ key and insert text. Turn Cribe on in the list that opens; no restart needed |
| **Recognition model** («Модели распознавания») | downloaded once, about 600 MB |
| **ChatGPT** (optional) | for AI cleanup and translation. You can skip it («Пропустить») or enter an OpenAI key |

**5. Try it.** Put the cursor in any text field, tap the right ⌘, say something and tap it again.

Cribe lives in the menu bar at the top of the screen; look for the crab. It has no Dock icon.

<details>
<summary><b>Connecting ChatGPT</b></summary>

You need a ChatGPT account. First allow sign-in by code in it, then connect Cribe.

**Step 1. Allow sign-in by code** (once):

1. Open [ChatGPT security settings](https://chatgpt.com/settings/security). If the link does not open:
   your avatar in the bottom-left corner → Settings → Security and login.
2. Scroll to the very bottom, to the App security section.
3. Turn on **Enable device code sign-in for Codex, Excel, PowerPoint, and Word**.

The switch is off by default, and without it the code simply will not be accepted. In a work account
the switch may be missing: an administrator turns it on.

**Step 2. Connect Cribe:**

1. In Cribe click «Подключить ChatGPT» in the setup window, or open «Настройки… → AI →
   Авторизоваться».
2. Cribe shows a code. Copy it and click «Открыть страницу подтверждения».
3. Sign in to ChatGPT if asked and enter the code. A few seconds later Cribe shows «Авторизован».

The code is valid for a few minutes. If it runs out, click «Отмена» and start again.

</details>

<details>
<summary><b>Troubleshooting</b></summary>

- **The right ⌘ does not start recording.** Check that Cribe is on in System Settings → Privacy &
  Security → Accessibility.
- **No crab in the menu bar.** With many icons it can hide behind the camera notch. Quit a couple of
  other menu bar apps.
- **The text was not inserted.** It is already on the clipboard, press ⌘V.
- **The first dictation takes long to prepare.** After installation macOS prepares the model once,
  which can take a couple of minutes.
- **Still stuck?** [Open an issue](https://github.com/pnazarovich/cribe/issues).

</details>

<details>
<summary><b>Updating and uninstalling</b></summary>

**Update.** Cribe checks for updates once a day and shows a new version as a line in its menu. To check
by hand, choose «Проверить обновления…» in the menu.

**Uninstall.** If you connected ChatGPT, first click «Выйти» (sign out) in «Настройки… → AI», and clear the
OpenAI key there if you entered one. Then quit Cribe from its menu («Выход») and move it from Applications
to the Trash. To remove the data as well, delete:

- `~/Library/Application Support/Cribe`: dictionary, recordings, the GigaAM model;
- `~/Library/Preferences/online.nazarovych.cribe.plist`: settings and dictation history;
- `~/Library/Application Support/FluidAudio`: the recognition model. Other apps may use this folder too.

</details>

## Privacy

- **Audio never leaves your Mac.** Recognition is fully local.
- **Text goes to OpenAI only when AI cleanup is active.** It starts working once you sign in to ChatGPT or
  add an OpenAI key: from then on the text of every dictation is sent, with your dictionary so terms are
  spelled correctly. New dictionary terms are sent too, to suggest how they might sound. Untick «AI-чистка
  (GPT)» in the menu and the text stays on your Mac. Translation does not work without it.
- **Learning from edits.** For 15 seconds after inserting, Cribe watches what you correct. If AI cleanup is
  active, the whole contents of that field, including what you typed yourself, go to OpenAI for analysis.
  Turn it off in Settings, under Dictionary («Словарь»).
- **Recordings** of the last three dictations stay on disk only. You can erase them or keep none.
- Keys and the ChatGPT sign-in are stored in the macOS keychain.

<img src="docs/images/settings.jpg" width="640" alt="Cribe settings">

## Limitations

- The interface is in Russian only for now.
- Without AI cleanup, English words missing from the dictionary may stay in Cyrillic.
- GigaAM knows only Russian and is used when Russian is the only language ticked.

<details>
<summary><b>Where files live</b></summary>

| What | Where |
| --- | --- |
| Dictionary | `~/Library/Application Support/Cribe/dictionary.json` |
| Recordings | `~/Library/Application Support/Cribe/recordings/` |
| Custom sounds | `~/Library/Application Support/Cribe/sounds/` (`start.wav`, `stop.wav`) |
| Settings and history | `~/Library/Preferences/online.nazarovych.cribe.plist` |
| Key and ChatGPT sign-in | macOS keychain |

The dictionary is easiest to edit in Cribe itself. It is also plain JSON, and edits from any editor are
picked up right away. A new entry needs only `canonical` and `variants`: Cribe assigns the `id` itself, and
`stem` is on by default. If the file has a mistake, Cribe cannot read it but will not lose it either: before
saving the dictionary from the app, it keeps your file next to it as `dictionary.unreadable-<date>.json`.

```json
[
  {
    "canonical": "GitHub",
    "variants": ["гитхаб", "гіт хаб"],
    "stem": true
  }
]
```

`stem: true` matches case endings too («в гитхабе» → `GitHub`).

</details>

<details>
<summary><b>Building from source and architecture</b></summary>

You need Xcode.

```bash
git clone https://github.com/pnazarovich/cribe.git
cd cribe
bash scripts/build-app.sh
cp -R dist/Cribe.app /Applications/
```

The path of a dictation:

```
key → recording → silence trimming → Parakeet Ultra on the Neural Engine
    → dictionary (local) → AI cleanup (optional) → insert or card
```

Signing, tests and code layout are covered in [CONTRIBUTING.md](CONTRIBUTING.md), releases in
[docs/releasing.md](docs/releasing.md).

</details>

## Feedback

Found a bug or missing something? [Open an issue](https://github.com/pnazarovich/cribe/issues).
If Cribe is useful to you, a ⭐️ helps others find it.

## Credits

[FluidAudio](https://github.com/FluidInference/FluidAudio) (speech recognition and voice detection),
[Parakeet Ultra](https://huggingface.co/moondream/parakeet-ultra), based on NVIDIA's model,
[GigaAM](https://github.com/salute-developers/GigaAM) by Sber,
[KeyboardShortcuts](https://github.com/sindresorhus/KeyboardShortcuts),
[Sparkle](https://sparkle-project.org),
[WhisperKit](https://github.com/argmaxinc/WhisperKit).

[MIT](LICENSE) license.
