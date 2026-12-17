#!/bin/bash
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="${1:?Pass an isolated artifact directory}"
mkdir -p "$OUT"
SDK_PATH="$(xcrun --show-sdk-path --sdk macosx)"
TARGET="$(uname -m)-apple-macosx13.0"
cat "$REPO_ROOT/app/MultitouchSupport.h" "$REPO_ROOT/tests/ScrollEventCapture.h" > "$OUT/bridge.h"
clang -c -isysroot "$SDK_PATH" -mmacosx-version-min=13.0 \
    "$REPO_ROOT/tests/ScrollEventCapture.c" -o "$OUT/capture.o"
swiftc -sdk "$SDK_PATH" -target "$TARGET" \
    -import-objc-header "$OUT/bridge.h" \
    -F /System/Library/PrivateFrameworks -framework MultitouchSupport \
    "$REPO_ROOT/app/TouchHandler.swift" "$REPO_ROOT/app/TouchSnapshot.swift" \
    "$REPO_ROOT/app/CursorController.swift" \
    "$REPO_ROOT/SiriRemoteCore/Sources/SiriRemoteCore/CircularScroll.swift" \
    "$REPO_ROOT/tests/ScrollVerificationMain.swift" "$OUT/capture.o" \
    -o "$OUT/scroll-verification"
# Fail closed: the test executable must define the posting symbol itself.
nm "$OUT/scroll-verification" > "$OUT/symbols.txt"
if ! grep -Eq ' T _CGEventPost$' "$OUT/symbols.txt"; then
    echo 'FAIL: local event capture not linked; refusing to run' >&2
    exit 1
fi
"$OUT/scroll-verification"
