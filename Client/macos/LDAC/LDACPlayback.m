#import "LDACPlayback.h"
#import "VirtualOutputRoute.h"
#import "LDACRemoteControls.h"
#import "Engine/A2DPSource.h"
#import "Engine/A2DPProtocol.h"
#import "Engine/VirtualDeviceKeepAlive.h"
#include "AudioDriver/VirtualDeviceProtocol.h"
#include "sbc/sbc_a2dp.h"
#import <CoreAudio/CoreAudio.h>

static CodecPreset *LDACPreset(SHCLDACQuality quality) {
    A2DPCodec *codec = [A2DPCodec codecWithID:CodecIDLDAC];
    for (CodecPreset *preset in codec.presets) {
        if (quality == SHCLDACQualityAdaptive ? preset.isAdaptive : !preset.isAdaptive && preset.kbps == quality) {
            return preset;
        }
    }
    return [codec presetWithID:codec.defaultPresetID];
}

static CodecID CodecIDForChoice(SHCAudioCodec codec) {
    switch (codec) {
        case SHCAudioCodecAuto: return nil;
        case SHCAudioCodecLDAC: return CodecIDLDAC;
        case SHCAudioCodecAptXHD: return CodecIDAptXHD;
        case SHCAudioCodecAptX: return CodecIDAptX;
        case SHCAudioCodecAAC: return CodecIDAAC;
        case SHCAudioCodecSBCXQ:
        case SHCAudioCodecSBC: return CodecIDSBC;
    }
    return nil;
}

static AudioObjectID FindAudioDeviceByUID(NSString *uid) {
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyTranslateUIDToDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain,
    };
    CFStringRef cfUID = (__bridge CFStringRef)uid;
    AudioObjectID device = kAudioObjectUnknown;
    UInt32 size = sizeof(device);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, sizeof(cfUID), &cfUID, &size, &device) != noErr) {
        return kAudioObjectUnknown;
    }
    return device;
}

static AudioObjectID CurrentDefaultOutput(void) {
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain,
    };
    AudioObjectID device = kAudioObjectUnknown;
    UInt32 size = sizeof(device);
    if (AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, &size, &device) != noErr) {
        return kAudioObjectUnknown;
    }
    return device;
}

static NSString *DeviceUID(AudioObjectID device) {
    if (device == kAudioObjectUnknown) return nil;
    AudioObjectPropertyAddress address = {
        kAudioDevicePropertyDeviceUID,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain,
    };
    CFStringRef uid = NULL;
    UInt32 size = sizeof(uid);
    if (AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &uid) != noErr || !uid) return nil;
    return (__bridge_transfer NSString *)uid;
}

static BOOL SetDefaultOutput(AudioObjectID device) {
    if (device == kAudioObjectUnknown) return NO;
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain,
    };
    return AudioObjectSetPropertyData(kAudioObjectSystemObject, &address, 0, NULL, sizeof(device), &device) == noErr;
}

@implementation LDACPlayback {
    A2DPSource *_session;
    LDACRemoteControls *_remoteControls;
    SHCAudioCodec _selectedCodec;
    BOOL _usingVirtualDevice;
    NSString *_previousOutputUID;
    AudioObjectID _sessionOutput;
    NSArray<NSNumber *> *_supportedCodecs;
}

+ (BOOL)isSupported {
    if (@available(macOS 14.2, *)) return YES;
    return [self isVirtualDeviceInstalled];
}

+ (BOOL)isVirtualDeviceInstalled {
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyTranslateBundleIDToPlugIn,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain,
    };
    CFStringRef bundleID = CFSTR(kBBPlugInBundleID);
    AudioObjectID plugIn = kAudioObjectUnknown;
    UInt32 size = sizeof(plugIn);
    OSStatus status = AudioObjectGetPropertyData(kAudioObjectSystemObject, &address, sizeof(bundleID), &bundleID, &size, &plugIn);
    if (status == noErr && plugIn != kAudioObjectUnknown) return YES;
    return [NSFileManager.defaultManager fileExistsAtPath:@"/Library/Audio/Plug-Ins/HAL/SonyBridgeAudio.driver"];
}

