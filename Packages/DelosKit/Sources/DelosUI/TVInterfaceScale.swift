import SwiftUI
#if canImport(UIKit)
import UIKit

/// Pixels per point for a Core Animation layer that draws interface content: 1 on Apple TV, whose interface is drawn at 1×
/// (``TVInterfaceScale``), else the screen's scale. On a 4K TV the screen's scale is 2 while the interface is 1: a layer that
/// kept `UIScreen.scale` rasterized and held four times the pixels for nothing (`AmbientMetalView`, `PulseOutlineView`).
extension UIWindow {
    var interfaceDisplayScale: Double {
        #if os(tvOS)
        1
        #else
        Double(screen.scale)
        #endif
    }
}
#endif

#if os(tvOS)

/// Apple TV draws the interface at 1080p (1×) on a 4K TV and the TV scales it up (owner, 2026-12-21, DELOS-apple#102: the 4K
/// interface could not keep its frame rate, and a TV is watched from afar; the Mac's 1× in Info.plist is the same choice). The
/// window's display scale is overridden, so SwiftUI rasterizes its text, shapes and effects at 1×. The stream's video is not
/// affected: ``VideoSurface`` sizes its drawable by the screen's native scale, so a stream stays 4K.
struct TVInterfaceScale: UIViewRepresentable {
    func makeUIView(context: Context) -> Probe { Probe() }
    func updateUIView(_ view: Probe, context: Context) {}

    final class Probe: UIView {
        override func didMoveToWindow() {
            super.didMoveToWindow()
            // Reading an override that is not set throws: ask whether it is there first
            guard let window, !window.traitOverrides.contains(UITraitDisplayScale.self) else { return }
            window.traitOverrides.displayScale = 1
        }
    }
}
#endif

extension View {
    /// The interface drawn at 1× on Apple TV (``TVInterfaceScale``); elsewhere nothing.
    public func tvInterfaceScale() -> some View {
        #if os(tvOS)
        environment(\.displayScale, 1)
            .background(TVInterfaceScale().frame(width: 0, height: 0).allowsHitTesting(false))
        #else
        self
        #endif
    }
}
