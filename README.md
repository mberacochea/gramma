# Gramma

> AI (Claude Code) wrote all the code and documentation for this app. A human (me) provided the instructions and did a quick review of the code. Crazy times.

A native macOS app (SwiftUI) that checks grammar with a small AI model.
The model runs inside the app on the Apple silicon GPU, with [MLX](https://github.com/ml-explore/mlx-swift).
No text leaves the computer. No other software is necessary.

![alt text](screengrab.png)

## Requirements

- macOS 15 or later on Apple silicon
- To build: Xcode 16 or later, and its Metal Toolchain:
  `xcodebuild -downloadComponent MetalToolchain`

## Build

```sh
scripts/build-app.sh                  # build/Gramma.app (~40 MB); downloads the model on first start
scripts/build-app.sh --bundle-model   # build/Gramma.app (~2.2 GB) with the model inside; works offline
scripts/build-app.sh --install        # also copies the app to ~/Applications (needed for the Services menu)
```

`--bundle-model` copies the model from the Hugging Face cache. If the model is not there,
the script downloads it first with `scripts/get-models.sh`. `--bundle-model <hf-id>` bundles another model.

To download models before the build or for tests:

```sh
scripts/get-models.sh                                  # the recommended model (Qwen3 4B)
scripts/get-models.sh mlx-community/Qwen3.5-2B-4bit    # one or more given models
scripts/get-models.sh --all                            # all models of the app menu
scripts/get-models.sh --list                           # the models of the app menu, and which are downloaded
```

The script builds `gramma-cli` and uses it for the download, so the files have the same layout
as downloads from the app.

Use `xcodebuild`, not `swift build`, for the app: only Xcode compiles the Metal shaders of MLX.

The script prints each step with its time, each build target as it compiles, and all errors and
warnings. The full `xcodebuild` output is in `build/xcodebuild.log`.

## Use

Gramma lives in the menu bar (icon: a checked text). It has a Dock icon only while one of its windows is open.
The first launch opens the window; later launches start in the menu bar only.

- **⌥⌘G in any app**: opens Gramma with the text on the clipboard and checks it.
  Change or turn off the shortcut in Settings. It needs no Accessibility permission.
- **Services menu**: select text in any app, then **App menu › Services › Check Grammar with Gramma**
  (installed app only).
- **In the window**: type or paste text, then press ⌘↩.

The right pane shows the corrected text next to yours, with removed words in red and added words in green.
Each change has a number, a reason, and **Apply** (✓) and **Ignore** (✕) buttons. **Accept All** is ⇧⌘A.

The status bar shows the model, the current step with a progress bar
("Step 1 of 2: correcting… 56%", "Step 2 of 2: explaining 3 of 8"), and the speed in tokens per second.

Language: choose it from the globe menu in the toolbar. **English (UK)** is the default. The other options are
Español (Uruguay), English (US), Español (España), Español (México), Français (France), Français (Canada),
Português (Brasil), Português (Portugal), Deutsch (Deutschland), Italiano (Italia) and Русский (Россия).
The language sets the spelling, words and usage of the locale (for example British spelling, or the voseo of Uruguay)
and the language of the reasons. The grammar test (`bench/`) has English texts only, so the scores below are for English.
Chinese and Japanese are not available: the word diff needs spaces between words.

Modes: **Grammar + Clarity** (default) also makes sentences clearer and more natural, and fixes misused idioms and awkward phrasing; **Grammar** fixes errors only.

## History

Gramma saves each check (original text, corrected text, mode, language, model, speed and reasons) in SQLite:
`~/Library/Application Support/Gramma/history.sqlite`, table `checks`. Turn this off in Settings.

Search ignores case and accents in all letters: "arbol" finds "Árbol", "привет" finds "Привет".

Schema and migrations:

- `PRAGMA user_version` is the schema version. Settings → General shows it.
- Table `schema_migrations`: one row for each migration (version, name, app version, time).
- Table `app_info`: `created_with_app_version` and `last_opened_app_version`
  (`unknown` for files from before schema versions; `dev` for builds without Info.plist).
- Gramma applies new migrations at start, each in one transaction. The migrations are in
  `HistoryMigration.all` (`Sources/GrammaCore/HistoryStore.swift`). Never change a released migration: add a new one.

If the database does not open (a failed migration, a damaged file, or a file from a newer Gramma),
use **Start New History Database…** (Advanced menu, Settings, or the History window). Gramma renames the file
to `history-<date and time>.sqlite` in the same folder and creates a new, empty database. It does not delete the old file.

- **History window** (⌘Y, or the menu bar icon): search, open a check in the editor, copy, delete.
- **Advanced menu** (menu bar icon, the app menu bar, and the History toolbar):
  reveal the database in Finder, open it in the default SQLite app or in Terminal with `sqlite3`,
  copy its path, delete all history, open Console for the logs.

```sh
sqlite3 -box ~/Library/Application\ Support/Gramma/history.sqlite \
  "SELECT id, created_at, mode, language, edit_count, original, corrected FROM checks ORDER BY id DESC LIMIT 10"
sqlite3 -box ~/Library/Application\ Support/Gramma/history.sqlite \
  "PRAGMA user_version; SELECT * FROM schema_migrations; SELECT * FROM app_info"
```

## Model

- Choose the model from the model name in the status bar, from **Model** in the menu bar icon,
  or in **Settings → Models**. The Models tab downloads, switches and deletes models,
  and accepts any MLX chat model ID from Hugging Face.
- Default: `mlx-community/Qwen3-4B-4bit` (2.3 GB), or the built-in model of an app built with `--bundle-model`.
- Downloads go to `~/.cache/huggingface/hub`, and other tools can use them too.
- The current model keeps working while a new model downloads. Gramma frees the old model
  before the new one loads, so only one model is in memory.

Results of the grammar test (`bench/`, 48 texts, grammar mode, M4 Pro):

| Model | F0.5 | Correct texts changed | Time per text |
|---|---|---|---|
| Qwen3 4B | 0.90 | 2 of 11 | 0.46 s |
| Qwen3.5 2B | 0.80 | 1 of 11 | 0.25 s |
| Qwen3 1.7B | 0.79 | 2 of 11 | 0.20 s |
| Llama 3.2 3B | 0.76 | 6 of 11 | 0.40 s |

To test a model:

```sh
build/DerivedData/Build/Products/Release/gramma-cli --model mlx-community/Qwen3.5-4B-4bit \
    --grammar-only --bench bench/grammar-set.jsonl > results/Qwen3.5-4B.jsonl
python3 bench/score.py bench/grammar-set.jsonl results/*.jsonl
```

Each line of `grammar-set.jsonl` has a `text` and its correct versions in `refs`.
The first reference of a correct text is the text itself.
**Settings → Model Test** in the app tells how the test calculates the scores.

How a check works: the model writes only the corrected text. The app compares it with your
text word by word to find the changes. Then a second, short request gets one reason per change.

Speed on an M4 Pro, 113-word paragraph with 18 errors, Qwen3 4B:
about 2 s to correct, and 4–5 s more for all reasons.

## Command line

```sh
build/DerivedData/Build/Products/Release/gramma-cli "Its a nice day, wasnt it?"
gramma-cli --model mlx-community/Qwen3-1.7B-4bit --grammar-only < text.txt
gramma-cli --lang es-UY "vos sabes que ayer habia mucho gurises"
```

`--lang` takes a language code, for example `en-GB` (default), `es-UY`, `de-DE`. `gramma-cli --list-languages` lists all codes.

Prints the timings, the corrected text and the reasons. Build it with
`xcodebuild -scheme gramma-cli -configuration Release -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData -skipMacroValidation build`.

## Tests

```sh
swift build --target GrammaCoreTests && swift test --skip-build
```

Layout snapshots (debug build only; uses a temporary history database):

```sh
xcodebuild -scheme Gramma -configuration Debug -destination 'platform=macOS,arch=arm64' \
  -derivedDataPath build/DerivedData -skipMacroValidation build
GRAMMA_SNAPSHOTS=/tmp/gramma-shots build/DerivedData/Build/Products/Debug/Gramma
```

## Logs

```sh
log show --last 10m --predicate 'subsystem == "local.gramma.app"' --info
```

## Layout

- `Sources/GrammaCore` — prompts, word diff, output parsing, SQLite history (plain Swift, unit tests)
- `Sources/GrammaEngine` — loads and runs the model with MLX
- `Sources/Gramma` — the app: menu bar, windows, global shortcut, history UI
- `Sources/gramma-cli` — command-line check, for tests and benchmarks
- `Resources/Info.plist` — app bundle and Services menu entry
