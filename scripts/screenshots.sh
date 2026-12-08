#!/bin/zsh
# Regenerates Wye's screenshots from nothing: light and dark, Mac and iPhone.
#
#   scripts/screenshots.sh [-o <folder>] [--no-build] [macos] [iphone]
#
# Each run builds the app, makes the demo repository afresh with fixed dates
# and authors (scripts/screenshots/make-orchard.sh), and captures every shot
# in SHOTS below in both appearances. Into <folder> (build/screenshots by
# default) go:
#
#   capture/Wye-<platform>[-<shot>][-dark].png   as captured: a Mac window, or
#                                                an iPhone screen at its full size
#   web/Wye-<platform>[-<shot>][-dark].png       for the website: the iPhone in
#                                                its bezel, on a transparent surround
#
# The light and dark images of a shot differ only by "-dark", which is how the
# site's <picture> elements and the App Store script pair them.
#
# What it needs: Xcode, and Screen Recording permission for the app that runs
# it (the Mac shots use `screencapture -l`). The Mac app comes to the front
# for a few seconds per shot; leave the keyboard alone until it is done.
set -euo pipefail
cd "${0:A:h}/.."

# name : sidebar view : working-copy file. An empty name is the main shot.
SHOTS=(
    ":history:"
    "WorkingCopy:workingCopy:Sources/Orchard/Season.swift"
)
APPEARANCES=(light dark)
MAC_WINDOW=1240x780                       # points: a 2480x1560 capture on a Retina display
IPHONE_TYPE="iPhone 17 Pro"               # 1206x2622, App Store Connect's required iPhone size
IPHONE_NAME="Wye Screenshots ($IPHONE_TYPE)"
BUNDLE_ID=com.twarge.app.wye
AUTHOR="Ada Pine <ada@example.com>"       # the demo repository's author
MAC_BUNDLE_ID=com.twarge.app.wye.screenshots

out=build/screenshots
build=1
platforms=()
while (( $# )); do
    case $1 in
        -o) out=$2; shift 2 ;;
        --no-build) build=0; shift ;;
        macos|iphone) platforms+=$1; shift ;;
        *) print -u2 "usage: $0 [-o <folder>] [--no-build] [macos] [iphone]"; exit 2 ;;
    esac
