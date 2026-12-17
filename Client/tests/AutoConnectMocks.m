#import "AutoConnectMocks.h"

static NSArray<NSString *> *headsets;
static void (^notifyChange)(NSString *, BOOL);
static BOOL linked;
static int attempts;
static BOOL shouldFail;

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
- (BOOL)hasPairedDevices { return NO; }
- (NSArray *)pairedDevices { return @[]; }
- (BOOL)hasPlaybackPinState { return NO; }
- (BOOL)playbackPinned { return NO; }
- (BOOL)hasMultipointSetting { return NO; }
- (BOOL)multipointEnabled { return NO; }
- (NSString *)multipointDiagnostics { return @""; }
@end

@implementation LDACPlayback
+ (BOOL)isVirtualDeviceInstalled { return NO; }
@end

@implementation SHCPairedDevice
@end
