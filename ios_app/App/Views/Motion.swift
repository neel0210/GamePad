#if os(iOS)
import SwiftUI
import UIKit

/// Shared motion tokens across iPhone and iPad.
/// SwiftUI springs retarget from current value & velocity on interruption.
enum Motion {
    static let small = Animation.spring(response: 0.30, dampingFraction: 0.90)
    static let large = Animation.spring(response: 0.50, dampingFraction: 0.92)
    static let press = Animation.spring(response: 0.16, dampingFraction: 1.0)
    static let fade = Animation.easeOut(duration: 0.20)
    static let reducedFade = Animation.easeOut(duration: 0.15)
    static let pressScale: CGFloat = 0.97
    static let skeletonGateNs: UInt64 = 200_000_000
    static let staggerSecs: Double = 0.05

    static func selectionTick() {
        let gen = UISelectionFeedbackGenerator()
        gen.selectionChanged()
    }
}

/// Immediate 0.97 press-down scale (no release delay); falls back to opacity fade when Reduce Motion is enabled.
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && isEnabled && !reduceMotion ? Motion.pressScale : 1.0)
            .opacity(
                !isEnabled
                    ? 0.45
                    : (configuration.isPressed && reduceMotion ? 0.72 : 1.0)
            )
            .animation(reduceMotion ? Motion.reducedFade : Motion.press, value: configuration.isPressed)
    }
}
#endif
