# NVT

Offline Chinese web-novel reader with AI translation, for Android.

Everything runs on the device: no account, no analytics, no cloud sync, no
background services. Books live in the app's private folder; exports go to
`Download/NVT`.

---

## Requirements

- **Flutter 3.35 or newer** (Dart 3.4+). `android/` pins Gradle 8.14, AGP 8.11.1
  and Kotlin 2.2.20, the minimums that Flutter version enforces. If a much newer
  Flutter asks for higher ones, raise `gradle-wrapper.properties` and
  `settings.gradle` to what its message says
- **JDK 17** (bundled with recent Android Studio)
- Android device or emulator on **Android 10 (API 29) or newer**

## Build

```bash
cd nvt
flutter pub get          # also generates android/local.properties
flutter run              # debug on a connected device
```

Release APKs:

```bash
flutter build apk --release --split-per-abi
```

Smallest possible build, recommended:

```bash
flutter build apk --release --split-per-abi \
  --obfuscate --split-debug-info=symbols
```

`--split-per-abi` drops the ABIs your phone cannot use, and
`--split-debug-info` moves the Dart symbol table out of the APK into
`symbols/` (keep that folder if you ever want to read a crash trace).
Icon tree-shaking and Dart tree-shaking are already on for release builds.

Output lands in `build/app/outputs/flutter-apk/`. Install the `arm64-v8a` APK on
most modern phones, or `armeabi-v7a` on older ones. A single fat APK is
`flutter build apk --release`.

Opening the project in Android Studio: run `flutter pub get` once from the
terminal first so `android/local.properties` exists, then open the **`nvt`**
folder (not `nvt/android`).

Release builds are signed with the debug key so the APK installs without extra
setup. Add a real keystore in `android/app/build.gradle` before publishing
anywhere.

---

## Size and speed

Expect roughly **7-8 MB** for a `--split-per-abi` arm64 release APK. Most of
that is the Flutter engine itself, which is a fixed floor; the app's own Dart
code is a small fraction of it. What the project does to stay near that floor:

- **No third-party packages at all**, so nothing pulls in transitive code
- R8 minification plus resource shrinking on release
- Locale resources from AndroidX filtered down to English
- Native debug symbols excluded from the APK
- No launcher animations, no bundled fonts, no bundled images beyond the icon

Anything that claims to shrink a Flutter APK far below this is either using an
app bundle (Play Store only) or dropping the engine, which is not an option.

**Where the runtime work went:**

| Area | Approach |
|---|---|
| Long chapter lists | Rows are built lazily by a sliver. A thousand-chapter book previously built every row on each progress update, which is what made the job screen stutter |
| Progress updates | Notifications during a job are coalesced to about four a second, so the tree is not rebuilt faster than anyone can read |
| Repeated totals | Character counts, chunk counts and the selected scope are cached and invalidated at each mutation, instead of walking every chapter per frame |
| Library list | Per-book translation progress is cached, so scrolling never parses `state.json` |
| Pagination | The chapter is laid out **once** and its line metrics are sliced into pages, instead of one text layout per page |
| Revisiting a chapter | Computed page boundaries are cached (LRU of 8 layouts), so going back is instant |
| Chapter turns | The next and previous chapters are pre-read into the text cache in the background |
| Translation | One shared `HttpClient` with keep-alive, so chunks reuse the TCP and TLS session instead of a fresh handshake each time; gzip is requested |
| Search | Chinese queries skip case folding, which avoids copying every chapter just to lowercase it |
| Memory | One chapter in memory at a time, LRU of 4 chapter texts, LRU of 5 rendered PDF pages |
| Import | Chapter splitting runs in a background isolate so the UI never blocks |
| Startup | Only `meta.json` per book is read; chapter text is loaded on demand |

**Where the size work went:** R8 with three optimisation passes, aggressive
interface merging and class repackaging; resource shrinking; unused build
features (BuildConfig, AIDL, RenderScript, shaders, resValues) switched off;
dependency metadata and native debug symbols stripped; locale resources cut to
English; uncompressed JNI libs; palette-quantised launcher icons; and no
third-party packages at all.

### Why it is not smaller

The Flutter engine is about 5-6 MB per ABI and no build flag removes it. This
app's own Dart code is a small fraction of the APK, so the remaining levers are
worth tens of kilobytes, not megabytes. A native Kotlin rewrite would land near
2 MB and start faster, at the cost of rewriting every screen; that is a
different project, not a build setting.

