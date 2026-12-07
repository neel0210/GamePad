import AppKit
import ApplicationServices
import Foundation

public final class PermissionsManager: ObservableObject {
    @Published public private(set) var hasAccessibility = false

    public init() {
        refresh()
    }

    public func refresh() {
        let ax = AXIsProcessTrusted()
        DispatchQueue.main.async {
            self.hasAccessibility = ax
        }
    }

    public func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        openPrivacyPane("Privacy_Accessibility")
        refresh()
    }

    public func openLocalNetworkPane() {
        openPrivacyPane("Privacy_LocalNetwork")
    }

    private func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }
}
