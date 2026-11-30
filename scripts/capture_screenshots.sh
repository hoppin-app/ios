#!/usr/bin/env bash
#
# capture_screenshots.sh — fresh App Store and website screenshots.
#
#   1. starts the development server (../server, from the hoppin parent
#      checkout) on a free loopback port, with a fixed code and throw-away state
#   2. builds the app and its UI tests once
#   3. for each set, from a clean install: sets the simulator's appearance and
#      a 9:41 / full-signal status bar, and runs ScreenshotTests, which signs in
#      with a made-up number, loads the demo content and saves each screen:
#        store        light mode, plain background   (the App Store set)
#        web-light    light mode, Aurora background  (hoppin.chat, light theme)
#        web-dark     dark mode,  Aurora background  (hoppin.chat, dark theme)
#   4. puts the simulator back and stops the server
#
# Usage:
#   scripts/capture_screenshots.sh [OUT_DIR]        # default: build/screenshots
#
# Environment: DEVICE (simulator name, default "iPhone 18 Pro Max"), PYTHON
# (default ../server/venv/bin/python), HOPPIN_SERVER_DIR, DERIVED_DATA, SETS
# (default "store web-light web-dark").
#
# Afterwards: copy store/*.png to ../docs/app-store/screenshots/ and run
# scripts/make_store_shots.swift; the website set goes through the website's
# scripts/make-shots.py.
#
set -Eeuo pipefail

IOS="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SERVER_DIR="$(cd "${HOPPIN_SERVER_DIR:-$IOS/../server}" && pwd)"
OUT="${1:-$IOS/build/screenshots}"
DEVICE="${DEVICE:-iPhone 18 Pro Max}"
PYTHON="${PYTHON:-$SERVER_DIR/venv/bin/python}"
DERIVED_DATA="${DERIVED_DATA:-${TMPDIR:-/tmp}/hoppin-screenshots-dd}"
SETS="${SETS:-store web-light web-dark}"
BUNDLE_ID="rloucao.hoppin"
CODE="123456"

log()  { printf '\033[1;34m==>\033[0m %s\n' "$*"; }
fail() { printf '\033[1;31m==>\033[0m %s\n' "$*" >&2; exit 1; }

[[ -x "$PYTHON" ]] || fail "python not found at $PYTHON (run ../scripts/setup.sh, or set PYTHON=...)"

UDID="$(xcrun simctl list devices available -j | "$PYTHON" -c '
import json, sys
name = sys.argv[1]
for runtime, devices in json.load(sys.stdin)["devices"].items():
    for d in devices:
        if d["name"] == name: print(d["udid"]); sys.exit(0)
sys.exit(1)' "$DEVICE")" || fail "no simulator named '$DEVICE'"

WORK="$(mktemp -d "${TMPDIR:-/tmp}/hoppin-shots.XXXXXX")"
SERVER_PID=""
cleanup() {
    local status=$?
    [[ -n "$SERVER_PID" ]] && kill "$SERVER_PID" 2>/dev/null || true
    xcrun simctl status_bar "$UDID" clear >/dev/null 2>&1 || true
    xcrun simctl ui "$UDID" appearance light >/dev/null 2>&1 || true
    [[ $status -ne 0 && -f "$WORK/server.log" ]] && tail -30 "$WORK/server.log" >&2
    rm -rf "$WORK"
    exit $status
}
trap cleanup EXIT INT TERM

# --- 1. development server -------------------------------------------------
PORT="$("$PYTHON" -c 'import socket; s = socket.socket(); s.bind(("127.0.0.1", 0)); print(s.getsockname()[1])')"
log "starting the dev server on 127.0.0.1:$PORT"
(cd "$SERVER_DIR" && HOPPIN_ENV=dev HOPPIN_ALLOW_PLAINTEXT=1 HOPPIN_DEV_FIXED_CODE="$CODE" \
    HOPPIN_PORT="$PORT" HOPPIN_BIND=127.0.0.1 HOPPIN_STATE="$WORK/state.json" \
    HOPPIN_REPORTS="$WORK/reports.jsonl" HOPPIN_IDENTITY_KEY="$WORK/identity.key" \
    "$PYTHON" bootstrap.py >"$WORK/server.log" 2>&1) &
SERVER_PID=$!
for _ in $(seq 1 100); do
    "$PYTHON" -c 'import socket, sys; socket.create_connection(("127.0.0.1", int(sys.argv[1])), 0.5)' "$PORT" 2>/dev/null && break
    sleep 0.1
done
KEY="$("$PYTHON" - "$WORK/identity.key" <<'PY'
import base64, sys
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric.ed25519 import Ed25519PrivateKey
seed = base64.b64decode(open(sys.argv[1]).read().strip())
pub = Ed25519PrivateKey.from_private_bytes(seed).public_key()
print(base64.b64encode(pub.public_bytes(serialization.Encoding.Raw, serialization.PublicFormat.Raw)).decode())
PY
)"
INFO="$WORK/server.json"
printf '{"host":"127.0.0.1","port":%s,"serverKey":"%s","fixedCode":"%s"}\n' "$PORT" "$KEY" "$CODE" >"$INFO"

# --- 2. build once ----------------------------------------------------------
xcrun simctl boot "$UDID" >/dev/null 2>&1 || true
log "building the app and its UI tests"
xcodebuild build-for-testing -project "$IOS/HopChat-1.xcodeproj" -scheme HopChat-1 \
    -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DERIVED_DATA" \
    >"$WORK/build.log" 2>&1 || { tail -40 "$WORK/build.log" >&2; fail "build failed"; }

# --- 3. one clean run per set ----------------------------------------------
n=0
for set in $SETS; do
    case "$set" in
        store)     scene=store; mode=light ;;
        web-light) scene=web;   mode=light ;;
        web-dark)  scene=web;   mode=dark ;;
        *) fail "unknown set '$set'" ;;
    esac
    n=$((n + 1))
    phone="+44770090011$n"      # a different made-up number per run (sign-up limits)
    log "capturing '$set' ($mode mode)"
    xcrun simctl uninstall "$UDID" "$BUNDLE_ID" >/dev/null 2>&1 || true
    xcrun simctl keychain "$UDID" reset >/dev/null 2>&1 || true
    xcrun simctl ui "$UDID" appearance "$mode"
    xcrun simctl status_bar "$UDID" override --time "9:41" --dataNetwork wifi --wifiMode active \
        --wifiBars 3 --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
    rm -rf "$OUT/$set"; mkdir -p "$OUT/$set"
    TEST_RUNNER_HOPPIN_SCREENSHOTS_DIR="$OUT/$set" \
    TEST_RUNNER_HOPPIN_SCREENSHOT_SCENE="$scene" \
    TEST_RUNNER_HOPPIN_SCREENSHOT_PHONE="$phone" \
    TEST_RUNNER_HOPPIN_TEST_SERVER="$INFO" \
    xcodebuild test-without-building -project "$IOS/HopChat-1.xcodeproj" -scheme HopChat-1 \
        -destination "platform=iOS Simulator,id=$UDID" -derivedDataPath "$DERIVED_DATA" \
        -only-testing:HopChat-1UITests/ScreenshotTests/testCaptureScreenshots \
        -collect-test-diagnostics never >"$WORK/test-$set.log" 2>&1 \
        || { grep -E "error|failed|XCTAssert" "$WORK/test-$set.log" | tail -20 >&2; fail "'$set' failed"; }
    log "  $(ls "$OUT/$set" | tr '\n' ' ')"
done

log "screenshots in $OUT"
