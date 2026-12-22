#!/bin/bash
# Build Somnya.app, sign it with your Apple ID, and install to your iPhone.
#
# GENERATED from _walled_garden/_template/ios-build.sh — edit that and re-run
# _walled_garden/_template/sync-build-scripts.sh, or the next sync overwrites this file.
# It is committed here anyway so the project stays standalone: each of these is
# its own repo, and a script sourced from a shared parent would be missing from
# every clone.
#
# Standalone: needs only Xcode's command-line tools and an Apple ID signed in
# to Xcode (Settings → Accounts). No Sideloadly, no ReSign, no Xcode GUI build.
# ReSign can also build this project on its own for auto-renewal, but it is not
# required — this script is the self-contained path.
#
# Usage:
#   ./build.sh                 # build, sign, install to connected iPhone (default)
#   ./build.sh --no-install    # build + sign only, stage into ./build/Somnya.app
#   ./build.sh -n              # short form of --no-install
#   ./build.sh --device <id>   # target a specific device (else first available)
#   ./build.sh check           # run the checks in tests/ (no build)
#   ./build.sh check --drives  # the checks, then every drive in tests/drive/
#   ./build.sh drive [name]    # run every feature check in tests/drive/, or one
#   ./build.sh -v              # verbose xcodebuild output
#   ./build.sh -h              # show this help

set -euo pipefail

# The pre-commit hook stamps the docs a commit changes (dev/hooks/stamp-docs.mjs).
git -C "$(dirname "$0")" rev-parse --git-dir >/dev/null 2>&1 && git -C "$(dirname "$0")" config core.hooksPath dev/hooks || true

APP_NAME=Somnya
PROJECT="$APP_NAME.xcodeproj"
SCHEME="$APP_NAME"
INSTALL=1
VERBOSE=0
DEVICE_ID=""
MODE=build   # build | check | drive
DRIVE_NAME=""
DRIVES=0   # check runs the drives only with --drives

while [ $# -gt 0 ]; do
    # The word after `drive` is the feature to drive, not a flag.
    if [ "$MODE" = "drive" ] && [ -z "$DRIVE_NAME" ] && [ "${1#-}" = "$1" ]; then
        DRIVE_NAME="$1"
        shift
        continue
    fi
    case "$1" in
        check)           MODE=check ;;
        drive)           MODE=drive ;;
        --drives)        DRIVES=1 ;;
        -n|--no-install) INSTALL=0 ;;
        -v|--verbose)    VERBOSE=1 ;;
        --device)        shift; DEVICE_ID="${1:-}" ;;
        -h|--help)
            # A heredoc rather than sed-ing a line range out of this file's own
            # header: the range silently prints the wrong lines the moment the
            # header grows, and this file is generated, so it will.
            cat <<EOF
Build $APP_NAME.app, sign it, and install it to your iPhone.

Usage:
  ./build.sh                 build, sign, install to connected iPhone (default)
  ./build.sh --no-install    build + sign only, stage into ./build/$APP_NAME.app
  ./build.sh -n              short form of --no-install
  ./build.sh --device <id>   target a specific device (else first available)
  ./build.sh check           run the checks in tests/ (no build)
  ./build.sh check --drives  the checks, then every drive in tests/drive/
  ./build.sh drive [name]    run every feature check in tests/drive/, or one
  ./build.sh -v              verbose xcodebuild output
  ./build.sh -h              show this help
EOF
            exit 0
            ;;
        *)
            echo "error: unknown flag '$1'. Run '$0 --help' for usage."
            exit 1
            ;;
    esac
    shift
done

cd "$(dirname "$0")"

