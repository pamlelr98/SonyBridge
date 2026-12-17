//
//  HeadphonesModel.swift
//  Observable view model wrapping the Obj-C++ HeadphonesBridge for SwiftUI.
//

import AppKit
import Foundation
import Combine

private let keepSpeakToChatOffKey = "KeepSpeakToChatOffOnConnect"
private let ldacQualityKey = "LDACQuality"
private let audioCodecKey = "AudioStreamCodec"
private let audioSampleRateKey = "AudioStreamDesiredSampleRate"
private let audioUseVirtualDriverKey = "AudioStreamUseVirtualDriver"

enum LDACPlaybackState: Equatable {
    case off, starting, playing(Double), idle(Double), stopping
}

struct PairedDeviceInfo: Identifiable, Equatable {
    let name: String
    let address: String
    let slot: Int              // 0 = paired only, 1/2 = connected
    let classOfDevice: Int     // -1 if not reported
    let playback: Bool
    let isThisMac: Bool

    var id: String { address }
    var connected: Bool { slot != 0 }
    var displayName: String { name.isEmpty ? address : name }

    // Bluetooth Class of Device uses bits 8–12 for the major device class.
    var symbol: String {
        guard classOfDevice >= 0, classOfDevice != 0xFFFFFF else { return "dot.radiowaves.left.and.right" }
        switch (classOfDevice >> 8) & 0x1F {
        case 1: return "laptopcomputer"
        case 2: return "iphone"
        default: return "dot.radiowaves.left.and.right"
        }
    }
}

final class HeadphonesModel: ObservableObject {
    // One connection per app: the window and the menu-bar item drive the same model.
    static let shared = HeadphonesModel()

    private let bridge = HeadphonesBridge()
    private let audioRouting = MacAudioRouting()
    private let ldacPlayback = LDACPlayback()
    private var ldacControlReconnectAttempts = 0
    private var ldacStopCompletions: [() -> Void] = []
    private var terminating = false

    // A control reconnect is not a new physical session. Only a physical
    // disconnect or confirmed transfer of playback can rearm automatic audio.
    private enum SmartState {
        case attempted, paused, away

        func resetsOnDisconnect(active: Bool, transitioning: Bool, returning: Bool) -> Bool {
            !active || (self == .attempted && !transitioning && !returning)
        }
    }
    @Published private var smartStates: [String: SmartState] = [:]
    @Published private(set) var smartAutoLDAC = false
    @Published private(set) var smartSession = false
    private var smartPreferenceKey: String { "SmartAutoLDAC." + deviceMac.uppercased().replacingOccurrences(of: "-", with: ":") }

    var smartStatus: String {
        if smartSession && ldacEnabled { return ldacTransitioning ? "Switching audio…" : "LDAC · Adaptive" }
        switch smartStates[deviceMac] {
        case .paused: return "Paused until reconnect"
        case .away: return "Waiting for this Mac"
        case .attempted: return "Use the audio switch to retry"
        case nil: return "Waiting for Mac playback"
        }
    }

    @Published var connected = false
    @Published var connecting = false
    @Published var deviceName = ""
    @Published var supportsVpt = false
    @Published var maxAmbientLevel = 20

    @Published var mode: SHCAmbientMode = .off
    @Published var ambientLevel = 10
    @Published var focusOnVoice = false
    @Published var focusOnVoiceAvailable = false

    @Published var batteryLevel = -1
    @Published var batteryCharging = false
    @Published var hasDualBattery = false
    @Published var batteryLeft = -1
    @Published var batteryRight = -1
    @Published var batteryCase = -1
    @Published var batteryLeftCharging = false
    @Published var batteryRightCharging = false
    @Published var batteryCaseCharging = false
    @Published var eqPreset = 0
    @Published var supportsEqualizer = false
    @Published var eqBands = [0, 0, 0, 0, 0]
    @Published var tenBandEqualizer = false
    @Published var clearBass = 0
    @Published var supportsDsee = false
    @Published var dsee = false

