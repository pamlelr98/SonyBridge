// Offline tests for SonyBridge's multi-codec A2DP engine (LDAC, aptX HD, aptX,
// AAC, SBC / SBC XQ) and AVRCP remote-control bridge.

#import <Foundation/Foundation.h>
#import "LDAC/Engine/PCMSource.h"
#import "LDAC/Engine/RateConverter.h"
#import "LDAC/Engine/MediaStreamer.h"
#include <sys/socket.h>
#include <unistd.h>
#import "LDAC/LDACPlayback.h"
#import "LDAC/VirtualOutputRoute.h"
#import "LDAC/LDACRemoteControls.h"
#import "LDAC/Engine/A2DPCodec.h"
#import "LDAC/Engine/AvrcpController.h"

static void Require(BOOL condition, const char *message) {
    if (!condition) {
        fprintf(stderr, "LDACTests failed: %s\n", message);
        exit(1);
    }
}

static void TestCodecEncoding(CodecID codecID, double sampleRate, BOOL sbcXQ) {
    A2DPCodec *codec = [A2DPCodec codecWithID:codecID];
    Require(codec != nil, "codec not registered");
    NSString *prepError = nil;
    Require([codec prepareWithError:&prepError], "codec prepare failed");

    CodecOptions *options = [CodecOptions new];
    options.deviceAddress = @"00-00-00-00-00-00";
    options.sbcXQ = sbcXQ;
    options.aacVBR = YES;
    options.sbcAdaptive = NO;
    options.aacAdaptive = NO;

    CodecConfiguration *config = [codec configurationForCapability:codec.fullCapabilityElement
                                                      sampleRate:sampleRate
                                                         options:options];
    Require(config != nil, "codec configuration failed");

    NSString *encError = nil;
    uint16_t mtu = [codec effectiveMTUForOutMTU:1008 prefer2DH5:NO];
    id<A2DPEncoder> encoder = [codec encoderForConfiguration:config outMTU:mtu options:options error:&encError];
    if (!encoder || encoder.framesPerCall == 0) {
        fprintf(stderr, "Encoder error for %s: %s\n", codecID.UTF8String, encError.UTF8String ?: "none");
        exit(1);
    }

    NSMutableData *pcm = [NSMutableData dataWithLength:encoder.framesPerCall * 6];
    NSUInteger packetCount = 0;
    for (int i = 0; i < 6; i++) {
        NSArray<NSData *> *packets = [encoder encode:pcm.bytes error:&encError];
        if (!packets) {
            fprintf(stderr, "Encode error for %s: %s\n", codecID.UTF8String, encError.UTF8String ?: "none");
            exit(1);
        }
        packetCount += packets.count;
    }
    Require(packetCount > 0, "codec encode produced no packets");
}

// Exercise the real media thread with a socket that accepts only a packet prefix.
@interface ShortWriter : L2CAPSocket
@property NSData *first;
@property BOOL receivedTail;
@end
@implementation ShortWriter
- (ssize_t)sendBytes:(const void *)bytes length:(size_t)length {
    if (!self.first) {
        self.first = [NSData dataWithBytes:bytes length:length];
        return 3;
    }
    if (!self.receivedTail) {
        Require(length + 3 == self.first.length && !memcmp(bytes, (const uint8_t *)self.first.bytes + 3, length),
                "short write repeated or skipped bytes");
        self.receivedTail = YES;
    }
    return length;
}
@end

@interface SilenceSource : NSObject <PCMSource>
@end
@implementation SilenceSource
- (size_t)read:(uint8_t *)output frames:(size_t)frames {
    memset(output, 0, frames * kPCMBytesPerSample);
    return frames;
}
@end

static void TestMediaThread(void) {
    int pair[2];
    Require(socketpair(AF_UNIX, SOCK_STREAM, 0, pair) == 0, "socketpair failed");
    ShortWriter *writer = [[ShortWriter alloc] initWithFD:pair[0] outMTU:1008];
    A2DPCodec *codec = [A2DPCodec codecWithID:CodecIDLDAC];
    CodecOptions *options = [CodecOptions new];
    CodecConfiguration *config = [codec configurationForCapability:codec.fullCapabilityElement sampleRate:48000 options:options];
    id<A2DPEncoder> encoder = [codec encoderForConfiguration:config outMTU:1008 options:options error:NULL];
    Require(encoder != nil, "LDAC encoder missing");
    MediaStreamer *stream = [[MediaStreamer alloc] initWithSocket:writer rate:48000 source:[SilenceSource new] encoder:encoder label:@"test"];
    __block int callbacks = 0;
    for (int round = 1; round <= 2; round++) {
        [stream startWithFirstPacketHandler:^{ callbacks++; }];
        NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:1];
        while (callbacks < round && limit.timeIntervalSinceNow > 0)
            [[NSRunLoop mainRunLoop] runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.01]];
        [stream pause];
        Require(callbacks == round && writer.receivedTail, "first packet callback missing after start or resume");
    }
    [writer close];
    close(pair[1]);
}

