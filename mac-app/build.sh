#!/bin/zsh
# Builds BackLight.app into ./build. Pass "install" to also copy it to /Applications and launch it.
set -euo pipefail
cd "$(dirname "$0")"

APP=build/BackLight.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" build/tmp

# Some Command Line Tools installs ship a stale usr/include/swift/module.modulemap next to
# bridging.modulemap, and both define SwiftBridging, which breaks every Foundation import.
# Shadow the stale one with an empty file through a VFS overlay (no system changes).
SWIFT_INC="$(dirname "$(dirname "$(xcrun -f swiftc)")")/include/swift"
EXTRA=()
if [[ -f "$SWIFT_INC/module.modulemap" && -f "$SWIFT_INC/bridging.modulemap" ]]; then
    : > build/tmp/empty.modulemap
    cat > build/tmp/overlay.yaml <<YAML
{ "version": 0, "case-sensitive": "false", "roots": [
  { "type": "file", "name": "$SWIFT_INC/module.modulemap",
    "external-contents": "$PWD/build/tmp/empty.modulemap" } ] }
YAML
    EXTRA=(-vfsoverlay build/tmp/overlay.yaml -Xcc -ivfsoverlay -Xcc build/tmp/overlay.yaml)
fi

swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
    -parse-as-library "${EXTRA[@]}" \
    -o "$APP/Contents/MacOS/BackLight" \
    Sources/BackLight/*.swift

cp Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP"
echo "Built $APP"

if [[ "${1:-}" == "install" ]]; then
    pkill -x BackLight 2>/dev/null || true
    rm -rf /Applications/BackLight.app
    cp -R "$APP" /Applications/
    open /Applications/BackLight.app
    echo "Installed to /Applications/BackLight.app"
fi
