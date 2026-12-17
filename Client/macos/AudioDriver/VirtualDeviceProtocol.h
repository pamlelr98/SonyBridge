// Contract between the virtual audio driver and SonyBridge.
// SonyBridge fetches PCM from the custom property below instead of opening an input
// stream (opening an input would trigger macOS's microphone indicator).

#ifndef SONYBRIDGE_VIRTUAL_DEVICE_PROTOCOL_H
#define SONYBRIDGE_VIRTUAL_DEVICE_PROTOCOL_H

#include <CoreAudio/AudioServerPlugIn.h>

#define kBBDeviceUID "com.semvis123.SonyBridge.audio"

// Fetch sound from the ring buffer.
// Qualifier: CFNumber (SInt64), requested sample time; -1 or out-of-range starts at current write position.
// Returns: CFData = BBAudioChunkHeader + frames * channels float32 interleaved samples.
enum { kBBPropertyAudioData = 'sbda' };

// Hardware volume mode (CFNumber 0/1, read-write). When 1, the virtual device's
// volume control is forwarded to the headphones via AVRCP absolute volume without
// software attenuation; when 0, software attenuation is applied.
enum { kBBPropertyHardwareVolume = 'sbhv' };
// Driver v2 also accepts hardware mode and volume on the plugin during exclusive playback.
enum { kBBPropertyVolumeScalar = 'sbvs' };

// Client presence on the plug-in object (kAudioHardwarePropertyTranslateBundleIDToPlugIn
// with kBBPlugInBundleID). The driver publishes the virtual output device only while
// SonyBridge beats (non-zero every kBBClientAliveInterval) and withdraws it on 0 or timeout.
enum { kBBPropertyClientAlive = 'sbca' };
#define kBBPlugInBundleID "com.semvis123.SonyBridge.audio-driver"
#define kBBClientAliveInterval 2.0
#define kBBClientAliveTimeout 20.0

// Maximum frames returned per poll (about 170 ms at 96 kHz).
#define kBBMaxChunkFrames 16384

typedef struct {
    UInt64 generation;
    UInt64 startSample;
    UInt32 frames;
    UInt32 channels;
    Float64 sampleRate;
} BBAudioChunkHeader;

#endif
