import AppKit
import SwiftUI

@MainActor
struct LightSettings: Scene {
    var body: some Scene {
        Settings {
            SettingsView()
                .resizableSettingsWindow()
                .onAppear {
                    UserDefaults.standard.set(true, forKey: "hasOpenedSettings")
                    NSApp.setActivationPolicy(.regular)
                }
                .onDisappear {
                    NSApp.setActivationPolicy(.accessory)
                }
        }
        .defaultSize(width: SettingsView.width, height: 548)
        .windowToolbarStyle(.unified(showsTitle: false))
        .windowResizability(.contentMinSize)
    }

    static func open() {
        // Invoke the Settings scene's standard Command–Comma menu command from AppKit entry points.
        guard let menu = NSApp.mainMenu?.items.first?.submenu,
              let index = menu.items.firstIndex(where: {
                  $0.keyEquivalent == "," && $0.keyEquivalentModifierMask == .command
              }) else { return }
        NSApp.setActivationPolicy(.regular)
        menu.performActionForItem(at: index)
        NSApp.activate(ignoringOtherApps: true)
    }
}

struct SettingsView: View {
    static let width: CGFloat = 440

    @ObservedObject private var login = LoginItem.shared
    @ObservedObject private var hotkeys = Hotkeys.shared
    @AppStorage("indicatorMode") private var indicatorMode = "dot"
    @AppStorage("pulseInterval") private var pulseInterval = 20.0
    @AppStorage("pulseDuration") private var pulseDuration = 3.0
    @AppStorage("pulseEasing") private var pulseEasing = "smooth"
    @AppStorage("indicatorColor") private var indicatorColor = "yellow"

    var body: some View {
        Form {
            loginFeedback
            shortcuts
            appearance
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .softScrollEdges()
        .navigationTitle("Light")
        .background(SettingsTitleBar())
        .frame(width: Self.width)
    }

    @ViewBuilder private var loginFeedback: some View {
        if login.status == .requiresApproval || login.error != nil {
            Section {
                if login.status == .requiresApproval {
                    Button("Open Login Items…") { login.openApprovalSettings() }
                }
                if let error = login.error { Text(error).foregroundStyle(.red) }
            }
        }
    }

    private var shortcuts: some View {
        Section("Keyboard Shortcuts") {
            LabeledContent("Toggle VPN") {
                ShortcutRecorder(title: "Toggle VPN shortcut", combination: hotkeys.toggleKey) { hotkeys.set($0, opening: false) }.frame(width: 160)
            }
            LabeledContent("Open Shadowrocket") {
                ShortcutRecorder(title: "Open Shadowrocket shortcut", combination: hotkeys.openKey) { hotkeys.set($0, opening: true) }.frame(width: 160)
            }
            if let error = hotkeys.error { Text(error).foregroundStyle(.red) }
        }
    }

    private var appearance: some View {
        Section("Appearance") {
            Picker("Mode", selection: $indicatorMode) {
                Text("Dot").tag("dot")
                Text("Pulse").tag("pulse")
            }.pickerStyle(.segmented)
            Picker("Color", selection: $indicatorColor) {
                Text("Yellow").tag("yellow")
                Text("White").tag("white")
            }
            if indicatorMode == "pulse" {
                Stepper("Pulse every \(Int(pulseInterval)) seconds", value: $pulseInterval, in: 5...60, step: 1)
                Slider(value: $pulseDuration, in: 1...5, step: 0.25) {
                    Text("Sweep duration")
                } minimumValueLabel: { Text("1s") } maximumValueLabel: { Text("5s") }
                .accessibilityValue("\(pulseDuration) seconds")
                Picker("Easing", selection: $pulseEasing) {
                    Text("Smooth").tag("smooth")
                    Text("Linear").tag("linear")
                }
            }
        }
    }
}

// The Settings scene uses a centered preferences toolbar. Install a unified
// toolbar for the title and switch while SwiftUI continues to own the window.
private struct SettingsTitleBar: NSViewRepresentable {
    func makeNSView(context: Context) -> Attachment { Attachment() }
    func updateNSView(_ view: Attachment, context: Context) { view.scheduleSizing() }

