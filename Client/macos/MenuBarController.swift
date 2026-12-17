//
//  MenuBarController.swift
//  Status-bar item: a click opens the quick-controls panel, a right-click (or control-click) the menu.
//

import AppKit
import Combine
import SwiftUI

// Installed once from AppDelegate; reads and drives the same HeadphonesModel as the window.
@objc final class MenuBarController: NSObject, NSMenuDelegate, NSPopoverDelegate {
    private static var instance: MenuBarController?

    private let model = HeadphonesModel.shared
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private let menu = NSMenu()
    private let popover = NSPopover()
    private weak var mainWindow: NSWindow?
    private var lastIconState: (connected: Bool, pinned: Bool, toolTip: String)?
    private var cancellables = Set<AnyCancellable>()

    @objc static func install() {
        guard instance == nil else { return }
        // The panel can open before the window has appeared, so don't wait for it to apply the theme.
        AppTheme.stored.applyToApp()
        instance = MenuBarController()
    }

    @objc static func finishAudioBeforeTermination() -> Bool {
        guard let model = instance?.model else { return false }
        guard model.ldacEnabled else {
            model.finishAudioBeforeTermination {}
            return false
        }
        model.finishAudioBeforeTermination {
            DispatchQueue.main.async { NSApp.reply(toApplicationShouldTerminate: true) }
        }
        return true
    }

    private override init() {
        super.init()
        menu.delegate = self
        menu.autoenablesItems = false

        let panel = NSHostingController(rootView: QuickControlsView(
            openWindow: { [weak self] in self?.popover.performClose(nil); Self.openMainWindow() },
            quit: { NSApp.terminate(nil) }
        ))
        if #available(macOS 13.0, *) { panel.sizingOptions = .preferredContentSize }
        popover.contentViewController = panel
        popover.behavior = .transient
        popover.delegate = self

        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusItemClicked(_:))
        statusItem.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateIcon()
        // objectWillChange fires before the new values land, so read them on the next main-loop turn.
        model.objectWillChange
            .sink { [weak self] _ in DispatchQueue.main.async { self?.updateIcon() } }
            .store(in: &cancellables)

        mainWindow = NSApp.windows.first(where: Self.isPrimaryWindow)
        let nc = NotificationCenter.default
        for name in [
            NSWindow.willCloseNotification,
            NSWindow.didBecomeMainNotification,
            NSWindow.didMiniaturizeNotification,
            NSWindow.didDeminiaturizeNotification,
            NSApplication.didHideNotification,
            NSApplication.didUnhideNotification,
        ] {
            nc.addObserver(self, selector: #selector(visibilityDidChange(_:)), name: name, object: nil)
        }
        DispatchQueue.main.async { [weak self] in self?.syncBitrateUIVisibility() }
    }

    private static func isPrimaryWindow(_ window: NSWindow) -> Bool {
        window.contentViewController != nil && !(window is NSPanel) && window.styleMask.contains(.closable)
    }

    @objc private func visibilityDidChange(_ notification: Notification) {
        if notification.name == NSWindow.willCloseNotification,
           let window = notification.object as? NSWindow,
           Self.isPrimaryWindow(window) {
            mainWindow = window
            DispatchQueue.main.async { [weak self] in
                if !NSApp.windows.contains(where: { Self.isPrimaryWindow($0) && $0.isVisible }) {
                    NSApp.setActivationPolicy(.accessory)
                }
                self?.syncBitrateUIVisibility()
            }
            return
        }
        DispatchQueue.main.async { [weak self] in self?.syncBitrateUIVisibility() }
    }

    private func syncBitrateUIVisibility() {
        let windowVisible = !NSApp.isHidden &&
            NSApp.windows.contains { Self.isPrimaryWindow($0) && $0.isVisible && !$0.isMiniaturized }
        model.setBitrateUIVisible(popover.isShown || windowVisible)
    }

    func popoverDidShow(_ notification: Notification) {
        syncBitrateUIVisibility()
    }

    func popoverDidClose(_ notification: Notification) {
        syncBitrateUIVisibility()
    }

