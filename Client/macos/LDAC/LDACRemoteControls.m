#import "LDACRemoteControls.h"
#import "Engine/VirtualDeviceKeepAlive.h"
#import "Engine/AvrcpController.h"
#import "Engine/BBLog.h"
#include "AudioDriver/VirtualDeviceProtocol.h"
#import <AudioToolbox/AudioServices.h>
#import <CoreAudio/CoreAudio.h>
#include <dlfcn.h>
#include <math.h>

typedef BOOL (*MRSendCommandFn)(uint32_t command, CFDictionaryRef _Nullable options);

static MRSendCommandFn LoadMediaRemoteSendCommand(void) {
    static MRSendCommandFn sendCommand;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        void *handle = dlopen("/System/Library/PrivateFrameworks/MediaRemote.framework/MediaRemote", RTLD_LAZY);
        if (handle) sendCommand = (MRSendCommandFn)dlsym(handle, "MRMediaRemoteSendCommand");
    });
    return sendCommand;
}

static int ScalarToVolume(Float32 scalar) {
    return (int)lroundf(fmaxf(0.0f, fminf(1.0f, scalar)) * 127.0f);
}

static AudioObjectID CurrentDefaultOutputDevice(void) {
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

static BOOL IsBluetoothDevice(AudioObjectID device) {
    AudioObjectPropertyAddress address = {
        kAudioDevicePropertyTransportType,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain,
    };
    UInt32 transport = 0;
    UInt32 size = sizeof(transport);
    if (AudioObjectGetPropertyData(device, &address, 0, NULL, &size, &transport) != noErr) return NO;
    return transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE;
}

static BOOL HasSettableOutputProperty(AudioObjectID device, AudioObjectPropertySelector selector) {
    AudioObjectPropertyAddress address = {
        selector,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain,
    };
    if (!AudioObjectHasProperty(device, &address)) return NO;
    Boolean settable = NO;
    return AudioObjectIsPropertySettable(device, &address, &settable) == noErr && settable;
}

@implementation LDACRemoteControls {
    AudioObjectPropertyListenerBlock _defaultOutputListener;
    AudioObjectPropertyListenerBlock _volumeListener;
    AudioObjectPropertyListenerBlock _muteListener;
    AudioObjectID _device;
    BOOL _watchingDefaultOutput;
    BOOL _isVirtualDevice;
    BOOL _hasVolumeControl;
    BOOL _hasMuteControl;
    BOOL _hasSavedVolume;
    Float32 _savedVolume;
    BOOL _hasSavedMute;
    UInt32 _savedMute;
    BOOL _synced;
    int _lastVolume;
}

- (instancetype)init {
    if ((self = [super init])) {
        _device = kAudioObjectUnknown;
        _lastVolume = -1;
    }
    return self;
}

- (void)handleOperation:(uint8_t)operation {
    uint32_t command = 0;
    switch (operation) {
        case AvrcpOperationPlay: command = 0; break;      // kMRPlay
        case AvrcpOperationPause: command = 1; break;     // kMRPause
        case AvrcpOperationStop: command = 3; break;      // kMRStop
        case AvrcpOperationForward: command = 4; break;   // kMRNextTrack
        case AvrcpOperationBackward: command = 5; break;  // kMRPreviousTrack
        case AvrcpOperationVolumeUp: [self stepVolume:1]; return;
        case AvrcpOperationVolumeDown: [self stepVolume:-1]; return;
        default:
            BBLog(@"AVRCP: unhandled headset button 0x%02X", operation);
            return;
    }
    MRSendCommandFn send = LoadMediaRemoteSendCommand();
    BOOL ok = send ? send(command, NULL) : NO;
    BBLog(@"AVRCP: headset button 0x%02X -> media command %u (%@)", operation, command, ok ? @"sent" : @"failed");
}

- (void)remoteVolumeChanged:(int)volume {
    if (volume < 0) {
        _synced = NO;
        _lastVolume = -1;
        [self stopWatchingDefaultOutput];
        [self detachRestoringState:YES];
        return;
    }

    [self startWatchingDefaultOutput];
    if (!_synced) {
        _synced = YES;
        _lastVolume = volume;
        if ([self attachIfFallbackReady]) {
            [self applyRemoteVolumeToLocal:volume];
        }
        return;
    }

    if (volume == _lastVolume) return;
    _lastVolume = volume;
    if ([self attachIfFallbackReady]) {
        [self applyRemoteVolumeToLocal:volume];
    }
}

- (void)stop {
    _synced = NO;
    _lastVolume = -1;
    [self stopWatchingDefaultOutput];
    [self detachRestoringState:YES];
}

- (void)startWatchingDefaultOutput {
    if (_watchingDefaultOutput) return;
    __weak typeof(self) weakSelf = self;
    _defaultOutputListener = ^(UInt32 count, const AudioObjectPropertyAddress *addresses) {
        [weakSelf defaultOutputChanged];
    };
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain,
    };
    if (AudioObjectAddPropertyListenerBlock(kAudioObjectSystemObject, &address, dispatch_get_main_queue(), _defaultOutputListener) == noErr) {
        _watchingDefaultOutput = YES;
    } else {
        _defaultOutputListener = nil;
    }
}