    final class Attachment: NSView, NSToolbarDelegate {
        private static let titleID = NSToolbarItem.Identifier("light-title")
        private static let loginID = NSToolbarItem.Identifier("launch-at-login")
        private let toolbar = NSToolbar(identifier: "light-settings")
        // Room for the first section heading and roughly two rows.
        private static let minimumVisibleHeight: CGFloat = 144
        private weak var document: NSView?
        private var sizeObservations: [NSKeyValueObservation] = []
        private var fittedHeight: CGFloat?
        private var sizingScheduled = false

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if let window, window !== newWindow {
                sizeObservations = []
                if let document {
                    NotificationCenter.default.removeObserver(self, name: NSView.frameDidChangeNotification, object: document)
                }
                document = nil
                fittedHeight = nil
                if window.toolbar === toolbar { window.toolbar = nil }
            }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.toolbar !== toolbar else { return }
            toolbar.displayMode = .iconOnly
            if #available(macOS 15, *) { toolbar.allowsDisplayModeCustomization = false }
            toolbar.delegate = self
            window.toolbar = toolbar
            window.toolbarStyle = .unified
            window.titleVisibility = .hidden
            // SwiftUI may write its own constraints when restoring or laying out the scene.
            sizeObservations = [\NSWindow.contentMinSize, \.contentMaxSize].map { keyPath in
                window.observe(keyPath) { [weak self] _, _ in
                    MainActor.assumeIsolated { self?.scheduleSizing() }
                }
            }
            scheduleSizing()
        }

        override func layout() {
            super.layout()
            scheduleSizing()
        }

        @objc func scheduleSizing() {
            guard window != nil, !sizingScheduled else { return }
            sizingScheduled = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.sizingScheduled = false
                self.fitWindow()
            }
        }

        private func fitWindow() {
            guard let window else { return }
            if document == nil, let content = window.contentView,
               let document = scrollView(in: content)?.documentView {
                self.document = document
                document.postsFrameChangedNotifications = true
                NotificationCenter.default.addObserver(self, selector: #selector(documentResized(_:)),
                    name: NSView.frameDidChangeNotification, object: document)
            }
            guard let document, document.frame.height > 0 else { return }

            let frame = window.frame
            let chrome = frame.height - window.contentLayoutRect.height
            let minimum = CGSize(width: SettingsView.width, height: ceil(Self.minimumVisibleHeight + chrome))
            let maximum = CGSize(width: SettingsView.width, height: max(minimum.height, ceil(document.frame.height + chrome)))
            let wasFitted = fittedHeight.map { frame.height >= $0 } ?? true
            let height = wasFitted ? maximum.height : min(max(frame.height, minimum.height), maximum.height)
            fittedHeight = maximum.height

            let contentMinimum = window.contentRect(forFrameRect: CGRect(origin: .zero, size: minimum)).size
            let contentMaximum = window.contentRect(forFrameRect: CGRect(origin: .zero, size: maximum)).size
            if window.contentMinSize != contentMinimum { window.contentMinSize = contentMinimum }
            if window.contentMaxSize != contentMaximum { window.contentMaxSize = contentMaximum }
            if frame.width != maximum.width || frame.height != height {
                window.setFrame(CGRect(x: frame.midX - maximum.width / 2, y: frame.maxY - height,
                                       width: maximum.width, height: height), display: false)
            }
        }

        @objc private func documentResized(_ notification: Notification) { scheduleSizing() }

        private func scrollView(in view: NSView) -> NSScrollView? {
            if let scroll = view as? NSScrollView { return scroll }
            return view.subviews.lazy.compactMap { self.scrollView(in: $0) }.first
        }

        func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            [Self.titleID, .flexibleSpace, Self.loginID, .space]
        }

        func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
            toolbarDefaultItemIdentifiers(toolbar)
        }

        func toolbar(_ toolbar: NSToolbar, itemForItemIdentifier identifier: NSToolbarItem.Identifier,
                     willBeInsertedIntoToolbar flag: Bool) -> NSToolbarItem? {
            let item = NSToolbarItem(itemIdentifier: identifier)
            switch identifier {
            case Self.titleID:
                item.label = "Light"
                item.isNavigational = true
                item.view = NSHostingView(rootView: HStack {
                    Text("Light").font(.headline)
                    Image(systemName: "circle.fill")
                        .font(.caption2)
                        .foregroundStyle(Color(nsColor: .systemYellow))
                        .accessibilityHidden(true)
                }
                .accessibilityAddTraits(.isHeader))
            case Self.loginID:
                item.label = "Launch at Login"
                item.view = NSHostingView(rootView: LaunchAtLoginSwitch())
            default:
                return nil
            }
            item.isBordered = false
            return item
        }
    }
}

private struct LaunchAtLoginSwitch: View {
    @ObservedObject private var login = LoginItem.shared

    var body: some View {
        Toggle("Launch at Login", isOn: Binding(get: { login.enabled }, set: login.setEnabled))
            .toggleStyle(.switch)
            .controlSize(.small)
            .labelsHidden()
            .help("Launch at Login")
    }
}

private extension View {
    @ViewBuilder func resizableSettingsWindow() -> some View {
        if #available(macOS 15.0, *) {
            windowResizeBehavior(.enabled).windowMinimizeBehavior(.enabled)
        } else {
            self
        }
    }

    @ViewBuilder func softScrollEdges() -> some View {
        if #available(macOS 26, *) { scrollEdgeEffectStyle(.soft, for: .all) } else { self }
    }
}
