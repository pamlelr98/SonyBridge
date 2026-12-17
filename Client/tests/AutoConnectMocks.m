#import "AutoConnectMocks.h"

static NSArray<NSString *> *headsets;
static void (^notifyChange)(NSString *, BOOL);
static BOOL linked;
static int attempts;
static BOOL shouldFail;
static int source;
static int starts;
static BOOL audioFailure, stale;
void failNextSourceRead(void) { stale = YES; }
void setPlaybackSource(int value) { source = value; }
int audioStarts(void) { return starts; }
void failNextAudioStart(void) { audioFailure = YES; }

@interface TestPeer : SHCPairedDevice
@property BOOL local;
@end
@implementation TestPeer
- (NSString *)name { return self.local ? @"Mac" : @"Phone"; }
- (NSString *)address { return self.local ? @"11:00" : @"22:00"; }
- (NSInteger)slot { return self.local ? 1 : 2; }
- (BOOL)isThisMac { return self.local; }
- (BOOL)playback { return source == self.slot; }
@end

void failNextControlAttempt(void) { shouldFail = YES; }

void setConnectedHeadsets(NSArray<NSString *> *addresses) { headsets = [addresses copy]; }
void emitBluetoothChange(NSString *address, BOOL connected) {
    if (notifyChange) notifyChange(address, connected);
}
void dropControlLink(void) { linked = NO; }
int controlAttempts(void) { return attempts; }

// Only implement selectors exercised by the model. Unplanned hardware calls fail the test.
#pragma clang diagnostic ignored "-Wincomplete-implementation"
#pragma clang diagnostic ignored "-Wobjc-property-implementation"
@implementation HeadphonesBridge
@synthesize deviceMac = _deviceMac;
- (BOOL)connected { return linked; }
- (NSArray<NSString *> *)connectedSonyAddresses { return headsets; }
- (void)observeBluetoothChanges:(void (^)(NSString *, BOOL))handler { notifyChange = [handler copy]; }
- (void)stopObservingBluetooth { notifyChange = nil; }
- (void)connectToAddress:(NSString *)address timeout:(NSTimeInterval)timeout completion:(void (^)(BOOL, NSString *))completion {
    NSCAssert([headsets containsObject:address], @"Unexpected headset");
    ++attempts;
    if (shouldFail) {
        shouldFail = NO;
        completion(NO, @"Channel not ready");
        return;
    }
    linked = YES;
    _deviceMac = address;
    completion(YES, nil);
}
- (void)scanAndConnectWithCompletion:(void (^)(BOOL, NSString *))completion {
    completion(NO, @"Manual connection not ready");
}
- (void)disconnect { linked = NO; }
- (void)refreshStatusWithCompletion:(void (^)(void))completion {}
- (NSString *)deviceName { return @"WF-1000XM5"; }
- (NSString *)protocolVersionString { return @"v2"; }
- (BOOL)supportsVpt { return NO; }
- (BOOL)supportsEqualizer { return NO; }
- (BOOL)supportsDsee { return NO; }
- (NSInteger)maxAmbientLevel { return 20; }
- (SHCAmbientMode)mode { return 0; }
- (NSInteger)ambientLevel { return 0; }
- (BOOL)focusOnVoice { return NO; }
- (BOOL)focusOnVoiceAvailable { return NO; }
- (void)refreshMultipointWithCompletion:(void (^)(BOOL fresh))completion { BOOL fresh = !stale; stale = NO; completion(fresh); }
- (BOOL)hasPairedDevices { return source != 0; }
- (NSArray *)pairedDevices {
    if (!source) return @[];
    TestPeer *mac = [TestPeer new];
    mac.local = YES;
    return @[mac, [TestPeer new]];
}
- (BOOL)hasPlaybackPinState { return source != 0; }
- (BOOL)playbackPinned { return NO; }
- (BOOL)hasMultipointSetting { return NO; }
- (BOOL)multipointEnabled { return NO; }
- (NSString *)multipointDiagnostics { return @""; }
@end

@implementation LDACPlayback
static __weak LDACPlayback *playing;
static BOOL returning, changedOutput;
void failStreamingSession(NSString *address) {
    returning = YES;
    emitBluetoothChange(address, NO);
    emitBluetoothChange(address, YES);
    playing.statusChanged(SHCLDACStatusOff, 0, @"Stalled");
    returning = NO;
}
void simulateOutputChange(BOOL changed) { changedOutput = changed; }
- (BOOL)returningToSystem { return returning; }
- (BOOL)outputWasChanged { return changedOutput; }
+ (BOOL)isSupported { return YES; }
- (NSString *)startForAddress:(NSString *)address codec:(SHCAudioCodec)codec automatic:(BOOL)automatic quality:(SHCLDACQuality)quality
             useVirtualDevice:(BOOL)useVirtualDevice desiredSampleRate:(double)rate {
    NSCAssert(automatic && codec == SHCAudioCodecLDAC && quality == SHCLDACQualityAdaptive, @"Smart mode must only negotiate LDAC");
    playing = self;
    starts++;
    if (audioFailure) { audioFailure = NO; return @"No LDAC"; }
    self.statusChanged(SHCLDACStatusPlaying, 48000, nil);
    return nil;
}
- (NSString *)activeCodecName { return @"LDAC"; }
- (int)activeBitsPerSample { return 24; }
- (NSArray *)supportedCodecs { return @[@(SHCAudioCodecLDAC)]; }
- (void)stopRestoringHeadsetOutput:(BOOL)restore {
    if (!restore && !changedOutput && self.releasingOutput) self.releasingOutput(1);
    self.statusChanged(SHCLDACStatusOff, 0, nil);
}
+ (BOOL)isVirtualDeviceInstalled { return NO; }
@end

@implementation SHCPairedDevice
@end
