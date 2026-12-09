#!/bin/zsh
# Regenerates Wye's screenshots, light and dark, on the Mac, iPad and iPhone.
#
#   scripts/screenshots.sh [-o <folder>] [--no-build] [--install] [macos] [ipad] [iphone]
#
# Each run builds the app, makes the demo repository afresh with fixed dates
# and authors (scripts/screenshots/make-orchard.sh), and captures every shot
# below in both appearances. With --install the images go into
# docs/screenshots/ as AVIF, where README.md (Wye's web page) shows them.
# scripts/screenshots/kit.sh has the rest: the options, where files go, and
# what the Mac shots need.
set -euo pipefail
cd "${0:A:h}/.."

APP=Wye
PLATFORMS=(macos ipad iphone)
source scripts/screenshots/kit.sh
kit_start "$@"

APPEARANCES=(light dark)
AUTHOR="Ada Pine <ada@example.com>"       # the demo repository's author
BUNDLE_ID=com.twarge.app.wye
DERIVED=build/ScreenshotsDerivedData
IPAD="iPad Pro 13-inch (M5)"             # 2064x2752 in portrait, the App Store's 13-inch size
IPHONE="iPhone 17 Pro"                    # 1206x2622, the App Store's 6.3-inch size

# shot name : sidebar view : working-copy file, per platform. An empty name is
# the main shot. The names are the ones README.md shows.
MAC_SHOTS=(":history:" "WorkingCopy:workingCopy:Sources/Orchard/Season.swift")
IPAD_SHOTS=(":history:" "WorkingCopy:workingCopy:Sources/Orchard/Season.swift")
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

if (( KIT_BUILD )) && { kit_wants ipad || kit_wants iphone; }; then
    kit_step "Building for the iOS Simulator"
    xcodebuild -project Wye.xcodeproj -scheme Wye -configuration Debug \
        -destination 'generic/platform=iOS Simulator' -derivedDataPath $DERIVED -quiet build
fi

# One simulator per device, in portrait: the demo repository goes in Documents,
# where Wye lists every repository, then each shot in each appearance.
sim_shots() {  # platform device shot...
    local platform=$1 device=$2 udid documents look entry name view file
    shift 2
    kit_step "Preparing $APP Screenshots ($device)"
    udid=$(kit_sim "$device")
    kit_sim_install $udid $DERIVED/Build/Products/Debug-iphonesimulator/Wye.app
    documents=$(kit_sim_data $udid $BUNDLE_ID)/Documents
    mkdir -p "$documents"
    rm -rf "$documents/orchard"
    cp -R "$KIT_WORK/demo/orchard" "$documents/"
    for look in $APPEARANCES; do
        kit_sim_appearance $udid $look
        for entry in "$@"; do
            IFS=: read -r name view file <<< "$entry"
            kit_step "$platform $look ${name:-main}"
            kit_sim_shot $udid $BUNDLE_ID "$(kit_name $platform "$name" $look)" "$device" -- \
                "${(@f)$(shot_arguments "$view" "$file")}" \
                -ScreenshotRepository orchard -filesLocation.offerDismissed YES
        done
    done
    xcrun simctl terminate $udid $BUNDLE_ID 2>/dev/null || true
    kit_sim_appearance $udid light
    xcrun simctl shutdown $udid 2>/dev/null || true
}

if kit_wants ipad; then
    sim_shots iPad "$IPAD" $IPAD_SHOTS
fi
if kit_wants iphone; then
    sim_shots iPhone "$IPHONE" $IPHONE_SHOTS
fi

kit_finish