done
(( ${#platforms} )) || platforms=(macos iphone)

tools=scripts/screenshots
work=build/screenshots-work
derived=build/ScreenshotsDerivedData
mkdir -p "$out/capture" "$out/web" "$work/bin"
out=${out:A} work=${work:A}

step() { print -P "%B==> $*%b"; }

# --- Helpers, compiled once ---------------------------------------------------
for tool in window-id frame-device; do
    if [[ ! -x $work/bin/$tool || $tools/$tool.swift -nt $work/bin/$tool ]]; then
        swiftc -O -o "$work/bin/$tool" "$tools/$tool.swift"
    fi
done

# Waits for `capture <file>` to give the same picture three times running,
# so the app has finished launching, loading and animating, then leaves that
# picture in <file>. A blank frame (a launch screen) never counts.
settle() {
    local file=$1 capture=$2 previous="" current same=0
    sleep 2
    for attempt in {1..40}; do
        sleep 0.7
        $capture "$file.tmp.png" || { previous=""; continue }
        if (( $(magick "$file.tmp.png" -format '%[fx:standard_deviation < 0.01]' info: 2>/dev/null) )); then
            previous=""
            continue
        fi
        current=$(magick "$file.tmp.png" rgba:- 2>/dev/null | md5)
        if [[ $current == $previous ]]; then
            if (( ++same >= 2 )); then
                mv "$file.tmp.png" "$file"
                return
            fi
        else
            same=0
        fi
        previous=$current
    done
    print -u2 "warning: $file never settled; keeping the last capture"
    mv "$file.tmp.png" "$file"
}

shot_name() {   # platform shot appearance
    print -n "Wye-$1${2:+-$2}"
    [[ $3 == dark ]] && print -n -- "-dark"
    print -n .png
}

# --- The demo repository ------------------------------------------------------
step "Making the demo repository"
$tools/make-orchard.sh "$work/demo"

# --- macOS --------------------------------------------------------------------
if (( ${platforms[(Ie)macos]} )); then
    if (( build )); then
        step "Building for macOS"
        xcodebuild -project Wye.xcodeproj -scheme Wye -configuration Debug -destination platform=macOS \
            -derivedDataPath "$derived" CODE_SIGNING_ALLOWED=NO -quiet build
    fi

    # A copy of its own, under its own bundle ID and signed for this Mac only,
    # so it runs in a sandbox container of its own: the Wye you use keeps its
    # repositories, windows and settings.
    app=$work/Wye.app
    rm -rf "$app"
    ditto "$derived/Build/Products/Debug/Wye.app" "$app"
    rm -rf "$app/Contents/PlugIns"
    plutil -replace CFBundleIdentifier -string $MAC_BUNDLE_ID "$app/Contents/Info.plist"
    codesign --force --deep --sign - --entitlements $tools/Screenshots.entitlements "$app" 2>/dev/null

    for look in $APPEARANCES; do
        for entry in $SHOTS; do
            IFS=: read -r name view file <<< "$entry"
            target=$out/capture/$(shot_name macOS "$name" $look)
            step "macOS $look ${name:-main}"
            pkill -f "$app/Contents/MacOS/Wye" 2>/dev/null && sleep 1 || true
            # The folder is handed to the app as a document, which is what
            # lets the sandboxed app read it.
            open -n -F -a "$app" "$work/demo/orchard" --args \
                -ScreenshotMode YES -ScreenshotAuthor "$AUTHOR" -ScreenshotView "$view" ${file:+-ScreenshotFile} ${file:+"$file"} \
                -ScreenshotWindow $MAC_WINDOW -ScreenshotAppearance $look \
                -ApplePersistenceIgnoreState YES -NSQuitAlwaysKeepsWindows NO
            pid=""
            for _ in {1..40}; do
                pid=$(pgrep -f "$app/Contents/MacOS/Wye" | head -1) && [[ -n $pid ]] \
                    && "$work/bin/window-id" $pid >/dev/null && break
                sleep 0.25
            done
            in_front() { [[ $(lsappinfo info -only pid "$(lsappinfo front)" | tr -dc 0-9) == $pid ]]; }
            capture_mac() {
                # An inactive window draws differently (grey buttons and
                # selection): bring the app back if something took the front,
                # and throw away a capture made while it was not there.
                if ! in_front; then open -a "$app"; return 1; fi
                screencapture -x -o -l "$("$work/bin/window-id" $pid | cut -d' ' -f1)" "$1" || return 1
                in_front || { rm -f "$1"; return 1; }
            }
            settle "$target" capture_mac
            kill $pid
            cp "$target" "$out/web/"
        done
    done
fi

# --- iPhone -------------------------------------------------------------------
if (( ${platforms[(Ie)iphone]} )); then
    udid=$(xcrun simctl list devices -j | python3 -c "
import json, sys
for runtime, devices in json.load(sys.stdin)['devices'].items():
    for device in devices:
        if device['name'] == sys.argv[1] and device['isAvailable']:
            print(device['udid']); raise SystemExit" "$IPHONE_NAME")
    if [[ -z $udid ]]; then
        step "Creating the simulator $IPHONE_NAME"
        udid=$(xcrun simctl create "$IPHONE_NAME" "$IPHONE_TYPE")
    fi
    if (( build )); then
        step "Building for the iOS Simulator"
        xcodebuild -project Wye.xcodeproj -scheme Wye -configuration Debug \
            -destination "platform=iOS Simulator,id=$udid" -derivedDataPath "$derived" -quiet build
    fi

    step "Preparing $IPHONE_NAME"
    xcrun simctl boot $udid 2>/dev/null || true
    xcrun simctl bootstatus $udid -b >/dev/null
    # 9:41, full bars and a full battery, whatever this Mac's clock and network.
    xcrun simctl status_bar $udid override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
        --cellularMode active --cellularBars 4 --operatorName "" --batteryState charged --batteryLevel 100
    xcrun simctl terminate $udid $BUNDLE_ID 2>/dev/null || true
    xcrun simctl uninstall $udid $BUNDLE_ID 2>/dev/null || true
    xcrun simctl install $udid "$derived/Build/Products/Debug-iphonesimulator/Wye.app"
    # Wye lists every repository in its Documents folder.
    documents=$(xcrun simctl get_app_container $udid $BUNDLE_ID data)/Documents
    mkdir -p "$documents"
    cp -R "$work/demo/orchard" "$documents/"

    capture_iphone() { xcrun simctl io $udid screenshot --type=png "$1" >/dev/null 2>&1; }
    for look in $APPEARANCES; do
        xcrun simctl ui $udid appearance $look
        for entry in $SHOTS; do
            IFS=: read -r name view file <<< "$entry"
            target=$out/capture/$(shot_name iPhone "$name" $look)
            step "iPhone $look ${name:-main}"
            xcrun simctl terminate $udid $BUNDLE_ID 2>/dev/null || true
            xcrun simctl launch $udid $BUNDLE_ID -ScreenshotMode YES -ScreenshotAuthor "$AUTHOR" \
                -ScreenshotRepository orchard -filesLocation.offerDismissed YES \
                -ScreenshotView "$view" ${file:+-ScreenshotFile} ${file:+"$file"} >/dev/null
            settle "$target" capture_iphone
            "$work/bin/frame-device" "$target" "$IPHONE_TYPE" "$out/web/${target:t}"
        done
    done
    xcrun simctl terminate $udid $BUNDLE_ID 2>/dev/null || true
    xcrun simctl ui $udid appearance light
fi

step "Done: $out"
ls -1 "$out/web"
