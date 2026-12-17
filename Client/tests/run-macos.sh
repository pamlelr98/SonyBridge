#!/bin/sh
set -eu

client_dir=$(CDPATH= cd -- "$(dirname "$0")/.." && pwd)
test_binary="${TMPDIR:-/tmp}/sonybridge-xm4-protocol-tests"
conformance_binary="${TMPDIR:-/tmp}/sonybridge-protocol-conformance-tests"
metamorphic_binary="${TMPDIR:-/tmp}/sonybridge-metamorphic-protocol-tests"
mac_connector_binary="${TMPDIR:-/tmp}/sonybridge-mac-connector-buffer-tests"

clang++ -std=c++20 -pthread -I"$client_dir" \
    "$client_dir/tests/HeadphonesProtocolTests.cpp" \
    "$client_dir/BluetoothWrapper.cpp" \
    "$client_dir/ByteMagic.cpp" \
    "$client_dir/CommandSerializer.cpp" \
    "$client_dir/Headphones.cpp" \
    -o "$test_binary"

"$test_binary"

clang++ -std=c++20 -Wall -Wextra -Werror -I"$client_dir" \
    "$client_dir/tests/ProtocolConformanceTests.cpp" \
    "$client_dir/ByteMagic.cpp" \
    "$client_dir/CommandSerializer.cpp" \
    -o "$conformance_binary"

"$conformance_binary" "$client_dir/tests/conformance/fixtures/xm4_v1_frames.golden"
"$conformance_binary" "$client_dir/tests/conformance/fixtures/ult900n_v2_multipoint.golden"

clang++ -std=c++20 -Wall -Wextra -Werror -I"$client_dir" \
    "$client_dir/tests/MetamorphicProtocolTests.cpp" \
    "$client_dir/ByteMagic.cpp" \
    "$client_dir/CommandSerializer.cpp" \
    -o "$metamorphic_binary"

"$metamorphic_binary"

# Offline receive-buffer tests for the macOS connector (no Bluetooth channel is opened).
clang++ -std=c++20 -fobjc-arc -pthread -I"$client_dir" -I"$client_dir/macos" \
    "$client_dir/tests/MacConnectorBufferTests.mm" \
    "$client_dir/macos/MacOSBluetoothConnector.mm" \
    -framework IOBluetooth -framework Foundation \
    -o "$mac_connector_binary"

"$mac_connector_binary"

ldac_tests_binary="${TMPDIR:-/tmp}/sonybridge-ldac-tests"
clang -fobjc-arc -mmacosx-version-min=12 \
    -I"$client_dir/macos" -I"$client_dir/macos/AudioDriver" -I"$client_dir/macos/LDAC" \
    -I"$client_dir/macos/LDAC/libldac" -I"$client_dir/macos/LDAC/libldac/inc" -I"$client_dir/macos/LDAC/libldac/abr/inc" \
    -I"$client_dir/macos/LDAC/sbc" -I"$client_dir/macos/LDAC/sbc/encoder/include" \
    -I"$client_dir/macos/LDAC/libfreeaptx" \
    "$client_dir/tests/LDACTests.m" \
    "$client_dir/macos/LDAC/LDACPlayback.m" \
    "$client_dir/macos/LDAC/LDACRemoteControls.m" \
    "$client_dir/macos/LDAC/Engine/A2DPCodec.m" \
    "$client_dir/macos/LDAC/Engine/A2DPSource.m" \
    "$client_dir/macos/LDAC/Engine/AACEncoder.m" \
    "$client_dir/macos/LDAC/Engine/AvrcpController.m" \
    "$client_dir/macos/LDAC/Engine/BBLog.m" \
    "$client_dir/macos/LDAC/Engine/BitrateAdapter.m" \
    "$client_dir/macos/LDAC/Engine/ClassicXPC.m" \
    "$client_dir/macos/LDAC/Engine/CodecAAC.m" \
    "$client_dir/macos/LDAC/Engine/CodecAptX.m" \
    "$client_dir/macos/LDAC/Engine/CodecLDAC.m" \
    "$client_dir/macos/LDAC/Engine/CodecSBC.m" \
    "$client_dir/macos/LDAC/Engine/HandsfreeGateway.m" \
    "$client_dir/macos/LDAC/Engine/HeadsetAudioGuard.m" \
    "$client_dir/macos/LDAC/Engine/MediaStreamer.m" \
    "$client_dir/macos/LDAC/Engine/SystemAudio.m" \
    "$client_dir/macos/LDAC/Engine/RateConverter.m" \
    "$client_dir/macos/LDAC/Engine/VirtualDeviceKeepAlive.m" \
    "$client_dir/macos/LDAC/libldac/src/ldacBT.c" \
    "$client_dir/macos/LDAC/libldac/src/ldaclib.c" \
    "$client_dir/macos/LDAC/libldac/abr/src/ldacBT_abr.c" \
    "$client_dir/macos/LDAC/libldac/ldac_a2dp.c" \
    "$client_dir/macos/LDAC/libfreeaptx/freeaptx.c" \
    "$client_dir/macos/LDAC/sbc/sbc_a2dp.c" \
    "$client_dir/macos/LDAC/sbc/encoder/srce/"*.c \
    -framework Foundation -framework IOBluetooth -framework CoreAudio -framework CoreWLAN -framework AudioToolbox \
    -o "$ldac_tests_binary"

"$ldac_tests_binary"

auto_dir=$(mktemp -d "${TMPDIR:-/tmp}/sonybridge-auto.XXXXXX")
trap 'rm -rf "$auto_dir"' EXIT
clang -fobjc-arc -c "$client_dir/tests/AutoConnectMocks.m" -o "$auto_dir/mocks.o"
swiftc -import-objc-header "$client_dir/tests/AutoConnectMocks.h" \
    "$client_dir/macos/HeadphonesModel.swift" "$client_dir/tests/AutoConnectTests.swift" \
    "$auto_dir/mocks.o" -o "$auto_dir/auto-connect"
"$auto_dir/auto-connect"
for scenario in manual late missed smart; do
    "$auto_dir/auto-connect" "$scenario"
done