+ (NSURL *)driverPackageURL {
    return [NSBundle.mainBundle URLForResource:@"SonyBridgeAudioDriver" withExtension:@"pkg"];
}

+ (NSString *)displayNameForCodec:(SHCAudioCodec)codec {
    switch (codec) {
        case SHCAudioCodecAuto: return @"Auto (Best)";
        case SHCAudioCodecLDAC: return @"LDAC";
        case SHCAudioCodecAptXHD: return @"aptX HD";
        case SHCAudioCodecAptX: return @"aptX";
        case SHCAudioCodecAAC: return @"AAC";
        case SHCAudioCodecSBCXQ: return @"SBC XQ";
        case SHCAudioCodecSBC: return @"SBC";
    }
    return @"Auto";
}

+ (NSInteger)nominalBitrateForQuality:(SHCLDACQuality)quality atSampleRate:(double)rate {
    return (NSInteger)[LDACPreset(quality) kbpsAtSampleRate:rate];
}

- (instancetype)init {
    if ((self = [super init])) {
        _supportedCodecs = @[];
    }
    return self;
}

- (double)recentBitrate {
    return _session.recentKbps;
}

- (NSString *)activeCodecName {
    CodecConfiguration *config = _session.configuration;
    if (!config) return nil;
    if ([config.codec isEqualToString:CodecIDSBC] && [config.parameters[@"mode"] intValue] == kSbcChannelDual) {
        return @"SBC XQ";
    }
    return [A2DPCodec codecWithID:config.codec].displayName ?: config.codec;
}

- (int)activeBitsPerSample {
    return _session.configuration ? _session.configuration.bitsPerSample : 0;
}

- (NSArray<NSNumber *> *)supportedCodecs {
    return _supportedCodecs;
}

- (CodecOptions *)buildOptionsForCodec:(SHCAudioCodec)codec quality:(SHCLDACQuality)quality {
    CodecOptions *options = [CodecOptions new];
    CodecID preferred = CodecIDForChoice(codec);
    options.preferredCodec = preferred;
    if (codec == SHCAudioCodecAuto) {
        options.priority = @[CodecIDLDAC, CodecIDAptXHD, CodecIDAptX, CodecIDAAC, CodecIDSBC];
    } else if (preferred) {
        options.priority = @[preferred];
    }
    options.presets = @{CodecIDLDAC: @(LDACPreset(quality).identifier)};
    options.sbcXQ = (codec == SHCAudioCodecAuto || codec == SHCAudioCodecSBCXQ);
    options.sbcAdaptive = YES;
    options.aacBitrate = 0;
    options.aacVBR = YES;
    options.aacAdaptive = YES;
    return options;
}

- (BOOL)returningToSystem { return _session.returningToSystem; }

- (BOOL)outputWasChanged {
    return _sessionOutput != kAudioObjectUnknown && CurrentDefaultOutput() != _sessionOutput;
}

