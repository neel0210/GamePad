import AppKit
import ApplicationServices
import Carbon.HIToolbox
import CoreGraphics
import Foundation
import Security

public enum PermissionStatus: Equatable, Sendable {
    case granted
    case missing
    case blocked(String)
    case checking

    public var isOk: Bool {
        if case .granted = self { return true }
        return false
    }
}

public enum PermissionFixAction: String, Sendable {
    case grantAccessibility
    case grantPostEvent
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
    @Published public private(set) var bonjourReady: Bool = true
    @Published public private(set) var udpBound: Bool = true
    @Published public private(set) var localNetworkIssue: String?
    @Published public private(set) var isRunningHardCheck: Bool = false
    @Published public private(set) var hardCheckReport: HardCheckReport

    public var onAccessibilityGranted: (() -> Void)?
    public var onAllPermissionsReady: (() -> Void)?

    private var pollTimer: Timer?
    private var appActiveObserver: NSObjectProtocol?
    private var tccObserver: NSObjectProtocol?
    private var wasReadyBefore: Bool
    private var lastLoopbackLatencyMs: Double?
    private var lastLoopbackVerified = false
    private var lastLoopbackDetail = "Pending live HID probe"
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
        self.wasReadyBefore = ax && post && listen && !secure

        self.hardCheckReport = Self.buildReport(
            ax: ax,
            post: post,
            listen: listen,
            secure: secure,
            bonjourReady: true,
            udpBound: true,
            localNetworkIssue: nil,
            loopbackVerified: false,
            loopbackLatencyMs: nil,
            loopbackDetail: "Pending live HID probe"
        )

        setupObservers()
        if !self.wasReadyBefore {
            startUntrustedPolling()
        }
        runHardCheck(interactive: false)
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

    public var summaryText: String {
        if isRunningHardCheck {
            return "Checking permissions…"
        }
        if hardCheckReport.allPassed {
            if let ms = hardCheckReport.loopbackLatencyMs {
                return String(format: "All perms + HID OK (%.0f ms)", ms)
            }
            return "All permissions OK"
        }
        return "Missing: \(hardCheckReport.missingTitles.joined(separator: ", "))"
    }

