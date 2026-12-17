#!/bin/bash
set -euo pipefail
REPO_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TEST_TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/remote-auto-send-tests.XXXXXX")"
trap 'rm -rf "$TEST_TMP_DIR"' EXIT
swiftc -sdk "$(xcrun --show-sdk-path --sdk macosx)" \
    -o "$TEST_TMP_DIR/verify" \
    "$REPO_ROOT"/SiriRemoteCore/Sources/SiriRemoteCore/*.swift \
    "$REPO_ROOT/tests/AutoSendVerificationMain.swift"
"$TEST_TMP_DIR/verify"
