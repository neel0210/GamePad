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
#endif
