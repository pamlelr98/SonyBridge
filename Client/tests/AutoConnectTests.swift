import Foundation

// Drive the same output-change callback as Core Audio without depending on hardware.
final class MacAudioRouting {
    struct Output: Equatable { let name: String }
    private var pendingHandoff = false
    func rememberHandoff(from output: UInt32, headsetAddress: String) {
        pendingHandoff = true
        Self.musicOutput = false
    }
    func cancelHandoff() { pendingHandoff = false }
    func restoreHandoff(headsetAddress: String) {
        if pendingHandoff { Self.musicOutput = true }
        cancelHandoff()
    }
    static var musicOutput = false
    func isMusicOutput(_ address: String) -> Bool { Self.musicOutput }
    static var outputChanged: (() -> Void)?
    func observeOutputChanges(_ handler: @escaping () -> Void) { Self.outputChanged = handler }
    func availableOutputs() -> [Output] { [] }
    func selectOutput(_ output: Output) -> Bool { false }
    func sync(headsetAddress: String, pinnedElsewhere: Bool) {}
}

@main
struct AutoConnectTests {
    static func wait(_ seconds: TimeInterval) {
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
    }

    static func main() {
        for name in ["WF-1000XM5", "Sony ULT WEAR", "LinkBuds S", "WH-XB910N", "MDR-XB950BT"] {
            precondition(SHCAutoConnectName(name))
        }
        for name in ["XBOX Controller", "MULTI", "LE_WF-1000XM5", ""] {
            precondition(!SHCAutoConnectName(name))
        }
        let address = "01-02-03-04-05-06"
        let other = "11-12-13-14-15-16"
        let model = HeadphonesModel.shared
        if let scenario = CommandLine.arguments.dropFirst().first {
            setConnectedHeadsets([])
            wait(0.1)
            switch scenario {
            case "smart":
                UserDefaults.standard.removeObject(forKey: "SmartAutoLDAC.01:02:03:04:05:06")
                setConnectedHeadsets([address])
                emitBluetoothChange(address, true)
                wait(1.8)
                precondition(model.connected && !model.smartAutoLDAC)
                model.setSmartAutoLDAC(true)
                defer { model.setSmartAutoLDAC(false) }
                model.refreshMultipoint()
                precondition(audioStarts() == 0, "Unknown playback source")
                setPlaybackSource(2)
                MacAudioRouting.musicOutput = true
                model.refreshMultipoint()
                precondition(audioStarts() == 0, "Do not steal the phone's playback")
                MacAudioRouting.musicOutput = false
                setPlaybackSource(1)
                model.refreshMultipoint()
                precondition(audioStarts() == 0, "Wrong Mac output")
                MacAudioRouting.musicOutput = true
                failNextSourceRead()
                model.refreshMultipoint()
                precondition(audioStarts() == 0, "Stale playback status")
                model.refreshMultipoint()
                precondition(model.ldacEnabled && audioStarts() == 1)
                emitBluetoothChange(address, false)
                emitBluetoothChange(address, true)
                model.refreshMultipoint()
                precondition(audioStarts() == 1, "Takeover opened another session")
                setPlaybackSource(2)
                model.refreshMultipoint()
                precondition(!model.ldacEnabled && !MacAudioRouting.musicOutput, "Release audio to phone")
                setPlaybackSource(1)
                model.refreshMultipoint()
                precondition(audioStarts() == 2, "Confirmed Mac playback should resume")
                model.toggleLDAC()
                model.refreshMultipoint()
                precondition(!model.ldacEnabled && audioStarts() == 2, "Manual stop was undone")
                model.setSmartAutoLDAC(false)
                failNextAudioStart()
                model.setSmartAutoLDAC(true)
                model.refreshMultipoint()
                precondition(!model.ldacEnabled && audioStarts() == 3, "Automatic failures must not loop")
                model.setSmartAutoLDAC(false)
                model.setSmartAutoLDAC(true)
                precondition(model.ldacEnabled && audioStarts() == 4)
                failStreamingSession(address)
                model.refreshMultipoint()
                precondition(!model.ldacEnabled && audioStarts() == 4, "Engine handback rearmed takeover")
                model.setSmartAutoLDAC(false)
                model.setSmartAutoLDAC(true)
                simulateOutputChange(true)
                MacAudioRouting.outputChanged?()
                simulateOutputChange(false)
                model.refreshMultipoint()
                precondition(!model.ldacEnabled && audioStarts() == 5, "External output change was undone")
                model.disconnect()
                setConnectedHeadsets([other])
                emitBluetoothChange(other, true)
                wait(1.8)
                precondition(!model.smartAutoLDAC, "Opt-in leaked to a different headset")
                model.disconnect()
                setConnectedHeadsets([address])
                emitBluetoothChange(address, true)
                wait(1.8)
                precondition(model.smartAutoLDAC, "Headset preference was lost")
            case "manual":
                setConnectedHeadsets([address])
                emitBluetoothChange(address, true)
                model.connect()
                wait(2)
                precondition(model.connected, "Manual failure lost pending discovery")
            case "late":
                emitBluetoothChange(address, true)
                wait(1.8)
                setConnectedHeadsets([address])
                wait(2.1)
                precondition(model.connected, "Discovery timer could not schedule its own follow-up")
            case "missed":
                setConnectedHeadsets([address])
                emitBluetoothChange(address, true)
                wait(1.8)
                precondition(model.connected)
                setConnectedHeadsets([])
                dropControlLink()
                // No disconnect callback. The connection watcher sees the empty snapshot.
                wait(3.4)
                setConnectedHeadsets([address])
                emitBluetoothChange(address, true)
                wait(1.8)
                precondition(model.connected, "New session inherited a stale cooldown")
            default: fatalError("Unknown scenario")
            }
            print("Auto-connect passed (\(scenario))")
            return
        }
        setConnectedHeadsets([address])
        wait(0.1)
        precondition(model.connected && model.deviceMac == address, "No automatic connection at launch")
        model.disconnect()
        MacAudioRouting.outputChanged?()
        wait(1.8)
        precondition(!model.connected && controlAttempts() == 1, "Manual disconnect must be respected")

        // The system has already reconnected by the time both events reach the main queue.
        emitBluetoothChange(address, false)
        emitBluetoothChange(address, true)
        wait(1.8)
        precondition(model.connected, "Missed a fast Bluetooth reconnect")
        emitBluetoothChange(address, true)
        precondition(controlAttempts() == 2, "Duplicate notification reopened a live session")

        model.disconnect()
        setConnectedHeadsets([address, other])
        emitBluetoothChange(other, true)
        wait(1.8)
        precondition(model.deviceMac == other && model.connected, "Ignored a second headset")
        dropControlLink()
        wait(1.8)
        MacAudioRouting.outputChanged?()
        precondition(!model.connected && controlAttempts() == 3, "Unstable link bypassed retry delay")
        emitBluetoothChange(other, false)
        setConnectedHeadsets([])
        MacAudioRouting.outputChanged?()
        precondition(!model.connected && !model.connecting, "No headset should leave the app idle")
        setConnectedHeadsets([other])
        failNextControlAttempt()
        emitBluetoothChange(other, true)
        emitBluetoothChange(other, true)
        MacAudioRouting.outputChanged?()
        wait(1.8)
        precondition(!model.connected && controlAttempts() == 4, "Failure triggered a retry storm")
        emitBluetoothChange(other, false)
        emitBluetoothChange(other, true)
        wait(1.8)
        precondition(model.connected && controlAttempts() == 5, "New Bluetooth session kept old delay")
        // macOS Bluetooth panel disconnects the physical link while the model is live.
        setConnectedHeadsets([])
        dropControlLink()
        emitBluetoothChange(other, false)
        wait(1.8)
        precondition(!model.connected)
        setConnectedHeadsets([other])
        failNextControlAttempt()
        emitBluetoothChange(other, true)
        MacAudioRouting.outputChanged?()
        wait(0.5)
        precondition(controlAttempts() == 5, "Core Audio bypassed the Bluetooth settling delay")
        wait(3.5)
        precondition(model.connected && controlAttempts() == 7, "Panel reconnect waited for the full cooldown")
        model.disconnect()
        model.finishAudioBeforeTermination {}
        setConnectedHeadsets([address])
        emitBluetoothChange(address, true)
        MacAudioRouting.outputChanged?()
        wait(1.8)
        precondition(!model.connected && controlAttempts() == 7, "Reconnected while quitting")
        print("Auto-connect tests passed")
    }
}
