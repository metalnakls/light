import AppKit
import SystemConfiguration
import Combine
import CFNetwork

enum VPNState: Equatable {
    case unavailable, disconnected, connecting, connected, disconnecting, failed
    var description: String {
        switch self {
        case .unavailable: return "Shadowrocket VPN unavailable"
        case .disconnected: return "Disconnected"
        case .connecting: return "Connecting…"
        case .connected: return "Connected"
        case .disconnecting: return "Disconnecting…"
        case .failed: return "VPN status unavailable"
        }
    }
}

@MainActor
final class VPNController: ObservableObject {
    @Published private(set) var state: VPNState = .unavailable
    var onChange: (() -> Void)?
    private let monitoring: Bool
    private var serviceID = ""
    private var connection: SCNetworkConnection?
    private var timer: Timer?
    private var requestedAt: Date?
    private var requestedConnection: Bool?

    init(monitoring: Bool = true) {
        self.monitoring = monitoring
        guard monitoring else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    private func attachShadowrocket() {
        guard let preferences = SCPreferencesCreate(nil, "Light" as CFString, nil) else { return }
        let candidates = (SCNetworkServiceCopyAll(preferences) as? [SCNetworkService] ?? []).compactMap { service -> (id: String, connection: SCNetworkConnection)? in
            guard SCNetworkServiceGetEnabled(service),
                  (SCNetworkServiceGetName(service) as String?)?.caseInsensitiveCompare("Shadowrocket") == .orderedSame,
                  let id = SCNetworkServiceGetServiceID(service) as String?,
                  let candidate = SCNetworkConnectionCreateWithServiceID(nil, id as CFString, nil, nil),
                  SCNetworkConnectionGetStatus(candidate) != .invalid else { return nil }
            return (id, candidate)
        }
        let savedID = UserDefaults.standard.string(forKey: "vpnService")
        guard let match = candidates.first(where: { $0.id == savedID }) ?? candidates.min(by: { $0.id < $1.id }) else { return }
        serviceID = match.id
        connection = match.connection
        requestedAt = nil
        requestedConnection = nil
    }

    func refresh() {
        if monitoring && (connection.map(SCNetworkConnectionGetStatus) ?? .invalid) == .invalid {
            attachShadowrocket()
        }
        let next: VPNState
        if let connection {
            switch SCNetworkConnectionGetStatus(connection) {
            case .disconnected: next = .disconnected
            case .connecting: next = .connecting
            case .connected: next = .connected
            case .disconnecting: next = .disconnecting
            default: next = .failed
            }
        } else { next = .unavailable }
        applyStatus(next)
    }

    func applyStatus(_ next: VPNState) {
        let changed = state != next
        if changed { state = next }
        if let requestedAt, let desired = requestedConnection {
            if (desired && state == .connected) || (!desired && state == .disconnected) {
                self.requestedAt = nil
                requestedConnection = nil
            } else if Date().timeIntervalSince(requestedAt) > 30 {
                NSLog("The Shadowrocket VPN did not finish \(desired ? "connecting" : "disconnecting").")
                self.requestedAt = nil
                requestedConnection = nil
            }
        }
        if changed { onChange?() }
    }

    func toggle() {
        refresh()
        switch state {
        case .connected, .connecting: disconnect()
        case .disconnected: connect()
        default: break
        }
    }
    func connect() { request(connected: true) }
    func disconnect() { request(connected: false) }

    private func request(connected: Bool) {
        guard let connection else { return }
        guard requestedAt == nil else { return }
        let accepted = connected
            ? SCNetworkConnectionStart(connection, nil, true)
            : SCNetworkConnectionStop(connection, true)
        guard accepted else {
            NSLog("macOS could not \(connected ? "connect" : "disconnect") the Shadowrocket VPN: \(String(cString: SCErrorString(SCError())))")
            onChange?()
            return
        }
        requestedAt = Date()
        requestedConnection = connected
        refresh()
        onChange?()
    }

    var healthContext: HealthContext? {
        guard state == .connected, let connection,
              let status = SCNetworkConnectionCopyExtendedStatus(connection) as? [String: Any],
              let interface = (status["IPv4"] as? [String: Any])?["InterfaceName"] as? String
                ?? (status["IPv6"] as? [String: Any])?["InterfaceName"] as? String,
              let settings = CFNetworkCopySystemProxySettings()?.takeRetainedValue() as? [String: Any],
              let scopes = settings["__SCOPED__"] as? [String: [String: Any]],
              let scoped = scopes[interface], let proxy = HealthProxy(settings: scoped) else { return nil }
        return HealthContext(serviceID: serviceID, interface: interface, proxy: proxy)
    }

    func openShadowrocket() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.liguangming.Shadowrocket") else {
            NSLog("Shadowrocket is not installed.")
            return
        }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error { NSLog("Could not open Shadowrocket: \(error.localizedDescription)") }
        }
    }
}