Pages now also break on rendered line boundaries rather than mid-line, so text
never gets clipped at the bottom of a page.

## Dependencies

There are none. `pubspec.yaml` pulls in only the Flutter SDK and
`flutter_test`. Everything that normally needs a plugin is handled by a single
Kotlin method channel in `android/app/src/main/kotlin/com/nvt/app/MainActivity.kt`:

| Need | Implementation |
|---|---|
| File picking | `ACTION_OPEN_DOCUMENT`, copied into cache |
| GB18030 / Big5 decoding | `java.nio.charset.Charset` |
| EPUB unzip | `java.util.zip.ZipFile` |
| PDF rendering | `android.graphics.pdf.PdfRenderer` → JPEG |
| Saving exports | `MediaStore.Downloads` |
| Keep screen awake | `FLAG_KEEP_SCREEN_ON` |

HTTP uses `dart:io HttpClient` directly, which also means plain-HTTP addresses
work for a local model server on your LAN.

---

## Supported files

| Format | Read | Translate |
|---|---|---|
| `.txt` | yes | yes |
| `.epub` | yes | yes |
| `.md` | yes | yes |
| `.pdf` | yes (rendered pages) | no |
| `.json` | yes | yes |

TXT encoding is detected automatically: BOM, then strict UTF-8, then GB18030
versus Big5 scored by how much valid CJK each produces.

A `.json` file is read as a chapter export shaped like
`{"chapters": {"<id>": {"title", "volume", "content", "volumeIndex", "chapterIndex"}}}`
(`chapters` may also be a list). Chapters are ordered by `volumeIndex`, then
`chapterIndex`; every chapter with text is kept, author notes included. When the
file spans more than one volume, the volume name is put in front of each title.
The book is named after the file; rename it from the library menu.

On import a book is split once into per-chapter files on disk. The reader and
the translator only ever hold one chapter in memory, so a 10 MB novel opens
fine on a low-end phone. PDFs are stored as-is and rendered one page at a time.

---

## Translation

Pick a provider in **Settings**:

- **OpenAI compatible** — works with the official API and with anything that
  speaks the same shape: LM Studio, llama.cpp server, Ollama's OpenAI endpoint,
  OpenRouter, vLLM.
  URL examples: `https://api.openai.com/v1`, `http://192.168.1.20:1234/v1`.
  A full `.../chat/completions` URL is accepted too.
- **DeepSeek** — OpenAI compatible provider, URL `https://api.deepseek.com`,
  model `deepseek-flash` (or `deepseek-v4-pro`). Older names such as
  `deepseek-chat` are retired and routed to Flash. Flash thinks before it
  answers: NVT notices this from the first reply and stops capping the reply
  limit, so keep **Max Tokens** at 8000 or more. Thinking is billed as output,
  so Tokens out runs higher than with a non-reasoning model. A filter-blocked
  passage is retried in ever smaller pieces; if it still cannot be translated
  it is kept in Chinese under a marker and flagged, so the job keeps going.
- **Anthropic compatible** — URL `https://api.anthropic.com`.
- **Google Translate API** — URL `https://translation.googleapis.com`, key only.
  Fast and cheap, but it cannot use the glossary or previous context, so names
  drift. The two LLM providers give far better results for fiction.

**Test connection** performs a real request and reports `OK` or
`Connection Failed` with the server's own error text.

### Small translation models (Hunyuan-MT, NLLB)

Translation-only models such as `tencent/Hy-MT2-1.8B` are not chat models. Per
their model card they have no system prompt and were trained on one short
instruction. Sending them NVT's long translator prompt, with its glossary
protocol, leaves them unable to tell when to stop: they run on until the token
limit on every chunk, which shows up as **Tokens out far above Tokens in** and
translations that stop partway or never finish.

**Prompt style** (Settings) fixes this. *Auto* switches to **Plain** when the
model name looks like one of these models; you can also force *Plain* or *Full*.

- Plain sends only the model's own instruction, with the glossary as reference
  pairs in its terminology format. The sampling values from the model card
  (temperature 0.7, top-p 0.6, top-k 20, repetition penalty 1.05) are used
  instead of the Temperature field, since a low temperature makes a small model
  likelier to loop. If a hosted endpoint rejects the extra fields they are
  dropped and the request retried.
