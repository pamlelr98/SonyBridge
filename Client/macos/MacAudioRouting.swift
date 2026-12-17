import CoreAudio
import Foundation

// A multipoint pin changes the headset's playback source. macOS may still send audio to it.
final class MacAudioRouting {
    struct Output: Identifiable, Equatable {
        let id: AudioDeviceID
        let name: String
        let isSelected: Bool
    }

    private struct Fallback {
        let headsetAddress: String
        let speakers: AudioDeviceID
        var restoreOnUnpin = true
    }

    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var fallbacks: [AudioObjectPropertySelector: Fallback] = [:]
    private let outputChanges = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice]
    private var outputListener: AudioObjectPropertyListenerBlock?

    deinit {
        guard let outputListener else { return }
        for selector in outputChanges {
            var address = property(selector)
            AudioObjectRemovePropertyListenerBlock(system, &address, .main, outputListener)
        }
    }

    func observeOutputChanges(_ onChange: @escaping () -> Void) {
        guard outputListener == nil else { return }
        let listener: AudioObjectPropertyListenerBlock = { _, _ in onChange() }
        outputListener = listener
        for selector in outputChanges {
            var address = property(selector)
            AudioObjectAddPropertyListenerBlock(system, &address, .main, listener)
        }
    }

    func availableOutputs() -> [Output] {
        var current = AudioDeviceID(kAudioObjectUnknown)
        _ = read(kAudioHardwarePropertyDefaultOutputDevice, from: system, into: &current)
        return devices().compactMap { device -> Output? in
            var canBeDefault: UInt32 = 0
            var name: Unmanaged<CFString>?
            guard read(kAudioDevicePropertyDeviceCanBeDefaultDevice, from: device,
                       scope: kAudioDevicePropertyScopeOutput, into: &canBeDefault),
                  canBeDefault != 0,
                  read(kAudioObjectPropertyName, from: device, into: &name),
                  let name else { return nil }
            return Output(id: device, name: name.takeRetainedValue() as String, isSelected: device == current)
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // Only take over the selected Classic music output. A low sample rate
    // indicates the hands-free path (for example, a call in progress).
    func isMusicOutput(_ address: String) -> Bool {
        var output = AudioDeviceID(kAudioObjectUnknown)
        var transport: UInt32 = 0
        var rate: Float64 = 0
        guard !address.isEmpty,
              read(kAudioHardwarePropertyDefaultOutputDevice, from: system, into: &output),
              isHeadsetOutput(output, address: normalized(address)),
              read(kAudioDevicePropertyTransportType, from: output, into: &transport),
              transport == kAudioDeviceTransportTypeBluetooth,
              read(kAudioDevicePropertyNominalSampleRate, from: output, into: &rate),
              rate >= 32000 else { return false }
        return true
    }

    func selectOutput(_ output: Output) -> Bool {
        let selector = kAudioHardwarePropertyDefaultOutputDevice
        guard setOutput(output.id, for: selector) else { return false }
        fallbacks[selector]?.restoreOnUnpin = false
        return true
    }

    func sync(headsetAddress: String, pinnedElsewhere: Bool) {
        let headsetAddress = normalized(headsetAddress)
        guard !headsetAddress.isEmpty, pinnedElsewhere || !fallbacks.isEmpty else { return }

        for selector in [kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultSystemOutputDevice] {
            var current = AudioDeviceID(kAudioObjectUnknown)
            guard read(selector, from: system, into: &current) else { continue }

            let fallback = fallbacks[selector]
            if pinnedElsewhere {
                // Apply the fallback once per pin so a later polling tick respects a manual output change.
                guard fallback?.headsetAddress != headsetAddress,
                      isHeadsetOutput(current, address: headsetAddress),
                      let speakers = devices().first(where: isBuiltInOutput),
                      setOutput(speakers, for: selector) else { continue }
                fallbacks[selector] = Fallback(headsetAddress: headsetAddress, speakers: speakers)
            } else if let fallback = fallback, fallback.headsetAddress == headsetAddress {
                // Restore only the output this app moved and only while its fallback is still selected.
                if !fallback.restoreOnUnpin || current != fallback.speakers {
                    fallbacks[selector] = nil
                } else if let headset = devices().first(where: { isHeadsetOutput($0, address: headsetAddress) }),
                          setOutput(headset, for: selector) {
                    fallbacks[selector] = nil
                }
            }
        }
    }

    private func isHeadsetOutput(_ device: AudioDeviceID, address: String) -> Bool {
        var transport: UInt32 = 0
        var uid: Unmanaged<CFString>?
        guard read(kAudioDevicePropertyTransportType, from: device, into: &transport),
              transport == kAudioDeviceTransportTypeBluetooth || transport == kAudioDeviceTransportTypeBluetoothLE,
              read(kAudioDevicePropertyDeviceUID, from: device, into: &uid),
              let uid = uid?.takeRetainedValue() as String? else { return false }

        // macOS Bluetooth Classic output UIDs are the headset MAC followed by ":output".
        return uid.lowercased().hasSuffix(":output") && normalized(String(uid.dropLast(":output".count))) == address
    }

    private func isBuiltInOutput(_ device: AudioDeviceID) -> Bool {
        var transport: UInt32 = 0
        guard read(kAudioDevicePropertyTransportType, from: device, into: &transport),
              transport == kAudioDeviceTransportTypeBuiltIn else { return false }
        var streams = property(kAudioDevicePropertyStreams, scope: kAudioDevicePropertyScopeOutput)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &size) == noErr && size > 0
    }

    private func devices() -> [AudioDeviceID] {
        var address = property(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.stride)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &devices) == noErr else { return [] }
        return Array(devices.prefix(Int(size) / MemoryLayout<AudioDeviceID>.stride))
    }

    private func read<T>(_ selector: AudioObjectPropertySelector, from device: AudioObjectID,
                         scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal, into value: inout T) -> Bool {
        var address = property(selector, scope: scope)
        var size = UInt32(MemoryLayout<T>.size)
        return withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(device, &address, 0, nil, &size, $0) == noErr
        }
    }

    private func setOutput(_ device: AudioDeviceID, for selector: AudioObjectPropertySelector) -> Bool {
        var address = property(selector)
        var device = device
        return AudioObjectSetPropertyData(system, &address, 0, nil, UInt32(MemoryLayout<AudioDeviceID>.size), &device) == noErr
    }

    private func property(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private func normalized(_ address: String) -> String {
        address.lowercased().replacingOccurrences(of: "-", with: ":")
    }
}