    @objc private func statusItemClicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            popover.performClose(nil)
            // A status item with a menu attached never sends its action, so attach it for this click only.
            statusItem.menu = menu
            sender.performClick(nil)
            statusItem.menu = nil
        } else if popover.isShown {
            popover.performClose(nil)
        } else {
            refreshMultipointIfIdle()
            model.refreshAudioOutputs()
            if let panel = popover.contentViewController, #unavailable(macOS 13.0) {
                popover.contentSize = panel.view.fittingSize
            }
            popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    @objc static func openMainWindow() {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        let window = instance?.mainWindow ?? NSApp.windows.first(where: isPrimaryWindow)
        instance?.mainWindow = window
        window?.makeKeyAndOrderFront(nil)
        instance?.syncBitrateUIVisibility()
    }

    // Re-read so the panel or menu reflects changes made from the phone or the headset.
    private func refreshMultipointIfIdle() {
        if model.connected && !model.multipointBusy && !model.refreshingMultipoint {
            model.refreshMultipoint()
        }
    }

    private func updateIcon() {
        let symbol = model.playbackPinnedToThisMac ? "headphones.circle.fill" : "headphones"
        let device = model.playbackDevice
        let toolTip: String
        if let device = device {
            toolTip = "Playing on \(device.displayName)" + (model.playbackPinned ? " (fixed)" : "")
        } else {
            toolTip = model.connected ? model.deviceName : "SonyBridge"
        }
        let nextState = (connected: model.connected, pinned: model.playbackPinnedToThisMac, toolTip: toolTip)
        if let prev = lastIconState, prev == nextState { return }
        lastIconState = nextState

        let image = NSImage(systemSymbolName: symbol, accessibilityDescription: "SonyBridge")?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular))
        image?.isTemplate = true
        statusItem.button?.image = image
        statusItem.button?.appearsDisabled = !model.connected
        statusItem.button?.toolTip = toolTip
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        if model.connected {
            menu.addItem(disabledItem(model.deviceName))
            if model.hasPlaybackPinState {
                if model.thisMac != nil {
                    let pinned = model.playbackPinnedToThisMac
                    let pin = actionItem(pinned ? "Playback Fixed to This Mac" : "Pin Playback to This Mac", #selector(pinToThisMac))
                    pin.state = pinned ? .on : .off
                    pin.isEnabled = !pinned && !model.multipointBusy && !model.headsetControlsUnavailable
                    menu.addItem(pin)
                } else {
                    menu.addItem(disabledItem("This Mac isn't a connected device"))
                }
                if model.playbackPinned {
                    let unfix = actionItem("Unfix Playback", #selector(unfixPlayback))
                    unfix.isEnabled = !model.multipointBusy && !model.headsetControlsUnavailable
                    menu.addItem(unfix)
                }
            }
            if model.multipointBusy {
                menu.addItem(disabledItem("Sending…"))
            } else if let error = model.errorMessage {
                menu.addItem(disabledItem(error))
            }
            refreshMultipointIfIdle()
        } else {
            menu.addItem(disabledItem("No headphones connected"))
            let connect = actionItem(model.connecting ? "Connecting…" : "Connect Headphones", #selector(connectHeadphones))
            connect.isEnabled = !model.connecting
            menu.addItem(connect)
        }
        if model.hasLDACPlayback && (model.connected || model.ldacEnabled || model.ldacErrorMessage != nil) {
            menu.addItem(.separator())
            let ldac = actionItem(model.ldacActionTitle, #selector(toggleLDAC))
            ldac.isEnabled = model.canToggleLDAC
            menu.addItem(ldac)
            if let status = model.ldacStatusText ?? model.ldacErrorMessage {
                menu.addItem(disabledItem(status))
            }
        }
        menu.addItem(.separator())
        menu.addItem(actionItem("Open SonyBridge", #selector(openWindow)))
        menu.addItem(actionItem("Quit SonyBridge", #selector(quit), key: "q"))
    }

    @objc private func pinToThisMac() { model.pinPlaybackToThisMac() }
    @objc private func unfixPlayback() { model.setPlaybackPinned(false) }
    @objc private func toggleLDAC() { model.toggleLDAC() }
    @objc private func openWindow() { Self.openMainWindow() }
    @objc private func quit() { NSApp.terminate(nil) }

    @objc private func connectHeadphones() {
        NSApp.activate(ignoringOtherApps: true)
        model.connect()
    }

    private func actionItem(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    private func disabledItem(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}
