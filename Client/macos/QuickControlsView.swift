//
//  QuickControlsView.swift
//  The menu-bar panel: the everyday controls without opening the window.
//

import SwiftUI

struct QuickControlsView: View {
    let openWindow: () -> Void
    let quit: () -> Void

    @ObservedObject private var model = HeadphonesModel.shared
    @AppStorage(AppTheme.storageKey) private var theme = AppTheme.refinedDark
    @Environment(\.colorScheme) private var colorScheme

    private var palette: Palette { theme.palette(colorScheme) }
    private var showsDevices: Bool { model.hasPairedDevices || model.hasPlaybackPinState }

    // 320pt gives each mode segment a little more room than the window's at its 360pt minimum, so
    // "Noise Canceling" fits within the mode control's minimum scale. The height follows the content.
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.connected {
                connectedContent
            } else {
                disconnectedContent
                if model.ldacEnabled || model.ldacErrorMessage != nil {
                    ldacCard
                }
            }
            Divider().background(palette.cardStroke)
            footer
        }
        .padding(14)
        .frame(width: 320)
        .background(palette.background)
        .environment(\.appTheme, theme)
    }

    private var disconnectedContent: some View {
        VStack(spacing: 12) {
            Image(systemName: "headphones")
                .font(.system(size: 34, weight: .thin))
                .foregroundColor(palette.secondary)
            Text("No headphones connected")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(palette.secondary)
            errorText
            ConnectButton(model: model)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }

    @ViewBuilder
    private var connectedContent: some View {
        deviceHeader
        if model.hasLDACPlayback { ldacCard }
        Group { headsetControls }.disabled(model.headsetControlsUnavailable)
    }

    private var ldacCard: some View {
        LDACControl(model: model, compact: true).themedCard(compact: true)
    }

    private var deviceHeader: some View {
        HStack(spacing: 12) {
            ProductImage(deviceName: model.deviceName, size: 44)
            Text(model.deviceName)
                .font(.system(size: 15, weight: .bold))
                .foregroundColor(palette.primary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if !model.ldacEnabled && !model.codec.isEmpty {
                Text(model.codec)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundColor(palette.secondary)
                    .fixedSize()
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(palette.raised, in: Capsule())
            }
        }
    }

    @ViewBuilder
    private var headsetControls: some View {
        if model.hasDualBattery {
            HStack(spacing: 12) {
                batteryReading("Left", level: model.batteryLeft, charging: model.batteryLeftCharging)
                batteryReading("Right", level: model.batteryRight, charging: model.batteryRightCharging)
                batteryReading("Case", level: model.batteryCase, charging: model.batteryCaseCharging)
            }
            .themedCard(compact: true)
        } else if model.batteryLevel >= 0 {
            batteryReading("Battery", level: model.batteryLevel, charging: model.batteryCharging)
                .themedCard(compact: true)
        }

        AmbientModeControl(model: model)

        if model.mode == .ambientSound {
            HStack(spacing: 10) {
                Text("Level")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(palette.secondary)
                AmbientLevelSlider(model: model)
                Text("\(model.ambientLevel)")
                    .font(.system(size: 12, weight: .semibold, design: theme.isSignature ? .monospaced : .rounded))
                    .foregroundColor(palette.accentText)
                    .frame(width: 22, alignment: .trailing)
            }
            if model.focusOnVoiceAvailable {
                FocusOnVoiceSwitch(model: model)
            }
        }

        if model.supportsEqualizer || showsDevices || !model.audioOutputs.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                if model.supportsEqualizer {
                    equalizerRow
                }
                if model.supportsEqualizer && !model.audioOutputs.isEmpty {
                    Divider().background(palette.cardStroke)
                }
                if !model.audioOutputs.isEmpty {
                    soundOutputRow
                }
                if (model.supportsEqualizer || !model.audioOutputs.isEmpty) && showsDevices {
                    Divider().background(palette.cardStroke)
                }
                if showsDevices {
                    connectedDevices
                }
            }
            .themedCard(compact: true)
        }

        errorText
    }

    private func batteryReading(_ label: String, level: Int, charging: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundColor(palette.secondary)
            HStack(spacing: 5) {
                BatteryIcon(level: level, charging: charging)
                    .accessibilityHidden(true)
                Text(level < 0 ? "—" : "\(level)%")
                    .monospacedDigit()
                    .foregroundColor(level < 0 ? palette.secondary : palette.primary)
            }
            .font(.system(size: 13, weight: .semibold))
            .fixedSize()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(level < 0 ? "Unavailable" : "\(level)%\(charging ? ", charging" : "")"))
    }

    private var equalizerRow: some View {
        HStack(spacing: 8) {
            Image(systemName: "slider.vertical.3")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(palette.secondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text("Equalizer")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(palette.primary)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 8)
            Picker("Equalizer", selection: Binding(
                get: { model.eqPreset },
                set: { model.setEqualizer($0) }
            )) {
                ForEach(EQPresets.list(tenBand: model.tenBandEqualizer), id: \.1) { preset in
                    Text(preset.0).tag(preset.1)
                }
            }
            .pickerStyle(MenuPickerStyle())
            .labelsHidden()
            .frame(width: 120)
            .accentColor(palette.accent)
        }
    }

    private var connectedDevices: some View {
        let devices = model.pairedDevices.filter(\.connected).sorted { $0.slot < $1.slot }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.secondary)
                    .frame(width: 16)
                    .accessibilityHidden(true)
                Text("Devices")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.primary)
                    .lineLimit(1)
                    .fixedSize()
                Spacer(minLength: 0)
                if model.multipointBusy {
                    Text("Sending…")
                        .font(.system(size: 11))
                        .foregroundColor(palette.secondary)
                        .lineLimit(1)
                }
            }
            if devices.isEmpty {
                Text("No connected playback devices")
                    .font(.system(size: 11))
                    .foregroundColor(palette.secondary)
            }
            ForEach(devices) { device in
                playbackRow(device)
            }
            if model.hasPlaybackPinState && model.playbackPinned && !devices.contains(where: \.playback) {
                pinButton(pinned: true, title: "Unpin playback") { model.setPlaybackPinned(false) }
            }
        }
    }

    private func playbackRow(_ device: PairedDeviceInfo) -> some View {
        let pinned = device.playback && model.playbackPinned
        let name = device.displayName
        return HStack(spacing: 10) {
            Image(systemName: device.symbol)
                .font(.system(size: 13))
                .foregroundColor(device.playback ? palette.accent : palette.secondary)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(name)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundColor(palette.primary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    if device.isThisMac { Text("This Mac") }
                    if device.playback {
                        Label(pinned ? "Pinned" : "Playing", systemImage: pinned ? "lock.fill" : "speaker.wave.2.fill")
                            .foregroundColor(palette.accentText)
                    }
                }
                .font(.system(size: 11))
                .foregroundColor(palette.secondary)
            }
            Spacer(minLength: 0)
            if model.hasPlaybackPinState {
                pinButton(pinned: pinned, title: pinned ? "Unpin playback from \(name)" : "Pin playback to \(name)") {
                    if pinned {
                        model.setPlaybackPinned(false)
                    } else {
                        model.switchPlayback(to: device, fix: true)
                    }
                }
            }
        }
    }

    private func pinButton(pinned: Bool, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: pinned ? "pin.slash" : "pin")
                .labelStyle(.iconOnly)
                .font(.system(size: 12, weight: .semibold))
                .foregroundColor(pinned ? palette.accentText : palette.primary)
                .frame(width: 26, height: 26)
                .background(palette.raised, in: Circle())
                .overlay(Circle().strokeBorder(palette.cardStroke, lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(title))
        .help(title)
        .disabled(model.multipointBusy || model.ldacTransitioning)
    }

    @ViewBuilder
    private var errorText: some View {
        if let error = model.errorMessage {
            Text(error)
                .font(.system(size: 11))
                .foregroundColor(palette.danger)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
        }
    }

    private var soundOutputRow: some View {
        let current = model.audioOutputs.first(where: \.isSelected)?.name ?? "Default"
        return HStack(spacing: 8) {
            Image(systemName: "speaker.wave.2")
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(palette.secondary)
                .frame(width: 16)
                .accessibilityHidden(true)
            Text("Output")
                .font(.system(size: 13, weight: .medium))
                .foregroundColor(palette.primary)
                .lineLimit(1)
                .fixedSize()
            Spacer(minLength: 8)
            Menu {
                ForEach(model.audioOutputs) { output in
                    Button {
                        model.selectAudioOutput(output)
                    } label: {
                        if output.isSelected {
                            Label(output.name, systemImage: "checkmark")
                        } else {
                            Text(output.name)
                        }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(current)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(palette.secondary)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundColor(palette.primary)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(palette.raised, in: Capsule())
                .overlay(Capsule().strokeBorder(palette.cardStroke, lineWidth: 1))
            }
            .menuStyle(.borderlessButton)
            .frame(maxWidth: 175, alignment: .trailing)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            PopoverFooterButton(title: "Open SonyBridge", symbol: "macwindow", tint: palette.accentText, action: openWindow)
            Spacer(minLength: 0)
            PopoverFooterButton(title: "Quit", symbol: "power", tint: palette.secondary, action: quit)
        }
    }
}

private struct PopoverFooterButton: View {
    let title: String
    let symbol: String
    let tint: Color
    let action: () -> Void

    @State private var hovering = false
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let palette = theme.palette(colorScheme)
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundColor(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(hovering ? AnyShapeStyle(palette.raised) : AnyShapeStyle(Color.clear))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(PlainButtonStyle())
        .fixedSize()
        .onHover { hovering = $0 }
    }
}

struct LDACControl: View {
    private static let codecs: [SHCAudioCodec] = [.auto, .ldac, .aptXHD, .aptX, .aac, .sbcXQ, .sbc]
    private static let qualities: [SHCLDACQuality] = [.adaptive, .highest, .balanced, .connection]
    private static let sampleRates: [Double] = [0, 96000, 88200, 48000, 44100]

    @ObservedObject var model: HeadphonesModel
    var compact = false
    @Environment(\.appTheme) private var theme
    @Environment(\.colorScheme) private var colorScheme

    private var palette: Palette { theme.palette(colorScheme) }
    private var cardInset: CGFloat { compact ? 12 : 18 }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow
            formatRow

            if model.connected {
                Toggle(isOn: Binding(get: { model.smartAutoLDAC }, set: model.setSmartAutoLDAC)) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Smart Auto LDAC").font(.system(size: 12, weight: .medium))
                        Text(model.smartAutoLDAC ? model.smartStatus : "For this headset when this Mac has playback")
                            .font(.system(size: 10.5))
                            .foregroundColor(palette.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(palette.accent)
                .disabled(model.headsetControlsUnavailable || model.deviceMac.isEmpty)
                .help("Starts adaptive LDAC when this Mac has playback and the headset is the music output. May briefly reconnect Bluetooth. The headset microphone is unavailable during LDAC.")
            }

            if model.ldacEnabled {
                metricsRow
            }

            if let error = model.ldacErrorMessage {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11))
                    .foregroundColor(palette.danger)
                    .fixedSize(horizontal: false, vertical: true)
            } else if model.ldacEnabled {
                Text("Turn off high-quality audio to use the headset microphone.")
                    .font(.system(size: 10.5))
                    .foregroundColor(palette.secondary)
            }

            if shouldShowSparkline {
                bitrateChart
                    .padding(.horizontal, -cardInset)
                    .padding(.bottom, -cardInset)
                    .padding(.top, 2)
            }
        }
        .font(.system(size: 11))
        .fixedSize(horizontal: false, vertical: true)
    }

    private var headerRow: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(palette.raised)
                    .overlay(Circle().strokeBorder(palette.cardStroke, lineWidth: 1))
                Image(systemName: "waveform")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(model.ldacEnabled ? palette.accentText : palette.secondary)
            }
            .frame(width: 30, height: 30)
            .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("High-quality audio")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(palette.primary)
                HStack(spacing: 5) {
                    Circle()
                        .fill(statusDotColor)
                        .frame(width: 6.5, height: 6.5)
                    Text(statusSubtitle)
                        .foregroundColor(palette.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)

            if !model.virtualDriverInstalled && model.hasDriverPackage && !model.ldacEnabled {
                Button(action: model.openDriverInstaller) {
                    Image(systemName: "arrow.down.circle")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundColor(palette.accentText)
                        .frame(width: 22, height: 22)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Install 96 kHz Virtual Audio Driver…")
                .accessibilityLabel("Install 96 kHz Virtual Audio Driver")
            }

            Toggle("High-quality audio", isOn: Binding(get: { model.ldacEnabled }, set: { _ in model.toggleLDAC() }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .tint(palette.accent)
                .disabled(!model.canToggleLDAC)
                .help(model.ldacActionTitle)
        }
    }

    private var formatRow: some View {
        HStack(spacing: 8) {
            codecBadge
            Menu {
                Section("Codec") {
                    ForEach(Self.codecs, id: \.rawValue) { codec in
                        let supported = codec == .auto || model.supportedAudioCodecs.isEmpty || model.supportedAudioCodecs.contains(codec)
                        Button {
                            model.setAudioCodec(codec)
                        } label: {
                            let title = supported ? LDACPlayback.displayName(for: codec) : "\(LDACPlayback.displayName(for: codec)) (unsupported)"
                            if model.selectedAudioCodec == codec {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(title)
                            }
                        }
                        .disabled(!supported)
                    }
                }
                if model.showsLDACQualityMenu {
                    Section("LDAC Bitrate") {
                        ForEach(Self.qualities, id: \.rawValue) { quality in
                            Button {
                                model.setLDACQuality(quality)
                            } label: {
                                if model.ldacQuality == quality {
                                    Label(qualityTitle(quality), systemImage: "checkmark")
                                } else {
                                    Text(qualityTitle(quality))
                                }
                            }
                        }
                    }
                }
                if model.virtualDriverInstalled {
                    Section("Audio Path") {
                        Button {
                            model.setStreamMode(useVirtualDriver: false, desiredSampleRate: 0)
                        } label: {
                            if !model.useVirtualDriver {
                                Label("Process tap (Mac output)", systemImage: "checkmark")
                            } else {
                                Text("Process tap (Mac output)")
                            }
                        }
                        ForEach(Self.sampleRates, id: \.self) { rate in
                            let title = rate == 0 ? "Virtual device · Auto (up to 96 kHz)" : "Virtual device · \(String(format: "%g", rate / 1_000)) kHz"
                            Button {
                                model.setStreamMode(useVirtualDriver: true, desiredSampleRate: rate)
                            } label: {
                                if model.useVirtualDriver && model.desiredSampleRate == rate {
                                    Label(title, systemImage: "checkmark")
                                } else {
                                    Text(title)
                                }
                            }
                        }
                    }
                    if model.hasDriverPackage {
                        Button("Reinstall or Update Audio Driver…", action: model.openDriverInstaller)
                            .disabled(model.ldacEnabled)
                    }
                } else if model.hasDriverPackage {
                    Divider()
                    Button("Install 96 kHz Virtual Audio Driver…", action: model.openDriverInstaller)
                }
            } label: {
                Text(formatSummary)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(palette.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .menuStyle(.borderlessButton)
            .disabled(!model.canChangeLDACQuality)
            .accessibilityLabel("Audio format and codec")

            Spacer(minLength: 0)
        }
    }

    private var metricsRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if let bitrate = model.ldacBitrateHistory.last, case .playing = model.ldacState {
                Text("\(Int(bitrate.rounded()))")
                    .font(.system(size: 22, weight: .semibold, design: theme.isSignature ? .monospaced : .rounded))
                    .monospacedDigit()
                    .foregroundColor(palette.primary)
                Text("kbps")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundColor(palette.secondary)
            } else if case .idle = model.ldacState {
                Text("Paused")
                    .font(.system(size: 14, weight: .semibold, design: theme.isSignature ? .monospaced : .rounded))
                    .foregroundColor(palette.secondary)
            }
            Spacer(minLength: 0)
            Text(captureSummary)
                .font(.system(size: 10.5))
                .foregroundColor(palette.secondary)
                .lineLimit(1)
        }
        .help("Measured Bluetooth bitrate, including packet overhead.")
    }

    private var codecBadge: some View {
        let colors = badgeColors
        return Text(badgeTitle)
            .font(.system(size: 10.5, weight: .bold, design: .rounded))
            .foregroundColor(theme.isSignature ? palette.selectedText : .white)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Group {
                    if theme.isSignature {
                        Capsule().fill(palette.selectedFill)
                    } else {
                        Capsule().fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                    }
                }
            )
            .overlay(
                Capsule().strokeBorder(theme.isSignature ? palette.selectedStroke : .clear, lineWidth: 1)
            )
            .fixedSize()
    }

    private var badgeTitle: String {
        if let active = model.activeCodecName { return active }
        if model.smartSession { return "LDAC" }
        if model.selectedAudioCodec == .auto { return "Auto" }
        return LDACPlayback.displayName(for: model.selectedAudioCodec)
    }

    private var badgeColors: [Color] {
        let name = model.activeCodecName ?? LDACPlayback.displayName(for: model.selectedAudioCodec)
        switch name {
        case "LDAC": return [Color(hex: 0x9E52FA), Color(hex: 0xED54B3)]
        case "aptX HD": return [Color(hex: 0xFC9E2E), Color(hex: 0xF76633)]
        case "aptX": return [Color(hex: 0xFABF33), Color(hex: 0xF7872E)]
        case "AAC": return [Color(hex: 0x338CFA), Color(hex: 0x40C7ED)]
        case "SBC XQ": return [Color(hex: 0x4A9E96), Color(hex: 0x2F7E79)]
        case "SBC": return [Color(hex: 0x7A7A85), Color(hex: 0x5A5A63)]
        default: return [palette.accent, palette.accent.opacity(0.75)]
        }
    }

    private var statusDotColor: Color {
        switch model.ldacState {
        case .playing: return Color(hex: 0x34C759)
        case .idle: return Color(hex: 0x30D158).opacity(0.75)
        case .starting, .stopping: return Color(hex: 0xFF9F0A)
        case .off: return palette.secondary.opacity(0.45)
        }
    }

    private var statusSubtitle: String {
        switch model.ldacState {
        case .off: return "Off"
        case .starting: return "Starting…"
        case .playing: return "Streaming"
        case .idle: return "Connected · paused while silent"
        case .stopping: return "Returning audio to macOS…"
        }
    }

    private var formatSummary: String {
        var parts: [String] = []
        if let rate = model.ldacSampleRate {
            parts.append("\(String(format: "%g", rate / 1_000)) kHz")
            if model.activeBitsPerSample > 0 {
                parts.append("\(model.activeBitsPerSample)-bit")
            }
        } else if model.virtualDriverInstalled && model.useVirtualDriver {
            parts.append(model.desiredSampleRate > 0 ? "\(String(format: "%g", model.desiredSampleRate / 1_000)) kHz" : "Up to 96 kHz")
        } else {
            parts.append("Mac output rate")
        }
        if model.smartSession {
            parts.append("Adaptive")
        } else if model.showsLDACQualityMenu {
            parts.append(model.ldacQuality == .adaptive ? "Adaptive" : fixedBitrate(model.ldacQuality))
        }
        return parts.joined(separator: " · ")
    }

    private var captureSummary: String {
        if model.virtualDriverInstalled && model.useVirtualDriver {
            if let rate = model.ldacSampleRate {
                return "Virtual device · \(String(format: "%g", rate / 1_000)) kHz"
            }
            return "Virtual device"
        }
        if let rate = model.ldacSampleRate {
            return "Process tap · \(String(format: "%g", rate / 1_000)) kHz"
        }
        return "Process tap"
    }

    private var shouldShowSparkline: Bool {
        model.ldacEnabled && model.ldacBitrateHistory.count >= 2
    }

    private func qualityTitle(_ quality: SHCLDACQuality) -> String {
        switch quality {
        case .adaptive: return "Adaptive"
        case .highest: return "Highest quality · \(fixedBitrate(quality))"
        case .balanced: return "Balanced · \(fixedBitrate(quality))"
        default: return "More stable · \(fixedBitrate(quality))"
        }
    }

    private func fixedBitrate(_ quality: SHCLDACQuality) -> String {
        let bitrate = LDACPlayback.nominalBitrate(for: quality, sampleRate: model.ldacSampleRate ?? 0)
        return "\(bitrate) kbps"
    }

    @ViewBuilder
    private var bitrateChart: some View {
        let samples = model.ldacBitrateHistory
        let chartColors = theme.isSignature ? [palette.accent, palette.accent.opacity(0.8)] : badgeColors
        let activeOpacity: Double = {
            if case .playing = model.ldacState { return 1.0 }
            return 0.35
        }()
        if samples.count >= 2 {
            Canvas { context, size in
                let high = max(samples.max() ?? 0, 1)
                let low = min(samples.min() ?? 0, high) * 0.78
                let span = max(high * 1.08 - low, 1)
                let step = size.width / 19
                let points = samples.enumerated().map { index, rate in
                    CGPoint(x: size.width - step * CGFloat(samples.count - index - 1),
                            y: size.height - 2 - (size.height - 8) * CGFloat((rate - low) / span))
                }
                var line = Path()
                line.move(to: points[0])
                for i in 1..<points.count {
                    let prev = points[i - 1]
                    let curr = points[i]
                    let midX = (prev.x + curr.x) / 2
                    line.addCurve(to: curr, control1: CGPoint(x: midX, y: prev.y), control2: CGPoint(x: midX, y: curr.y))
                }
                var fill = line
                fill.addLine(to: CGPoint(x: size.width, y: size.height))
                fill.addLine(to: CGPoint(x: points[0].x, y: size.height))
                fill.closeSubpath()
                context.fill(fill, with: .linearGradient(
                    Gradient(colors: [chartColors[0].opacity(0.28), chartColors.last!.opacity(0.06), .clear]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                context.stroke(line, with: .linearGradient(
                    Gradient(colors: chartColors),
                    startPoint: .zero, endPoint: CGPoint(x: size.width, y: 0)),
                    style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
            }
            .frame(height: 36)
            .opacity(activeOpacity)
            .accessibilityHidden(true)
        }
    }
}