- Plain does not collect new names and does not send previous-chapter context,
  because small models cannot follow those extra instructions. Keep names
  consistent by importing a glossary instead.
- Use *Full* for general chat models, which handle both.

**Safeguards that apply to every model:**

- The reply limit is capped relative to the chunk size, so a runaway reply stops
  after a few thousand tokens instead of burning the whole Max Tokens each time.
- Every reply is checked: cut off at the limit, far too long, far too short for
  the source, left in Chinese, or repeating itself. A bad reply is retried as
  two shorter pieces, up to twice.
- A piece that still looks wrong is kept, tidied if it looped, and **flagged**
  rather than stopping the whole job. The job screen shows the count and a
  **Redo flagged** button.

A healthy run has Tokens out roughly equal to Tokens in. If out is several times
in, the model is running on.

### Speed

**Chapters at once** (Settings) translates several chapters in parallel.
Chunks inside a chapter still run in order, so the running context and the
glossary continuity are unaffected; only whole chapters overlap. Three is a
sensible start and eight is the ceiling. Raise it only if your provider does
not rate limit you — a 429 storm just means the retry backoff does the waiting
instead.

### Choosing what to translate

By default a job covers the whole book. To translate only part of it, open
**Translate → Change** and pick chapters. The picker has quick actions for
**All**, **None**, **Range…** (enter first and last chapter numbers), **Not
translated** (everything still unfinished) and **Invert**, plus a filter box and
per-chapter character counts.

From the reader, the menu item **Translate this chapter** queues just the
chapter you are reading and jumps straight to the job screen.

The selection is saved with the book, so it survives closing the app. Progress,
the percentage and the time estimate are all measured against the chapters in
scope, and chapters outside it are listed as *skipped*. Chunks you already
translated are never thrown away when the selection changes — widening the scope
simply picks up the missing chapters.

Glossary continuity still holds across a gap: when a selected chapter starts,
the context tail comes from the previous *selected* chapter, not from a chapter
you chose to skip.

### How a job runs

Text is cut into chunks at paragraph boundaries (default 2000 characters).
Each chunk is sent with:

- the running **glossary**, filtered to terms that actually appear in that chunk
- the **tail of the previous translation** (default 500 characters) for tone and
  pronoun continuity

The model returns the translation followed by a `###GLOSSARY###` marker and any
new proper nouns it introduced. Those are merged into the glossary, and the
**first** spelling of a name always wins, so 王林 stays *Wang Lin* for the whole
book instead of drifting into *Wang Lin* / *Wanglin* / *Lin Wang*.

### Glossary

Open it from the job screen. Beyond adding and editing terms by hand:

- **Aliases** — a term can carry other Chinese forms (titles, nicknames, short
  forms). They are sent to the model as alternatives that resolve to the same
  English name, so 王林 / 林兄 / 小林 never become three different characters.
- **Merge into…** — folds one term into another; the loser's Chinese forms
  become aliases of the winner.
- **Rename rewrites history** — changing a term's English form only affects
  future chunks, so NVT offers to rewrite the finished ones too. It replaces
  whole words only, so *Lin* will not corrupt *Linghu*.
- **Import / export** — export writes a tab separated list to `Download/NVT`;
  import reads that back, or any hand-written list in `中文=English|category`
  form. On import you choose whether your spellings or the file's win.
- **Check consistency** — flags terms spelled two ways, different Chinese terms
  sharing one English form, and terms that appear in a source chunk but are
  missing from its translation. These are hints, not errors: a name can be
  legitimately absent when a passage only refers to a character indirectly.

### Fixing drift

When the check says a term is missing, it also works out what the model wrote
instead. The guess comes from co-occurrence, not from another API call: a
substituted name shows up almost only in the chunks that lack the expected
form, while ordinary English words show up everywhere. Each candidate is scored
by that exclusivity, and anything at 70% or better across at least three chunks
is marked confident.

Tap a flagged term to see the ranked candidates, then choose:

- **Replace with <glossary form>** — rewrites the wrong spelling across every
  finished chunk
- **Keep this instead** — adopts the model's spelling as the glossary form and
  brings the rest of the book to it

