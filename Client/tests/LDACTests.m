// Offline tests for SonyBridge's multi-codec A2DP engine (LDAC, aptX HD, aptX,
// AAC, SBC / SBC XQ) and AVRCP remote-control bridge.

#import <Foundation/Foundation.h>
#import "LDAC/LDACPlayback.h"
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

int main(void) {
    @autoreleasepool {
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
