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
- `setup.sh` uses fixed versions of tinyasr and its models, and checks the hash of each model. Review the new code before you change the versions.
