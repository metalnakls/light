import AppKit
import Darwin
import SwiftUI

// Offline integration test: no AppDelegate, VPN monitoring, probes, hotkeys,
// login registration, or updater startup. Only synthetic model changes.
@main
struct MemoryChecks {
    @MainActor static func main() {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let vpn = VPNController(monitoring: false)
        let health = TunnelHealth()
        let defaultsName = "Light.Settings.Check.\(UUID())"
        let defaults = UserDefaults(suiteName: defaultsName)!
        defer { defaults.removePersistentDomain(forName: defaultsName) }
        defaults.set("dot", forKey: "indicatorMode")
        let host = NSHostingController(rootView: SettingsView().defaultAppStorage(defaults))
        host.sizingOptions = .minSize
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 768, height: 590),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: true)
        window.contentViewController = host
        vpn.applyStatus(.connected)

        func drain() {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.0001))
        }
        func findSwitch(in view: NSView) -> NSSwitch? {
            if let control = view as? NSSwitch { return control }
            return view.subviews.lazy.compactMap { findSwitch(in: $0) }.first
        }
        func settleLayout() {
            window.contentView?.superview?.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.04))
            window.contentView?.superview?.layoutSubtreeIfNeeded()
        }
        settleLayout()
        let dotSize = window.frame.size
        precondition(dotSize.width == 440 && window.maxSize == dotSize, "Settings must open at its fitted maximum: \(dotSize), \(window.maxSize)")
        precondition(window.minSize.width == 440 && window.minSize.height < dotSize.height,
                     "Settings must resize vertically only: \(window.minSize)")
        defaults.set("pulse", forKey: "indicatorMode")
        settleLayout()
        let pulseSize = window.frame.size
        precondition(pulseSize.height > dotSize.height && pulseSize == window.maxSize,
                     "A fully expanded window must refit when Pulse adds controls: \(pulseSize), \(window.maxSize)")
        for height in [window.minSize.height, pulseSize.height] {
            window.setFrame(NSRect(origin: window.frame.origin, size: NSSize(width: 440, height: height)), display: false)
            settleLayout()
            precondition(window.frame.height == height, "The selected height must survive layout")
            precondition(window.toolbarStyle == .unified)
            precondition(window.toolbar?.displayMode == .iconOnly, "The title bar must not add captions")
            let items = window.toolbar!.items
            let expectedItems: [NSToolbarItem.Identifier] = [.init("light-title"), .flexibleSpace, .init("launch-at-login"), .space]
            precondition(items.map(\.itemIdentifier) == expectedItems)
            precondition(!items[0].isBordered && !items[2].isBordered, "The title and switch must not get toolbar borders")
            let titleView = items[0].view!
            let title = titleView.convert(titleView.bounds, to: nil)
            guard let loginSwitch = findSwitch(in: items[2].view!) else {
                preconditionFailure("The toolbar must contain the native login switch")
            }
            let toggle = loginSwitch.convert(loginSwitch.bounds, to: nil)
            let zoomButton = window.standardWindowButton(.zoomButton)!
            let trafficLights = zoomButton.convert(zoomButton.bounds, to: nil)
            let titleBarHeight = window.frame.height - window.contentLayoutRect.maxY
            precondition(titleBarHeight >= 44, "The unified title bar must have room around its controls: \(titleBarHeight)")
            precondition(title.minX >= trafficLights.maxX && title.midX < window.frame.width / 3,
                         "The title must sit just right of the traffic lights: \(title), \(trafficLights)")
            let trailingInset = window.frame.width - toggle.maxX
            precondition(trailingInset > 4 && abs(toggle.midY - title.midY) < 3,
                         "The login switch must leave room for the native toolbar spacer: \(trailingInset) points")
            precondition(abs(title.midY - trafficLights.midY) < 4,
                         "The title and traffic lights must share the same row: \(title), \(trafficLights)")
        }
        func footprint() -> Int64 {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            precondition(result == KERN_SUCCESS)
            return Int64(info.phys_footprint)
        }
        // Exercise steady polling with settings loaded, then real changes while closed.
        for closed in [false, true] {
            if closed { window.contentViewController = nil }
            var baseline: Int64 = 0
            for batch in 0..<4 {
                for index in 0..<1000 {
                    autoreleasepool {
                        vpn.applyStatus(closed && index % 2 == 0 ? .disconnected : .connected)
                        health.publish(failed: closed && index % 2 == 0,
                                       detail: closed ? "Offline test \(index % 2)" : "Connected")
                        drain()
                    }
                }
                let memory = footprint()
                print("\(closed ? "closed changes" : "unchanged polls") batch=\(batch) footprint=\(memory)")
                fflush(stdout)
                if batch == 0 { baseline = memory }
                if batch == 3 {
                    precondition(memory - baseline < 4 * 1024 * 1024,
                                 "Settings observation memory grows across repeated updates")
                }
            }
        }
        print("Passed: title-bar geometry, bounded settings memory, and SwiftUI minimum size")
    }
}
