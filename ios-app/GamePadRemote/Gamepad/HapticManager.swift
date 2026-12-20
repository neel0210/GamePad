import Foundation
import UIKit

public enum HapticManager {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)

    public static func prepare() {
        light.prepare()
        medium.prepare()
        soft.prepare()
    }

    public static func trigger(disabled: Bool, strength: Double) {
        guard !disabled else { return }
        let clamped = max(0.1, min(1.0, strength))
        let generator: UIImpactFeedbackGenerator
        if clamped < 0.35 {
            generator = soft
        } else if clamped < 0.65 {
            generator = light
        } else if clamped < 0.88 {
            generator = medium
        } else {
            generator = heavy
        }
        generator.impactOccurred(intensity: CGFloat(clamped))
    }
}
