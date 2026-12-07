import AppKit
import ApplicationServices
import CoreGraphics
import Foundation

public final class PermissionsManager: ObservableObject {
    @Published public private(set) var hasScreenRecording = false
    @Published public private(set) var hasAccessibility = false

    public init() {
        refresh()
    }

    public func refresh() {
        let screen = CGPreflightScreenCaptureAccess()
        let ax = AXIsProcessTrusted()
        DispatchQueue.main.async {
            self.hasScreenRecording = screen
            self.hasAccessibility = ax
        }
    }

    public func requestScreenRecording() {
        _ = CGRequestScreenCaptureAccess()
        openPrivacyPane("Privacy_ScreenCapture")
        refresh()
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
