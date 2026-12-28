#if os(macOS)
import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation

public enum PermissionStatus: Equatable, Sendable {
    case granted
    case missing
    case waiting(String)
    case blocked(String)

    public var isOk: Bool {
        if case .granted = self { return true }
        return false
    }

    public var badgeLabel: String {
        switch self {
        case .granted: return "Active"
        case .missing: return "Missing"
        case .waiting(let msg): return msg
        case .blocked: return "Blocked"
        }
    }
}

public enum PermissionFixAction: String, Sendable {
    case grantAccessibility
    case relaunchApp
    case grantInputMonitoring
    case openLocalNetwork
    case resetTcc
    case runHardCheck
}

public struct PermissionCheckItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let status: PermissionStatus
    public let fixLabel: String?
    public let action: PermissionFixAction?

    public init(
        id: String,
        title: String,
        detail: String,
        status: PermissionStatus,
        fixLabel: String? = nil,
        action: PermissionFixAction? = nil
    ) {
        self.id = id
        self.title = title
        self.detail = detail
        self.status = status
        self.fixLabel = fixLabel
        self.action = action
    }
}

public struct HardCheckReport: Equatable, Sendable {
    public let checks: [PermissionCheckItem]
    public let missingTitles: [String]
    public let loopbackLatencyMs: Double?
    public let loopbackVerified: Bool
    public let loopbackDetail: String
    public let checkedAt: Date

    public var allPassed: Bool {
        missingTitles.isEmpty
    }
}

private final class LoopbackProbeBox: @unchecked Sendable {
    let magic: Int64
    let done = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    var received = false
    var tapCreated = true
    var runLoop: CFRunLoop?

    init(magic: Int64) {
        self.magic = magic
    }

    func markTapFailed() {
        lock.lock()
        tapCreated = false
        lock.unlock()
        done.signal()
    }

    func didTapCreate() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return tapCreated
    }

    func markReceived() {
        lock.lock()
        let already = received
        received = true
        let rl = runLoop
        lock.unlock()
        if !already {
            done.signal()
            if let rl {
                CFRunLoopStop(rl)
            }
        }
    }

    func attachRunLoop(_ rl: CFRunLoop) {
        lock.lock()
        runLoop = rl
        let already = received
        lock.unlock()
        if already {
            CFRunLoopStop(rl)
        }
    }
}

public final class PermissionsManager: ObservableObject, @unchecked Sendable {
    @Published public private(set) var hasAccessibility: Bool = false
    @Published public private(set) var hasPostEvent: Bool = false
    @Published public private(set) var hasListenEvent: Bool = false
    @Published public private(set) var isSecureInputActive: Bool = false
    @Published public private(set) var bonjourReady: Bool = false
    @Published public private(set) var udpBound: Bool = false
    @Published public private(set) var networkSettled: Bool = false
    @Published public private(set) var localNetworkIssue: String?
    @Published public private(set) var isRunningHardCheck: Bool = false
    @Published public private(set) var hardCheckReport: HardCheckReport

    public var onAccessibilityGranted: (() -> Void)?
    public var onAllPermissionsReady: (() -> Void)?

    private var pollTimer: Timer?
    private var appActiveObserver: NSObjectProtocol?
    private var tccObserver: NSObjectProtocol?
    private var wasReadyBefore: Bool
    private var lastLoggedSummary: String?
    private var lastLoopbackLatencyMs: Double?
    private var lastLoopbackVerified = false
    private var lastLoopbackDetail = "Pending HID tap check"
    private var hardCheckSeq: UInt64 = 0
    private let probeQueue = DispatchQueue(label: "com.gamepad.host.hardcheck", qos: .userInitiated)

