#if os(iOS)
import SwiftUI
import Network
import GamePadCore

struct PairingView: View {
    @EnvironmentObject var appState: AppState
    @Environment(\.dismiss) private var dismiss

    @State var hostName: String
    @State var hostAddress: String
    @State var port: Int
    var endpoint: NWEndpoint? = nil
    @State private var pin = ""
    @State private var localError: String?
    @FocusState private var focus: Field?

    private enum Field: Hashable { case host, pin }
    private static let pinLength = 6

    private var trimmedAddress: String { hostAddress.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var hasTarget: Bool { !trimmedAddress.isEmpty || endpoint != nil }
    private var canSubmit: Bool { hasTarget && pin.count == Self.pinLength && !appState.isConnecting }

    var body: some View {
        ZStack {
            AppPalette.bgDeep.ignoresSafeArea()

            ScrollView {
                VStack(spacing: 16) {
                    GamePadHeader(
                        title: "Pair with \(hostName)",
                        statusText: trimmedAddress.isEmpty
                            ? (endpoint != nil ? "Bonjour · Wi-Fi / Peer-to-Peer" : "Port \(port)")
                            : "\(trimmedAddress):\(port)"
                    )

                    SectionCard(padding: 16) {
                        VStack(alignment: .leading, spacing: 14) {
                            if (!hasTarget) || focus == .host {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text("Host IP / Hostname")
                                        .font(.system(size: 12, weight: .medium))
                                        .foregroundColor(AppPalette.textSecondary)
                                    TextField("192.168.1.100", text: $hostAddress)
                                        .textInputAutocapitalization(.never)
                                        .autocorrectionDisabled()
                                        .keyboardType(.URL)
                                        .focused($focus, equals: .host)
                                        .submitLabel(.next)
                                        .onSubmit { focus = .pin }
                                        .padding(.horizontal, 12)
                                        .frame(height: 48)
                                        .background(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .fill(AppPalette.cardInset)
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .strokeBorder(focus == .host ? AppPalette.indigoBright : AppPalette.cardBorder, lineWidth: focus == .host ? 1.5 : 1)
                                        )
                                        .foregroundColor(AppPalette.textPrimary)
                                }
                            }

                            VStack(alignment: .leading, spacing: 6) {
                                Text("6-digit PIN")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundColor(AppPalette.textSecondary)
                                pinBoxes
                            }

                            if let err = localError ?? appState.errorMessage {
                                Text(err)
                                    .font(.system(size: 13))
                                    .foregroundColor(AppPalette.accentRed)
                                    .fixedSize(horizontal: false, vertical: true)
                            }

                            HStack(spacing: 12) {
                                Button("Cancel") { dismiss() }
                                    .buttonStyle(AndroidOutlineButtonStyle())
                                    .disabled(appState.isConnecting)

                                Button {
                                    submit()
                                } label: {
                                    HStack(spacing: 8) {
                                        if appState.isConnecting {
                                            ProgressView().tint(.white)
                                        }
                                        Text(appState.isConnecting ? "Pairing…" : "Verify")
                                    }
                                }
                                .buttonStyle(AndroidFillButtonStyle(background: AppPalette.indigoBright, foreground: .white, minHeight: 44))
                                .disabled(!canSubmit)
                            }
                        }
                    }
                }
                .padding(20)
                .frame(maxWidth: 480)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .interactiveDismissDisabled(appState.isConnecting)
        .onAppear { appState.errorMessage = nil }
        .task {
            try? await Task.sleep(nanoseconds: 400_000_000)
            focus = hasTarget ? .pin : .host
        }
    }

    private var pinBoxes: some View {
        ZStack {
            HStack(spacing: 8) {
                ForEach(0..<Self.pinLength, id: \.self) { index in
                    let chars = Array(pin)
                    let digit = index < chars.count ? String(chars[index]) : ""
                    let isCurrent = focus == .pin && index == min(chars.count, Self.pinLength - 1)
                    Text(digit)
                        .font(.title2.monospacedDigit().bold())
                        .foregroundColor(AppPalette.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .fill(AppPalette.cardInset)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(isCurrent ? AppPalette.indigoBright : AppPalette.cardBorder, lineWidth: isCurrent ? 1.5 : 1)
                        )
                }
            }
            .accessibilityHidden(true)

            TextField("", text: $pin)
                .keyboardType(.numberPad)
                .textContentType(.oneTimeCode)
                .focused($focus, equals: .pin)
                .foregroundColor(.clear)
                .tint(.clear)
                .frame(maxWidth: .infinity, minHeight: 54)
                .background(Color.white.opacity(0.001))
                .accessibilityLabel("6-digit PIN")
                .onChange(of: pin) { newVal in
                    let digits = String(newVal.filter(\.isNumber).prefix(Self.pinLength))
                    if digits != newVal { pin = digits }
                    if digits.count == Self.pinLength { focus = nil }
                    localError = nil
                }
        }
        .contentShape(Rectangle())
        .onTapGesture { focus = .pin }
    }

    private func submit() {
        let addr = trimmedAddress
        guard hasTarget, pin.count == Self.pinLength else {
            localError = "Enter the host address and 6-digit PIN."
            return
        }
        localError = nil
        focus = nil
        Task {
            let ok = await appState.pair(
                host: addr,
                port: port,
                hostName: hostName.isEmpty ? addr : hostName,
                secret: Data(pin.utf8),
                authMode: ProtocolConstants.authModePin,
                endpoint: endpoint
            )
            if ok {
                dismiss()
            } else {
                pin = ""
            }
        }
    }
}
#endif