# Every feature check in tests/drive/, or the one named. A name with no script is an
# error, so a typo can't pass by running nothing.
drive() {
    local name="$1" failed=0 ran=0
    if [ -n "$name" ]; then
        if [ ! -f "tests/drive/$name.sh" ]; then
            echo "error: no drive named \"$name\": there's no tests/drive/$name.sh. Fix the name, or write that check."
            local there
            there=$(ls tests/drive 2>/dev/null | sed -n 's/\.sh$//p' | tr '\n' ' ' || true)
            echo "       The ones there: ${there:-none yet}"
            return 1
        fi
        "tests/drive/$name.sh"
        return $?
    fi
    for d in tests/drive/*.sh; do
        [ -f "$d" ] || continue
        ran=1
        "$d" || failed=1
    done
    [ "$ran" = 1 ] || echo "No drives yet: tests/drive/ has no checks. dev/features/README.md lists what isn't covered."
    return $failed
}

if [ "$MODE" = "drive" ]; then
    if drive "$DRIVE_NAME"; then exit 0; else exit 1; fi
fi

if [ "$MODE" = "check" ]; then
    failed=0
    for check in tests/*.sh; do
        [ -f "$check" ] || continue
        "$check" || failed=1
    done
    if [ "$DRIVES" = 1 ]; then
        drive "" || failed=1
    else
        echo "The drives didn't run: ./build.sh check --drives runs them."
    fi
    exit $failed
fi

# 0. Signing config. The .xcodeproj reads DEVELOPMENT_TEAM from Config.xcconfig,
#    which is gitignored (per-machine). On a fresh clone it won't exist yet.
if [ ! -f "Config.xcconfig" ]; then
    echo "error: Config.xcconfig not found. Copy the template and set your Apple Team ID:"
    echo "         cp Config.xcconfig.example Config.xcconfig"
    echo "       then edit Config.xcconfig and set DEVELOPMENT_TEAM (Xcode → Settings →"
    echo "       Accounts → your team). A free Apple ID works. Then re-run ./build.sh."
    exit 1
fi

# 1. Regenerate the project if this one uses xcodegen. Guarded rather than
#    assumed: some of these commit the .xcodeproj directly, and this same script
#    has to be right in both cases.
if [ -f "project.yml" ]; then
    if ! command -v xcodegen >/dev/null 2>&1; then
        echo "error: xcodegen not installed. Install with: brew install xcodegen"
        exit 1
    fi
    echo "→ xcodegen generate"
    xcodegen generate --quiet
fi

# 2. Build + sign. Debug into a controlled derived-data dir so we know exactly
#    where the .app lands — same contract ReSign uses. -allowProvisioningUpdates
#    lets Xcode create/refresh the free-account provisioning profile headlessly.
#    No `clean`: the dir persists, so an unchanged rebuild takes ~2s, not ~15s.
DERIVED_DATA="$PWD/build/DerivedData"
mkdir -p "$DERIVED_DATA"

echo "→ xcodebuild ($APP_NAME, Debug, signed)"
XCB_ARGS=(
    -project "$PROJECT"
    -scheme "$SCHEME"
    -configuration Debug
    -destination 'generic/platform=iOS'
    -derivedDataPath "$DERIVED_DATA"
    -allowProvisioningUpdates
    # With the debug dylib on, Xcode links the app's code and a launcher stub, and
    # both write the same dependency file. A relink with no recompile (a weekly
    # renewal) can leave the stub's, and the app's Shortcuts actions get dropped.
    ENABLE_DEBUG_DYLIB=NO
    # A warning is an error. The compiler has to be the one to fail: it doesn't
    # repeat a warning for a file it skips, so a second run would look clean.
    SWIFT_TREAT_WARNINGS_AS_ERRORS=YES
    GCC_TREAT_WARNINGS_AS_ERRORS=YES
    build
)

BUILD_STATUS=0
if [ "$VERBOSE" = "1" ]; then
    set -o pipefail
    if xcodebuild "${XCB_ARGS[@]}" 2>&1 | tee "$DERIVED_DATA/build.log"; then :; fi
    BUILD_STATUS=${PIPESTATUS[0]}
elif command -v xcbeautify >/dev/null 2>&1; then
    set -o pipefail
    # An `if` condition is exempt from `set -e`, so a failed build reaches the check
    # below instead of aborting here. PIPESTATUS must be read on the very next line:
    # any intervening command (`|| true` included) resets it.
    if xcodebuild "${XCB_ARGS[@]}" 2>&1 | tee "$DERIVED_DATA/build.log" | xcbeautify; then :; fi
    BUILD_STATUS=${PIPESTATUS[0]}
else
    set -o pipefail
    # Surface the actionable signing errors; otherwise just the build verdict.
    # The `if` wrapper keeps `set -e` from aborting on a failed build (and on grep
    # finding nothing to print). BUILD_STATUS must be assigned on the very next
    # line — any intervening command resets PIPESTATUS. Reading it is the whole
    # point: this wrapper used to discard xcodebuild's status, so a failed compile
    # fell through and installed the PREVIOUS build's .app to the phone.
    if xcodebuild "${XCB_ARGS[@]}" 2>&1 | tee "$DERIVED_DATA/build.log" \
        | grep -E "(error|warning): |\*\* BUILD (SUCCEEDED|FAILED) \*\*"; then :; fi
    BUILD_STATUS=${PIPESTATUS[0]}
    if grep -q "No Accounts\|No profiles for\|Signing for" "$DERIVED_DATA/build.log" 2>/dev/null; then
        echo "error: code signing failed. Open Xcode → Settings → Accounts and sign in"
        echo "       with your Apple ID, then set DEVELOPMENT_TEAM in Config.xcconfig"
        echo "       (copy it from Config.xcconfig.example) and re-run ./build.sh."
        exit 1
    fi
fi

# Trust xcodebuild's exit code, not the presence of a .app. A failed build leaves
# the previous run's bundle in place, so the directory check below passes on a
# stale artifact — which is how a failed build used to report success and
# then install the old binary.
if [ "$BUILD_STATUS" -ne 0 ]; then
    echo "error: build failed (xcodebuild exit $BUILD_STATUS). Nothing was installed."
    echo "       Full log: $DERIVED_DATA/build.log"
    echo "       Re-run with -v to see the full xcodebuild output."
    exit "$BUILD_STATUS"
fi

APP_PATH="$DERIVED_DATA/Build/Products/Debug-iphoneos/$APP_NAME.app"
if [ ! -d "$APP_PATH" ]; then
    echo "error: .app not found at $APP_PATH. Re-run with -v to see full xcodebuild output."
    exit 1
fi

# Xcode's other tools have no warnings-as-errors setting, so their warnings are
# read from the log. Removing the .app makes the next run repeat those steps, so
# running it again can't get past the warning.
if grep -E '(^|[^[:alnum:]])warning: ' "$DERIVED_DATA/build.log" > "$DERIVED_DATA/warnings.log"; then
    rm -rf "$APP_PATH"
    echo "error: the build gave warnings, and a warning counts as an error. Nothing was installed."
    sort -u "$DERIVED_DATA/warnings.log" | sed 's/^/       /'
    echo "       Fix what each line names, then re-run ./build.sh."
    echo "       Full log: $DERIVED_DATA/build.log"
    exit 1
fi

# xcodebuild only warns when it drops an app's Shortcuts actions, and installing
# that build breaks every automation that uses them.
if grep -rqE ':.*[^A-Za-z]AppIntent([^A-Za-z]|$)' --include='*.swift' Sources \
    && [ ! -d "$APP_PATH/Metadata.appintents" ]; then
    echo "error: the build has no Shortcuts actions (Metadata.appintents is missing), so"
    echo "       automations that use $APP_NAME would fail with \"Unknown Action\"."
    echo "       Nothing was installed. Move $DERIVED_DATA to the"
    echo "       Trash and re-run ./build.sh. If it happens again, run ./build.sh -v and"
    echo "       look for \"Metadata extraction\"."
    exit 1
fi

# 3. Stage a copy into ./build for convenience / inspection.
OUT_DIR="build"
rm -rf "$OUT_DIR/$APP_NAME.app"
cp -R "$APP_PATH" "$OUT_DIR/"
echo "✓ Built & signed: $OUT_DIR/$APP_NAME.app"

# 4. Install to the connected iPhone via devicectl.
if [ "$INSTALL" = "1" ]; then
    if [ -z "$DEVICE_ID" ]; then
        # First "available" or "connected" physical device's identifier (devicectl
        # shows a phone on USB or awake on Wi-Fi as connected, a paired one as available). Match it by shape
        # rather than column position — the Name/Model columns have a variable
        # word count, so counting fields is unreliable. Both shapes: a UUID, or
        # a UDID (8-16 hex), which devicectl lists for a phone paired over
        # Wi-Fi. `|| true` lets an empty match reach the error below instead of
        # pipefail ending the script without a word.
        DEVICE_ID=$(xcrun devicectl list devices 2>/dev/null \
            | grep -E 'available|connected' | grep -v simulated \
            | grep -oE '[0-9A-F]{8}-([0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{4}-[0-9A-F]{12}|[0-9A-F]{16})' \
            | head -1 || true)
    fi
    if [ -z "$DEVICE_ID" ]; then
        echo "error: no iPhone found. Connect via USB (and unlock it) or pair over Wi-Fi"
        echo "       in Xcode → Window → Devices and Simulators, then re-run ./build.sh."
        echo "       The .app is staged at $OUT_DIR/$APP_NAME.app if you want it."
        exit 1
    fi

    echo "→ Installing to device $DEVICE_ID"
    # devicectl occasionally drops the device link mid-install with a transient
    # "Connection interrupted" (CoreDeviceError 3002). Retry a couple of times
    # before giving up — the identical command usually succeeds on the next try.
    installed=0
    install_log=$(mktemp)
    for attempt in 1 2 3; do
        # In the `if` condition because `set -e` would otherwise end the script on
        # the first failed install, skipping the retries and the error messages
        # below; ReSign then showed devicectl's bare "error 3002" line. pipefail
        # makes the condition devicectl's status rather than tee's.
        if xcrun devicectl device install app --device "$DEVICE_ID" "$APP_PATH" 2>&1 | tee "$install_log"; then
            installed=1
            break
        fi
        # Only a dropped link is worth retrying. A free Apple ID may hold just 3
        # apps on a device at once, and that refusal is permanent — retrying it
        # wastes 6 seconds and then blames a sleeping phone for a full quota.
        if grep -q "MIFreeProfileValidatedAppTracker\\|free development profiles" "$install_log"; then
            rm -f "$install_log"
            echo "error: install refused — this device already holds the maximum number of"
            echo "       apps allowed by a free Apple ID (3). Delete one of your other"
            echo "       self-built apps from the phone, then re-run ./build.sh. A paid"
            echo "       Apple Developer account removes the limit. The signed .app is at"
            echo "       $OUT_DIR/$APP_NAME.app if you would rather install it from Xcode."
            exit 1
        fi
        if [ "$attempt" -lt 3 ]; then
            echo "  install attempt $attempt failed (transient device-link error); retrying..."
            sleep 2
        fi
    done
    rm -f "$install_log"
    if [ "$installed" = "1" ]; then
        echo "✓ $APP_NAME installed. Launch it from your home screen."
    else
        # The fix comes first: ReSign's notification shows only the first lines.
        echo "error: couldn't install to the iPhone (tried 3 times). Unlock it and keep it"
        echo "       awake, on the same Wi-Fi as this Mac or plugged in, then run ./build.sh"
        echo "       again. devicectl's own error is above; the signed .app is at"
        echo "       $OUT_DIR/$APP_NAME.app if you would rather install it from Xcode."
        exit 1
    fi
else
    echo "  (--no-install) Skipped device install."
fi