Either way the discarded spelling is recorded on the term as a wrong form, and
two things follow: it is listed in the prompt as something never to write, and
every future chunk is checked against it and corrected locally before being
saved. So a drift you fix once cannot come back later in the book, at no extra
API cost.

The **Fix N** button applies every confident replacement in one pass. All
rewrites are whole-word and regex-escaped, so fixing *Lin* will not touch
*Linghu*, and they are blocked while a job is running.

Every finished chunk is written to disk immediately and the job state is saved
after each one. Pausing, leaving the screen, killing the app, losing Wi-Fi or
hitting a rate limit all resume from the next unfinished chunk — never from the
start.

Timeouts, socket errors, 429s and 5xx are retried with a backoff of
3/6/12/25/45/60 seconds, up to eight attempts. Auth failures, bad requests and
replies truncated by the token limit stop the job immediately with a message,
because retrying those would just burn credits.

You can export at any point. Exports always contain every chapter that has
finished chunks, in reading order, whatever the current selection is. A partial
export is marked with its percentage and ends with
`[--- translation paused here ---]`; exports made while a partial selection is
active are named `..._EN_part_<n>pct_....txt`.

**Max tokens** must be large enough to hold a whole translated chunk. If a reply
gets cut off, the job stops and tells you to raise it or lower the chunk size.

---

## Reading

- **Read the translation in the app**: the translate button in the reader bar
  switches between the Chinese source and the English translation, landing at
  the same place in the chapter rather than back at the top. A chapter with no
  translation yet says so instead of showing a blank page.
- **Scan a folder**: the folder button in the library opens a folder picker and
  lists every TXT, EPUB, Markdown, PDF and JSON file inside it, subfolders included, so a
  whole shelf can be imported at once. Files whose names already match a book
  in the library are flagged and left unticked. The grant is remembered, so the
  same folder can be rescanned later without asking again. No storage
  permission is involved; the picker grants access to that one folder.
- **Rename**: the library menu can change a book's title and author.
- Paged layout measured with the real text style, so no half-cut lines
- Tap left/right thirds to turn pages, centre to show the bars; swipe works too
- Overscrolling past the first or last page moves between chapters
- Font size, line spacing, margins, and light/dark/sepia/custom themes
- Table of contents with a filter, bookmarks, find-in-book, go-to-page
- Position, last book and last page are remembered; optional auto-reopen
- Optional keep-screen-awake

---

## Layout on disk

```
files/
  settings.json
  books/<id>/
    meta.json           title, chapters, progress, bookmarks
    ch/000001.txt       one file per chapter
    book.pdf            PDFs only
    tr/
      state.json        chunk plan, chosen chapters, which chunks are done
      g.json            glossary
      t_000001_000.txt  one file per translated chunk
```

All JSON is written to a temp file and renamed, so an interrupted write cannot
corrupt your progress.

---

## Source map

```
lib/
  main.dart               startup
  app.dart                MaterialApp + theming
  models.dart             all data models and JSON
  core/native.dart        method-channel wrapper
  core/util.dart          paths, atomic IO, formatting
  core/textproc.dart      encoding detection, chapter split, EPUB/HTML parsing
  services/settings.dart  app settings
  services/library.dart   import pipeline, chapter store, LRU cache
  services/pdf.dart       PDF page cache
  services/translate.dart providers, prompts, error model
  services/glossary_tools.dart import, export, rename, consistency checks
  services/tr_manager.dart job loop, resume, retry, ETA
  services/export.dart    export to Download/NVT
  ui/                     screens, chapter picker, folder scanner, paginator
```

---

## Troubleshooting

**`flutter.sdk not set in local.properties`** — run `flutter pub get` in the
project root once; Flutter writes that file for you.

**Gradle wants a different JDK** — point it at 17:
`flutter config --jdk-dir "<path to JDK 17>"`.

**Connection Failed against a local server** — use the machine's LAN IP, not
`localhost`, and make sure the server listens on `0.0.0.0`.

**Reply was cut off** — raise Max Tokens or lower Characters per chunk.

**A huge TXT takes a while to import** — that is the one-time chapter split; it
runs in a background isolate and afterwards chapters load instantly.

**First open of a very long chapter pauses briefly** — that is the one measuring
pass for that chapter at that font size. It is cached afterwards, and changing
the font size or rotating the device is what invalidates it.
