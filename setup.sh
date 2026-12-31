#!/bin/bash
# Gets the reviewed tinyasr version, compiles it, and gets the models that you select.
# Usage: ./setup.sh            shows a menu
#        ./setup.sh vi en-ru-uk   gets these models (a language code or a model name)
set -euo pipefail
cd "$(dirname "$0")"

COMMIT=c2e03f26442ab2e4b9e14c3919a85eede2f86d84
read -r _ MODELS < models.txt
FOLDER="$HOME/Library/Application Support/LiveScribe/models"

fail() { echo "$1" >&2; exit 1; }

names=()
labels=()
sizes=()
while read -r _ size file label; do
  [[ $file == *.tzf ]] || continue
  names+=("${file%.tzf}")
  labels+=("$label")
  sizes+=("$size")
done < models.txt

# Prints the model for a menu number, a model name, or a language code.
find_model() {
  local name found=()
  if [[ $1 =~ ^[0-9]+$ ]]; then
    (( 10#$1 >= 1 && 10#$1 <= ${#names[@]} )) || fail "Unknown number: $1"
    echo "${names[10#$1 - 1]}"
    return
  fi
  for name in "${names[@]}"; do
    if [[ $name == "$1" ]]; then echo "$name"; return; fi
    if [[ -$name- == *-"$1"-* ]]; then found+=("$name"); fi
  done
  case ${#found[@]} in
    0) fail "Unknown model or language: $1" ;;
    1) echo "${found[0]}" ;;
    *) fail "More than one model has '$1'. Select one: ${found[*]}" ;;
  esac
}

download() {
  local hash file
  [ -f "$FOLDER/$1" ] && { echo "$1: already here"; return; }
  while read -r hash _ file _; do [[ $file == "$1" ]] && break; done < models.txt
  echo "$1: download"
  curl -fL --retry 3 --progress-bar -o "$FOLDER/$1.gz.part" "$MODELS/$1.gz"
  echo "$hash  $FOLDER/$1.gz.part" | shasum -a 256 -c - >/dev/null || { rm -f "$FOLDER/$1.gz.part"; fail "$1: wrong hash. The file was deleted."; }
  gunzip -c < "$FOLDER/$1.gz.part" > "$FOLDER/$1.part"
  mv "$FOLDER/$1.part" "$FOLDER/$1"
  rm -f "$FOLDER/$1.gz.part"
}

mkdir -p vendor "$FOLDER"
choices=("$@")
if [ $# -eq 0 ]; then
  for i in "${!names[@]}"; do
    mark=" "
    [ -f "$FOLDER/${names[i]}.tzf" ] && mark="*"
    printf '%s %2d  %-18s %2s MB  %s\n' "$mark" $((i + 1)) "${names[i]}" "${sizes[i]}" "${labels[i]}"
  done
  echo "* = already here"
  read -r -p "Models to download (numbers or codes, with spaces between): " -a choices || true
fi
[ ${#choices[@]} -gt 0 ] || fail "No model selected."

# Check all choices before the first download.
selected=()
for choice in "${choices[@]}"; do
  model=$(find_model "$choice")
  selected+=("$model")
done

if [ ! -f vendor/libtinyasr.a ]; then
  command -v cargo >/dev/null || fail "Install Rust first: https://rustup.rs"
  src=$(mktemp -d)
  trap 'rm -rf "$src"' EXIT
  git clone -q --filter=blob:none --no-checkout https://github.com/dkaraush/tinyasr.git "$src"
  git -C "$src" sparse-checkout set src include
  git -C "$src" checkout -q "$COMMIT"
  git -C "$src" show "$COMMIT:Cargo.toml" > "$src/Cargo.toml"
  # Offline: the build must not get other code from the network.
  cargo build --release --offline --features c-api --manifest-path "$src/Cargo.toml"
  cp "$src/target/release/libtinyasr.a" vendor/
fi

download silero_vad.onnx
download tinylid.bin
for model in "${selected[@]}"; do download "$model.tzf"; done
