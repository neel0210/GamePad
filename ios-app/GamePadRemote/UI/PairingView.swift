import SwiftUI

struct PairingView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var host: DiscoveredHost
    var onDone: (Bool) -> Void

    @State private var pin = ""
    @State private var isPairing = false
    @State private var didFinish = false
    @FocusState private var pinFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    GamePadHeader(
                        title: "Pair with \(host.name)",
                        subtitle: "\(host.address):\(host.port)"
                    )
                    SectionCard {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Enter the 6-digit PIN shown by GamePad Host. Pairing must be open on the host (New PIN); codes expire after 300 seconds.")
                                .font(.subheadline)
                                .foregroundColor(AppPalette.textSecondary)
                            TextField("6-digit PIN", text: $pin)
                                .keyboardType(.numberPad)
                                .textContentType(.oneTimeCode)
                                .font(.title2.monospacedDigit())
                                .multilineTextAlignment(.center)
                                .padding(12)
                                .background(AppPalette.cardSurfaceElevated)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .focused($pinFocused)
                                .onChange(of: pin) { value in
                                    let digits = value.filter { $0.isNumber }
                                    pin = String(digits.prefix(6))
                                }
                                .accessibilityLabel("6-digit PIN")
                            if let error = model.connectionError {
                                Text(error)
                                    .font(.subheadline)
                                    .foregroundColor(AppPalette.accentRed)
                            }
                            HStack(spacing: 12) {
                                Button("Cancel") {
                                    model.cancelPairing()
                                    if !didFinish { didFinish = true; onDone(false) }
                                    dismiss()
                                }
                                .buttonStyle(.bordered)
                                .frame(maxWidth: .infinity)
                                Button {
                                    isPairing = true
                                    model.connectionError = nil
                                    model.pairWithPin(host: host, pin: pin) { success in
                                        isPairing = false
                                        if success && !didFinish {
                                            didFinish = true
                                            onDone(true)
                                            dismiss()
                                        }
                                    }
                                } label: {
                                    if isPairing {
                                        ProgressView()
                                            .frame(maxWidth: .infinity)
                                    } else {
                                        Text("Verify")
                                            .frame(maxWidth: .infinity)
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(AppPalette.accentRed)
                                .disabled(pin.count != 6 || isPairing)
                            }
                        }
                        .padding(16)
                    }
                    Text("Pairing uses SPAKE2-P256: the PIN itself is never sent, and the host must prove it knows the same code before this device trusts it.")
                        .font(.footnote)
                        .foregroundColor(AppPalette.textMuted)
                }
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
                .padding(16)
            }
            .background(AppPalette.bgDeep)
            .navigationTitle("Pair")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                model.connectionError = nil
                pinFocused = true
            }
            .onDisappear {
                if isPairing {
                    model.cancelPairing()
                }
                if !didFinish {
                    didFinish = true
                    onDone(false)
                }
            }
        }
    }
}
