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
        func mountSettings() -> NSHostingController<SettingsView> {
            let host = NSHostingController(rootView: SettingsView(vpn: vpn, health: health))
            let minimum = host.sizeThatFits(in: NSSize(width: 268, height: 79))
            precondition(minimum.width >= 620 && minimum.height >= 460,
                         "Settings must require a usable minimum size")
            host.view.frame.size = NSSize(width: 768, height: 590)
            host.view.layoutSubtreeIfNeeded()
            return host
        }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 768, height: 590),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: true)
        autoreleasepool { window.contentViewController = mountSettings() }
        vpn.applyStatus(.connected)

        func drain() {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.0001))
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
        print("Passed: bounded settings memory and SwiftUI minimum size")
    }
}
