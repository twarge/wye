#!/bin/zsh
# Regenerates Wye's screenshots, light and dark, on the Mac and iPhone.
#
#   scripts/screenshots.sh [-o <folder>] [--no-build] [--install] [macos] [iphone]
#
# Each run builds the app, makes the demo repository afresh with fixed dates
# and authors (scripts/screenshots/make-orchard.sh), and captures every shot
# below in both appearances. With --install the images go into
# docs/screenshots/ as AVIF, where README.md (Wye's web page) shows them.
# scripts/screenshots/kit.sh has the rest: the options, where files go, and
# what the Mac shots need.
#
# The iPad shots in docs/screenshots are still made by hand: they are in
# landscape, and nothing turns a simulator without a window in Xcode 27
# (simctl cannot, and iPadOS ignores an app's own request). When something
# can, add "ipad" here with IPAD="iPad Pro 13-inch (M5)" (2064x2752, the App
# Store's iPad size) and the same shots as the Mac; kit_frame already frames
# a landscape capture.
set -euo pipefail
cd "${0:A:h}/.."

APP=Wye
PLATFORMS=(macos iphone)
source scripts/screenshots/kit.sh
kit_start "$@"

APPEARANCES=(light dark)
AUTHOR="Ada Pine <ada@example.com>"       # the demo repository's author
BUNDLE_ID=com.twarge.app.wye
DERIVED=build/ScreenshotsDerivedData
IPHONE="iPhone 17 Pro"                    # 1206x2622, the App Store's 6.3-inch size

# shot name : sidebar view : working-copy file, per platform. An empty name is
# the main shot. The names are the ones README.md shows.
MAC_SHOTS=(":history:" "WorkingCopy:workingCopy:Sources/Orchard/Season.swift")
IPHONE_SHOTS=(":history:" "Diff:workingCopy:Sources/Orchard/Season.swift")

kit_step "Making the demo repository"
scripts/screenshots/make-orchard.sh "$KIT_WORK/demo"

# The arguments that pick a shot: see Sources/WyeUI/Support/ScreenshotMode.swift.
shot_arguments() {  # view file
    print -rl -- -ScreenshotMode YES -ScreenshotAuthor "$AUTHOR" -ScreenshotView "$1"
    [[ -n $2 ]] && print -rl -- -ScreenshotFile "$2"
    return 0
}

if kit_wants macos; then
    if (( KIT_BUILD )); then
        kit_step "Building for macOS"
        xcodebuild -project Wye.xcodeproj -scheme Wye -configuration Debug -destination platform=macOS \
            -derivedDataPath $DERIVED CODE_SIGNING_ALLOWED=NO -quiet build
    fi
    app=$(kit_mac_copy $DERIVED/Build/Products/Debug/Wye.app $BUNDLE_ID.screenshots)
    for look in $APPEARANCES; do
        for entry in $MAC_SHOTS; do
            IFS=: read -r name view file <<< "$entry"
            kit_step "macOS $look ${name:-main}"
            kit_mac_shot "$app" "$(kit_name macOS "$name" $look)" --open "$KIT_WORK/demo/orchard" -- \
                "${(@f)$(shot_arguments "$view" "$file")}" \
                -ScreenshotWindow 1240x780 -ScreenshotAppearance $look
        done
    done
fi

if kit_wants iphone; then
    if (( KIT_BUILD )); then
        kit_step "Building for the iOS Simulator"
        xcodebuild -project Wye.xcodeproj -scheme Wye -configuration Debug \
            -destination 'generic/platform=iOS Simulator' -derivedDataPath $DERIVED -quiet build
    fi
    kit_step "Preparing $APP Screenshots ($IPHONE)"
    udid=$(kit_sim "$IPHONE")
    kit_sim_install $udid $DERIVED/Build/Products/Debug-iphonesimulator/Wye.app
    # Wye lists every repository in its Documents folder.
    documents=$(kit_sim_data $udid $BUNDLE_ID)/Documents
    mkdir -p "$documents"
    cp -R "$KIT_WORK/demo/orchard" "$documents/"
    for look in $APPEARANCES; do
        kit_sim_appearance $udid $look
        for entry in $IPHONE_SHOTS; do
            IFS=: read -r name view file <<< "$entry"
            kit_step "iPhone $look ${name:-main}"
            kit_sim_shot $udid $BUNDLE_ID "$(kit_name iPhone "$name" $look)" "$IPHONE" -- \
                "${(@f)$(shot_arguments "$view" "$file")}" \
                -ScreenshotRepository orchard -filesLocation.offerDismissed YES
        done
    done
    xcrun simctl terminate $udid $BUNDLE_ID 2>/dev/null || true
    kit_sim_appearance $udid light
    xcrun simctl shutdown $udid 2>/dev/null || true
fi

kit_finish
