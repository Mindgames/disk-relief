#!/bin/bash
set -euo pipefail
cd -- "$(dirname -- "$0")"

mkdir -p build/package
output="$PWD/build/package"
app="$output/Disk Relief.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp Info.plist "$app/Contents/Info.plist"
cp LaunchAgent.plist "$app/Contents/Resources/LaunchAgent.plist"

architectures=(arm64 x86_64)
if [[ "${1:-}" == "--native" ]]; then
    architectures=("$(uname -m)")
fi
binaries=()
for architecture in "${architectures[@]}"; do
    binary="$PWD/build/DiskRelief-$architecture"
    xcrun swiftc -O -target "$architecture-apple-macosx13.0" Sources/*.swift -o "$binary"
    binaries+=("$binary")
done
xcrun lipo -create "${binaries[@]}" -output "$app/Contents/MacOS/DiskRelief"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
cp 'Install Disk Relief.command' "$output/"
cp MenuLaunchAgent.plist "$output/"
chmod +x "$output/Install Disk Relief.command"
rm -f "$PWD/build/Disk Relief.zip"
ditto -c -k --sequesterRsrc --keepParent "$output" "$PWD/build/Disk Relief.zip"
printf '%s\n' "$app" "$PWD/build/Disk Relief.zip"
