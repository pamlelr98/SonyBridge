# macOS menu-bar UX, audio output routing, and virtual device format

## Context

While adding opt-in high-quality Bluetooth audio (LDAC, aptX HD, aptX, AAC, SBC / SBC XQ) and multipoint output management on macOS, several UI and driver format decisions were made beyond the baseline v1 process-tap ADR ([0001](0001-use-a-core-audio-process-tap-for-ldac.md)).

## Decisions

1. **Compact single-symbol menu-bar status item & background Dock hiding (`MenuBarController.swift`, `AppDelegate.mm`)**
   - Keep `NSStatusItem.squareLength` with a single `headphones` symbol (`headphones.circle.fill` when playback is fixed to this Mac), without drawing a second playback-device accessory symbol next to it. Multipoint playback details remain in the tooltip, popover, and main window.
   - Closing the main window hides the Dock icon (`NSApp.setActivationPolicy(.accessory)`) while keeping SonyBridge running in the menu bar; reopening via `Open SonyBridge` or app reopen restores `.regular` activation policy and the main window.
2. **Inline `Output` switcher in the menu-bar popover (`QuickControlsView.swift`, `MacAudioRouting.swift`)**
   - Expose a single-line `Output` selector row inside the quick-controls card alongside `Equalizer` and `Devices` so users can view and switch macOS CoreAudio output devices directly. Selecting a new output stops any active custom Bluetooth audio session first before switching.
3. **32-bit float virtual audio stream feeding codec-specific bit depths (`SonyBridgeAudioDevice.c`)**
   - `SonyBridgeAudio.driver` advertises a 32-bit float interleaved stereo stream (`44.1 / 48 / 88.2 / 96 kHz`) to CoreAudio so macOS mixes system audio without integer truncation; the A2DP engine encodes from that ring buffer into each codec's native format (`24-bit` for LDAC and aptX HD, `16-bit` for aptX and SBC / SBC XQ, VBR AAC-LC for AAC).
4. **Popover layout & iconography (`QuickControlsView.swift`, `Theme.swift`)**
   - Use leading SF Symbols and single-line truncation on quick-controls rows and footer buttons (`Open SonyBridge`, `Quit`), with a Blue Bloom-inspired audio card (status dot, gradient codec pill, unified format/codec/bitrate/driver menu, live bitrate readout, and edge-to-edge sparkline clipped to `ThemedCard`).
5. **Idle battery hygiene (`HeadphonesModel.swift`, `MenuBarController.swift`)**
   - Stop the 1s `ldacBitrateTimer` whenever neither the menu-bar popover nor the main window is visible (`setBitrateUIVisible(_:)`), sampling immediately on open.
   - Cache `lastIconState` in `MenuBarController.updateIcon()` so background polling or bitrate ticks do not reallocate status-bar `NSImage`s unnecessarily.
