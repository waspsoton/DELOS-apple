#if os(macOS)
import AppKit
#else
import UIKit
#endif
import QuartzCore
import SwiftUI

/// The online pulse (``Motion/onlinePulse(at:)``) played by Core Animation in the render server, not by a SwiftUI timeline
/// (DELOS-apple#102): every tick of the timeline was a SwiftUI transaction that re-evaluated every glass container on the
/// screen, about 50 a second at rest. The outline is the same SwiftUI shape at each phase (``PulseOutline/shape``), sampled
/// densely over one period with the same easing and phase, so it looks exactly as the timeline drew it.
///
/// A copy drawn inside a layer effect (the edge dissolve's mirror, the hint's lifted copy) cannot show a platform view: callers
/// keep the timeline there.
struct PulseOutline {
    /// The outline at wave [0...1] in a view of [size] (points): its path, stroked with ``lineWidth``, and its opacity.
    var shape: @MainActor (_ wave: Double, _ size: CGSize) -> (path: Path, opacity: Double)
    var color: RGBA
    var lineWidth: Double

    /// Samples over one period: linear between them, closer than a frame at 60 Hz apart.
    static let samples = 160
    static let period = 2.4

    @MainActor fileprivate func animate(_ layer: CAShapeLayer, size: CGSize) {
        layer.fillColor = nil
        layer.strokeColor = CGColor(srgbRed: color.red, green: color.green, blue: color.blue, alpha: color.alpha)
        layer.lineWidth = lineWidth
        let waves = (0...Self.samples).map { Motion.easeOut(Double($0) / Double(Self.samples)) }
        let shapes = waves.map { shape($0, size) }
        let times = (0...Self.samples).map { NSNumber(value: Double($0) / Double(Self.samples)) }
        let paths = CAKeyframeAnimation(keyPath: "path")
        paths.values = shapes.map { $0.path.cgPath }
        let opacities = CAKeyframeAnimation(keyPath: "opacity")
        opacities.values = shapes.map { NSNumber(value: $0.opacity) }
        let group = CAAnimationGroup()
        for animation in [paths, opacities] {
            animation.keyTimes = times
            animation.calculationMode = .linear
            animation.duration = Self.period
        }
        group.animations = [paths, opacities]
        group.duration = Self.period
        group.repeatCount = .infinity
        group.isRemovedOnCompletion = false
        // The same phase as the timeline's (seconds since the reference date, modulo the period), so a copy matches it
        let phase = Date.now.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: Self.period)
        group.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil) - phase
        layer.path = shapes[0].path.cgPath
        layer.opacity = Float(shapes[0].opacity)
        layer.removeAllAnimations()
        layer.add(group, forKey: "pulse")
    }
}

/// Holds the shape layer and replays the animation when the size or the look changes.
@MainActor
final class PulseOutlineDriver {
    let layer = CAShapeLayer()
    private var size = CGSize.zero
    private var key: [Double] = []

    func update(_ outline: PulseOutline, size: CGSize, scale: Double) {
        layer.contentsScale = scale
        let key = [outline.color.red, outline.color.green, outline.color.blue, outline.color.alpha, outline.lineWidth]
        guard size.width > 0, size.height > 0, size != self.size || key != self.key || layer.animation(forKey: "pulse") == nil else { return }
        self.size = size
        self.key = key
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.frame = CGRect(origin: .zero, size: size)
        outline.animate(layer, size: size)
        CATransaction.commit()
    }
}

#if os(macOS)
extension PulseOutline: NSViewRepresentable {
    func makeNSView(context: Context) -> PulseOutlineView { PulseOutlineView() }
    func updateNSView(_ view: PulseOutlineView, context: Context) {
        view.outline = self
        view.refresh()
    }
}

final class PulseOutlineView: NSView {
    let driver = PulseOutlineDriver()
    var outline: PulseOutline?

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.addSublayer(driver.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() { super.layout(); refresh() }
    override func viewDidMoveToWindow() { super.viewDidMoveToWindow(); refresh() }

    func refresh() {
        guard let outline else { return }
        driver.update(outline, size: bounds.size, scale: Double(window?.backingScaleFactor ?? 1))
    }
}
#else
extension PulseOutline: UIViewRepresentable {
    func makeUIView(context: Context) -> PulseOutlineView { PulseOutlineView() }
    func updateUIView(_ view: PulseOutlineView, context: Context) {
        view.outline = self
        view.refresh()
    }
}

final class PulseOutlineView: UIView {
    let driver = PulseOutlineDriver()
    var outline: PulseOutline?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(driver.layer)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() { super.layoutSubviews(); refresh() }
    // Core Animation drops a layer's animations when its window goes away
    override func didMoveToWindow() { super.didMoveToWindow(); refresh() }

    func refresh() {
        guard let outline else { return }
        driver.update(outline, size: bounds.size, scale: window?.interfaceDisplayScale ?? 1)
    }
}
#endif
