#if canImport(VideoToolbox)
import CoreMedia
import Foundation
import PotooBurrow
import PotooInterface
import VideoToolbox

/// The device's own video encoder: HEVC, or H.264 where that is missing.
final class HardwareEncoder: PictureEncoder, @unchecked Sendable {
    private static let log = Log("sharing")
    private static let start = 8_000_000

    private let queue = DispatchQueue(label: "app.potoo.sharing", qos: .userInitiated)
    private var take: (@Sendable (SharedPicture, UInt64) -> Void)?
    private var session: VTCompressionSession?
    private var codec = PictureCodec.hevc
    private var size = CMVideoDimensions(width: 0, height: 0)
    private var bitrate = start
    private var framesPerSecond = 60
    private var isWholeNext = true
    private var isWorking = false

    func begin(_ take: @escaping @Sendable (SharedPicture, UInt64) -> Void) {
        queue.async { self.take = take }
    }

    func setWorking(_ isWorking: Bool) {
        queue.async {
            self.isWorking = isWorking
            if !isWorking { self.drop() }
        }
    }

    func encode(_ buffer: GamePictureBuffer, at time: UInt64) {
        nonisolated(unsafe) let buffer = buffer
        queue.async { self.encodeNow(buffer, at: time) }
    }

    func setBitrate(_ bitrate: Int, framesPerSecond: Int) {
        queue.async {
            self.bitrate = bitrate
            self.framesPerSecond = framesPerSecond
            self.applyRate()
        }
    }

    func makeWhole() {
        queue.async { self.isWholeNext = true }
    }

    func end() {
        queue.async {
            self.take = nil
            self.drop()
        }
    }

    private func drop() {
        if let session { VTCompressionSessionInvalidate(session) }
        session = nil
        isWholeNext = true
    }

    private func encodeNow(_ buffer: CVPixelBuffer, at time: UInt64) {
        guard isWorking, let take else { return }
        let size = CMVideoDimensions(width: Int32(CVPixelBufferGetWidth(buffer)), height: Int32(CVPixelBufferGetHeight(buffer)))
        if session == nil || size.width != self.size.width || size.height != self.size.height {
            drop()
            self.size = size
            open()
        }
        guard let session else { return }
        let options = isWholeNext ? [kVTEncodeFrameOptionKey_ForceKeyFrame: true] as CFDictionary : nil
        isWholeNext = false
        let codec = codec
        let status = VTCompressionSessionEncodeFrame(session, imageBuffer: buffer, presentationTimeStamp: CMTime(value: CMTimeValue(time), timescale: 1_000_000_000), duration: .invalid, frameProperties: options, infoFlagsOut: nil) { [weak self] status, _, sample in
            guard status == noErr, let sample, let picture = SharedPicture(sample, codec) else {
                self?.makeWhole()
                return
            }
            take(picture, time)
        }
        guard status != noErr else { return }
        Self.log.problem("phase=encode status=\(status)")
        drop()
    }

    private func open() {
        for codec in [PictureCodec.hevc, .h264] {
            for isLowLatency in [true, false] {
                let wants = isLowLatency ? [kVTVideoEncoderSpecification_EnableLowLatencyRateControl: true] as CFDictionary : nil
                var made: VTCompressionSession?
                let type = codec == .hevc ? kCMVideoCodecType_HEVC : kCMVideoCodecType_H264
                guard VTCompressionSessionCreate(allocator: nil, width: size.width, height: size.height, codecType: type, encoderSpecification: wants, imageBufferAttributes: nil, compressedDataAllocator: nil, outputCallback: nil, refcon: nil, compressionSessionOut: &made) == noErr, let made else { continue }
                session = made
                self.codec = codec
                setUp(made)
                Self.log.note("phase=encoder codec=\(codec) low-latency=\(isLowLatency) size=\(size.width)x\(size.height)")
                return
            }
        }
        Self.log.problem("phase=encoder reason=none")
    }

