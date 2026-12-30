# LiveScribe

Live speech to text for macOS 14.4 or later, with [tinyasr](https://github.com/dkaraush/tinyasr). It runs on this Mac only. It does not translate.

## Install

```sh
./setup.sh                  # shows a menu of 38 models (28 to 37 MB each)
./setup.sh vi en-ru-uk      # or gives the models directly (a language code or a model name)
swift build -c release
```

`setup.sh` needs Rust only if `vendor/libtinyasr.a` is not there.

## Use

```sh
.build/release/livescribe --lang en                  # all the sound that the Mac plays
.build/release/livescribe --lang en --app Chrome     # only one app
.build/release/livescribe --lang vi --source mic     # the microphone
.build/release/livescribe --lang th > notes.txt      # keeps only final text
```

- Use one language per run. If more than one model has the language, select one with `--model`.
- `--app` accepts an app name, a part of the name, or a bundle ID. The app must be open.
- Run the app from this folder, or give `--models DIR`.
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
    REC -->|"commit: final text"| OUT["stdout"]
    REC -->|"partial: live text"| ERR["stderr, terminal only"]
```

### Files

| File | Function |
|---|---|
| `Sources/livescribe/main.swift` | Reads the options, finds the model, connects the parts, and stops cleanly on Ctrl-C |
| `Sources/livescribe/Capture.swift` | Captures system sound or the microphone, and resamples it |
| `Sources/livescribe/AudioApp.swift` | Finds an app and all its audio processes for `--app` |
| `Sources/livescribe/Recognizer.swift` | Swift wrapper for the tinyasr C API. Decodes its JSON events |
| `Sources/livescribe/Terminal.swift` | Shows live text on one line, and prints final text with its time |
| `Sources/CTinyASR/` | The tinyasr C header, so that Swift can call the library |
| `setup.sh`, `models.txt` | Compile the library and download the models. `models.txt` has the hash of each model |

### How the text is made

tinyasr does two passes on the same sound:

1. **Fast pass:** reads the sound in chunks of 320 ms and gives the first words.
2. **Correction pass:** reads the open sentence again with more context, about each 0.3 s. This is why live words can change.

Silero VAD finds speech and silence. When the speaker finishes a sentence, tinyasr sends it as final text, and it does not change again.

### Threads

- The audio callbacks only resample the sound and put it in the queue. They do not wait for the model.
- One serial queue owns the tinyasr session, because a session is not thread-safe. tinyasr splits large steps over the performance cores.
- The main thread handles Ctrl-C and changes of the audio device.

### Capture of one app

Browsers play sound from helper processes. `AudioApp` asks macOS which app owns each audio process, and the tap gets all processes of the selected app. When the app starts a new helper, LiveScribe changes the tap and does not stop the capture. The owner check uses a private macOS function, so a future macOS version can break it.

### When something fails

| Problem | Result |
|---|---|
| Model missing, unknown language, or app not open | Stops with a message |
| Wrong hash of a downloaded model | Deletes the file and stops |
| Audio device changes | Starts the capture again, with three tries. Then stops |
| Mac too slow (more than 10 s of sound waits) | Drops new sound and shows a message |
| No sound, or sound without text | Shows a hint and continues |

### Security

- The app has no network code. Only `setup.sh` uses the network.
- `setup.sh` uses fixed versions of tinyasr and its models, and checks the hash of each model. Review the new code before you change the versions.
