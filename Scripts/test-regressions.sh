#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
swift build -c debug
BIN_DIR="$(swift build -c debug --show-bin-path)"
TASK_TMP="$(mktemp -d -t holdimg-regressions)"
trap 'rm -rf "$TASK_TMP"' EXIT
cat Sources/HoldImg/Floating/FloatingImageView.swift Tests/Fixtures/FloatingImageView+Regression.swift > "$TASK_TMP/FloatingImageView.swift"
cat Sources/HoldImg/Capture/CaptureCoordinator.swift Tests/Fixtures/CaptureCoordinator+Regression.swift > "$TASK_TMP/CaptureCoordinator.swift"
cat Sources/HoldImg/Floating/FloatingWindowManager.swift Tests/Fixtures/FloatingWindowManager+Regression.swift > "$TASK_TMP/FloatingWindowManager.swift"
cat Sources/HoldImg/Floating/FloatingPanel.swift Tests/Fixtures/FloatingPanel+Regression.swift > "$TASK_TMP/FloatingPanel.swift"
SOURCES=()
while IFS= read -r source; do SOURCES+=("$source"); done < <(find Sources/HoldImg -name '*.swift' ! -name HoldImgApp.swift ! -name FloatingImageView.swift ! -name CaptureCoordinator.swift ! -name FloatingWindowManager.swift ! -name FloatingPanel.swift | sort)
# SwiftPM's native build puts modules in Modules/ and objects in <target>.build/;
# the swift-build backend (Swift 6.4+) emits both flat next to the products.
KS_OBJECTS=("$BIN_DIR"/KeyboardShortcuts.build/*.o)
[ -e "${KS_OBJECTS[0]}" ] || KS_OBJECTS=("$BIN_DIR"/KeyboardShortcuts.o)
swiftc -parse-as-library -swift-version 6 -I "$BIN_DIR/Modules" -I "$BIN_DIR" \
    "${SOURCES[@]}" "$TASK_TMP/FloatingImageView.swift" "$TASK_TMP/CaptureCoordinator.swift" "$TASK_TMP/FloatingWindowManager.swift" "$TASK_TMP/FloatingPanel.swift" Tests/RegressionTests.swift \
    "${KS_OBJECTS[@]}" -o "$TASK_TMP/regressions"
"$TASK_TMP/regressions"
