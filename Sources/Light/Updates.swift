import AppKit
import Combine
import Sparkle

@MainActor
final class Updates: ObservableObject {
    static let shared = Updates()
    @Published private(set) var canCheck = false
    private let controller = SPUStandardUpdaterController(startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil)
    private var observation: NSKeyValueObservation?

    func start() {
        #if !DEBUG
        let updater = controller.updater
        // Restore the policy for preferences saved by earlier builds. Sparkle also
        // accepts -SUEnableAutomaticChecks NO for the current process.
        let arguments = UserDefaults.standard.volatileDomain(forName: UserDefaults.argumentDomain)
        if arguments["SUEnableAutomaticChecks"] == nil && !updater.automaticallyChecksForUpdates {
            updater.automaticallyChecksForUpdates = true
        }
        if updater.automaticallyChecksForUpdates && !updater.automaticallyDownloadsUpdates {
            updater.automaticallyDownloadsUpdates = true
        }
        do {
            try updater.start()
            if updater.automaticallyChecksForUpdates {
                updater.checkForUpdatesInBackground()
            }
        } catch {
            NSLog("Could not start update checks: \(error.localizedDescription)")
            return
        }
        observation = updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { updater, _ in
            Task { @MainActor in self.canCheck = updater.canCheckForUpdates }
        }
        #endif
    }
    func check() {
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
    }
}