- (NSString *)startForAddress:(NSString *)address
                        codec:(SHCAudioCodec)codec
                    automatic:(BOOL)automatic
                      quality:(SHCLDACQuality)quality
             useVirtualDevice:(BOOL)useVirtualDevice
            desiredSampleRate:(double)sampleRate {
    if (!useVirtualDevice) {
        if (@available(macOS 14.2, *)) {
            // Supported via Core Audio process tap.
        } else {
            return @"System audio capture requires macOS 14.2 or later (or the SonyBridge audio driver).";
        }
    }
    if (_session) return @"An audio playback session is already open.";

    NSString *bluetoothAddress = [address stringByReplacingOccurrencesOfString:@":" withString:@"-"];
    IOBluetoothDevice *device = [IOBluetoothDevice deviceWithAddressString:bluetoothAddress];
    if (!device.isPaired) return @"Pair the headphones with this Mac before enabling custom audio.";

    __block AudioObjectID initialOutput = CurrentDefaultOutput();
    if (useVirtualDevice) {
        if (![LDACPlayback isVirtualDeviceInstalled]) {
            return @"Install the SonyBridge 96 kHz audio driver first, or turn off 96 kHz mode.";
        }
        NSString *originalUID = DeviceUID(initialOutput);
        if (!originalUID) return @"Cannot identify the original sound output.";
        [VirtualDeviceKeepAlive start];
        if (![VirtualDeviceKeepAlive waitForDevice:3.0]) {
            [VirtualDeviceKeepAlive stop];
            return @"SonyBridge virtual audio device did not appear. Restart coreaudiod or reinstall the driver.";
        }
        AudioObjectID current = CurrentDefaultOutput();
        if (!SHCCanAdoptVirtualOutput(initialOutput, current, FindAudioDeviceByUID(@kBBDeviceUID))) {
            [VirtualDeviceKeepAlive stop];
            return @"Sound output changed while waiting for the driver.";
        }
        _previousOutputUID = originalUID;
        initialOutput = current;
    }

    _selectedCodec = codec;
    _usingVirtualDevice = useVirtualDevice;
    _supportedCodecs = @[];

    A2DPSource *session = [[A2DPSource alloc] initWithDevice:device];
    session.singleAttempt = automatic;
    session.useVirtualDevice = useVirtualDevice;
    session.desiredSampleRate = useVirtualDevice ? sampleRate : 0;
    session.options = [self buildOptionsForCodec:codec quality:quality];

    __weak typeof(self) weakSelf = self;
    // The headset guard may move the default away from HFP during start.
    // Respect later output changes made by the user while A2DP negotiates.
    __block int pendingVolume = -1;
    session.prepareOutput = ^BOOL{
        typeof(self) self = weakSelf;
        if (!self || !self->_session) return NO;
        AudioObjectID current = CurrentDefaultOutput();
        if (current == kAudioObjectUnknown || current != initialOutput) return NO;
        if (useVirtualDevice) {
            AudioObjectID device = FindAudioDeviceByUID(@kBBDeviceUID);
            if (device == kAudioObjectUnknown || (device != current && !SetDefaultOutput(device))) return NO;
            current = device;
        }
        initialOutput = current;
        self->_sessionOutput = current;
        if (pendingVolume >= 0) {
            [self->_remoteControls remoteVolumeChanged:pendingVolume];
            pendingVolume = -1;
        }
        return YES;
    };
    session.capabilitiesHandler = ^BOOL(NSArray<RemoteCodec *> *codecs) {
        typeof(self) self = weakSelf;
        NSMutableArray<NSNumber *> *discovered = [NSMutableArray array];
        BOOL hasLDAC = NO, hasAptXHD = NO, hasAptX = NO, hasAAC = NO, hasSBC = NO;
        for (RemoteCodec *remote in codecs) {
            if ([remote.codec isEqualToString:CodecIDLDAC]) hasLDAC = YES;
            else if ([remote.codec isEqualToString:CodecIDAptXHD]) hasAptXHD = YES;
            else if ([remote.codec isEqualToString:CodecIDAptX]) hasAptX = YES;
            else if ([remote.codec isEqualToString:CodecIDAAC]) hasAAC = YES;
            else if ([remote.codec isEqualToString:CodecIDSBC]) hasSBC = YES;
        }
        if (hasLDAC) [discovered addObject:@(SHCAudioCodecLDAC)];
        if (hasAptXHD) [discovered addObject:@(SHCAudioCodecAptXHD)];
        if (hasAptX) [discovered addObject:@(SHCAudioCodecAptX)];
        if (hasAAC) [discovered addObject:@(SHCAudioCodecAAC)];
        if (hasSBC) {
            [discovered addObject:@(SHCAudioCodecSBCXQ)];
            [discovered addObject:@(SHCAudioCodecSBC)];
        }
        if (self) self->_supportedCodecs = discovered;

        CodecID required = CodecIDForChoice(self ? self->_selectedCodec : codec);
        if (!required) return discovered.count > 0;
        for (RemoteCodec *remote in codecs) {
            if ([remote.codec isEqualToString:required]) return YES;
        }
        return NO;
    };

    LDACRemoteControls *remoteControls = [LDACRemoteControls new];
    remoteControls.sendVolumeHandler = ^BOOL(int volume) {
        typeof(self) self = weakSelf;
        return self ? [self->_session setRemoteVolume:volume] : NO;
    };
    session.remoteVolumeHandler = ^(int volume) {
        typeof(self) self = weakSelf;
        if (!self) return;
        if (self->_sessionOutput == kAudioObjectUnknown) pendingVolume = volume;
        else if (!self.outputWasChanged) [self->_remoteControls remoteVolumeChanged:volume];
    };
    session.remoteOperationHandler = ^(uint8_t operation) {
        typeof(self) self = weakSelf;
        [self->_remoteControls handleOperation:operation];
    };
    session.statusHandler = ^(LinkStatus status, double rate, int battery) {
        typeof(self) self = weakSelf;
        if (!self || !self.statusChanged) return;
        if (status == LinkStatusStreaming && self->_session.configuration) {
            self.statusChanged(SHCLDACStatusPlaying, rate, nil);
        } else if (status == LinkStatusIdle) {
            self.statusChanged(SHCLDACStatusIdle, rate, nil);
        }
    };
    session.terminationHandler = ^(int exitCode) {
        typeof(self) self = weakSelf;
        if (!self) return;
        NSString *error = exitCode == 0 ? nil : self->_session.endReason ?: @"The audio session ended.";
        BOOL restore = self->_session.restoreHeadsetAudio;
        BOOL usedVirtual = self->_usingVirtualDevice;
        NSString *previousUID = self->_previousOutputUID;
        [self->_remoteControls stop];
        self->_remoteControls = nil;
        if (self->_sessionOutput != kAudioObjectUnknown && !self.outputWasChanged && self.releasingOutput)
            self.releasingOutput(self->_sessionOutput);
        self->_session = nil;
        self->_sessionOutput = kAudioObjectUnknown;
        self->_usingVirtualDevice = NO;
        self->_previousOutputUID = nil;
        if (usedVirtual) {
            [self cleanupVirtualOutputRestoringPrevious:restore ? previousUID : nil];
        }
        if (self.statusChanged) self.statusChanged(SHCLDACStatusOff, 0, error);
    };
    _remoteControls = remoteControls;
    _session = session;
    [session start];
    if (!useVirtualDevice) initialOutput = CurrentDefaultOutput();
    return nil;
}

