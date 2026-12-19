import Foundation

/// Settings mirrored from the Android `AppSettings`/`SettingsRepository`,
/// with the same keys and defaults where the concept exists on iOS.
/// Android-only items (dynamic color, APK auto-updater) are excluded;
/// `autoUpdateCheck` is kept as a stored preference but no self-update is
/// performed — iOS updates arrive through Xcode/TestFlight/App Store.
public enum RemoteTheme: String, CaseIterable, Codable, Identifiable {
    case classic = "CLASSIC"
    case rayquaza = "RAYQUAZA"

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .classic: return "Indigo"
        case .rayquaza: return "Rayquaza"
        }
    }
}

public struct AppSettings: Codable, Equatable {
    public var vibrationDisabled: Bool = false
    public var hapticStrength: Double = 0.7
    public var keepScreenOn: Bool = true
    public var immersiveFullscreen: Bool = true
    public var showFpsBadge: Bool = false
    public var autoReconnect: Bool = true
    public var clipboardSyncEnabled: Bool = false
    public var autoUpdateCheck: Bool = false
    public var remoteTheme: RemoteTheme = .rayquaza
    public var stickDeadzone: Double = 0.10
    public var stickSensitivity: Double = 1.0

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case vibrationDisabled, hapticStrength, keepScreenOn, immersiveFullscreen
        case showFpsBadge, autoReconnect, clipboardSyncEnabled, autoUpdateCheck
        case remoteTheme, stickDeadzone, stickSensitivity
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        vibrationDisabled = try c.decodeIfPresent(Bool.self, forKey: .vibrationDisabled) ?? d.vibrationDisabled
        hapticStrength = try c.decodeIfPresent(Double.self, forKey: .hapticStrength) ?? d.hapticStrength
        keepScreenOn = try c.decodeIfPresent(Bool.self, forKey: .keepScreenOn) ?? d.keepScreenOn
        immersiveFullscreen = try c.decodeIfPresent(Bool.self, forKey: .immersiveFullscreen) ?? d.immersiveFullscreen
        showFpsBadge = try c.decodeIfPresent(Bool.self, forKey: .showFpsBadge) ?? d.showFpsBadge
        autoReconnect = try c.decodeIfPresent(Bool.self, forKey: .autoReconnect) ?? d.autoReconnect
        clipboardSyncEnabled = try c.decodeIfPresent(Bool.self, forKey: .clipboardSyncEnabled) ?? d.clipboardSyncEnabled
        autoUpdateCheck = try c.decodeIfPresent(Bool.self, forKey: .autoUpdateCheck) ?? d.autoUpdateCheck
        remoteTheme = try c.decodeIfPresent(RemoteTheme.self, forKey: .remoteTheme) ?? d.remoteTheme
        stickDeadzone = try c.decodeIfPresent(Double.self, forKey: .stickDeadzone) ?? d.stickDeadzone
        stickSensitivity = try c.decodeIfPresent(Double.self, forKey: .stickSensitivity) ?? d.stickSensitivity
    }
}

@MainActor
public final class SettingsStore: ObservableObject {
    @Published public private(set) var settings: AppSettings

    private let defaults: UserDefaults
    private let key = "gamepad_settings_v1"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            settings = decoded
        } else {
            settings = AppSettings()
        }
    }

    public func update(_ transform: (inout AppSettings) -> Void) {
        var next = settings
        transform(&next)
        settings = next
        if let data = try? JSONEncoder().encode(next) {
            defaults.set(data, forKey: key)
        }
    }
}