- (void)stopWatchingDefaultOutput {
    if (!_watchingDefaultOutput || !_defaultOutputListener) return;
    AudioObjectPropertyAddress address = {
        kAudioHardwarePropertyDefaultOutputDevice,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain,
    };
    AudioObjectRemovePropertyListenerBlock(kAudioObjectSystemObject, &address, dispatch_get_main_queue(), _defaultOutputListener);
    _defaultOutputListener = nil;
    _watchingDefaultOutput = NO;
}

- (void)defaultOutputChanged {
    if (!_synced) return;
    AudioObjectID current = CurrentDefaultOutputDevice();
    if (current == _device) return;
    [self detachRestoringState:YES];
    if ([self attachIfFallbackReady] && _lastVolume >= 0) {
        [self applyRemoteVolumeToLocal:_lastVolume];
    }
}

- (BOOL)attachIfFallbackReady {
    AudioObjectID device = CurrentDefaultOutputDevice();
    if (device == kAudioObjectUnknown || IsBluetoothDevice(device)) return NO;
    if (device == _device && _hasVolumeControl) return YES;

    [self detachRestoringState:YES];
    if (![self isVirtualAudioDevice:device] && !HasSettableOutputProperty(device, kAudioHardwareServiceDeviceProperty_VirtualMainVolume)) return NO;

    _device = device;
    _isVirtualDevice = [self isVirtualAudioDevice:device];
    _hasVolumeControl = YES;
    _hasMuteControl = HasSettableOutputProperty(device, kAudioDevicePropertyMute);

    if (!_isVirtualDevice) {
        Float32 scalar = 0;
        if ([self readScalar:&scalar]) {
            _savedVolume = scalar;
            _hasSavedVolume = YES;
        }
        if (_hasMuteControl) {
            UInt32 muted = 0;
            if ([self readMute:&muted]) {
                _savedMute = muted;
                _hasSavedMute = YES;
            }
        }
    } else {
        [self setVirtualDeviceHardwareVolume:YES];
    }

    __weak typeof(self) weakSelf = self;
    AudioObjectPropertyAddress volAddress = {
        kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain,
    };
    _volumeListener = ^(UInt32 count, const AudioObjectPropertyAddress *addresses) {
        [weakSelf localVolumeChanged];
    };
    AudioObjectAddPropertyListenerBlock(_device, &volAddress, dispatch_get_main_queue(), _volumeListener);

    if (_hasMuteControl) {
        AudioObjectPropertyAddress muteAddress = {
            kAudioDevicePropertyMute,
            kAudioDevicePropertyScopeOutput,
            kAudioObjectPropertyElementMain,
        };
        _muteListener = ^(UInt32 count, const AudioObjectPropertyAddress *addresses) {
            [weakSelf localVolumeChanged];
        };
        AudioObjectAddPropertyListenerBlock(_device, &muteAddress, dispatch_get_main_queue(), _muteListener);
    }
    return YES;
}

- (void)detachRestoringState:(BOOL)restore {
    AudioObjectID device = _device;
    if (device != kAudioObjectUnknown) {
        if (_volumeListener) {
            AudioObjectPropertyAddress volAddress = {
                kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
                kAudioDevicePropertyScopeOutput,
                kAudioObjectPropertyElementMain,
            };
            AudioObjectRemovePropertyListenerBlock(device, &volAddress, dispatch_get_main_queue(), _volumeListener);
        }
        if (_muteListener) {
            AudioObjectPropertyAddress muteAddress = {
                kAudioDevicePropertyMute,
                kAudioDevicePropertyScopeOutput,
                kAudioObjectPropertyElementMain,
            };
            AudioObjectRemovePropertyListenerBlock(device, &muteAddress, dispatch_get_main_queue(), _muteListener);
        }
        if (_isVirtualDevice) {
            [self setVirtualDeviceHardwareVolume:NO];
        } else if (restore) {
            if (_hasSavedVolume) [self writeScalar:_savedVolume toDevice:device];
            if (_hasSavedMute && _hasMuteControl) [self writeMute:_savedMute toDevice:device];
        }
    }
    _volumeListener = nil;
    _muteListener = nil;
    _device = kAudioObjectUnknown;
    _isVirtualDevice = NO;
    _hasVolumeControl = NO;
    _hasMuteControl = NO;
    _hasSavedVolume = NO;
    _hasSavedMute = NO;
}