    @Published var hasAutoPowerOff = false
    @Published var autoPowerOff = 0
    @Published var firmware = ""
    @Published var codec = ""
    @Published var hasSpeakToChat = false
    @Published var speakToChat = false
    // Force Speak-to-Chat off each time we connect (it pauses audio whenever it hears
    // speech, which is hostile to dictation). Flipping this takes effect next connect.
    @Published var keepSpeakToChatOff = UserDefaults.standard.object(forKey: keepSpeakToChatOffKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(keepSpeakToChatOff, forKey: keepSpeakToChatOffKey) }
    }
    @Published var hasAdaptiveVolume = false
    @Published var adaptiveVolume = false
    @Published var deviceMac = ""
    @Published var protocolVersion = ""

    @Published var hasPairedDevices = false
    @Published var pairedDevices: [PairedDeviceInfo] = []
    @Published var hasPlaybackPinState = false
    @Published var playbackPinned = false
    // Multipoint ("Connect to 2 devices"). Device-persistent - no app-enforced default; the
    // toggle just mirrors the on-device state.
    @Published var hasMultipointSetting = false
    @Published var multipointEnabled = false
    @Published var multipointDiagnostics = ""
    @Published var refreshingMultipoint = false
    @Published var multipointBusy = false

    // True from connect until the first multipoint read has finished. Those reads run after the
    // capability probes, so on a v2 headset this can take several seconds.
    var multipointLoading: Bool {
        connected && protocolVersion == "v2" && multipointDiagnostics.isEmpty
    }

    @Published var errorMessage: String?
    @Published private(set) var audioOutputs: [MacAudioRouting.Output] = []
    @Published private(set) var ldacState: LDACPlaybackState = .off
    @Published private(set) var ldacErrorMessage: String?
    @Published private(set) var selectedAudioCodec: SHCAudioCodec = {
        guard let stored = UserDefaults.standard.object(forKey: audioCodecKey) as? Int,
              let codec = SHCAudioCodec(rawValue: stored) else { return .auto }
        return codec
    }()
    @Published private(set) var ldacQuality = SHCLDACQuality(rawValue: UserDefaults.standard.integer(forKey: ldacQualityKey)) ?? .adaptive
    @Published private(set) var useVirtualDriver = UserDefaults.standard.object(forKey: audioUseVirtualDriverKey) as? Bool ?? LDACPlayback.isVirtualDeviceInstalled()
    @Published private(set) var desiredSampleRate: Double = UserDefaults.standard.double(forKey: audioSampleRateKey)
    @Published private(set) var activeCodecName: String?
    @Published private(set) var activeBitsPerSample = 0
    @Published private(set) var supportedAudioCodecs: [SHCAudioCodec] = []
    @Published private(set) var virtualDriverInstalled = LDACPlayback.isVirtualDeviceInstalled()
    @Published private(set) var ldacBitrateHistory: [Double] = []
    @Published private var reconnectingHeadsetControls = false

    var hasLDACPlayback: Bool { LDACPlayback.isSupported() }
    var hasDriverPackage: Bool { LDACPlayback.driverPackageURL() != nil }
    var ldacEnabled: Bool { ldacState != .off }
    var ldacTransitioning: Bool { ldacState == .starting || ldacState == .stopping }
    var headsetControlsUnavailable: Bool { ldacTransitioning || reconnectingHeadsetControls }
    var ldacActionTitle: String {
        let label = activeCodecName ?? LDACPlayback.displayName(for: selectedAudioCodec)
        return ldacEnabled ? "Turn Off \(label)" : "Enable High-Quality Audio"
    }
    var canChangeLDACQuality: Bool { hasLDACPlayback && !smartSession && !ldacTransitioning && (connected || ldacEnabled) }
    var showsLDACQualityMenu: Bool {
        selectedAudioCodec == .ldac || (selectedAudioCodec == .auto && (activeCodecName == nil || activeCodecName == "LDAC"))
    }
    var ldacSampleRate: Double? {
        switch ldacState {
        case let .playing(rate), let .idle(rate): return rate > 0 ? rate : nil
        default: return nil
        }
    }
    var ldacStatusText: String? {
        let label = activeCodecName ?? (selectedAudioCodec == .auto ? "High-Quality Audio" : LDACPlayback.displayName(for: selectedAudioCodec))
        switch ldacState {
        case .off: return nil
        case .starting: return "Starting \(label)…"
        case .playing: return "Playing \(label)"
        case .idle: return "Waiting for audio"
        case .stopping: return "Returning audio to macOS…"
        }
    }
    var canToggleLDAC: Bool {
        if ldacEnabled { return ldacState != .stopping }
        return hasLDACPlayback && connected && !connecting && !reconnectingHeadsetControls &&
            !deviceMac.isEmpty && !multipointBusy && !playbackPinnedElsewhere
    }

    private var playbackPinnedElsewhere: Bool {
        playbackPinned && playbackDevice?.isThisMac == false && thisMac != nil
    }

    private var retryTimer: Timer?
    private var manuallyDisconnected = Set<String>()
    private var retryAfter: [String: TimeInterval] = [:]
    private var pollTimer: Timer?
    private var dynamicTimer: Timer?
    private var ldacBitrateTimer: Timer?
    private var bitrateUIVisible = false

    // Slider-drag coalescing (mirrors the ImGui in-flight gate in CrossPlatformGUI).
    // While an exchange is in flight, only the latest value is remembered; when the
    // exchange completes, at most one more send fires with that latest value. All
    // state is main-thread-confined (bridge completions arrive on the main queue).
    private var pushInFlight = false
    private var pendingPush: (mode: SHCAmbientMode, level: Int, focusVoice: Bool)?
    private var eqInFlight = false
    private var pendingEq: (bass: Int, bands: [Int])?

    // Armed on each successful connect; consumed once Speak-to-Chat capability is
    // confirmed, so the off-on-connect enforcement fires at most once per connection.
    private var s2cAutoDisablePending = false

    private init() {
        audioRouting.observeOutputChanges { [weak self] in
            guard let self else { return }
            self.refreshAudioOutputs()
            self.scheduleDiscovery(after: 1.5)
            if self.smartSession && self.ldacEnabled && self.ldacState != .stopping && self.ldacPlayback.outputWasChanged {
                self.smartStates[self.deviceMac] = .paused
                self.stopLDAC(restoringHeadsetOutput: false)
            } else if self.smartAutoLDAC && !self.ldacEnabled && self.connected && !self.refreshingMultipoint &&
                        !self.multipointBusy && self.audioRouting.isMusicOutput(self.deviceMac) {
                self.refreshMultipoint()
            }
        }
        bridge.observeBluetoothChanges { [weak self] address, connected in
            guard let self, !self.terminating else { return }
            if connected {
                // The Bluetooth link comes up before the control service accepts RFCOMM.
                self.scheduleDiscovery(after: 1.5, preferred: address)
            } else {
                if self.smartStates[address]?.resetsOnDisconnect(
                    active: self.ldacEnabled && self.deviceMac == address,
                    transitioning: self.ldacTransitioning, returning: self.ldacPlayback.returningToSystem
                ) == true {
                    if address == self.deviceMac { self.audioRouting.cancelHandoff() }
                    self.smartStates.removeValue(forKey: address)
                }
                self.manuallyDisconnected.remove(address)
                self.retryAfter.removeValue(forKey: address)
            }
        }
        DispatchQueue.main.async { [weak self] in self?.autoConnectIfAvailable() }
        ldacPlayback.releasingOutput = { [weak self] output in
            guard let self, self.smartSession, self.smartStates[self.deviceMac] == .away else { return }
            self.audioRouting.rememberHandoff(from: output, headsetAddress: self.deviceMac)
        }
        ldacPlayback.statusChanged = { [weak self] status, rate, error in
            self?.ldacStatusChanged(status, rate: rate, error: error)
        }
    }

    func refreshAudioOutputs() {
        assignIfChanged(\.audioOutputs, audioRouting.availableOutputs())
        assignIfChanged(\.virtualDriverInstalled, LDACPlayback.isVirtualDeviceInstalled())
    }

    func selectAudioOutput(_ output: MacAudioRouting.Output) {
        audioRouting.cancelHandoff()
        if smartAutoLDAC && ldacEnabled { smartStates[deviceMac] = .paused }
        if ldacEnabled {
            stopLDAC { [weak self] in self?.applyAudioOutput(output) }
        } else {
            applyAudioOutput(output)
        }
    }

    private func applyAudioOutput(_ output: MacAudioRouting.Output) {
        errorMessage = audioRouting.selectOutput(output) ? nil : "Couldn't switch sound output to \(output.name)."
        refreshAudioOutputs()
    }

    func setSmartAutoLDAC(_ enabled: Bool) {
        guard connected, !deviceMac.isEmpty, enabled != smartAutoLDAC else { return }
        audioRouting.cancelHandoff()
        smartAutoLDAC = enabled
        UserDefaults.standard.set(enabled, forKey: smartPreferenceKey)
        smartStates.removeValue(forKey: deviceMac)
        if !enabled {
            if smartSession { stopLDAC() }
        } else if !ldacEnabled && !multipointBusy && !refreshingMultipoint {
            refreshMultipoint()
        }
    }

    private func considerSmartLDAC() {
        guard smartAutoLDAC, !terminating, !ldacEnabled, !deviceMac.isEmpty, connected,
              bridge.connected, !refreshingMultipoint, !multipointBusy, !connecting,
              smartStates[deviceMac] != .paused, hasPairedDevices, let mac = thisMac else { return }
        if playbackDevice?.isThisMac == false {
            if smartStates[deviceMac] != .attempted { smartStates[deviceMac] = .away }
            return
        }
        guard smartStates[deviceMac] != .attempted, mac.playback, canToggleLDAC else { return }
        if smartStates[deviceMac] == .away { audioRouting.restoreHandoff(headsetAddress: deviceMac) }
        guard audioRouting.isMusicOutput(deviceMac) else { return }
        // Consume before opening A2DP. The takeover may itself cause Bluetooth
        // events, output changes and new status reads, including synchronous failure.
        smartStates[deviceMac] = .attempted
        startAudio(automatic: true)
    }

    func toggleLDAC() {
        guard canToggleLDAC else { return }
        if smartAutoLDAC { smartStates[deviceMac] = .paused }
        if ldacEnabled {
            stopLDAC()
            return
        }
        startAudio(automatic: false)
    }

    private func startAudio(automatic: Bool) {
        audioRouting.cancelHandoff()
        smartSession = automatic
        virtualDriverInstalled = LDACPlayback.isVirtualDeviceInstalled()
        let useDriver = virtualDriverInstalled && useVirtualDriver
        ldacErrorMessage = nil
        activeCodecName = nil
        activeBitsPerSample = 0
        supportedAudioCodecs = []
        ldacControlReconnectAttempts = 0
        ldacState = .starting
        // The A2DP takeover can close the existing ACL and all its channels. Reopen the
        // Sony control channel once the new audio link is up.
        stopDynamicPolling()
        bridge.disconnect()
        if let error = ldacPlayback.start(address: deviceMac,
                                          codec: automatic ? .ldac : selectedAudioCodec,
                                          automatic: automatic,
                                          quality: automatic ? .adaptive : ldacQuality,
                                          useVirtualDevice: useDriver,
                                          desiredSampleRate: useDriver ? desiredSampleRate : 0) {
            ldacStatusChanged(.off, rate: 0, error: error)
        }
    }

    func stopLDAC(restoringHeadsetOutput: Bool = true, completion: (() -> Void)? = nil) {
        guard ldacEnabled else { completion?(); return }
        if let completion { ldacStopCompletions.append(completion) }
        guard ldacState != .stopping else { return }
        assignIfChanged(\.ldacState, .stopping)
        stopTrackingLDACBitrate()
        ldacPlayback.stop(restoringHeadsetOutput: restoringHeadsetOutput)
    }

    func setAudioCodec(_ codec: SHCAudioCodec) {
        guard canChangeLDACQuality, codec != selectedAudioCodec else { return }
        selectedAudioCodec = codec
        UserDefaults.standard.set(codec.rawValue, forKey: audioCodecKey)
        ldacPlayback.update(codec: codec, quality: ldacQuality, desiredSampleRate: effectiveDesiredSampleRate)
    }

    func setLDACQuality(_ quality: SHCLDACQuality) {
        guard canChangeLDACQuality, quality != ldacQuality else { return }
        ldacQuality = quality
        UserDefaults.standard.set(quality.rawValue, forKey: ldacQualityKey)
        ldacPlayback.update(codec: selectedAudioCodec, quality: quality, desiredSampleRate: effectiveDesiredSampleRate)
    }

    func setStreamMode(useVirtualDriver: Bool, desiredSampleRate: Double) {
        guard canChangeLDACQuality else { return }
        let modeChanged = useVirtualDriver != self.useVirtualDriver
        self.useVirtualDriver = useVirtualDriver
        self.desiredSampleRate = desiredSampleRate
        UserDefaults.standard.set(useVirtualDriver, forKey: audioUseVirtualDriverKey)
        UserDefaults.standard.set(desiredSampleRate, forKey: audioSampleRateKey)
        guard ldacEnabled else { return }
        if modeChanged {
            stopLDAC { [weak self] in self?.toggleLDAC() }
        } else {
            ldacPlayback.update(codec: selectedAudioCodec, quality: ldacQuality, desiredSampleRate: effectiveDesiredSampleRate)
        }
    }

    private var effectiveDesiredSampleRate: Double {
        (virtualDriverInstalled && useVirtualDriver) ? desiredSampleRate : 0
    }

    func openDriverInstaller() {
        guard let url = LDACPlayback.driverPackageURL() else { return }
        NSWorkspace.shared.open(url)
    }

    func setBitrateUIVisible(_ visible: Bool) {
        guard visible != bitrateUIVisible else { return }
        bitrateUIVisible = visible
        if visible {
            if case .playing = ldacState {
                appendCurrentBitrate()
                startTrackingLDACBitrate()
            }
        } else {
            stopTrackingLDACBitrate()
        }
    }

    func finishAudioBeforeTermination(completion: @escaping () -> Void) {
        terminating = true
        retryTimer?.invalidate()
        bridge.stopObservingBluetooth()
        stopLDAC(completion: completion)
    }

    private func ldacStatusChanged(_ status: SHCLDACStatus, rate: Double, error: String?) {
        if status == .off {
            smartSession = false
            ldacState = .off
            ldacErrorMessage = error
            activeCodecName = nil
            activeBitsPerSample = 0
            supportedAudioCodecs = []
            stopTrackingLDACBitrate()
            refreshAudioOutputs()
            let completions = ldacStopCompletions
            ldacStopCompletions.removeAll()
            if !terminating && connected && !bridge.connected && !reconnectingHeadsetControls {
                reconnectHeadsetControls()
            }
            completions.forEach { $0() }
        } else if ldacState != .stopping {
            assignIfChanged(\.activeCodecName, ldacPlayback.activeCodecName)
            assignIfChanged(\.activeBitsPerSample, Int(ldacPlayback.activeBitsPerSample))
            assignIfChanged(\.supportedAudioCodecs, ldacPlayback.supportedCodecs.compactMap { SHCAudioCodec(rawValue: $0.intValue) })
            assignIfChanged(\.ldacState, status == .playing ? .playing(rate) : .idle(rate))
            if status == .playing {
                startTrackingLDACBitrate()
            } else {
                stopTrackingLDACBitrate(clearHistory: false)
            }
            if connected && !bridge.connected && ldacControlReconnectAttempts == 0 && !reconnectingHeadsetControls {
                reconnectHeadsetControls()
            }
        }
    }

    private func startTrackingLDACBitrate() {
        guard bitrateUIVisible, ldacBitrateTimer == nil else { return }
        let timer = Timer(timeInterval: 1, repeats: true) { [weak self] _ in
            self?.appendCurrentBitrate()
        }
        RunLoop.main.add(timer, forMode: .common)
        ldacBitrateTimer = timer
    }

    private func appendCurrentBitrate() {
        let bitrate = ldacPlayback.recentBitrate
        guard bitrate.isFinite, bitrate > 0 else { return }
        ldacBitrateHistory = Array((ldacBitrateHistory + [bitrate]).suffix(20))
    }

    private func stopTrackingLDACBitrate(clearHistory: Bool = true) {
        ldacBitrateTimer?.invalidate()
        ldacBitrateTimer = nil
        if clearHistory {
            assignIfChanged(\.ldacBitrateHistory, [])
        }
    }

    // No idle scan. Retry only when a device is still settling or a recent
    // control connection failed. Core Audio changes provide a second signal.
    private func scheduleDiscovery(after delay: TimeInterval, preferred: String? = nil) {
        guard !terminating, !connected, !connecting, !ldacEnabled else { return }
        if preferred == nil, let timer = retryTimer, timer.isValid, timer.fireDate.timeIntervalSinceNow <= delay { return }
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: delay, repeats: false) { [weak self] _ in
            // Foundation keeps a one-shot timer valid until its callback returns.
            // Clear it first so discovery can schedule another attempt.
            self?.retryTimer = nil
            self?.autoConnectIfAvailable(preferred: preferred)
        }
    }

    private func autoConnectIfAvailable(preferred: String? = nil) {
        guard !terminating, !connected, !connecting, !ldacEnabled, !reconnectingHeadsetControls else { return }
        let addresses = bridge.connectedSonyAddresses
        // Reconcile missed disconnects (for example if notification registration failed).
        manuallyDisconnected.formIntersection(addresses)
        retryAfter = retryAfter.filter { addresses.contains($0.key) }
        if let preferred, !addresses.contains(preferred) {
            scheduleDiscovery(after: 2)
            return
        }
        let now = ProcessInfo.processInfo.systemUptime
        let eligible = addresses.filter { !manuallyDisconnected.contains($0) }
        let ready = eligible.filter { (retryAfter[$0] ?? 0) <= now }
        guard let address = preferred.flatMap({ ready.contains($0) ? $0 : nil }) ?? ready.first else {
            if let next = eligible.compactMap({ retryAfter[$0] }).min() {
                scheduleDiscovery(after: next - now)
            }
            return
        }
        let firstAttempt = retryAfter[address] == nil
        retryAfter[address] = now + 30
        beginConnection(address: address, firstAttempt: firstAttempt)
    }

    func connect() {
        guard !terminating, !connecting, !connected, !reconnectingHeadsetControls else { return }
        if ldacEnabled {
            stopLDAC { [weak self] in self?.connect() }
            return
        }
        beginConnection(address: nil)
    }

    private func beginConnection(address: String?, firstAttempt: Bool = false) {
        retryTimer?.invalidate()
        connecting = true
        errorMessage = nil
        ldacErrorMessage = nil
        if let address {
            let deadline = retryAfter[address]
            bridge.connect(address: address, timeout: firstAttempt ? 2 : 8) { [weak self] ok, error in
                guard let self else { return }
                self.connectionFinished(ok, error)
                guard !ok else { return }
                // Allow one prompt retry per physical link. Keep the normal cooldown
                // for persistent failures and channels that opened but dropped again.
                if firstAttempt && self.retryAfter[address] == deadline {
                    self.retryAfter[address] = ProcessInfo.processInfo.systemUptime + 1
                }
                self.scheduleDiscovery(after: 1)
            }
        } else {
            // Let SwiftUI render before the manual picker blocks the main thread.
            DispatchQueue.main.async {
                guard !self.terminating else { return }
                self.bridge.scanAndConnect { ok, error in
                    self.connectionFinished(ok, error)
                    // A Bluetooth event may have arrived while the picker was open.
                    if !ok { self.scheduleDiscovery(after: 1.5) }
                }
            }
        }
    }

    private func connectionFinished(_ ok: Bool, _ error: String?) {
        connecting = false
        guard !terminating else { return }
        guard ok else {
            errorMessage = error
            return
        }
        if let address = bridge.deviceMac { manuallyDisconnected.remove(address) }
        s2cAutoDisablePending = true
        syncFromBridge()
        smartAutoLDAC = !deviceMac.isEmpty && UserDefaults.standard.bool(forKey: smartPreferenceKey)
        startWatchingConnection()
        refreshStatus()
        startDynamicPolling()
    }

    func refreshStatus() {
        bridge.refreshStatus {
            self.syncFromBridge()
            self.syncBatteryFromBridge()
            self.eqPreset = self.bridge.eqPreset
            self.supportsEqualizer = self.bridge.supportsEqualizer
            self.clearBass = self.bridge.clearBass
            self.supportsDsee = self.bridge.supportsDsee
            self.dsee = self.bridge.dsee
            self.tenBandEqualizer = self.bridge.tenBandEqualizer
            self.eqBands = self.readEqBands()
            self.hasAutoPowerOff = self.bridge.hasAutoPowerOff
            self.autoPowerOff = self.bridge.autoPowerOff
            self.firmware = self.bridge.firmware ?? ""
            self.codec = self.bridge.codec ?? ""
            self.hasSpeakToChat = self.bridge.hasSpeakToChat
            self.speakToChat = self.bridge.speakToChat
            self.hasAdaptiveVolume = self.bridge.hasAdaptiveVolume
            self.adaptiveVolume = self.bridge.adaptiveVolume
            self.syncMultipointFromBridge()
            // Speak-to-Chat capability is only confirmed by the probeCapabilities pass
            // (the second completion), so this stays armed until then and fires at most
            // once per connect. The device stays untouched unless it reports S2C on.
            if self.s2cAutoDisablePending && self.hasSpeakToChat {
                self.s2cAutoDisablePending = false
                if self.keepSpeakToChatOff && self.speakToChat {
                    self.setSpeakToChat(false)
                }
            }
            if self.smartAutoLDAC && !self.ldacEnabled && self.hasPairedDevices && !self.refreshingMultipoint {
                self.refreshMultipoint()
            }
        }
    }

    func refreshMultipoint() {
        guard !refreshingMultipoint else { return }
        let address = deviceMac
        refreshingMultipoint = true
        bridge.refreshMultipoint { fresh in
            self.refreshingMultipoint = false
            guard fresh && self.deviceMac == address && self.connected && self.bridge.connected else { return }
            self.syncMultipointFromBridge()
            self.considerSmartLDAC()
        }
    }

    func switchPlayback(to device: PairedDeviceInfo, fix: Bool) {
        guard !headsetControlsUnavailable else { return }
        multipointBusy = true
        errorMessage = nil
        bridge.switchPlayback(toAddress: device.address, fix: fix) { ok, error in
            self.multipointBusy = false
            if !ok, let error = error { self.errorMessage = error }
            if ok && !device.isThisMac {
                if self.smartSession { self.smartStates[self.deviceMac] = .away }
                self.stopLDAC(restoringHeadsetOutput: false)
            }
            self.syncMultipointFromBridge()
            if ok && device.isThisMac && self.smartAutoLDAC { self.refreshMultipoint() }
        }
    }

    func setPlaybackPinned(_ pinned: Bool) {
        guard !headsetControlsUnavailable else { return }
        multipointBusy = true
        errorMessage = nil
        bridge.setPlaybackPinned(pinned) { ok, error in
            self.multipointBusy = false
            if !ok, let error = error { self.errorMessage = error }
            self.syncMultipointFromBridge()
        }
    }

    private func syncMultipointFromBridge() {
        hasPairedDevices = bridge.hasPairedDevices
        pairedDevices = bridge.pairedDevices.map {
            PairedDeviceInfo(name: $0.name, address: $0.address, slot: $0.slot,
                             classOfDevice: $0.classOfDevice, playback: $0.playback, isThisMac: $0.isThisMac)
        }
        hasPlaybackPinState = bridge.hasPlaybackPinState
        playbackPinned = bridge.playbackPinned
        hasMultipointSetting = bridge.hasMultipointSetting
        multipointEnabled = bridge.multipointEnabled
        multipointDiagnostics = bridge.multipointDiagnostics

        if ldacEnabled {
            let otherSourceActive = playbackDevice?.isThisMac == false && thisMac != nil
            if otherSourceActive && (hasPlaybackPinState || smartSession) {
                if smartSession && ldacState != .stopping { smartStates[deviceMac] = .away }
                stopLDAC(restoringHeadsetOutput: false)
            }
            return
        }

        if connected && hasPlaybackPinState && thisMac != nil {
            if !playbackPinned {
                audioRouting.sync(headsetAddress: deviceMac, pinnedElsewhere: false)
            } else if let playbackDevice = playbackDevice {
                audioRouting.sync(headsetAddress: deviceMac, pinnedElsewhere: !playbackDevice.isThisMac)
            }
        }
    }

    private func readEqBands() -> [Int] {
        (0..<bridge.equalizerBandCount).map { bridge.equalizerBand(at: $0) }
    }

    private func syncBatteryFromBridge() {
        assignIfChanged(\.batteryLevel, bridge.batteryLevel)
        assignIfChanged(\.batteryCharging, bridge.batteryCharging)
        assignIfChanged(\.hasDualBattery, bridge.hasDualBattery)
        assignIfChanged(\.batteryLeft, bridge.batteryLeft)
        assignIfChanged(\.batteryRight, bridge.batteryRight)
        assignIfChanged(\.batteryCase, bridge.batteryCase)
        assignIfChanged(\.batteryLeftCharging, bridge.batteryLeftCharging)
        assignIfChanged(\.batteryRightCharging, bridge.batteryRightCharging)
        assignIfChanged(\.batteryCaseCharging, bridge.batteryCaseCharging)
    }

    func setAutoPowerOff(_ index: Int) {
        autoPowerOff = index
        errorMessage = nil
        bridge.setAutoPowerOff(index) { ok, error in if !ok, let e = error { self.errorMessage = e } }
    }

    func setSpeakToChat(_ on: Bool) {
        speakToChat = on
        errorMessage = nil
        bridge.setSpeakToChat(on) { ok, error in if !ok, let e = error { self.errorMessage = e } }
    }

    func setAdaptiveVolume(_ on: Bool) {
        adaptiveVolume = on
        errorMessage = nil
        bridge.setAdaptiveVolume(on) { ok, error in if !ok, let e = error { self.errorMessage = e } }
    }

    func setMultipoint(_ on: Bool) {
        multipointEnabled = on
        errorMessage = nil
        bridge.setMultipoint(on) { ok, error in if !ok, let e = error { self.errorMessage = e } }
    }

    // Every @Published setter fires objectWillChange — and a full ContentView body
    // re-evaluation — even when the value is unchanged. The 2s poll mostly re-reads
    // cached bridge values, so gate writes to real changes.
    private func assignIfChanged<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<HeadphonesModel, T>, _ newValue: T) {
        if self[keyPath: keyPath] != newValue {
            self[keyPath: keyPath] = newValue
        }
    }

    // Poll the button-changeable state so the app stays in sync when you use the headphone's own controls.
    private func startDynamicPolling() {
        stopDynamicPolling()
        var tick = 0
        dynamicTimer = Timer.scheduledTimer(withTimeInterval: 2.0, repeats: true) { [weak self] _ in
            guard let self = self, self.connected, self.bridge.connected else { return }
            // Read playback every 10 s (4 s for Smart Auto) so routing follows changes
            // made from other devices. Skip while a multipoint write or refresh is in flight.
            tick += 1
            let interval = self.smartAutoLDAC ? 2 : 5
            if tick % interval == 0 && (self.hasPairedDevices || self.smartAutoLDAC) && !self.multipointBusy && !self.refreshingMultipoint {
                self.refreshMultipoint()
            }
            self.bridge.refreshDynamic {
                // Only publish what refreshDynamic actually re-read: ambient/NC state and the battery.
                // EQ and DSEE aren't re-read on this path - they'd come straight back from the C++ cache,
                // so a failed write would snap back two seconds later and an EQ drag would fight the timer.
                self.assignIfChanged(\.mode, self.bridge.mode)
                let level = self.bridge.ambientLevel
                if level > 0 { self.assignIfChanged(\.ambientLevel, level) }
                self.syncBatteryFromBridge()
            }
        }
    }

    private func stopDynamicPolling() {
        dynamicTimer?.invalidate()
        dynamicTimer = nil
    }

    // The controls below update optimistically and are corrected here if the write failed, rather than
    // being silently overwritten by the next poll tick.
    func setEqualizer(_ preset: Int) {
        if preset == 0xA0 {
            applyCustomEq()
            return
        }
        eqPreset = preset
        errorMessage = nil
        bridge.setEqualizerPreset(preset) { ok, error in
            if !ok {
                self.eqPreset = self.bridge.eqPreset
                if let error = error { self.errorMessage = error }
                return
            }
            // The bridge re-reads the EQ after the write, so this picks up the band values that belong to
            // the preset just selected - in particular the custom curve the device restores for Manual,
            // which is what the sliders below the chips show.
            self.eqPreset = self.bridge.eqPreset
            self.clearBass = self.bridge.clearBass
            self.eqBands = self.readEqBands()
        }
    }

    // Manual EQ (preset byte 0xA0 = 160). Called as the user drags a band or clear-bass slider.
    func applyCustomEq() {
        eqPreset = 0xA0
        errorMessage = nil
        if eqInFlight {
            pendingEq = (clearBass, eqBands)
            return
        }
        sendCustomEq((clearBass, eqBands))
    }

    private func sendCustomEq(_ sent: (bass: Int, bands: [Int])) {
        eqInFlight = true
        bridge.setCustomEqualizerBass(sent.bass, bands: sent.bands.map { NSNumber(value: $0) }) { ok, error in
            self.eqInFlight = false
            if let pending = self.pendingEq {
                self.pendingEq = nil
                if pending != sent {
                    self.sendCustomEq(pending)
                    return
                }
            }
            if !ok, let error = error { self.errorMessage = error }
        }
    }

    func setDsee(_ on: Bool) {
        dsee = on
        errorMessage = nil
        bridge.setDsee(on) { ok, error in
            if !ok {
                self.dsee = self.bridge.dsee
                if let error = error { self.errorMessage = error }
            }
        }
    }

    func disconnect() {
        guard !headsetControlsUnavailable else { return }
        // Manual picker connections also need a physical disconnect observer.
        if bridge.connectedSonyAddresses.contains(deviceMac) { manuallyDisconnected.insert(deviceMac) }
        stopLDAC()
        stopWatchingConnection()
        stopDynamicPolling()
        pendingPush = nil
        pendingEq = nil
        s2cAutoDisablePending = false
        bridge.disconnect()
        connected = false
        deviceName = ""
        syncMultipointFromBridge()
    }

    // The headset can drop the RFCOMM link on its own (idle power-save). Poll so the UI reflects reality
    // instead of showing a stale "Connected" state.
    private func startWatchingConnection() {
        stopWatchingConnection()
        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            guard let self = self else { return }
            if !self.bridge.connected {
                if self.ldacTransitioning || self.reconnectingHeadsetControls { return }
                if self.ldacEnabled && self.ldacControlReconnectAttempts < 2 {
                    self.reconnectHeadsetControls()
                    return
                }
                self.connected = false
                self.deviceName = ""
                self.errorMessage = "Headphones disconnected."
                self.stopWatchingConnection()
                self.stopDynamicPolling()
                // Release the dead session too, so a reconnect starts clean and the device list doesn't
                // linger with Fix/Switch enabled.
                self.bridge.disconnect()
                self.syncMultipointFromBridge()
                self.scheduleDiscovery(after: 1.5)
            }
        }
    }

    private func reconnectHeadsetControls() {
        ldacControlReconnectAttempts += 1
        reconnectingHeadsetControls = true
        bridge.connect(address: deviceMac, timeout: 8) { [weak self] ok, _ in
            guard let self else { return }
            self.reconnectingHeadsetControls = false
            if ok && self.connected {
                self.refreshStatus()
                self.startDynamicPolling()
            } else if ok {
                self.bridge.disconnect()
            }
        }
    }

    private func stopWatchingConnection() {
        pollTimer?.invalidate()
        pollTimer = nil
    }

    func setMode(_ newMode: SHCAmbientMode) {
        mode = newMode
        pushState()
    }

    func setLevel(_ level: Int) {
        ambientLevel = level
        if mode == .ambientSound { pushState() }
    }

    func setFocusOnVoice(_ on: Bool) {
        focusOnVoice = on
        pushState()
    }

    private func pushState() {
        errorMessage = nil
        if pushInFlight {
            pendingPush = (mode, ambientLevel, focusOnVoice)
            return
        }
        sendPush((mode, ambientLevel, focusOnVoice))
    }

    private func sendPush(_ sent: (mode: SHCAmbientMode, level: Int, focusVoice: Bool)) {
        pushInFlight = true
        bridge.applyMode(sent.mode, level: sent.level, focusVoice: sent.focusVoice) { ok, error in
            self.pushInFlight = false
            if let pending = self.pendingPush {
                self.pendingPush = nil
                if pending != sent {
                    self.sendPush(pending)
                    return
                }
            }
            // Sync either way: on failure the bridge has rolled the pending change back, so this shows
            // what the headphones are actually set to instead of leaving the UI lying.
            self.syncFromBridge()
            if !ok, let error = error { self.errorMessage = error }
        }
    }

    private func syncFromBridge() {
        if ldacEnabled && !bridge.connected { return }
        assignIfChanged(\.connected, bridge.connected)
        assignIfChanged(\.deviceName, bridge.deviceName ?? "")
        assignIfChanged(\.deviceMac, bridge.deviceMac ?? "")
        assignIfChanged(\.protocolVersion, bridge.protocolVersionString ?? "")
        assignIfChanged(\.supportsVpt, bridge.supportsVpt)
        assignIfChanged(\.supportsEqualizer, bridge.supportsEqualizer)
        assignIfChanged(\.supportsDsee, bridge.supportsDsee)
        assignIfChanged(\.maxAmbientLevel, bridge.maxAmbientLevel)
        assignIfChanged(\.mode, bridge.mode)
        let level = bridge.ambientLevel
        if level > 0 { assignIfChanged(\.ambientLevel, level) }
        assignIfChanged(\.focusOnVoice, bridge.focusOnVoice)
        assignIfChanged(\.focusOnVoiceAvailable, bridge.focusOnVoiceAvailable)
    }
}

// Playback-pin shortcuts shared by the menu-bar menu and the quick-controls panel.
extension HeadphonesModel {
    var thisMac: PairedDeviceInfo? {
        pairedDevices.first { $0.isThisMac && $0.connected }
    }

    var playbackPinnedToThisMac: Bool {
        playbackPinned && thisMac?.playback == true
    }

    var playbackDevice: PairedDeviceInfo? {
        connected ? pairedDevices.first { $0.playback } : nil
    }

    func pinPlaybackToThisMac() {
        if let thisMac = thisMac { switchPlayback(to: thisMac, fix: true) }
    }
}
