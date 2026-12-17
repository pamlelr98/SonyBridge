# Use a Core Audio process tap by default, with an optional HAL virtual device package for 96 kHz

SonyBridge offers an opt-in high-quality Bluetooth audio mode in its macOS app using Blue Bloom's A2DP engine (supporting LDAC, aptX HD, aptX, AAC, and SBC / SBC XQ).

By default, audio capture uses a Core Audio process tap on macOS 14.2+, which follows the active system output clock without requiring administrator privileges. To support 88.2 kHz and 96 kHz output while keeping the main app App-Sandboxed, SonyBridge also bundles an optional standalone installer (`SonyBridgeAudioDriver.pkg`) for `SonyBridgeAudio.driver` (`/Library/Audio/Plug-Ins/HAL`), opened via macOS Installer when the user opts in.

Enable the mode only on supported versions and confirm the negotiated codec before showing active streaming. On stop, failure, or a multipoint switch to another source, release the headset to macOS. Manual sessions require manual reactivation. The headset microphone becomes available to macOS again after the session releases the headset.

Smart Auto LDAC is a separate per-headset opt-in. It may start adaptive LDAC after a fresh report confirms this Mac owns playback and the headset is the selected Classic stereo output. A confirmed handoff can resume when playback returns, provided the user has kept the fallback output. A manual stop, routing override or failed takeover suppresses further attempts until the next physical connection or explicit retry.

Reserve the virtual output once its capture source is ready, before the headset guard can move music to speakers. For a process tap, start muted capture on a stable clock before moving the default output. Check the route again when A2DP accepts START. Report streaming only after the first packet.