    private func setUp(_ session: VTCompressionSession) {
        let properties: [CFString: Any] = [
            kVTCompressionPropertyKey_RealTime: true,
            kVTCompressionPropertyKey_AllowFrameReordering: false,
            kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality: true,
            kVTCompressionPropertyKey_ProfileLevel: codec == .hevc ? kVTProfileLevel_HEVC_Main_AutoLevel : kVTProfileLevel_H264_High_AutoLevel,
            kVTCompressionPropertyKey_MaxKeyFrameInterval: Int(Int32.max),
            kVTCompressionPropertyKey_ColorPrimaries: kCMFormatDescriptionColorPrimaries_ITU_R_709_2,
            kVTCompressionPropertyKey_TransferFunction: kCMFormatDescriptionTransferFunction_ITU_R_709_2,
            kVTCompressionPropertyKey_YCbCrMatrix: kCMFormatDescriptionYCbCrMatrix_ITU_R_709_2,
        ]
        for (key, value) in properties {
            let status = VTSessionSetProperty(session, key: key, value: value as CFTypeRef)
            if status != noErr { Self.log.note("phase=encoder property=\(key) status=\(status)") }
        }
        applyRate()
        VTCompressionSessionPrepareToEncodeFrames(session)
    }

    private func applyRate() {
        guard let session else { return }
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_AverageBitRate, value: bitrate as CFNumber)
        VTSessionSetProperty(session, key: kVTCompressionPropertyKey_ExpectedFrameRate, value: framesPerSecond as CFNumber)
    }
}

extension SharedPicture {
    fileprivate init?(_ sample: CMSampleBuffer, _ codec: PictureCodec) {
        guard let format = sample.formatDescription, let bytes = try? sample.dataBuffer?.dataBytes(), !bytes.isEmpty else { return nil }
        let isWhole = sample.sampleAttachments.first?[.notSync] as? Bool != true
        let sets = isWhole ? (codec == .hevc ? format.hevcSets : format.h264Sets) : []
        guard !isWhole || !sets.isEmpty else { return nil }
        self.init(codec: codec, parameterSets: sets, isWhole: isWhole, bytes: bytes)
    }
}

extension CMFormatDescription {
    private typealias Reader = (CMFormatDescription, Int, UnsafeMutablePointer<UnsafePointer<UInt8>?>?, UnsafeMutablePointer<Int>?, UnsafeMutablePointer<Int>?, UnsafeMutablePointer<Int32>?) -> OSStatus

    fileprivate var hevcSets: [Data] {
        sets { CMVideoFormatDescriptionGetHEVCParameterSetAtIndex($0, parameterSetIndex: $1, parameterSetPointerOut: $2, parameterSetSizeOut: $3, parameterSetCountOut: $4, nalUnitHeaderLengthOut: $5) }
    }

    fileprivate var h264Sets: [Data] {
        sets { CMVideoFormatDescriptionGetH264ParameterSetAtIndex($0, parameterSetIndex: $1, parameterSetPointerOut: $2, parameterSetSizeOut: $3, parameterSetCountOut: $4, nalUnitHeaderLengthOut: $5) }
    }

    private func sets(_ read: Reader) -> [Data] {
        var count = 0
        guard read(self, 0, nil, nil, &count, nil) == noErr else { return [] }
        return (0..<count).compactMap { index in
            var bytes: UnsafePointer<UInt8>?
            var length = 0
            guard read(self, index, &bytes, &length, nil, nil) == noErr, let bytes else { return nil }
            return Data(bytes: bytes, count: length)
        }
    }
}

extension LiveSharing {
    /// `name` is what a game is called for the others.
    public init(voice: LiveVoice, sessions: any PlaySessions, name: @escaping @Sendable (TitleID) async -> String) {
        self.init(voice: voice, sessions: sessions, name: name) { HardwareEncoder() }
    }
}
#endif
