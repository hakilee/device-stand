#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ $# -gt 1 || ( $# -eq 1 && $1 != --guides && $1 != --guides-only ) ]]; then
    echo "Usage: scripts/install.sh [--guides | --guides-only]" >&2
    exit 64
fi

if [[ ${1:-} == --guides-only ]]; then
    exec xcrun swift scripts/SyncGuides.swift
fi

swift build -c release -Xswiftc -Xclang-linker -Xswiftc "-isysroot$(xcrun --sdk macosx --show-sdk-path)"
bin="$(swift build -c release --show-bin-path)"
app="$PWD/.build/DeviceStand.app"
target="$HOME/Applications/DeviceStand.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$HOME/Applications" "$HOME/.local/bin"
xcrun actool "$PWD/Design/Icons/${DEVICESTAND_ICON:-02-relay}/DeviceStand.icon" \
    --compile "$app/Contents/Resources" --platform macosx --target-device mac \
    --app-icon DeviceStand --minimum-deployment-target 14.0 \
    --output-partial-info-plist "$PWD/.build/icon-info.plist" \
    --output-format human-readable-text --warnings --errors --notices
test -s "$app/Contents/Resources/Assets.car"
test -s "$app/Contents/Resources/DeviceStand.icns"
install -m 644 Design/Icons/02-relay/DeviceStand.icon/Assets/{Paper,Ink}.svg "$app/Contents/Resources/"
install -m 644 Resources/Info.plist "$app/Contents/Info.plist"
resources=DeviceStand_DeviceStandCore.bundle
ditto "$bin/$resources" "$app/Contents/Resources/$resources"
install -m 755 "$bin/DeviceStandApp" "$app/Contents/MacOS/DeviceStand"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
ditto "$app" "$target"
touch "$target"
codesign --verify --strict "$target"
ditto "$bin/$resources" "$HOME/.local/bin/$resources"
install -m 755 "$bin/devicestand" "$HOME/.local/bin/devicestand"
printf 'Installed %s\nInstalled %s\n' "$target" "$HOME/.local/bin/devicestand"

if [[ ${1:-} == --guides ]]; then
    xcrun swift scripts/SyncGuides.swift
fi
