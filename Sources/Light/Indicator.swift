import AppKit

struct FailureTransition {
    static let duration: TimeInterval = 0.24
    let from: Double
    let to: Double
    let started: TimeInterval
    func value(at time: TimeInterval) -> Double {
        let progress = min(1, max(0, (time - started) / Self.duration))
        let eased = 1 - pow(1 - progress, 3)
        return from + (to - from) * eased
    }
}

@MainActor
final class Indicator {
    private var failure: FailureTransition?
    private var spinner: FailureTransition?
    private var timer: Timer?
    private weak var button: NSStatusBarButton?
    private var spinStarted: TimeInterval = 0

    func update(button: NSStatusBarButton?, failed: Bool, transitioning: Bool, visible: Bool) {
        self.button = button
        let now = ProcessInfo.processInfo.systemUptime
        let animate = visible && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        func retarget(_ old: FailureTransition?, to target: Double) -> FailureTransition {
            if animate, let old, old.to == target { return old }
            return FailureTransition(from: animate ? old?.value(at: now) ?? target : target,
                                     to: target, started: now)
        }
        if transitioning && spinner?.to != 1 { spinStarted = now }
        failure = retarget(failure, to: failed ? 1 : 0)
        spinner = retarget(spinner, to: transitioning && !failed ? 1 : 0)
        guard visible else {
            timer?.invalidate()
            timer = nil
            return
        }
        drawFrame()
    }

    private func drawFrame() {
        guard let failure, let spinner, let button else { return }
        let now = ProcessInfo.processInfo.systemUptime
        let reduced = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        let f = reduced ? failure.to : failure.value(at: now)
        let s = reduced ? spinner.to : spinner.value(at: now)
        let phase = reduced ? 0 : ((now - spinStarted) / 1.6).truncatingRemainder(dividingBy: 1)
        button.image = image(failure: f, spinner: s, phase: phase)
        if !reduced && (f != failure.to || s != spinner.to || spinner.to == 1) {
            if timer == nil {
                let clock = Timer(timeInterval: 1 / 30.0, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.drawFrame() }
                }
                timer = clock
                RunLoop.main.add(clock, forMode: .common)
            }
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    private func image(failure: Double, spinner: Double, phase: Double) -> NSImage {
        let white = UserDefaults.standard.string(forKey: "indicatorColor") == "white"
        let healthy: NSColor = white ? .white : .systemYellow
        let color = healthy.blended(withFraction: failure, of: .systemRed) ?? .systemRed
        let image = NSImage(size: NSSize(width: 18, height: 18))
        image.lockFocus()
        defer { image.unlockFocus() }
        let rect = NSRect(x: 5, y: 5, width: 8, height: 8)
        color.withAlphaComponent(1 - spinner).setFill()
        let radius = 4 - 3 * failure
        NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
        if spinner > 0 {
            color.withAlphaComponent(spinner).setStroke()
            let arc = NSBezierPath()
            let start = 90 - 360 * phase
            let sweep = 210 - 80 * cos(2 * .pi * phase)
            arc.appendArc(withCenter: NSPoint(x: 9, y: 9), radius: 4.5,
                          startAngle: start, endAngle: start - sweep, clockwise: true)
            arc.lineWidth = 1.6
            arc.lineCapStyle = .round
            arc.stroke()
        }
        return image
    }
}
