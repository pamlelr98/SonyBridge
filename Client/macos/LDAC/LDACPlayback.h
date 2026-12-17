#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, SHCLDACStatus) {
    SHCLDACStatusOff,
    SHCLDACStatusPlaying,
    SHCLDACStatusIdle,
};

typedef NS_ENUM(NSInteger, SHCAudioCodec) {
    SHCAudioCodecAuto = 0,
    SHCAudioCodecLDAC NS_SWIFT_NAME(ldac),
    SHCAudioCodecAptXHD,
    SHCAudioCodecAptX,
    SHCAudioCodecAAC NS_SWIFT_NAME(aac),
    SHCAudioCodecSBCXQ NS_SWIFT_NAME(sbcXQ),
    SHCAudioCodecSBC NS_SWIFT_NAME(sbc),
};

typedef NS_ENUM(NSInteger, SHCLDACQuality) {
    SHCLDACQualityAdaptive = 0,
    SHCLDACQualityConnection = 330,
    SHCLDACQualityBalanced = 660,
    SHCLDACQualityHighest = 990,
};

// One opt-in A2DP playback session. Calls and callbacks are on the main queue.
@interface LDACPlayback : NSObject
+ (BOOL)isSupported;
+ (BOOL)isVirtualDeviceInstalled;
+ (nullable NSURL *)driverPackageURL;
+ (NSString *)displayNameForCodec:(SHCAudioCodec)codec;
+ (NSInteger)nominalBitrateForQuality:(SHCLDACQuality)quality atSampleRate:(double)rate
    NS_SWIFT_NAME(nominalBitrate(for:sampleRate:));

@property (nonatomic, copy, nullable) void (^statusChanged)(SHCLDACStatus status, double sampleRate, NSString * _Nullable error);
@property (nonatomic, readonly) BOOL returningToSystem;
@property (nonatomic, copy, nullable) void (^releasingOutput)(UInt32 output);
@property (nonatomic, readonly) BOOL outputWasChanged;
@property (nonatomic, readonly) double recentBitrate;
@property (nonatomic, readonly, copy, nullable) NSString *activeCodecName;
@property (nonatomic, readonly) int activeBitsPerSample;
@property (nonatomic, readonly, copy) NSArray<NSNumber *> *supportedCodecs;

- (nullable NSString *)startForAddress:(NSString *)address
                                 codec:(SHCAudioCodec)codec
                             automatic:(BOOL)automatic
                               quality:(SHCLDACQuality)quality
                      useVirtualDevice:(BOOL)useVirtualDevice
                     desiredSampleRate:(double)sampleRate
    NS_SWIFT_NAME(start(address:codec:automatic:quality:useVirtualDevice:desiredSampleRate:));
- (void)updateCodec:(SHCAudioCodec)codec quality:(SHCLDACQuality)quality desiredSampleRate:(double)sampleRate
    NS_SWIFT_NAME(update(codec:quality:desiredSampleRate:));
- (void)stopRestoringHeadsetOutput:(BOOL)restoreOutput NS_SWIFT_NAME(stop(restoringHeadsetOutput:));
@end

NS_ASSUME_NONNULL_END
