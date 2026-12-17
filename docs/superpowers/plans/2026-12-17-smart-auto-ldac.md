# Smart Auto LDAC

Design decisions and sources are in [the LDAC research notes](../../AUTO_LDAC_RESEARCH.md).

1. Pin Blue Bloom v1.1.2. Exercise PCM conversion and sample rate conversion in Client/tests/LDACTests.m. Merge the engine and HAL fixes, retaining SonyBridge identifiers, process tap support, and first-packet reporting. Build the optional driver and test the engine offline.
2. In LDACPlayback, defer virtual output selection until audio is ready. Respect output changes and return unsupported codecs to the system. Test the Swift policy with simulated headsets before integrating it with HeadphonesModel.
3. Expose a per-headset opt-in in LDACControl. Gate attempts on fresh source and routing information. Suppress repeats after failure, manual stop, external routing, or takeover. Allow a confirmed return from another source.
4. Run sh Client/tests/run-macos.sh, validate the Xcode project and build the application. Verify the installed app separately from the optional driver. Do not infer hardware switching behavior from simulated events.
