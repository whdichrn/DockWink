#!/bin/bash
# Verify a release build or a copy unpacked from its distribution archive.
set -euo pipefail
app="${1:-dist/DockWink.app}"
plist="$app/Contents/Info.plist"
binary="$app/Contents/MacOS/DockWink"
root="$(cd "$(dirname "$0")/.." && pwd)"
minimum="15.0"

check_plist_value() {
    local actual
    actual="$(plutil -extract "$1" raw "$plist")"
    if [[ "$actual" != "$2" ]]; then
        printf '%s expected %s, found %s\n' "$1" "$2" "$actual" >&2
        exit 1
    fi
}

plutil -lint "$plist"
check_plist_value CFBundleIdentifier io.github.whdichrn.DockCounts
check_plist_value CFBundleExecutable DockWink
check_plist_value CFBundleIconFile DockWink
check_plist_value CFBundleShortVersionString "$(cat "$root/VERSION")"
check_plist_value LSMinimumSystemVersion "$minimum"
codesign --verify --strict --all-architectures "$app"
architectures="$(lipo -archs "$binary")"
for cpu in arm64 x86_64; do
    if [[ " $architectures " != *" $cpu "* ]]; then
        printf 'Missing %s in %s\n' "$cpu" "$binary" >&2
        exit 1
    fi
    target="$(xcrun vtool -arch "$cpu" -show-build "$binary" | awk '$1 == "minos" {print $2}')"
    if [[ "$target" != "$minimum" ]]; then
        printf '%s expected macOS %s, found %s\n' "$cpu" "$minimum" "$target" >&2
        exit 1
    fi
done
for resource in DockWink.icns AppIcon.png MenuBarTemplate.pdf; do
    cmp "$root/Sources/DockCounts/Resources/$resource" "$app/Contents/Resources/$resource"
done
printf 'Verified %s (arm64 and x86_64, macOS %s+)\n' "$app" "$minimum"
