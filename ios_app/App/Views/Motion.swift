#if os(iOS)
import SwiftUI
import UIKit
import GamePadCore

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
/// 62pt skeleton card matching a discovered Wi-Fi host row.
struct HostSkeletonRowView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pulse = false

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 7) {
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .fill(Color.white.opacity(pulse ? 0.13 : 0.06))
                    .frame(width: 148, height: 14)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(Color.white.opacity(pulse ? 0.11 : 0.05))
                    .frame(width: 108, height: 11)
            }
            Spacer()
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(Color.white.opacity(pulse ? 0.12 : 0.05))
                .frame(width: 44, height: 15)
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, minHeight: 62, maxHeight: 62)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(AppPalette.cardSurfaceElevated)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
        )
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
        .accessibilityHidden(true)
    }
}

/// 200 ms gated skeleton handoff for iOS host discovery: no skeleton if hosts arrive < 200 ms,
/// exact 62pt height match, 200 ms crossfade + 50 ms stagger per row.
struct DiscoveredHostsHandoffView: View {
    let hosts: [DiscoveredHost]
    let isScanning: Bool
    let isDisabled: Bool
    let onSelect: (DiscoveredHost) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var showSkeleton = false
    @State private var revealedIds: Set<String> = []

    var body: some View {
        ZStack(alignment: .top) {
            if hosts.isEmpty && showSkeleton {
                VStack(spacing: 8) {
                    HostSkeletonRowView()
                    HostSkeletonRowView()
                }
                .transition(.opacity)
            } else if !hosts.isEmpty {
                VStack(spacing: 8) {
                    ForEach(Array(hosts.enumerated()), id: \.element.id) { idx, host in
                        Button {
                            onSelect(host)
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(host.name)
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundColor(AppPalette.textPrimary)
                                        .lineLimit(1)
                                    Text(host.address.isEmpty ? "Bonjour · Wi-Fi / Peer-to-Peer" : "\(host.address):\(String(host.port))")
                                        .font(.system(size: 12).monospaced())
                                        .foregroundColor(AppPalette.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Text("Pair ›")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundColor(AppPalette.indigoBright)
                            }
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: 62, maxHeight: 62)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(AppPalette.cardSurfaceElevated)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
                            )
                        }
                        .buttonStyle(PressableStyle())
                        .disabled(isDisabled)
                        .opacity(revealedIds.contains(host.id) ? 1 : 0)
                        .onAppear {
                            let delay = reduceMotion ? 0 : Double(idx) * Motion.staggerSecs
                            withAnimation((reduceMotion ? Motion.reducedFade : Motion.fade).delay(delay)) {
                                _ = revealedIds.insert(host.id)
                            }
                        }
                    }
                }
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? Motion.reducedFade : Motion.fade, value: showSkeleton)
        .animation(reduceMotion ? Motion.reducedFade : Motion.fade, value: hosts.map(\.id))
        .task(id: isScanning && hosts.isEmpty) {
            if isScanning && hosts.isEmpty {
                try? await Task.sleep(nanoseconds: Motion.skeletonGateNs)
                if !Task.isCancelled && isScanning && hosts.isEmpty {
                    showSkeleton = true
                }
            } else {
                showSkeleton = false
            }
        }
    }
}
// MARK: - Item #9: Hold to Confirm (1s fill + VoiceOver/keyboard confirm dialog fallback)

struct HoldToConfirmButtonView: View {
    let label: String
    let confirmTitle: String
    let confirmMessage: String
    var compact: Bool = false
    var fillColor: Color = AppPalette.accentRed
    let onConfirmed: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var holding = false
    @State private var progress: CGFloat = 0
    @State private var holdTask: Task<Void, Never>?
    @State private var showAccessibleConfirm = false

    var body: some View {
        Text(holding ? "Hold…" : label)
            .font(.system(size: compact ? 12.5 : 14, weight: .semibold))
            .foregroundColor(holding ? fillColor : (compact ? AppPalette.textSecondary : fillColor))
            .padding(.horizontal, compact ? 12 : 16)
            .frame(maxWidth: compact ? nil : .infinity, minWidth: 44, minHeight: 44)
            .background(
                GeometryReader { geo in
                    Rectangle()
                        .fill(fillColor.opacity(0.28))
                        .frame(width: geo.size.width * progress, height: geo.size.height, alignment: .leading)
                }
            )
            .clipShape(RoundedRectangle(cornerRadius: compact ? 9 : 12, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: compact ? 9 : 12, style: .continuous)
                    .strokeBorder(holding ? fillColor : (compact ? AppPalette.cardBorder : fillColor.opacity(0.6)), lineWidth: 1)
            )
            .scaleEffect(holding && !reduceMotion ? Motion.pressScale : 1.0)
            .animation(reduceMotion ? Motion.reducedFade : Motion.press, value: holding)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        guard !holding else { return }
                        holding = true
                        Motion.selectionTick()
                        withAnimation(.linear(duration: 1.0)) {
                            progress = 1.0
                        }
                        holdTask?.cancel()
                        holdTask = Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 1_000_000_000)
                            guard !Task.isCancelled, holding else { return }
                            holding = false
                            progress = 0
                            UINotificationFeedbackGenerator().notificationOccurred(.success)
                            onConfirmed()
                        }
                    }
                    .onEnded { _ in
                        holdTask?.cancel()
                        if holding {
                            holding = false
                            withAnimation(Motion.small) {
                                progress = 0
                            }
                        }
                    }
            )
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(label)
            .accessibilityHint("Hold for 1 second, or double-tap to open confirmation")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction {
                showAccessibleConfirm = true
            }
            .confirmationDialog(confirmTitle, isPresented: $showAccessibleConfirm, titleVisibility: .visible) {
                Button(label, role: .destructive) { onConfirmed() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text(confirmMessage)
            }
    }
}