- (BOOL)isVirtualAudioDevice:(AudioObjectID)device {
    AudioObjectPropertyAddress address = {
        kBBPropertyHardwareVolume,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain,
    };
    return AudioObjectHasProperty(device, &address);
}

- (void)setVirtualDeviceHardwareVolume:(BOOL)enabled {
    if (_device == kAudioObjectUnknown || !_isVirtualDevice) return;
    AudioObjectPropertyAddress address = {
        kBBPropertyHardwareVolume,
        kAudioObjectPropertyScopeGlobal,
        kAudioObjectPropertyElementMain,
    };
    if ([VirtualDeviceKeepAlive setPluginProperty:kBBPropertyHardwareVolume value:@(enabled ? 1 : 0)]) return;
    int value = enabled ? 1 : 0;
    CFNumberRef number = CFNumberCreate(NULL, kCFNumberIntType, &value);
    AudioObjectSetPropertyData(_device, &address, 0, NULL, sizeof(number), &number);
    CFRelease(number);
}

- (BOOL)readScalar:(Float32 *)outValue {
    AudioObjectPropertyAddress address = {
        kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain,
    };
    UInt32 size = sizeof(*outValue);
    return AudioObjectGetPropertyData(_device, &address, 0, NULL, &size, outValue) == noErr;
}

- (void)writeScalar:(Float32)value toDevice:(AudioObjectID)device {
    AudioObjectPropertyAddress address = {
        kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain,
    };
    Float32 clamped = fmaxf(0.0f, fminf(1.0f, value));
    if (_isVirtualDevice && [VirtualDeviceKeepAlive setPluginProperty:kBBPropertyVolumeScalar value:@(clamped)]) return;
    AudioObjectSetPropertyData(device, &address, 0, NULL, sizeof(clamped), &clamped);
}

- (BOOL)readMute:(UInt32 *)outValue {
    AudioObjectPropertyAddress address = {
        kAudioDevicePropertyMute,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain,
    };
    UInt32 size = sizeof(*outValue);
    return AudioObjectGetPropertyData(_device, &address, 0, NULL, &size, outValue) == noErr;
}

- (void)writeMute:(UInt32)value toDevice:(AudioObjectID)device {
    AudioObjectPropertyAddress address = {
        kAudioDevicePropertyMute,
        kAudioDevicePropertyScopeOutput,
        kAudioObjectPropertyElementMain,
    };
    AudioObjectSetPropertyData(device, &address, 0, NULL, sizeof(value), &value);
}

- (int)currentEffectiveVolume {
    if (_hasMuteControl) {
        UInt32 muted = 0;
        if ([self readMute:&muted] && muted != 0) return 0;
    }
    Float32 scalar = 0;
    if (![self readScalar:&scalar]) return _lastVolume;
    return ScalarToVolume(scalar);
}

- (void)applyRemoteVolumeToLocal:(int)volume {
    if (_device == kAudioObjectUnknown || !_hasVolumeControl) return;
    if (_hasMuteControl) {
        [self writeMute:(volume == 0 ? 1 : 0) toDevice:_device];
    }
    [self writeScalar:volume / 127.0f toDevice:_device];
    // Read back quantized hardware step so the async property notification does not echo back.
    _lastVolume = [self currentEffectiveVolume];
}

- (void)localVolumeChanged {
    if (!_synced || _device == kAudioObjectUnknown || !_hasVolumeControl) return;
    int volume = [self currentEffectiveVolume];
    if (volume < 0 || volume == _lastVolume) return;
    _lastVolume = volume;
    if (_sendVolumeHandler) _sendVolumeHandler(volume);
}

- (void)stepVolume:(int)direction {
    if (![self attachIfFallbackReady]) return;
    Float32 scalar = 0;
    if (![self readScalar:&scalar]) return;
    if (_hasMuteControl && direction > 0) [self writeMute:0 toDevice:_device];
    [self writeScalar:scalar + direction / 16.0f toDevice:_device];
}

- (void)dealloc {
    [self stop];
}

@end
