# High-quality Bluetooth audio engine and licenses

The code in `Engine/` and `../AudioDriver/` comes from [Blue Bloom v1.1.2](https://github.com/jonathanlu98/bluebloom/tree/v1.1.2), under the MIT terms in `LICENSE-BlueBloom`. SonyBridge uses its A2DP engine with LDAC, aptX HD, aptX, AAC, and SBC / SBC XQ, via Core Audio process taps (macOS 14.2+) or the optional `SonyBridgeAudio.driver` virtual output device (for 88.2 / 96 kHz).

The v1.1.2 port includes media writes, PCM conversion, sample rate conversion and virtual driver fixes. SonyBridge retains its own driver identifiers, first-packet status reporting and automatic session policy. No Blue Bloom system helper is installed.

Third-party codec components included here:
- `libldac/`: Sony's LDAC encoder and adaptive bitrate implementation under Apache License 2.0 (`LICENSE`, `NOTICE`, `VERSION`). `ldac_a2dp.c` and `ldac_a2dp.h` use the Blue Bloom MIT license.
- `sbc/`: AOSP / Broadcom SBC encoder under Apache License 2.0 (`NOTICE`, `VERSION`). `sbc_a2dp.c` and `sbc_a2dp.h` use the Blue Bloom MIT license.
- `libfreeaptx/`: aptX and aptX HD encoder under GNU LGPL 2.1 or later (`COPYING`, `VERSION`). Complete source code is included in `libfreeaptx/` so users can modify and rebuild.
