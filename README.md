<p align="center"><img src="docs/logo.png" width="128" alt="LiveScribe logo"></p>

<h1 align="center">LiveScribe</h1>

Live speech to text for macOS 14.4 or later, with [tinyasr](https://github.com/dkaraush/tinyasr). It runs on this Mac only. It does not translate.

<p align="center"><img src="docs/window.png" width="760" alt="The LiveScribe window: final text with times, live text, and the bar with the sound, the language, and the Stop button"></p>

- Changes the sound of all apps, of one app, or of the microphone to text.
- Has 38 language models, and can find the language itself.
- Your sound and text stay on this Mac. You do not need an account.

| Small window, as captions | Icon: stopped | Icon: listening |
|---|---|---|
| <img src="docs/captions.png" width="420" alt="A small window that shows only the newest text"> | <img src="docs/logo.png" width="96" alt="Dark icon with red waves"> | <img src="docs/logo-listening.png" width="96" alt="Red icon with white waves"> |

## Install

Download `LiveScribe.dmg` from [Releases](https://github.com/sonht1109/LiveScribe/releases), open it, and drag **LiveScribe** to Applications. You need a Mac with an Apple chip.

Apple did not check this app, so macOS blocks the first start. Open **System Settings > Privacy & Security**, and click **Open Anyway**. Then download a language model in **Settings > Models**.

## Build from the source

```sh
./setup.sh en-es-it-pt      # compiles tinyasr and downloads a model. Without a name, it shows a menu
./make-certificate.sh       # optional, one time: keeps the sound permission after a new build
./build-app.sh              # makes build/LiveScribe.app
open build/LiveScribe.app
```

`setup.sh` needs Rust only if `vendor/libtinyasr.a` is not there.

## Use the app

- Select the sound and the language in the bar at the bottom. Then press **Start** (Cmd-R).
- **Auto language:** select **Auto** in the language menu. The app finds the language from the first seconds of speech, so the first text comes later. It selects only from the models on this Mac. If the language is not clear, it uses English. It selects one time for each start. If the speaker changes the language, select **Detect Again**.
- **Settings > General:** the sound source (all apps, one app, or the microphone), the language, and the shortcut to start or stop.
- **Settings > Appearance:** the theme (Solid, Frosted, Liquid Glass, or Transparent), light or dark mode, the accent color, the text size, and the window options. Liquid Glass needs macOS 26. The palette button in the window has the same themes.
- **Focus mode** (Shift-Cmd-F): while the app listens, old text is dim and the controls hide. Move the pointer over the window to show them.
- **Small window:** make the window small (280 x 120 or more) to use it as captions above other apps. While the app listens, the controls hide. Turn on **Keep on Top** to see it on all desktops.
- **Menu bar icon:** start or stop, select the sound and the language, and show the window. While the app listens, this icon and the Dock icon are red.
- When you close the window, the app continues. To stop it, select **Quit LiveScribe** (Cmd-Q).
- **Start or stop from any app:** press Control-Option-Cmd-R. You can change or remove this shortcut in the settings.
- **Settings > Models:** download and remove models. There are 38 models, 28 to 37 MB each.
- **Save each session** (off by default): turn it on in **Settings > General**, and select the folder. The default folder is `Documents/LiveScribe`. Each start makes a new text file, for example `Transcript 2026-12-31 14.05.09.txt`, so the files sort by time. Each sentence goes to the disk immediately. A new source or language also starts a new file.
- When this is off, the app does not keep the transcript after it closes. Use **Save** (Cmd-S) or **Copy All**.
- macOS asks for permission for LiveScribe at the first start.
- If macOS gives silence after a new build, reset the permission and start the app again: `tccutil reset All local.livescribe`

### Signature

macOS connects the permission to the signature of the app. Without a certificate, each build has a new signature, and macOS asks for the permission again.

`make-certificate.sh` makes the certificate "LiveScribe Local" in your login keychain, and `build-app.sh` uses it. The certificate is only for this Mac. It is not in this repo, and Apple does not know it. On a different Mac, run the script there. To remove it, delete "LiveScribe Local" in Keychain Access.

## Use the command line

```sh
swift build -c release
.build/release/livescribe --lang en                  # all the sound that the Mac plays
.build/release/livescribe --lang en --app Chrome     # only one app
.build/release/livescribe --lang vi --source mic     # the microphone
.build/release/livescribe --lang auto                # finds the language
.build/release/livescribe --lang th > notes.txt      # keeps only final text
```

- Use one language per run. If more than one model has the language, select one with `--model`.
- `--app` accepts an app name, a part of the name, or a bundle ID. The app must be open.
- The app and the command line use the same models: `~/Library/Application Support/LiveScribe/models`. For a different folder, give `--models DIR`.
- macOS asks for permission for your terminal app. Without permission, macOS can give silence and no error.
- If there is sound but no text, check `--lang`. The model writes almost nothing when the language is wrong.

## Architecture

```mermaid
flowchart LR
    subgraph Sources
        SYS["All apps or one app<br/>Core Audio process tap"]
        MIC["Microphone<br/>AVAudioEngine"]
        FILE["Audio file<br/>for tests"]
    end
    SYS --> RS["Resampler<br/>16 kHz mono float"]
    MIC --> RS
    RS --> Q["Recognizer queue<br/>10 s limit"]
    Q --> REC["tinyasr session<br/>Rust, C API"]
    FILE -->|"resampled, no queue"| REC
    MODEL[("models/<br/>language model + Silero VAD")] --> REC
    REC -->|"commit: final text"| APP["LiveScribe.app"]
    REC -->|"partial: live text"| APP
    REC -->|"commit"| OUT["Command line: stdout"]
    REC -->|"partial"| ERR["Command line: stderr, terminal only"]
```

### Files

| File | Function |
|---|---|
| `Sources/LiveScribeCore/Transcriber.swift` | Connects one capture to one recognizer. The app and the command line use it |
| `Sources/LiveScribeCore/Capture.swift` | Captures system sound or the microphone, and resamples it |
| `Sources/LiveScribeCore/AudioApp.swift` | Finds an app and all its audio processes |
| `Sources/LiveScribeCore/Recognizer.swift` | Swift wrapper for the tinyasr C API. Decodes its JSON events |
| `Sources/LiveScribeCore/AutoRecognizer.swift` | Finds the language with tinylid, and then starts the recognizer for it |
| `Sources/LiveScribeCore/SessionFile.swift` | Writes the text of one session to a file |
| `Sources/LiveScribeCore/Models.swift` | Reads `models.txt`. Downloads, checks, and removes models |
| `Sources/LiveScribeApp/` | The app (SwiftUI). `AppModel.swift` has the state, the other files have the views |
| `Sources/livescribe/` | The command line tool |
| `Sources/CTinyASR/` | The tinyasr and tinylid C headers, so that Swift can call the library |
| `setup.sh`, `models.txt` | Compile the library and download the models. `models.txt` has the address and the hash of each model |
| `build-app.sh`, `test.sh` | Make the app, and run the tests |
| `release.sh` | Packs `LiveScribe.dmg` and `LiveScribe.zip`, and publishes them on GitHub: `./release.sh 0.1.0` |
| `make-certificate.sh` | Makes the local certificate that signs the app |

### How the text is made

tinyasr does two passes on the same sound:

1. **Fast pass:** reads the sound in chunks of 320 ms and gives the first words.
2. **Correction pass:** reads the open sentence again with more context, about each 0.3 s. This is why live words can change.

Silero VAD finds speech and silence. When the speaker finishes a sentence, tinyasr sends it as final text, and it does not change again.

### Threads

- The audio callbacks only resample the sound and put it in the queue. They do not wait for the model.
- One serial queue owns the tinyasr session, because a session is not thread-safe. tinyasr splits large steps over the performance cores.
- One serial queue starts and stops the capture, and handles changes of the audio device.
- The main thread draws the app, or handles Ctrl-C on the command line.
- A new source or language needs a new session. If the app listens, it stops and starts again itself.

### Capture of one app

Browsers play sound from helper processes. `AudioApp` asks macOS which app owns each audio process, and the tap gets all processes of the selected app. When the app starts a new helper, LiveScribe changes the tap and does not stop the capture. The owner check uses a private macOS function, so a future macOS version can break it.

### When something fails

| Problem | Result |
|---|---|
| Model missing, unknown language, or app not open | Stops with a message |
| Download fails, or the model has a wrong hash | Deletes the file and shows the error. The app gives a button to try again |
| Language not clear, or language detector missing | Uses English and shows a message. Without an English model, uses the best guess or the first language |
| Audio device changes | Starts the capture again, with three tries. Then stops |
| Mac too slow (more than 10 s of sound waits) | Drops new sound and shows a message |
| Cannot save a session file | Shows a message and continues. The next sentence tries again with all the text that is not saved |
| No sound, or sound without text | Shows a hint and continues |

### Security

- The app uses the network only when you press **Download** in the settings, or when you start **Auto** for the first time (language detector, 4 MB). It gets files only from the address in `models.txt`. Your sound and text stay on this Mac.
- Saved session files are plain text. If iCloud or a different tool syncs the folder that you select, the files go there too.
- The versions of tinyasr and its models are fixed. `setup.sh` and the app check the hash of each model. Review the new code before you change the versions.

## License

LiveScribe uses the [MIT license](LICENSE). tinyasr and its models use the [Apache 2.0 license](vendor/LICENSE.tinyasr).
