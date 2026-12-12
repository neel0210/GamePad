import AppKit
import ApplicationServices
import Foundation

public final class PermissionsManager: ObservableObject, @unchecked Sendable {
    @Published public private(set) var hasAccessibility = false
    public var onAccessibilityGranted: (() -> Void)?

    private var pollTimer: Timer?
    private var appActiveObserver: NSObjectProtocol?
    private var tccObserver: NSObjectProtocol?
    private var settledUntrusted = false
    private var launchSettled = false

    public init() {
        let initial = Self.queryAccessibilityTrusted()
        self.hasAccessibility = true
        self.launchSettled = initial
        setupObservers()
        if !initial {
            // Delay initial banner until WindowServer/TCC settles after app launch.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                guard let self else { return }
                self.launchSettled = true
                self.refresh()
            }
        }
    }

    deinit {
        stopPolling()
        if let appActiveObserver {
            NotificationCenter.default.removeObserver(appActiveObserver)
        }
        if let tccObserver {
            DistributedNotificationCenter.default().removeObserver(tccObserver)
        }
    }

    @discardableResult
    public func refresh(logResult: Bool = false) -> Bool {
        let ax = Self.queryAccessibilityTrusted()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            if ax {
                self.launchSettled = true
                if !self.hasAccessibility {
                    self.hasAccessibility = true
                }
                self.stopPolling()
                if self.settledUntrusted {
                    self.settledUntrusted = false
                    HostLogger.shared.log("Accessibility permission granted")
                    self.onAccessibilityGranted?()
                }
            } else if self.launchSettled {
                if self.hasAccessibility {
                    self.hasAccessibility = false
                }
                self.settledUntrusted = true
                self.startUntrustedPolling()
            }
        }
        if logResult {
            HostLogger.shared.log(
                ax ? "Accessibility verified: GRANTED" : "Accessibility verified: NOT GRANTED",
                level: ax ? .info : .warn
            )
        }
        return ax
    }

    public func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        openPrivacyPane("Privacy_Accessibility")
        startUntrustedPolling()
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
        startUntrustedPolling()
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

    private func setupObservers() {
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refresh()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.refresh()
            }
        }

        tccObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.refresh()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                self?.refresh()
            }
        }
    }

    private func startUntrustedPolling() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pollTimer == nil, !self.hasAccessibility else { return }
            let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                self?.refresh()
            }
            timer.tolerance = 0.25
            self.pollTimer = timer
        }
    }

    private func stopPolling() {
        if Thread.isMainThread {
            pollTimer?.invalidate()
            pollTimer = nil
        } else {
            DispatchQueue.main.async { [weak self] in
                self?.pollTimer?.invalidate()
                self?.pollTimer = nil
            }
        }
    }

    private static func queryAccessibilityTrusted() -> Bool {
        let noPrompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary
        if AXIsProcessTrustedWithOptions(noPrompt) || AXIsProcessTrusted() {
            return true
        }
        var focused: CFTypeRef?
        let err = AXUIElementCopyAttributeValue(
            AXUIElementCreateSystemWide(),
            kAXFocusedApplicationAttribute as CFString,
            &focused
        )
        return err == .success && focused != nil
    }
}
