#if canImport(CoreMedia)
import CoreMedia
import PotooBurrow

extension SharedPicture {
    /// The picture as the system's video layer takes it, to be shown at once.
    nonisolated public func sample() throws -> CMSampleBuffer {
        let format = switch codec {
        case .hevc: try CMFormatDescription(hevcParameterSets: parameterSets)
        case .h264: try CMFormatDescription(h264ParameterSets: parameterSets)
        }
        let block = try CMBlockBuffer(length: bytes.count)
        try bytes.withUnsafeBytes { try block.replaceDataBytes(with: $0) }
        let sample = try CMSampleBuffer(dataBuffer: block, formatDescription: format, numSamples: 1, sampleTimings: [CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: .zero, decodeTimeStamp: .invalid)], sampleSizes: [bytes.count])
        sample.sampleAttachments[0][.displayImmediately] = true
        if !isWhole { sample.sampleAttachments[0][.notSync] = true }
        return sample
    }
}
#endif