int main(void) {
    @autoreleasepool {
        Require(SHCCanAdoptVirtualOutput(86, 86, 126), "unchanged headset route");
        Require(SHCCanAdoptVirtualOutput(86, 126, 126), "macOS selected the published driver");
        Require(!SHCCanAdoptVirtualOutput(86, 42, 126), "respect another output");
        Require(!SHCCanAdoptVirtualOutput(86, 0, 0), "missing driver and output");
        Require(!SHCCanAdoptVirtualOutput(0, 126, 126), "missing original route");
        uint8_t sample[3];
        PutS24(sample, -1.0f);
        Require(sample[0] == 0 && sample[1] == 0 && sample[2] == 0x80, "negative full scale lost one bit");
        PutS24(sample, NAN);
        Require(sample[0] == 0 && sample[1] == 0 && sample[2] == 0, "NaN must be silent");

        // 44.1 / 88.2 kHz sample-rate family vs 48 / 96 kHz family nominal bitrates.
        Require([LDACPlayback nominalBitrateForQuality:SHCLDACQualityHighest atSampleRate:44100] == 909, "44.1k highest != 909");
        Require([LDACPlayback nominalBitrateForQuality:SHCLDACQualityBalanced atSampleRate:44100] == 606, "44.1k balanced != 606");
        Require([LDACPlayback nominalBitrateForQuality:SHCLDACQualityConnection atSampleRate:88200] == 303, "88.2k connection != 303");
        Require([LDACPlayback nominalBitrateForQuality:SHCLDACQualityHighest atSampleRate:48000] == 990, "48k highest != 990");
        Require([LDACPlayback nominalBitrateForQuality:SHCLDACQualityBalanced atSampleRate:96000] == 660, "96k balanced != 660");
        Require([LDACPlayback nominalBitrateForQuality:SHCLDACQualityConnection atSampleRate:0] == 330, "default 48k family connection != 330");

        // All 5 A2DP codecs register and encode PCM frames offline.
        TestCodecEncoding(CodecIDLDAC, 96000, NO);
        TestCodecEncoding(CodecIDAptXHD, 48000, NO);
        TestCodecEncoding(CodecIDAptX, 48000, NO);
        TestCodecEncoding(CodecIDAAC, 48000, NO);
        TestCodecEncoding(CodecIDSBC, 48000, YES);
        TestCodecEncoding(CodecIDSBC, 48000, NO);

        TestMediaThread();
        RateConverter *converter = [[RateConverter alloc] initWithInputRate:96000 outputRate:48000];
        float stereo[1920] = {0};
        __block size_t outputFrames = 0;
        for (int i = 0; i < 100; i++) {
            [converter convert:stereo frames:960 output:^(const float *samples, size_t frames) {
                Require(isfinite(samples[0]), "resampled PCM must be finite");
                outputFrames += frames;
            }];
        }
        Require(outputFrames > 47000 && outputFrames <= 48000, "96 to 48 kHz conversion failed");

        // Display names for codec menu.
        Require([[LDACPlayback displayNameForCodec:SHCAudioCodecAuto] isEqualToString:@"Auto (Best)"], "Auto name mismatch");
        Require([[LDACPlayback displayNameForCodec:SHCAudioCodecAptXHD] isEqualToString:@"aptX HD"], "aptX HD name mismatch");
        Require([[LDACPlayback displayNameForCodec:SHCAudioCodecSBCXQ] isEqualToString:@"SBC XQ"], "SBC XQ name mismatch");

        // LDACRemoteControls handles lifecycle and AVRCP operations without a live headset.
        LDACRemoteControls *controls = [LDACRemoteControls new];
        [controls remoteVolumeChanged:64];
        [controls handleOperation:AvrcpOperationPlay];
        [controls handleOperation:AvrcpOperationPause];
        [controls remoteVolumeChanged:-1];
        [controls stop];

        printf("macOS multi-codec A2DP & AVRCP bridge tests passed\n");
    }
    return 0;
}
