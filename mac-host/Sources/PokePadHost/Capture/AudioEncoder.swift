import CoreMedia
import Darwin
import Foundation

/// Encodes 48 kHz stereo PCM frames from ScreenCaptureKit into Opus packets
/// when `libopus` is available on the host (e.g. `/opt/homebrew/lib/libopus.dylib`).
public final class OpusAudioEncoder {
    private typealias OpusCreateFn = @convention(c) (Int32, Int32, Int32, UnsafeMutablePointer<Int32>?) -> OpaquePointer?
    private typealias OpusEncodeFloatFn = @convention(c) (OpaquePointer?, UnsafePointer<Float>?, Int32, UnsafeMutablePointer<UInt8>?, Int32) -> Int32
    private typealias OpusDestroyFn = @convention(c) (OpaquePointer?) -> Void

    private var libHandle: UnsafeMutableRawPointer?
    private var encoder: OpaquePointer?
    private var encodeFloatFn: OpusEncodeFloatFn?
    private var destroyFn: OpusDestroyFn?

    public private(set) var isOpusAvailable = false
    public var onEncodedOpus: ((Data) -> Void)?

    public init(sampleRate: Int32 = 48000, channels: Int32 = 2) {
        let candidatePaths = [
            "/opt/homebrew/lib/libopus.dylib",
            "/usr/local/lib/libopus.dylib",
            "libopus.dylib"
        ]
        for path in candidatePaths {
            if let handle = dlopen(path, RTLD_LAZY) {
                libHandle = handle
                break
            }
        }
        guard let handle = libHandle,
              let createSym = dlsym(handle, "opus_encoder_create"),
              let encodeSym = dlsym(handle, "opus_encode_float"),
              let destroySym = dlsym(handle, "opus_encoder_destroy") else {
            HostLogger.shared.log("libopus not found; audio encoding disabled until libopus is installed", level: .warn)
            return
        }

        let createFn = unsafeBitCast(createSym, to: OpusCreateFn.self)
        encodeFloatFn = unsafeBitCast(encodeSym, to: OpusEncodeFloatFn.self)
        destroyFn = unsafeBitCast(destroySym, to: OpusDestroyFn.self)

        var err: Int32 = 0
        // OPUS_APPLICATION_RESTRICTED_LOWDELAY = 2051
        encoder = createFn(sampleRate, channels, 2051, &err)
        if err == 0, encoder != nil {
            isOpusAvailable = true
            HostLogger.shared.log("Opus encoder initialized (48kHz stereo low-delay)")
        }
    }

    public func encode(sampleBuffer: CMSampleBuffer) {
        guard isOpusAvailable, let encoder, let encodeFloatFn else { return }
        guard let blockBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var length = 0
        var ptr: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(blockBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &ptr) == noErr,
              let ptr else { return }

        let floatCount = length / MemoryLayout<Float>.size
        let frameSize = Int32(floatCount / 2) // stereo
        guard frameSize == 480 || frameSize == 960 else { return } // 10ms or 20ms at 48kHz

        let floatPtr = UnsafeRawPointer(ptr).assumingMemoryBound(to: Float.self)
        var outBuf = [UInt8](repeating: 0, count: 1500)
        let encodedBytes = encodeFloatFn(encoder, floatPtr, frameSize, &outBuf, Int32(outBuf.count))
        if encodedBytes > 0 {
            onEncodedOpus?(Data(outBuf.prefix(Int(encodedBytes))))
        }
    }

    deinit {
        if let encoder, let destroyFn {
            destroyFn(encoder)
        }
        if let libHandle {
            dlclose(libHandle)
        }
    }
}
