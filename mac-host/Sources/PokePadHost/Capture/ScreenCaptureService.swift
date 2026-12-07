import CoreMedia
import Foundation
import ScreenCaptureKit

public enum CaptureMode: String, CaseIterable, Identifiable, Sendable {
    case window = "Emulator Window"
    case display = "Full Display"
    case region = "Custom Region"

    public var id: String { rawValue }
}

public struct CaptureTargetWindow: Identifiable, Equatable, Sendable {
    public let id: CGWindowID
    public let title: String
    public let appName: String
    public let width: Int
    public let height: Int
}

public protocol ScreenCaptureDelegate: AnyObject {
    func didCaptureVideoFrame(_ sampleBuffer: CMSampleBuffer)
    func didCaptureAudioSample(_ sampleBuffer: CMSampleBuffer)
}

@available(macOS 13.0, *)
public final class ScreenCaptureService: NSObject, ObservableObject {
    @Published public private(set) var isCapturing = false
    @Published public private(set) var availableWindows: [CaptureTargetWindow] = []
    @Published public var selectedMode: CaptureMode = .window
    @Published public var selectedWindowID: CGWindowID?
    @Published public var regionRect: CGRect = CGRect(x: 0, y: 0, width: 1280, height: 720)
    @Published public var targetFps: Int = 60
    @Published public var targetWidth: Int = 1280
    @Published public var targetHeight: Int = 720

    public weak var delegate: ScreenCaptureDelegate?

    private var stream: SCStream?
    private let videoQueue = DispatchQueue(label: "com.pokepad.host.capture.video", qos: .userInteractive)
    private let audioQueue = DispatchQueue(label: "com.pokepad.host.capture.audio", qos: .userInteractive)

    public func refreshAvailableWindows() async {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            let emulatorKeywords = ["mgba", "melonds", "openemu", "ryujinx", "citra", "azahar", "lime3ds", "retroarch"]
            let mapped: [CaptureTargetWindow] = content.windows.compactMap { win in
                guard let app = win.owningApplication, win.frame.width >= 160, win.frame.height >= 144 else {
                    return nil
                }
                let title = win.title ?? ""
                if title.isEmpty && app.applicationName.isEmpty { return nil }
                return CaptureTargetWindow(
                    id: win.windowID,
                    title: title.isEmpty ? app.applicationName : title,
                    appName: app.applicationName,
                    width: Int(win.frame.width),
                    height: Int(win.frame.height)
                )
            }
            // Sort emulator windows to the top
            let sorted = mapped.sorted { a, b in
                let aIsEmu = emulatorKeywords.contains { a.appName.lowercased().contains($0) }
                let bIsEmu = emulatorKeywords.contains { b.appName.lowercased().contains($0) }
                if aIsEmu != bIsEmu { return aIsEmu }
                return a.appName < b.appName
            }
            await MainActor.run {
                self.availableWindows = sorted
                if self.selectedWindowID == nil {
                    self.selectedWindowID = sorted.first?.id
                }
            }
        } catch {
            HostLogger.shared.log("Failed to list SCShareableContent: \(error.localizedDescription)", level: .error)
        }
    }

    public func startCapture(audioEnabled: Bool = true) async throws {
        let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        guard let primaryDisplay = content.displays.first else {
            throw NSError(domain: "PokePadCapture", code: -1, userInfo: [NSLocalizedDescriptionKey: "No display found"])
        }

        let filter: SCContentFilter
        switch selectedMode {
        case .window:
            if let winId = selectedWindowID,
               let scWindow = content.windows.first(where: { $0.windowID == winId }) {
                filter = SCContentFilter(desktopIndependentWindow: scWindow)
            } else if let firstEmu = content.windows.first(where: { $0.frame.width >= 160 && $0.frame.height >= 144 }) {
                filter = SCContentFilter(desktopIndependentWindow: firstEmu)
            } else {
                filter = SCContentFilter(display: primaryDisplay, excludingWindows: [])
            }
        case .display, .region:
            filter = SCContentFilter(display: primaryDisplay, excludingWindows: [])
        }

        let config = SCStreamConfiguration()
        config.width = targetWidth
        config.height = targetHeight
        config.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(max(1, targetFps)))
        config.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        config.queueDepth = 3
        config.showsCursor = true
        if selectedMode == .region {
            config.sourceRect = regionRect
        }
        config.capturesAudio = audioEnabled
        config.sampleRate = 48000
        config.channelCount = 2

        let newStream = SCStream(filter: filter, configuration: config, delegate: self)
        try newStream.addStreamOutput(self, type: .screen, sampleHandlerQueue: videoQueue)
        if audioEnabled {
            try newStream.addStreamOutput(self, type: .audio, sampleHandlerQueue: audioQueue)
        }
        try await newStream.startCapture()
        stream = newStream
        await MainActor.run { self.isCapturing = true }
        HostLogger.shared.log("ScreenCaptureKit started (\(selectedMode.rawValue), \(targetWidth)x\(targetHeight)@\(targetFps)fps)")
    }

    public func stopCapture() async {
        guard let current = stream else { return }
        try? await current.stopCapture()
        stream = nil
        await MainActor.run { self.isCapturing = false }
        HostLogger.shared.log("ScreenCaptureKit stopped")
    }
}

@available(macOS 13.0, *)
extension ScreenCaptureService: SCStreamOutput, SCStreamDelegate {
    public func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard sampleBuffer.isValid else { return }
        switch type {
        case .screen:
            delegate?.didCaptureVideoFrame(sampleBuffer)
        case .audio:
            delegate?.didCaptureAudioSample(sampleBuffer)
        @unknown default:
            break
        }
    }

    public func stream(_ stream: SCStream, didStopWithError error: Error) {
        HostLogger.shared.log("SCStream stopped with error: \(error.localizedDescription)", level: .error)
        DispatchQueue.main.async { self.isCapturing = false }
    }
}
