import AppKit
import QuartzCore

enum PulseState { case off, connected, connecting, timeout }

struct PulseOptions: Equatable {
    let interval: Double
    let duration: Double
    let easing: String
    let white: Bool

    init(_ defaults: UserDefaults = .standard) {
        interval = min(60, max(5, defaults.object(forKey: "pulseInterval") as? Double ?? 20))
        duration = min(5, max(1, defaults.object(forKey: "pulseDuration") as? Double ?? 3))
        easing = defaults.string(forKey: "pulseEasing") ?? "smooth"
        white = defaults.string(forKey: "indicatorColor") == "white"
    }
}

@MainActor
private final class PulseStrip {
    let panel: NSPanel
    private let light = CAGradientLayer()
    private var lastColor: NSColor?
    init(screen: NSScreen) {
        let height = max(30, screen.safeAreaInsets.top + 12)
        let width = screen.frame.width
        let frame = CGRect(x: screen.frame.minX, y: screen.frame.maxY - height, width: width, height: height)
        panel = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel],
                        backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.ignoresMouseEvents = true
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let view = NSView(frame: CGRect(origin: .zero, size: frame.size))
        panel.contentView = view
        view.wantsLayer = true
        let top = height - 2
        // AppKit exposes the camera housing's safe regions, but no public corner radius.
        let corner: CGFloat = screen.safeAreaInsets.top > 0 ? 14 : 5
        let contour = CGMutablePath()
        contour.move(to: CGPoint(x: 2, y: top - corner))
        contour.addQuadCurve(to: CGPoint(x: 2 + corner, y: top), control: CGPoint(x: 2, y: top))
        if let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea,
           screen.safeAreaInsets.top > 0 {
            let l = left.maxX - screen.frame.minX
            let r = right.minX - screen.frame.minX
            let bottom = top - screen.safeAreaInsets.top
            contour.addLine(to: CGPoint(x: l - 6, y: top))
            contour.addCurve(to: CGPoint(x: l + 10, y: bottom),
                             control1: CGPoint(x: l + 3, y: top), control2: CGPoint(x: l - 5, y: bottom))
            contour.addLine(to: CGPoint(x: r - 10, y: bottom))
            contour.addCurve(to: CGPoint(x: r + 6, y: top),
                             control1: CGPoint(x: r + 5, y: bottom), control2: CGPoint(x: r - 3, y: top))
        }
        contour.addLine(to: CGPoint(x: width - 2 - corner, y: top))
        contour.addQuadCurve(to: CGPoint(x: width - 2, y: top - corner), control: CGPoint(x: width - 2, y: top))
        let mask = CALayer()
        mask.frame = view.bounds
        for (lineWidth, alpha) in [(12.0, 0.04), (8.0, 0.09), (5.0, 0.19), (2.0, 0.65)] {
            let band = CAShapeLayer()
            band.path = contour
            band.lineWidth = lineWidth
            band.strokeColor = NSColor.white.withAlphaComponent(alpha).cgColor
            band.fillColor = nil
            band.lineCap = .round
            mask.addSublayer(band)
        }
        view.layer?.mask = mask
        light.bounds = CGRect(x: 0, y: 0, width: width * 0.48, height: height)
        light.startPoint = CGPoint(x: 0, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 0.5)
        view.layer?.addSublayer(light)
        panel.orderFrontRegardless()
    }

    func draw(position: Double, opacity: Double, color: NSColor) {
        if color != lastColor {
            let clear = color.withAlphaComponent(0).cgColor
            let soft = color.withAlphaComponent(0.32).cgColor
            light.colors = [clear, soft, color.cgColor, soft, clear]
            lastColor = color
        }
        light.position = CGPoint(x: panel.frame.width * position, y: panel.frame.height / 2)
        light.opacity = Float(opacity)
    }
}

struct PulseLeg {
    var started: TimeInterval
    var duration: TimeInterval
    var easing: String
    var reverse = false

    func fraction(at now: TimeInterval) -> Double {
        min(1, max(0, (now - started) / duration))
    }

    func position(at now: TimeInterval) -> Double {
        let t = fraction(at: now)
        let progress = easing == "linear" ? t : t * t * (3 - 2 * t)
        return reverse ? 1 - progress : progress
    }
}

@MainActor
final class Pulse {
    private var strips: [PulseStrip] = []
    private var state = PulseState.off
    private var options = PulseOptions()
    private var frameTimer: Timer?
    private var wakeTimer: Timer?
    private var leg = PulseLeg(started: 0, duration: 3, easing: "smooth")
    private var red = FailureTransition(from: 0, to: 0, started: 0)
    private var opacity = 0.0
    private var lastFrame = 0.0
    private var clock: Double { ProcessInfo.processInfo.systemUptime }

    func update(_ next: PulseState, options: PulseOptions) {
        guard state != next || self.options != options else { return }
        let previous = state
        state = next
        self.options = options
        if next == .off {
            wakeTimer?.invalidate()
            wakeTimer = nil
            return
        }
        let target = next == .timeout ? 1.0 : 0.0
        if target != red.to {
            red = FailureTransition(from: frameTimer == nil ? target : red.value(at: clock), to: target, started: clock)
        }
        if frameTimer == nil {
            if previous != next { begin() } else { scheduleNext() }
        }
    }

    func screensChanged() {
        strips.forEach { $0.panel.orderOut(nil) }
        strips = frameTimer == nil ? [] : NSScreen.screens.map(PulseStrip.init)
    }

    private func begin() {
        wakeTimer?.invalidate()
        wakeTimer = nil
        opacity = 0
        lastFrame = clock
        leg = PulseLeg(started: lastFrame, duration: options.duration, easing: options.easing)
        let timer = Timer(timeInterval: 1 / 30.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.draw() }
        }
        frameTimer = timer
        screensChanged()
        draw()
        RunLoop.main.add(timer, forMode: .common)
    }

    private func draw() {
        let now = clock
        let t = leg.fraction(at: now)
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let position = reduced ? 0.5 : leg.position(at: now)
        let transferring = now - red.started < FailureTransition.duration
        let linger = state == .connecting || transferring
        let desired = state == .off ? 0 : linger ? 1 : min(1, (1 - t) * 8)
        let step = max(0, now - lastFrame) / 0.18
        opacity += max(-step, min(step, desired - opacity))
        lastFrame = now
        let base: NSColor = options.white ? .white : .systemYellow
        let color = base.blended(withFraction: red.value(at: clock), of: .systemRed) ?? base
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for strip in strips { strip.draw(position: position, opacity: opacity, color: color) }
        CATransaction.commit()
        if state == .off {
            if opacity == 0 { stopFrames() }
            return
        }
        guard t >= 1 else { return }
        if linger {
            leg = PulseLeg(started: now, duration: options.duration, easing: options.easing,
                           reverse: !leg.reverse)
        } else if opacity <= 0.001 {
            stopFrames()
            scheduleNext()
        }
    }

    private func stopFrames() {
        frameTimer?.invalidate()
        frameTimer = nil
        strips.forEach { $0.panel.orderOut(nil) }
        strips.removeAll()
    }

    private func scheduleNext() {
        wakeTimer?.invalidate()
        let delay = max(0.05, leg.started + options.interval - clock)
        let timer = Timer(timeInterval: delay, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.begin() }
        }
        wakeTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}