// MARK: - Item #10: Button to Progress -> Drawn Checkmark

enum ProgressBtnPhase: Equatable {
    case idle, working, done, failed
}

private struct CheckmarkShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.width * 0.18, y: rect.height * 0.54))
        p.addLine(to: CGPoint(x: rect.width * 0.43, y: rect.height * 0.78))
        p.addLine(to: CGPoint(x: rect.width * 0.84, y: rect.height * 0.24))
        return p
    }
}

struct ProgressActionButtonView: View {
    let idleLabel: String
    let workingLabel: String
    var doneLabel: String = "Done"
    let phase: ProgressBtnPhase
    var background: Color = AppPalette.accentRed
    var minHeight: CGFloat = 48
    var isDisabled: Bool = false
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spinAngle: Double = 0
    @State private var checkTrim: CGFloat = 0

    private var busy: Bool { phase == .working || phase == .done }
    private var fillColor: Color { phase == .done ? AppPalette.appEmerald : background }

    var body: some View {
        Button {
            guard !busy && !isDisabled else { return }
            action()
        } label: {
            ZStack {
                switch phase {
                case .working:
                    HStack(spacing: 9) {
                        ZStack {
                            Circle()
                                .stroke(Color.white.opacity(0.28), lineWidth: 2.2)
                            Circle()
                                .trim(from: 0, to: 0.30)
                                .stroke(Color.white, style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
                                .rotationEffect(.degrees(reduceMotion ? 0 : spinAngle))
                        }
                        .frame(width: 17, height: 17)
                        .onAppear {
                            spinAngle = 0
                            guard !reduceMotion else { return }
                            withAnimation(.linear(duration: 0.75).repeatForever(autoreverses: false)) {
                                spinAngle = 360
                            }
                        }
                        Text(workingLabel)
                            .font(.system(size: 14, weight: .semibold))
                    }
                    .transition(.opacity)
                case .done:
                    HStack(spacing: 8) {
                        CheckmarkShape()
                            .trim(from: 0, to: checkTrim)
                            .stroke(Color.white, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                            .frame(width: 17, height: 17)
                            .onAppear {
                                checkTrim = reduceMotion ? 1 : 0
                                if !reduceMotion {
                                    withAnimation(.easeOut(duration: 0.26)) {
                                        checkTrim = 1
                                    }
                                }
                            }
                        Text(doneLabel)
                            .font(.system(size: 14, weight: .bold))
                    }
                    .transition(.opacity)
                case .idle, .failed:
                    Text(idleLabel)
                        .font(.system(size: 14, weight: .bold))
                        .transition(.opacity)
                }
            }
            .animation(reduceMotion ? Motion.reducedFade : Motion.fade, value: phase)
        }
        .buttonStyle(AndroidFillButtonStyle(background: fillColor, foreground: .white, minHeight: minHeight))
        .disabled(isDisabled)
    }
}
// MARK: - Item #7: Number Roll (per-digit tabular roll, single VoiceOver readout)

struct RollingNumberTextView: View {
    let text: String
    var font: Font = .system(size: 12, weight: .semibold).monospacedDigit()
    var color: Color = AppPalette.indigoBright

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(text.enumerated()), id: \.offset) { _, ch in
                Text(String(ch))
                    .font(font)
                    .foregroundColor(color)
                    .id("\(ch)")
                    .transition(
                        reduceMotion
                            ? .opacity
                            : .asymmetric(
                                insertion: .move(edge: .bottom).combined(with: .opacity),
                                removal: .move(edge: .top).combined(with: .opacity)
                            )
                    )
            }
        }
        .clipped()
        .animation(reduceMotion ? Motion.reducedFade : Motion.small, value: text)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}
// MARK: - Item #2: Sliding Pill Picker (~300ms spring, interruptible, zero jump)

struct SlidingPillPicker<T: Hashable & Identifiable>: View {
    let options: [T]
    @Binding var selection: T
    let label: (T) -> String

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var pillNs

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(options) { item in
                    let selected = item == selection
                    Button {
                        guard item != selection else { return }
                        Motion.selectionTick()
                        withAnimation(reduceMotion ? Motion.reducedFade : Motion.small) {
                            selection = item
                        }
                    } label: {
                        Text(label(item))
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundColor(selected ? .white : AppPalette.textSecondary)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 38)
                            .background {
                                if selected {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .fill(AppPalette.indigoShell)
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .strokeBorder(AppPalette.indigoPill, lineWidth: 1)
                                        )
                                        .matchedGeometryEffect(id: "activeConsolePill", in: pillNs)
                                }
                            }
                    }
                    .buttonStyle(PressableStyle())
                    .frame(minHeight: 44)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppPalette.cardSurfaceElevated)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(AppPalette.cardBorder, lineWidth: 1)
            )
        }
    }
}
#endif
