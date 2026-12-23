#!/bin/bash
set -euo pipefail
umask 077
tool="$(cd "$(dirname "$0")" && pwd)"
folder="$(cd "$1" && pwd -P)"
model="$(cd "$2" && pwd -P)"
# Same private folder Ordivo reads, wherever Ordivo.app is.
index="$HOME/Library/Application Support/Ordivo/Local/audio-v1.json"
mkdir -p "$(dirname "$index")"
test -f "$model/vocab.json"
test -f /opt/homebrew/lib/libopus.dylib
command -v ffmpeg >/dev/null
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT
cd "$scratch"
mkdir clips
export PYTHONDONTWRITEBYTECODE=1
swiftc -O "$tool/engine.swift" -o engine
python3 "$tool/cache.py" "$folder"
python3 "$tool/transcribe.py" "$model" 3
python3 "$tool/repair.py" "$model"
python3 "$tool/index.py" "$folder" "$index"
