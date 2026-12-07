import CoreMedia
import CoreVideo
import Foundation
import VideoToolbox

public struct EncodedVideoFrame: Sendable {
    public let annexBData: Data
    public let isKeyframe: Bool
    public let ptsUs: UInt64
    public let width: Int
    public let height: Int
}

public final class VideoToolboxEncoder {
    private var session: VTCompressionSession?
    private let encodeQueue = DispatchQueue(label: "com.pokepad.host.vt.encode", qos: .userInteractive)
    private var width: Int32 = 1280
    private var height: Int32 = 720
    private var bitrateBps: Int = 6_000_000
    private var forceNextKeyframe = false

    public var onEncodedFrame: ((EncodedVideoFrame) -> Void)?

    public init() {}

    public func configure(width: Int, height: Int, fps: Int = 60, bitrateBps: Int = 6_000_000) throws {
        teardown()
        self.width = Int32(width)
        self.height = Int32(height)
        self.bitrateBps = max(2_000_000, min(20_000_000, bitrateBps))

        var newSession: VTCompressionSession?
        let status = VTCompressionSessionCreate(
            allocator: kCFAllocatorDefault,
            width: self.width,
            height: self.height,
            codecType: kCMVideoCodecType_H264,
            encoderSpecification: nil,
            imageBufferAttributes: nil,
            compressedDataAllocator: nil,
            outputCallback: Self.compressionOutputCallback,
            refcon: Unmanaged.passUnretained(self).toOpaque(),
            compressionSessionOut: &newSession
        )
        guard status == noErr, let s = newSession else {
            throw NSError(domain: "VideoToolboxEncoder", code: Int(status), userInfo: nil)
        }

        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_RealTime, value: kCFBooleanTrue)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AllowFrameReordering, value: kCFBooleanFalse)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ProfileLevel, value: kVTProfileLevel_H264_Main_AutoLevel)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: fps as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_MaxKeyFrameInterval, value: (fps * 2) as CFNumber)
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: self.bitrateBps as CFNumber)
        VTCompressionSessionPrepareToEncodeFrames(s)
        self.session = s
    }

    public func updateBitrate(_ newBitrateBps: Int) {
        let clamped = max(2_000_000, min(20_000_000, newBitrateBps))
        bitrateBps = clamped
        guard let s = session else { return }
        VTSessionSetProperty(s, key: kVTCompressionPropertyKey_AverageBitRate, value: clamped as CFNumber)
    }

    public func requestKeyframe() {
        encodeQueue.async { self.forceNextKeyframe = true }
    }

    public func encode(sampleBuffer: CMSampleBuffer) {
        guard let imageBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let dur = CMSampleBufferGetDuration(sampleBuffer)

        encodeQueue.async { [weak self] in
            guard let self, let s = self.session else { return }
            var props: CFDictionary?
            if self.forceNextKeyframe {
                self.forceNextKeyframe = false
                props = [kVTEncodeFrameOptionKey_ForceKeyFrame: kCFBooleanTrue] as CFDictionary
            }
            VTCompressionSessionEncodeFrame(
                s,
                imageBuffer: imageBuffer,
                presentationTimeStamp: pts,
                duration: dur,
                frameProperties: props,
                sourceFrameRefcon: nil,
                infoFlagsOut: nil
            )
        }
    }

    public func teardown() {
        if let s = session {
            VTCompressionSessionInvalidate(s)
            session = nil
        }
    }

    deinit {
        teardown()
    }

    private static let compressionOutputCallback: VTCompressionOutputCallback = { refcon, _, status, _, sampleBuffer in
        guard status == noErr, let refcon, let sampleBuffer else { return }
        let encoder = Unmanaged<VideoToolboxEncoder>.fromOpaque(refcon).takeUnretainedValue()
        encoder.handleEncodedSample(sampleBuffer)
    }

    private func handleEncodedSample(_ sampleBuffer: CMSampleBuffer) {
        guard let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer, createIfNecessary: false) as? [[CFString: Any]],
              let first = attachments.first else {
            return
        }
        let notSync = (first[kCMSampleAttachmentKey_NotSync] as? Bool) ?? false
        let isKeyframe = !notSync

        var annexB = Data()
        let startCode: [UInt8] = [0x00, 0x00, 0x00, 0x01]

        if isKeyframe, let formatDesc = CMSampleBufferGetFormatDescription(sampleBuffer) {
            var spsPtr: UnsafePointer<UInt8>?
            var spsSize = 0
            var ppsPtr: UnsafePointer<UInt8>?
            var ppsSize = 0
            if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(formatDesc, parameterSetIndex: 0, parameterSetPointerOut: &spsPtr, parameterSetSizeOut: &spsSize, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr,
               let spsPtr {
                annexB.append(contentsOf: startCode)
                annexB.append(spsPtr, count: spsSize)
            }
            if CMVideoFormatDescriptionGetH264ParameterSetAtIndex(formatDesc, parameterSetIndex: 1, parameterSetPointerOut: &ppsPtr, parameterSetSizeOut: &ppsSize, parameterSetCountOut: nil, nalUnitHeaderLengthOut: nil) == noErr,
               let ppsPtr {
                annexB.append(contentsOf: startCode)
                annexB.append(ppsPtr, count: ppsSize)
            }
        }

        guard let dataBuffer = CMSampleBufferGetDataBuffer(sampleBuffer) else { return }
        var totalLength = 0
        var dataPointer: UnsafeMutablePointer<Int8>?
        guard CMBlockBufferGetDataPointer(dataBuffer, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &totalLength, dataPointerOut: &dataPointer) == noErr,
              let dataPointer else {
            return
        }

        var offset = 0
        while offset + 4 <= totalLength {
            var nalLenBE: UInt32 = 0
            memcpy(&nalLenBE, dataPointer.advanced(by: offset), 4)
            let nalLen = Int(UInt32(bigEndian: nalLenBE))
            offset += 4
            guard nalLen > 0, offset + nalLen <= totalLength else { break }
            annexB.append(contentsOf: startCode)
            annexB.append(UnsafeRawPointer(dataPointer.advanced(by: offset)).assumingMemoryBound(to: UInt8.self), count: nalLen)
            offset += nalLen
        }

        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        let ptsUs = UInt64(max(0, CMTimeGetSeconds(pts) * 1_000_000.0))
        onEncodedFrame?(EncodedVideoFrame(
            annexBData: annexB,
            isKeyframe: isKeyframe,
            ptsUs: ptsUs,
            width: Int(width),
            height: Int(height)
        ))
    }
}
