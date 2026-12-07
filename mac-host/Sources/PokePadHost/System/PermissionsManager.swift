import AppKit
import ApplicationServices
import Foundation

public final class PermissionsManager: ObservableObject {
    @Published public private(set) var hasAccessibility = false

    public init() {
        refresh()
    }

    @discardableResult
    public func refresh(logResult: Bool = false) -> Bool {
        let ax = AXIsProcessTrusted()
        DispatchQueue.main.async {
            self.hasAccessibility = ax
        }
        if logResult {
            HostLogger.shared.log(ax ? "Accessibility verified: GRANTED" : "Accessibility verified: NOT GRANTED", level: ax ? .info : .warn)
        }
        return ax
    }

    public func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        openPrivacyPane("Privacy_Accessibility")
        refresh()
    }

    public func resetOldAccessibilityEntries() {
        for bundleId in ["com.pokepad.host", "com.pokepad.host.rs"] {
            let task = Process()
            task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            task.arguments = ["reset", "Accessibility", bundleId]
            try? task.run()
            task.waitUntilExit()
        }
        HostLogger.shared.log("Reset old Accessibility TCC entries; re-enable in Settings", level: .warn)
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