- (void)cleanupVirtualOutputRestoringPrevious:(nullable NSString *)previousUID {
    AudioObjectID virtualDevice = FindAudioDeviceByUID(@kBBDeviceUID);
    if (virtualDevice != kAudioObjectUnknown && CurrentDefaultOutput() == virtualDevice && previousUID) {
        AudioObjectID previous = FindAudioDeviceByUID(previousUID);
        if (previous != kAudioObjectUnknown) SetDefaultOutput(previous);
    }
    [VirtualDeviceKeepAlive stop];
}

- (void)updateCodec:(SHCAudioCodec)codec quality:(SHCLDACQuality)quality desiredSampleRate:(double)sampleRate {
    _selectedCodec = codec;
    if (!_session) return;
    [_session updateOptions:[self buildOptionsForCodec:codec quality:quality]];
    if (_usingVirtualDevice) {
        _session.desiredSampleRate = sampleRate;
    }
}

- (void)stopRestoringHeadsetOutput:(BOOL)restoreOutput {
    [_remoteControls stop];
    if (_usingVirtualDevice && _sessionOutput != kAudioObjectUnknown) {
        A2DPSource *session = _session;
        [VirtualDeviceKeepAlive pausePlaybackThen:^{
            if (self->_session != session) return;
            if (!restoreOutput) self->_session.restoreHeadsetAudio = NO;
            [self->_session stopWithReason:@"Audio streaming turned off" exitCode:0];
        }];
        return;
    }
    if (!restoreOutput) _session.restoreHeadsetAudio = NO;
    [_session stopWithReason:@"Audio streaming turned off" exitCode:0];
}

@end
