#!/bin/sh
set -eu

# Builds SonyBridgeAudio.driver and packages it as SonyBridgeAudioDriver.pkg
# for installation into /Library/Audio/Plug-Ins/HAL.
driver_dir=$(CDPATH= cd -- "$(dirname "$0")" && pwd)
out_dir=${1:-"$driver_dir/build"}
stage="$out_dir/stage"
bundle="$stage/SonyBridgeAudio.driver"
scripts="$out_dir/scripts"
pkg_path="$out_dir/SonyBridgeAudioDriver.pkg"

rm -rf "$stage" "$scripts" "$pkg_path"
mkdir -p "$bundle/Contents/MacOS" "$scripts"

xcrun clang -O2 -Wall -mmacosx-version-min=14.2 -bundle \
    -I"$driver_dir" \
    "$driver_dir/SonyBridgeAudioDevice.c" \
    -framework CoreAudio -framework CoreFoundation \
    -Wl,-exported_symbol,_SonyBridgeAudio_Create \
    -o "$bundle/Contents/MacOS/SonyBridgeAudio"

cp "$driver_dir/Info.plist" "$bundle/Contents/Info.plist"
codesign --force --sign - "$bundle"

cat > "$scripts/postinstall" <<'EOF'
#!/bin/sh
/usr/bin/killall coreaudiod 2>/dev/null || true
exit 0
EOF
chmod +x "$scripts/postinstall"

pkgbuild \
    --root "$stage" \
    --install-location /Library/Audio/Plug-Ins/HAL \
    --identifier com.semvis123.SonyBridge.audio-driver.pkg \
    --version 1.0 \
    --scripts "$scripts" \
    "$pkg_path" >/dev/null

printf '%s\n' "$pkg_path"
