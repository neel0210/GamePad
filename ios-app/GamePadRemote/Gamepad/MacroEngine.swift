import Foundation

/// Assist features ported from the Android `MacroEngine`: auto-run (hold B),
/// auto-dash (hold L3), turbo A, fast-forward toggle state, macro recording
/// and looping playback, and game-profile shortcut playback. Macros are
/// expanded client-side into ordinary gamepad-state masks, exactly as on
/// Android; no macro wire message is sent.
@MainActor
public final class MacroEngine: ObservableObject {
    @Published public private(set) var autoRunHoldB = false
    @Published public private(set) var autoDashHoldL3 = false
    @Published public private(set) var turboA = false
    @Published public private(set) var fastForward = false
    @Published public private(set) var isRecordingMacro = false
    @Published public private(set) var isPlayingMacro = false
    @Published public private(set) var recordedStepCount = 0

    /// Called with the macro override mask whenever playback changes it.
    public var onMacroMaskChanged: ((UInt32) -> Void)?

    private var recordedSteps: [MacroStep] = []
    private var lastMask: UInt32 = 0
    private var lastStepTimeMs: UInt64 = 0
    private var playbackTask: Task<Void, Never>?
    private var playbackGeneration = 0
    private var macroOverrideMask: UInt32 = 0
    private var turboPhaseOn = false
    private var turboTask: Task<Void, Never>?

    /// Called whenever the composed mask may have changed (assist toggles,
    /// turbo phase) so the owner can re-send the current state.
    public var onAssistChanged: (() -> Void)?

    public init() {}

    private func nowMs() -> UInt64 {
        UInt64(Date().timeIntervalSince1970 * 1000)
    }

    public func toggleAutoRun() {
        autoRunHoldB.toggle()
        onAssistChanged?()
    }

    public func toggleDashL3() {
        autoDashHoldL3.toggle()
        onAssistChanged?()
    }

    public func toggleTurboA() {
        turboA.toggle()
        if turboA {
            startTurboLoop()
        } else {
            turboTask?.cancel()
            turboTask = nil
            turboPhaseOn = false
            onAssistChanged?()
        }
    }

    public func setFastForward(_ enabled: Bool) {
        fastForward = enabled
    }

    public func toggleFastForward() {
        fastForward.toggle()
    }

    public func startRecording() {
        stopPlayback()
        recordedSteps = []
        lastMask = 0
        lastStepTimeMs = nowMs()
        isRecordingMacro = true
        recordedStepCount = 0
    }

    public func stopRecording() {
        guard isRecordingMacro else { return }
        let elapsed = max(16, nowMs() - lastStepTimeMs)
        if lastMask != 0 {
            recordedSteps.append(MacroStep(buttonMask: lastMask, durationMs: elapsed))
        }
        isRecordingMacro = false
        recordedStepCount = recordedSteps.count
    }

    public func recordInputSample(buttonMask: UInt32) {
        guard isRecordingMacro, buttonMask != lastMask else { return }
        let now = nowMs()
        let elapsed = max(16, now - lastStepTimeMs)
        if !recordedSteps.isEmpty || lastMask != 0 {
            recordedSteps.append(MacroStep(buttonMask: lastMask, durationMs: elapsed))
        }
        lastMask = buttonMask
        lastStepTimeMs = now
        recordedStepCount = recordedSteps.count
    }

    public func recordedMacroSteps() -> [MacroStep] { recordedSteps }

    public func playSteps(_ steps: [MacroStep], loop: Bool) {
        stopPlayback()
        guard !steps.isEmpty else { return }
        playbackGeneration += 1
        let generation = playbackGeneration
        isPlayingMacro = true
        playbackTask = Task { [weak self] in
            guard let self else { return }
            repeat {
                for step in steps {
                    if Task.isCancelled { break }
                    self.setMacroOverride(step.buttonMask)
                    try? await Task.sleep(nanoseconds: max(16, step.durationMs) * 1_000_000)
                    if Task.isCancelled { break }
                    self.setMacroOverride(0)
                    try? await Task.sleep(nanoseconds: 24 * 1_000_000)
                }
            } while loop && !Task.isCancelled
            if self.playbackGeneration == generation {
                self.setMacroOverride(0)
                self.isPlayingMacro = false
            }
        }
    }

    public func stopPlayback() {
        playbackGeneration += 1
        playbackTask?.cancel()
        playbackTask = nil
        if macroOverrideMask != 0 {
            setMacroOverride(0)
        }
        isPlayingMacro = false
    }

    public func stopAll() {
        stopPlayback()
        turboTask?.cancel()
        turboTask = nil
        turboPhaseOn = false
        autoRunHoldB = false
        autoDashHoldL3 = false
        turboA = false
        fastForward = false
        if isRecordingMacro { stopRecording() }
        onAssistChanged?()
    }

    private func setMacroOverride(_ mask: UInt32) {
        macroOverrideMask = mask
        onMacroMaskChanged?(mask)
    }

    private func startTurboLoop() {
        turboTask?.cancel()
        turboTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.turboPhaseOn.toggle()
                self.onAssistChanged?()
                try? await Task.sleep(nanoseconds: 85 * 1_000_000)
            }
        }
    }

    /// Combines live user buttons with auto-run, auto-dash, turbo A, and
    /// active macro playback.
    public func composeEffectiveMask(liveMask: UInt32) -> UInt32 {
        var mask = liveMask | macroOverrideMask
        if autoRunHoldB { mask |= ButtonMask.b }
        if autoDashHoldL3 { mask |= ButtonMask.l3 }
        if turboA && turboPhaseOn { mask |= ButtonMask.a }
        return mask
    }
}