    public func updateNetworkHealth(bonjourReady: Bool, udpBound: Bool, issue: String?) {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.bonjourReady = bonjourReady
            self.udpBound = udpBound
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

            if !ax || !post || !listen {
                self.lastLoopbackVerified = false
                self.lastLoopbackLatencyMs = nil
                self.lastLoopbackDetail = "Blocked until Accessibility, Post Event, and Input Monitoring are granted"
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
            if ax && post && listen && !secure && self.localNetworkIssue == nil {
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
                let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
                _ = AXIsProcessTrustedWithOptions(opts)
            }
            if !postNow {
                _ = CGRequestPostEventAccess()
            }
            if !listenNow {
                _ = CGRequestListenEventAccess()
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
                let probe = Self.performLiveEventLoopback(ax: ax, post: post, listen: listen, secure: secure, allowTapProbe: interactive || (ax && post && listen))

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
                    if interactive || !ready {
                        HostLogger.shared.log(
                            "Hard check: \(self.summaryText) (\(probe.detail))",
                            level: ready ? .info : .warn
                        )
                    }
                }
            }
        }
    }

    public func performFix(_ action: PermissionFixAction) {
        switch action {
        case .grantAccessibility:
            requestAccessibility()
        case .grantPostEvent:
            requestPostEvent()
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
        if let firstAction = missingChecks.first?.action {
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

    public func requestPostEvent() {
        _ = CGRequestPostEventAccess()
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(opts)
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

    public func resetOldAccessibilityEntries() {
        var ids: [String] = ["com.gamepad.host", "com.gamepad.host.rs"]
        if let current = Bundle.main.bundleIdentifier, !ids.contains(current) {
            ids.append(current)
        }
        for service in ["Accessibility", "PostEvent", "ListenEvent"] {
            for bundleId in ids {
                let task = Process()
                task.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                task.arguments = ["reset", service, bundleId]
                try? task.run()
                task.waitUntilExit()
            }
        }
        HostLogger.shared.log("Reset Accessibility, PostEvent & Input Monitoring TCC entries — re-enable in System Settings", level: .warn)
        openPrivacyPane("Privacy_Accessibility")
        startUntrustedPolling()
        refresh(runHardProbe: false)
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.refresh(runHardProbe: true)
            }
        }

        tccObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.accessibility.api"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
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
        } else if !bonjourReady || !udpBound {
            netStatus = .missing
            netDetail = !udpBound ? "UDP port 47890 failed to bind" : "Bonjour discovery offline (check Local Network)"
        } else {
            netStatus = .granted
            netDetail = "Bonjour (_gamepad._tcp) and UDP listener active"
        }

        let loopbackStatus: PermissionStatus = loopbackVerified ? .granted : (ax && post && listen && !secure ? .blocked(loopbackDetail) : .missing)

        let items: [PermissionCheckItem] = [
            PermissionCheckItem(
                id: "accessibility",
                title: "Accessibility",
                detail: ax ? "Trusted in Privacy & Security > Accessibility" : "Required so macOS permits synthetic key and mouse control",
                status: ax ? .granted : .missing,
                fixLabel: ax ? nil : "Grant",
                action: ax ? nil : .grantAccessibility
            ),
            PermissionCheckItem(
                id: "post_event",
                title: "Post Event (HID Injection)",
                detail: post ? "CGPreflightPostEventAccess granted" : "macOS is silently dropping CGEvent keystrokes — toggle Accessibility off/on or Reset TCC",
                status: post ? .granted : .missing,
                fixLabel: post ? nil : "Fix PostEvent",
                action: post ? nil : .grantPostEvent
            ),
            PermissionCheckItem(
                id: "input_monitoring",
                title: "Input Monitoring",
                detail: listen ? "CGPreflightListenEventAccess granted" : "Needed for global event taps, emergency hotkey, and HID loopback verification",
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
                detail: secure ? "Another app (password field or Terminal Secure Entry) is blocking synthetic keys" : "Clear (no Secure Input lock active)",
                status: secure ? .blocked("Blocked by Secure Input") : .granted,
                fixLabel: secure ? "Re-check" : nil,
                action: secure ? .runHardCheck : nil
            ),
            PermissionCheckItem(
                id: "hid_loopback",
                title: "HID Pipeline (Hard Check)",
                detail: loopbackDetail,
                status: loopbackStatus,
                fixLabel: loopbackVerified ? nil : (ax && post && listen ? "Reset TCC" : "Run Check"),
                action: loopbackVerified ? nil : (ax && post && listen ? .resetTcc : .runHardCheck)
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
            return (false, nil, "Blocked: Accessibility off")
        }
        if !post {
            return (false, nil, "Blocked: CGPreflightPostEventAccess is false")
        }
        if secure {
            return (false, nil, "Blocked: Secure Event Input active in another app")
        }
        guard let src = CGEventSource(stateID: .hidSystemState) else {
            return (false, nil, "Failed to allocate CGEventSource(hidSystemState)")
        }
        guard CGEvent(keyboardEventSource: src, virtualKey: CGKeyCode(kVK_ANSI_A), keyDown: true) != nil else {
            return (false, nil, "Failed to construct CGEvent keyboard event")
        }
        if !listen {
            return (false, nil, "Grant Input Monitoring to run live event tap loopback")
        }
        if !allowTapProbe {
            return (false, nil, "Live HID tap check pending")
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
            return (false, nil, "CGEvent.tapCreate denied (check Input Monitoring / Reset TCC)")
        }
        if box.received {
            return (true, elapsedMs, String(format: "HID event loopback delivered in %.1f ms", elapsedMs))
        }
        return (false, nil, "Posted HID event was dropped before reaching session tap (Reset TCC and re-enable)")
    }
}
