#!/bin/sh
# After cloning, run: sh run.sh
# The first run installs llama.cpp, downloads the model and builds the app.
# Later runs just open it. Only the first run uses the network.
set -e
cd "$(dirname "$0")"
DIR="$HOME/Library/Application Support/SpaceDive"
URL="https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/e87f176479d0855a907a41277aca2f8ee7a09523/Qwen3.5-4B-Q4_K_M.gguf"
SHA="00fe7986ff5f6b463e62455821146049db6f9313603938a70800d1fb69ef11a4"
BIN=build/SpaceDive.app/Contents/MacOS/SpaceDive

[ "$(uname)" = Darwin ] || { echo "SpaceDive only runs on macOS."; exit 1; }
xcode-select -p >/dev/null 2>&1 || { echo "Run this first, then try again: xcode-select --install"; exit 1; }

if [ ! -x /opt/homebrew/bin/llama-server ] && [ ! -x /usr/local/bin/llama-server ]; then
  command -v brew >/dev/null || { echo "Install Homebrew from https://brew.sh, then try again."; exit 1; }
  brew install llama.cpp
fi

if [ ! -f "$DIR/model.gguf" ]; then
  mkdir -p "$DIR"
  echo "Downloading the model (2.7 GB, once). If it is interrupted, run this again to resume."
  intact() { echo "$SHA  $DIR/model.part" | shasum -a 256 -c - >/dev/null 2>&1; }
  intact || curl -fL --progress-bar -C - -o "$DIR/model.part" "$URL"
  intact || { rm "$DIR/model.part"; echo "The download was corrupted. Run this again."; exit 1; }
  mv "$DIR/model.part" "$DIR/model.gguf"
fi

# Rebuild only when the source changed: every rebuild makes macOS ask for the Accessibility permission again.
if [ ! -x "$BIN" ] || [ -n "$(find src/*.swift build.sh -newer "$BIN")" ]; then sh build.sh; fi

open build/SpaceDive.app
echo "SpaceDive is running. Press Option-Shift-Space to open it."
