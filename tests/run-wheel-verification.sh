#!/bin/bash
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:?Pass an isolated artifact directory}"
mkdir -p "$OUT"
SDK_PATH="$(xcrun --show-sdk-path --sdk macosx)"
TARGET="$(uname -m)-apple-macosx13.0"
cat "$REPO_ROOT/app/SiriRemote-Bridging-Header.h" "$REPO_ROOT/tests/ScrollEventCapture.h" > "$OUT/bridge.h"
clang -c -isysroot "$SDK_PATH" -mmacosx-version-min=13.0 "$REPO_ROOT/tests/ScrollEventCapture.c" -o "$OUT/capture.o"
clang -c -isysroot "$SDK_PATH" -mmacosx-version-min=13.0 "$REPO_ROOT/app/BuiltinMicRingWriter.c" -o "$OUT/mic.o"
SOURCES=()
for source in "$REPO_ROOT"/app/*.swift; do
    case "$(basename "$source")" in main.swift|SiriRemoteApp.swift) continue;; esac
    SOURCES+=("$source")
done
swiftc -sdk "$SDK_PATH" -target "$TARGET" -I "$REPO_ROOT/app" \
    -import-objc-header "$OUT/bridge.h" \
    -F /System/Library/PrivateFrameworks -framework MultitouchSupport \
    -framework IOKit -framework CoreBluetooth -framework AVFoundation \
    "${SOURCES[@]}" "$REPO_ROOT"/SiriRemoteCore/Sources/SiriRemoteCore/*.swift \
    "$REPO_ROOT/tests/WheelVerificationMain.swift" "$OUT/capture.o" "$OUT/mic.o" \
    -o "$OUT/wheel-verification"
nm "$OUT/wheel-verification" > "$OUT/symbols.txt"
if ! grep -Eq ' T _CGEventPost$' "$OUT/symbols.txt"; then
    echo 'FAIL: local event capture not linked; refusing to run' >&2; exit 1
fi
/usr/bin/time -p "$OUT/wheel-verification" "$OUT" "${@:2}"
