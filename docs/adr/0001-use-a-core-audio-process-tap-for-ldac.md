# Use a Core Audio process tap by default, with an optional HAL virtual device package for 96 kHz

SonyBridge offers an opt-in high-quality Bluetooth audio mode in its macOS app using Blue Bloom's A2DP engine (supporting LDAC, aptX HD, aptX, AAC, and SBC / SBC XQ).

By default, audio capture uses a Core Audio process tap on macOS 14.2+, which follows the active system output clock without requiring administrator privileges. To support 88.2 kHz and 96 kHz output while keeping the main app App-Sandboxed, SonyBridge also bundles an optional standalone installer (`SonyBridgeAudioDriver.pkg`) for `SonyBridgeAudio.driver` (`/Library/Audio/Plug-Ins/HAL`), opened via macOS Installer when the user opts in.

Enable the mode only on supported versions and confirm the negotiated codec before showing active streaming. On stop, failure, or a multipoint switch to another source, release the headset to macOS and leave reactivation to the user. The headset microphone becomes available to macOS again after the session releases the headset.
