import Foundation

public enum GameShortcut: String, CaseIterable, Identifiable, Sendable {
    case bag = "Bag"
    case party = "Party"
    case index = "Index"
    case map = "Map"

    public var id: String { rawValue }
    public var label: String { rawValue }
}

public struct MacroStep: Equatable, Sendable {
    public let buttonMask: UInt32
    public let durationMs: UInt64

    public init(buttonMask: UInt32, durationMs: UInt64) {
        self.buttonMask = buttonMask
        self.durationMs = durationMs
    }
}

public struct GameProfile: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let consoleType: ConsoleLayoutType
    public let shortcuts: [GameShortcut: [MacroStep]]
}

public enum GameProfileCatalog {
    public static let allProfiles: [GameProfile] = [
        GameProfile(id: "standard", title: "Universal / Standard", consoleType: .switch, shortcuts: [:]),
        GameProfile(id: "gen9_sv", title: "Scarlet / Violet", consoleType: .switch, shortcuts: switchOpenWorldShortcuts),
        GameProfile(id: "gen8_pla", title: "Legends: Arceus", consoleType: .switch, shortcuts: [
            .bag: [MacroStep(buttonMask: ButtonMask.dpadUp, durationMs: 60)],
            .party: [MacroStep(buttonMask: ButtonMask.dpadUp, durationMs: 60), MacroStep(buttonMask: ButtonMask.zr, durationMs: 60)],
            .index: [MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60)],
            .map: [MacroStep(buttonMask: ButtonMask.select, durationMs: 60)]
        ]),
        GameProfile(id: "gen9_plza", title: "Legends: Z-A", consoleType: .switch, shortcuts: switchOpenWorldShortcuts),
        GameProfile(id: "gen8_swsh", title: "Sword / Shield", consoleType: .switch, shortcuts: switchMenuShortcuts),
        GameProfile(id: "gen8_bdsp", title: "Brilliant Diamond / Shining Pearl", consoleType: .switch, shortcuts: switchMenuShortcuts),
        GameProfile(id: "gen7_usum", title: "Ultra Sun / Ultra Moon", consoleType: .nds, shortcuts: ds3dsShortcuts),
        GameProfile(id: "gen7_sm", title: "Sun / Moon", consoleType: .nds, shortcuts: ds3dsShortcuts)
    ]

    private static let switchOpenWorldShortcuts: [GameShortcut: [MacroStep]] = [
        .bag: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
        .party: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadLeft, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
        .index: [MacroStep(buttonMask: ButtonMask.select, durationMs: 60)],
        .map: [MacroStep(buttonMask: ButtonMask.y, durationMs: 60)]
    ]

    private static let switchMenuShortcuts: [GameShortcut: [MacroStep]] = [
        .index: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
        .party: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadRight, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
        .bag: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
        .map: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadRight, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)]
    ]

    private static let ds3dsShortcuts: [GameShortcut: [MacroStep]] = [
        .index: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
        .party: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadRight, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
        .bag: [MacroStep(buttonMask: ButtonMask.x, durationMs: 60), MacroStep(buttonMask: ButtonMask.dpadDown, durationMs: 60), MacroStep(buttonMask: ButtonMask.a, durationMs: 60)],
        .map: [MacroStep(buttonMask: ButtonMask.y, durationMs: 60)]
    ]
}

public final class MacroEngine: ObservableObject {
    @Published public private(set) var autoRunHoldB = false
    @Published public private(set) var autoDashHoldL3 = false
    @Published public private(set) var turboA = false
    @Published public private(set) var fastForward = false
    @Published public private(set) var isRecording = false
    @Published public private(set) var isPlaying = false
    @Published public private(set) var recordedStepCount = 0

    private var turboHigh = false
    private var recordedSteps: [MacroStep] = []
    private var lastSampleMask: UInt32 = 0
    private var lastSampleTimeMs: UInt64 = 0
    private var playbackTask: Task<Void, Never>?

    public init() {}

    public func toggleAutoRun() { autoRunHoldB.toggle() }
    public func toggleDashL3() { autoDashHoldL3.toggle() }
    public func toggleTurboA() {
        turboA.toggle()
        if !turboA { turboHigh = false }
    }
    public func toggleFastForward() { fastForward.toggle() }

    public func tickTurboPhase() {
        if turboA { turboHigh.toggle() } else { turboHigh = false }
    }

    public func resetTurboPhase() { turboHigh = false }

    public func composeEffectiveMask(_ rawMask: UInt32) -> UInt32 {
        var mask = rawMask
        if autoRunHoldB { mask |= ButtonMask.b }
        if autoDashHoldL3 { mask |= ButtonMask.l3 }
        if turboA && turboHigh { mask |= ButtonMask.a }
        return mask
    }

    public func startRecording() {
        stopPlayback()
        recordedSteps.removeAll()
        recordedStepCount = 0
        lastSampleMask = 0
        lastSampleTimeMs = UInt64(Date().timeIntervalSince1970 * 1000)
        isRecording = true
    }

    public func stopRecording() {
        isRecording = false
        recordedStepCount = recordedSteps.count
    }

    public func recordInputSample(_ mask: UInt32) {
        guard isRecording, mask != lastSampleMask else { return }
        let now = UInt64(Date().timeIntervalSince1970 * 1000)
        let dur = max(16, min(2000, now >= lastSampleTimeMs ? now - lastSampleTimeMs : 60))
        if lastSampleMask != 0 {
            recordedSteps.append(MacroStep(buttonMask: lastSampleMask, durationMs: dur))
            recordedStepCount = recordedSteps.count
        }
        lastSampleMask = mask
        lastSampleTimeMs = now
    }

    public func getRecordedSteps() -> [MacroStep] { recordedSteps }

    public func playSteps(_ steps: [MacroStep], loop: Bool, onMaskUpdated: @escaping (UInt32) -> Void) {
        stopPlayback()
        guard !steps.isEmpty else { return }
        isPlaying = true
        playbackTask = Task { @MainActor [weak self] in
            repeat {
                for step in steps {
                    guard let self, !Task.isCancelled else { break }
                    onMaskUpdated(self.composeEffectiveMask(step.buttonMask))
                    try? await Task.sleep(nanoseconds: step.durationMs * 1_000_000)
                    guard !Task.isCancelled else { break }
                    onMaskUpdated(self.composeEffectiveMask(0))
                    try? await Task.sleep(nanoseconds: 28_000_000)
                }
            } while loop && !Task.isCancelled
            self?.isPlaying = false
            onMaskUpdated(self?.composeEffectiveMask(0) ?? 0)
        }
    }

    public func stopPlayback() {
        playbackTask?.cancel()
        playbackTask = nil
        isPlaying = false
    }
}
