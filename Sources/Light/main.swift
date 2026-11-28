import AppKit
import Foundation
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let vpn = VPNController()
    private var statusItem: NSStatusItem!
    private let pulse = Pulse()
    private var hiding = false
    private let indicator = Indicator()
    private let health = TunnelHealth()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        LoginItem.shared.start()
        Updates.shared.start()
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = statusItem.button {
            button.imagePosition = .imageOnly
            button.target = self
            button.action = #selector(clicked)
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        vpn.onChange = { [weak self] in self?.health.refresh(); self?.updateStatus() }
        health.onChange = { [weak self] in self?.updateStatus() }
        health.start(vpn: vpn)
        NSAppleEventManager.shared().setEventHandler(self, andSelector: #selector(handleURL(event:replyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass), andEventID: AEEventID(kAEGetURL))
        Hotkeys.shared.onToggle = { [weak self] in self?.vpn.toggle() }
        Hotkeys.shared.onOpen = { [weak self] in self?.vpn.openShadowrocket() }
        Hotkeys.shared.start()
        NotificationCenter.default.addObserver(self, selector: #selector(preferencesChanged),
            name: UserDefaults.didChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(screensChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        updateStatus()
        if !UserDefaults.standard.bool(forKey: "hasOpenedSettings") { showSettings() }
    }

    @objc private func clicked() {
        if NSApp.currentEvent?.type == .rightMouseUp || NSApp.currentEvent?.modifierFlags.contains(.control) == true {
            showStatusMenu()
        } else { vpn.disconnect() }
    }

    private func showStatusMenu() {
        guard let button = statusItem.button else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(withTitle: "Settings…", action: #selector(showSettings), keyEquivalent: "").target = self
        let check = menu.addItem(withTitle: "Check for Updates…", action: #selector(checkForUpdates), keyEquivalent: "")
        check.target = self
        check.isEnabled = Updates.shared.canCheck
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Light", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "").target = NSApp
        let bottom = button.isFlipped ? button.bounds.maxY : button.bounds.minY
        menu.popUp(positioning: nil, at: NSPoint(x: button.bounds.minX, y: bottom), in: button)
    }

    @objc private func checkForUpdates() { Updates.shared.check() }

    @objc private func showSettings() {
        // Let SwiftUI finish installing the application menu during a cold launch.
        DispatchQueue.main.async { LightSettings.open() }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc private func handleURL(event: NSAppleEventDescriptor, replyEvent: NSAppleEventDescriptor) {
        guard let raw = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: raw), url.scheme?.lowercased() == "light" else { return }
        switch url.host?.lowercased() {
        case "on": vpn.connect()
        case "off": vpn.disconnect()
        case "toggle": vpn.toggle()
        case "shadowrocket": vpn.openShadowrocket()
        case "settings": showSettings()
        default: break
        }
    }

    @objc private func preferencesChanged() {
        // Defaults can be written from background queues.
        DispatchQueue.main.async { [weak self] in self?.updateStatus() }
    }
    @objc private func screensChanged() { pulse.screensChanged() }

    func updateStatus() {
        let failed = vpn.state == .failed || health.failed
        let pulseMode = UserDefaults.standard.string(forKey: "indicatorMode") == "pulse"
        var pulseState = PulseState.off
        if pulseMode {
            switch vpn.state {
            case .connecting, .disconnecting: pulseState = .connecting
            case .connected: pulseState = failed ? .timeout : .connected
            case .failed: pulseState = .timeout
            default: break
            }
        }
        pulse.update(pulseState, options: PulseOptions())
        let visible = vpn.state != .disconnected && vpn.state != .unavailable && pulseState != .connected
        setVisible(visible, fade: vpn.state == .disconnected)
        indicator.update(button: statusItem.button, failed: failed,
                         transitioning: vpn.state == .connecting || vpn.state == .disconnecting, visible: visible)
        switch vpn.state {
        case .connecting: statusItem.button?.toolTip = "VPN connecting"
        case .disconnecting: statusItem.button?.toolTip = "VPN disconnecting"
        default: statusItem.button?.toolTip = failed ? "VPN timeout" : "VPN"
        }
        statusItem.button?.setAccessibilityLabel("VPN: \(vpn.state.description). \(vpn.state == .connected ? health.detail : "") Click to disconnect; right-click for settings.")
    }

    private func setVisible(_ visible: Bool, fade: Bool) {
        guard let button = statusItem.button else { return }
        if visible || !fade || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            hiding = false
            button.alphaValue = 1
            if statusItem.isVisible != visible { statusItem.isVisible = visible }
        } else if statusItem.isVisible && !hiding {
            hiding = true
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.18
                button.animator().alphaValue = 0
            } completionHandler: { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.hiding, self.vpn.state == .disconnected else { return }
                    self.statusItem.isVisible = false
                    self.hiding = false
                    button.alphaValue = 1
                }
            }
        }
    }

}

private struct LightScenes: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        LightSettings()
            .commands { UpdateCommands() }
    }
}

private struct UpdateCommands: Commands {
    @ObservedObject private var updates = Updates.shared

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("Check for Updates…") { updates.check() }
                .disabled(!updates.canCheck)
        }
    }
}

@main
enum LightApp {
    @MainActor static func main() {
        // Exercise dyld and all linked frameworks without creating windows or touching the VPN.
        if CommandLine.arguments.contains("--self-check") {
            print("Light runtime loaded")
            return
        }
        if CommandLine.arguments.contains("--login-status") {
            let login = LoginItem.shared
            print("Launch at Login: \(login.enabled ? "enabled" : "disabled"); status=\(login.status.rawValue)")
            return
        }
        LightScenes.main()
    }
}