    public init() {
        let ax = Self.queryAccessibilityTrusted()
        let post = CGPreflightPostEventAccess()
        let listen = CGPreflightListenEventAccess()
        let secure = IsSecureEventInputEnabled()

        self.hasAccessibility = ax
        self.hasPostEvent = post
        self.hasListenEvent = listen
        self.isSecureInputActive = secure
        self.wasReadyBefore = false

        self.hardCheckReport = Self.buildReport(
            ax: ax,
            post: post,
            listen: listen,
            secure: secure,
            bonjourReady: false,
            udpBound: false,
            networkSettled: false,
            localNetworkIssue: nil,
            loopbackVerified: false,
            loopbackLatencyMs: nil,
            loopbackDetail: "Pending HID tap check"
        )

        setupObservers()
        if !(ax && post && listen && !secure) {
            startUntrustedPolling()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            self?.runHardCheck(interactive: false)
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

    public var missingChecks: [PermissionCheckItem] {
        hardCheckReport.checks.filter { !$0.status.isOk }
    }

    public var shortMissingNames: [String] {
        var names: [String] = []
        if !hasAccessibility { names.append("Accessibility") }
        if hasAccessibility && !hasPostEvent { names.append("Relaunch Required") }
        if !hasListenEvent { names.append("Input Monitoring") }
        if localNetworkIssue != nil || (networkSettled && (!bonjourReady || !udpBound)) {
            names.append("Local Network")
        }
        if isSecureInputActive { names.append("Secure Input") }
        if names.isEmpty && !hardCheckReport.loopbackVerified {
            names.append("HID Loopback")
        }
        return names
    }

    public var summaryText: String {
        if isRunningHardCheck {
            return "Verifying permissions…"
        }
        if hardCheckReport.allPassed {
            if let ms = hardCheckReport.loopbackLatencyMs {
                return String(format: "Verified · HID %.0f ms", ms)
            }
            return "All permissions active"
        }
        let short = shortMissingNames
        return short.isEmpty ? "Permissions pending" : "Missing: \(short.joined(separator: ", "))"
    }

    public func updateNetworkHealth(bonjourReady: Bool, udpBound: Bool, issue: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.bonjourReady = bonjourReady
            self.udpBound = udpBound
            self.networkSettled = true
            self.localNetworkIssue = issue
            self.rebuildPublishedReport()
        }
    }

    @discardableResult
    public func refresh(logResult: Bool = false, runHardProbe: Bool = false) -> Bool {
        let ax = Self.queryAccessibilityTrusted()
        let post = CGPreflightPostEventAccess()
        let listen = CGPreflightListenEventAccess()
        let secure = IsSecureEventInputEnabled()

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let prevAx = self.hasAccessibility
            let prevAll = self.wasReadyBefore

            self.hasAccessibility = ax
            self.hasPostEvent = post
            self.hasListenEvent = listen
            self.isSecureInputActive = secure

            if !ax || !post || !listen || secure {
                self.lastLoopbackVerified = false
                self.lastLoopbackLatencyMs = nil
                if !ax {
                    self.lastLoopbackDetail = "Grant Accessibility first"
                } else if !post {
                    self.lastLoopbackDetail = "Relaunch app to activate PostEvent"
                } else if !listen {
                    self.lastLoopbackDetail = "Grant Input Monitoring to verify tap"
                } else {
                    self.lastLoopbackDetail = "Blocked by Secure Input in another app"
                }
            }

            self.rebuildPublishedReport()
            let nowAll = self.hardCheckReport.allPassed
            self.wasReadyBefore = nowAll

            if ax && !prevAx {
                HostLogger.shared.log("Accessibility permission granted")
                self.onAccessibilityGranted?()
            }
            if nowAll && !prevAll {
                self.onAllPermissionsReady?()
            }
            if ax && post && listen && !secure && self.localNetworkIssue == nil && self.lastLoopbackVerified {
                self.stopPolling()
            } else {
                self.startUntrustedPolling()
            }
        }

        if logResult {
            HostLogger.shared.log(
                "Perms AX=\(ax) PostEvent=\(post) InputMon=\(listen) SecureInput=\(secure)",
                level: (ax && post && listen && !secure) ? .info : .warn
            )
        }
        if runHardProbe {
            runHardCheck(interactive: false)
        }
        return ax && post
    }

