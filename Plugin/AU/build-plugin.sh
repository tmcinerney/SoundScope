#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "$0")/../.."

BUNDLE_LOCAL="build/SoundScopeSend.component"
INSTALL_DIR="$HOME/Library/Audio/Plug-Ins/Components"
BUNDLE_INSTALLED="$INSTALL_DIR/SoundScopeSend.component"

rm -rf "$BUNDLE_LOCAL"
mkdir -p "$BUNDLE_LOCAL/Contents/MacOS"
clang -std=c11 -O2 -arch arm64 -mmacosx-version-min=14.0 \
    -ISources/SoundScopeIPC/include \
    -c Sources/SoundScopeIPC/SoundScopeIPC.c \
    -o build/SoundScopeIPC.o

clang++ -std=c++20 -O2 -bundle \
    -arch arm64 \
    -mmacosx-version-min=14.0 \
    -ISources/SoundScopeIPC/include \
    Plugin/AU/SoundScopeSendAU.cpp \
    build/SoundScopeIPC.o \
    -framework AudioToolbox \
    -framework CoreFoundation \
    -o "$BUNDLE_LOCAL/Contents/MacOS/SoundScopeSend"
rm -f build/SoundScopeIPC.o
cp Plugin/AU/Info.plist "$BUNDLE_LOCAL/Contents/Info.plist"
codesign --force --deep --sign - "$BUNDLE_LOCAL"

mkdir -p "$INSTALL_DIR"
rm -rf "$BUNDLE_INSTALLED"
cp -R "$BUNDLE_LOCAL" "$BUNDLE_INSTALLED"

# Refresh macOS AudioComponent cache so Ableton/MPC/auval discover it immediately
killall -9 AudioComponentRegistrar 2>/dev/null || true

echo "Installed: $BUNDLE_INSTALLED"