    public func runHardCheck(interactive: Bool = true) {
        if interactive {
            let axNow = Self.queryAccessibilityTrusted()
            let postNow = CGPreflightPostEventAccess()
            let listenNow = CGPreflightListenEventAccess()
            if !axNow {
                requestAccessibility()
                return
            }
            if !postNow {
                _ = CGRequestPostEventAccess()
            }
            if !listenNow {
                requestInputMonitoring()
                return
            }
        }

        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.isRunningHardCheck = true
            self.hardCheckSeq &+= 1
            let seq = self.hardCheckSeq

            self.probeQueue.async { [weak self] in
                guard let self else { return }
                let ax = Self.queryAccessibilityTrusted()
                let post = CGPreflightPostEventAccess()
                let listen = CGPreflightListenEventAccess()
                let secure = IsSecureEventInputEnabled()
                let probe = Self.performLiveEventLoopback(
                    ax: ax,
                    post: post,
                    listen: listen,
                    secure: secure,
                    allowTapProbe: interactive || (ax && post && listen)
                )

                DispatchQueue.main.async { [weak self] in
                    guard let self, seq == self.hardCheckSeq else { return }
                    self.isRunningHardCheck = false
                    self.hasAccessibility = ax
                    self.hasPostEvent = post
                    self.hasListenEvent = listen
                    self.isSecureInputActive = secure
                    self.lastLoopbackVerified = probe.verified
                    self.lastLoopbackLatencyMs = probe.latencyMs
                    self.lastLoopbackDetail = probe.detail
                    self.rebuildPublishedReport()

                    let ready = self.hardCheckReport.allPassed
                    if ready && !self.wasReadyBefore {
                        self.onAccessibilityGranted?()
                        self.onAllPermissionsReady?()
                    }
                    self.wasReadyBefore = ready
                    if ready {
                        self.stopPolling()
                    } else {
                        self.startUntrustedPolling()
                    }

                    let summary = "\(self.summaryText) (\(probe.detail))"
                    if interactive || self.lastLoggedSummary != summary {
                        self.lastLoggedSummary = summary
                        HostLogger.shared.log("Hard check: \(summary)", level: ready ? .info : .warn)
                    }
                }
            }
        }
    }

    public func performFix(_ action: PermissionFixAction) {
        switch action {
        case .grantAccessibility:
            requestAccessibility()
        case .relaunchApp:
            relaunchApp()
        case .grantInputMonitoring:
            requestInputMonitoring()
        case .openLocalNetwork:
            openLocalNetworkPane()
        case .resetTcc:
            resetOldAccessibilityEntries()
        case .runHardCheck:
            runHardCheck(interactive: true)
        }
    }

    public func fixFirstMissing() {
        if let firstAction = missingChecks.first(where: { $0.action != nil })?.action {
            performFix(firstAction)
        } else {
            runHardCheck(interactive: true)
        }
    }

    public func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
        _ = CGRequestPostEventAccess()
        openPrivacyPane("Privacy_Accessibility")
        startUntrustedPolling()
        refresh()
    }

    public func requestInputMonitoring() {
        _ = CGRequestListenEventAccess()
        openPrivacyPane("Privacy_ListenEvent")
        startUntrustedPolling()
        refresh()
    }

    public func relaunchApp() {
        let bundleURL = Bundle.main.bundleURL
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: bundleURL, configuration: cfg) { _, _ in
            DispatchQueue.main.async {
                NSApplication.shared.terminate(nil)
            }
        }
    }

    public func resetOldAccessibilityEntries() {
        var ids: [String] = ["com.gamepad.host", "com.gamepad.host.rs"]
        if let current = Bundle.main.bundleIdentifier, !ids.contains(current) {
            ids.append(current)
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            for service in ["Accessibility", "PostEvent", "ListenEvent"] {
                for bundleId in ids {
                    let task = Process()
                    task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                    task.arguments = ["reset", service, bundleId]
                    try? task.run()
                    task.waitUntilExit()
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                HostLogger.shared.log("Reset TCC entries (Accessibility, PostEvent, ListenEvent) — grant in Settings", level: .warn)
                let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(opts)
                self.openPrivacyPane("Privacy_Accessibility")
                self.startUntrustedPolling()
                self.refresh(runHardProbe: false)
            }
        }
    }

    public func openLocalNetworkPane() {
        openPrivacyPane("Privacy_LocalNetwork")
    }

    private func openPrivacyPane(_ anchor: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(anchor)") {
            NSWorkspace.shared.open(url)
        }
    }

    private func rebuildPublishedReport() {
        hardCheckReport = Self.buildReport(
            ax: hasAccessibility,
            post: hasPostEvent,
            listen: hasListenEvent,
            secure: isSecureInputActive,
            bonjourReady: bonjourReady,
            udpBound: udpBound,
            networkSettled: networkSettled,
            localNetworkIssue: localNetworkIssue,
            loopbackVerified: lastLoopbackVerified,
            loopbackLatencyMs: lastLoopbackLatencyMs,
            loopbackDetail: lastLoopbackDetail
        )
    }

    private func setupObservers() {
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refresh(runHardProbe: false)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                self?.refresh(runHardProbe: true)
            }
        }

        tccObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                self?.refresh(runHardProbe: true)
            }
        }
    }

    private func startUntrustedPolling() {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pollTimer == nil else { return }
            let timer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
                self?.refresh(runHardProbe: true)
            }
            timer.tolerance = 0.3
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

    public static func queryAccessibilityTrusted() -> Bool {
        let noPrompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: false] as CFDictionary
        return AXIsProcessTrustedWithOptions(noPrompt) && AXIsProcessTrusted()
    }

    public static func buildReport(
        ax: Bool,
        post: Bool,
        listen: Bool,
        secure: Bool,
        bonjourReady: Bool,
        udpBound: Bool,
        networkSettled: Bool = true,
        localNetworkIssue: String?,
        loopbackVerified: Bool,
        loopbackLatencyMs: Double?,
        loopbackDetail: String
    ) -> HardCheckReport {
        let netStatus: PermissionStatus
        let netDetail: String
        if let localNetworkIssue {
            netStatus = .blocked(localNetworkIssue)
            netDetail = localNetworkIssue
        } else if !networkSettled {
            netStatus = .waiting("Starting")
            netDetail = "Starting Bonjour and UDP 47890 listener…"
        } else if !bonjourReady || !udpBound {
            netStatus = .missing
            netDetail = !udpBound ? "UDP port 47890 failed to bind" : "Bonjour discovery offline"
        } else {
            netStatus = .granted
            netDetail = "Bonjour & UDP 47890 listening"
        }

        let postStatus: PermissionStatus = post ? .granted : (ax ? .blocked("Relaunch needed") : .waiting("Needs AX"))
        let postDetail = post
            ? "WindowServer event posting active"
            : (ax ? "Accessibility enabled — relaunch app to apply PostEvent" : "Unlocked automatically once Accessibility is granted")
        let postFixLabel: String? = post ? nil : (ax ? "Relaunch" : nil)
        let postFixAction: PermissionFixAction? = post ? nil : (ax ? .relaunchApp : nil)

        let loopbackStatus: PermissionStatus
        if loopbackVerified {
            loopbackStatus = .granted
        } else if ax && post && listen && !secure {
            loopbackStatus = .blocked("Failed")
        } else {
            loopbackStatus = .waiting("Pending")
        }

        let items: [PermissionCheckItem] = [
            PermissionCheckItem(
                id: "accessibility",
                title: "Accessibility",
                detail: "Send keystrokes & mouse input to games",
                status: ax ? .granted : .missing,
                fixLabel: ax ? nil : "Grant",
                action: ax ? nil : .grantAccessibility
            ),
            PermissionCheckItem(
                id: "post_event",
                title: "HID Event Injection",
                detail: postDetail,
                status: postStatus,
                fixLabel: postFixLabel,
                action: postFixAction
            ),
            PermissionCheckItem(
                id: "input_monitoring",
                title: "Input Monitoring",
                detail: "Global emergency hotkey & live tap check",
                status: listen ? .granted : .missing,
                fixLabel: listen ? nil : "Grant",
                action: listen ? nil : .grantInputMonitoring
            ),
            PermissionCheckItem(
                id: "local_network",
                title: "Local Network",
                detail: netDetail,
                status: netStatus,
                fixLabel: netStatus.isOk ? nil : "Open Settings",
                action: netStatus.isOk ? nil : .openLocalNetwork
            ),
            PermissionCheckItem(
                id: "secure_input",
                title: "Secure Keyboard Entry",
                detail: secure ? "Close password prompt / Terminal Secure Entry" : "No app blocking keyboard events",
                status: secure ? .blocked("Blocked") : .granted,
                fixLabel: secure ? "Re-check" : nil,
                action: secure ? .runHardCheck : nil
            ),
            PermissionCheckItem(
                id: "hid_loopback",
                title: "Live HID Pipeline (Hard Check)",
                detail: loopbackDetail,
                status: loopbackStatus,
                fixLabel: (!loopbackVerified && ax && post && listen && !secure) ? "Reset TCC" : nil,
                action: (!loopbackVerified && ax && post && listen && !secure) ? .resetTcc : nil
            )
        ]

        let missing = items.filter { !$0.status.isOk }.map(\.title)
        return HardCheckReport(
            checks: items,
            missingTitles: missing,
            loopbackLatencyMs: loopbackLatencyMs,
            loopbackVerified: loopbackVerified,
            loopbackDetail: loopbackDetail,
            checkedAt: Date()
        )
    }

    private static func performLiveEventLoopback(
        ax: Bool,
        post: Bool,
        listen: Bool,
        secure: Bool,
        allowTapProbe: Bool
    ) -> (verified: Bool, latencyMs: Double?, detail: String) {
        if !ax {
            return (false, nil, "Waiting for Accessibility")
        }
        if !post {
            return (false, nil, "Accessibility granted — relaunch app to apply PostEvent")
        }
        if secure {
            return (false, nil, "Blocked by Secure Event Input in another app")
        }
        guard let src = CGEventSource(stateID: .hidSystemState) else {
            return (false, nil, "Failed to allocate CGEventSource")
        }
        guard CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_A), keyDown: true) != nil else {
            return (false, nil, "Failed to construct CGEvent")
        }
        if !listen {
            return (false, nil, "Waiting for Input Monitoring")
        }
        if !allowTapProbe {
            return (false, nil, "Pending HID tap check")
        }

        let startNs = DispatchTime.now().uptimeNanoseconds
        let magic = Int64.random(in: 0x1000_0000_0000...Int64.max - 1)
        let box = LoopbackProbeBox(magic: magic)
        let threadDone = DispatchSemaphore(value: 0)

        let tapThread = Thread {
            let retainedPtr = Unmanaged.passRetained(box).toOpaque()
            defer {
                Unmanaged<LoopbackProbeBox>.fromOpaque(retainedPtr).release()
                threadDone.signal()
            }
            let mask: CGEventMask = (1 << CGEventType.mouseMoved.rawValue)
            guard let tap = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .listenOnly,
                eventsOfInterest: mask,
                callback: { _, type, event, userInfo in
                    if type == .mouseMoved, let userInfo {
                        let b = Unmanaged<LoopbackProbeBox>.fromOpaque(userInfo).takeUnretainedValue()
                        if event.getIntegerValueField(.eventSourceUserData) == b.magic {
                            b.markReceived()
                        }
                    }
                    return Unmanaged.passUnretained(event)
                },
                userInfo: retainedPtr
            ) else {
                box.markTapFailed()
                return
            }
            guard let runLoopSrc = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0) else {
                CFMachPortInvalidate(tap)
                box.markTapFailed()
                return
            }
            let rl = CFRunLoopGetCurrent()!
            CFRunLoopAddSource(rl, runLoopSrc, .commonModes)
            CGEvent.tapEnable(tap: tap, enable: true)
            box.attachRunLoop(rl)
            CFRunLoopRunInMode(.defaultMode, 0.32, false)
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        tapThread.start()
        usleep(20_000)

        let pos = CGEvent(source: src)?.location ?? CGPoint(x: 100, y: 100)
        if let marker = CGEvent(mouseEventSource: src, mouseType: .mouseMoved, mouseCursorPosition: pos, mouseButton: .left) {
            marker.setIntegerValueField(.eventSourceUserData, value: magic)
            marker.post(tap: .cghidEventTap)
        }

        _ = box.done.wait(timeout: .now() + .milliseconds(350))
        _ = threadDone.wait(timeout: .now() + .milliseconds(450))
        let elapsedMs = Double(DispatchTime.now().uptimeNanoseconds - startNs) / 1_000_000.0

        if !box.didTapCreate() {
            return (false, nil, "CGEvent.tapCreate denied — Reset TCC and re-grant")
        }
        if box.received {
            return (true, elapsedMs, String(format: "HID event delivered end-to-end in %.1f ms", elapsedMs))
        }
        return (false, nil, "Posted HID event dropped by macOS — Reset TCC & relaunch")
    }
}
#endif
