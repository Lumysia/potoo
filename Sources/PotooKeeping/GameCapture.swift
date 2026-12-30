import PotooInterface
#if os(macOS)
import AppKit
import CoreMedia
import Foundation
import PotooSystem
@preconcurrency import ScreenCaptureKit
#endif

extension GamePictureSize {
    /// The pixels a picture of these proportions gets, never more than it has and always even.
    package func fitting(width: Double, height: Double) -> (width: Int, height: Int) {
        let scale = min(1, Double(side) / max(1, min(width, height)))
        func even(_ length: Double) -> Int { max(2, Int(length * scale / 2 + 0.01) * 2) }
        return (even(width), even(height))
    }
}

#if os(macOS)
/// Hands over the window and the sound of a game that runs in a process of its own.
package actor GameCapture {
    private struct Running {
        let stream: SCStream
        let output: CaptureOutput
        let pid: Int32
        let pixels: CGSize
        var size: GamePictureSize
    }

    private static let log = Log("sharing")
    private static let secondTry = Duration.seconds(1)
    private var running: Running?
    private var turn = 0

    package init() {}

    /// Whether the window can be handed over, asking the player for the permission where it is missing.
    @discardableResult
    package func check(_ pid: Int32?) async throws(Reason) -> Int32 {
        guard ScreenRecording.isAllowed || ScreenRecording.ask() else { throw Reason.screenRecordingNotAllowed }
        guard let pid, let game = await GameProcess.shown(by: pid) else { throw Reason.sessionEnded }
        return game
    }

    package func share(_ pid: Int32?, with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) {
        turn += 1
        guard let tap else { return await stop() }
        guard let pid else { throw Reason.sessionEnded }
        if let running, running.output.tap === tap {
            guard running.size != size else { return }
            self.running?.size = size
            do { try await running.stream.updateConfiguration(Self.configuration(size, of: running.pixels)) } catch { throw Self.reason(error) }
            return
        }
        await stop()
        try await open(pid, tap, size, in: turn)
    }

    private func stop() async {
        guard let ended = running else { return }
        running = nil
        try? await ended.stream.stopCapture()
    }

    private func open(_ pid: Int32, _ tap: any GameTap, _ size: GamePictureSize, in turn: Int) async throws(Reason) {
        let game = try await check(pid)
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: false)
            let windows = content.windows.filter { $0.owningApplication?.processID == game && $0.windowLayer == 0 }
            guard let window = windows.max(by: { Self.rank($0) < Self.rank($1) }) else { throw Reason.notFound.with(["missing": "window"]) }
            let filter = SCContentFilter(desktopIndependentWindow: window)
            let scale = CGFloat(filter.pointPixelScale)
            let pixels = CGSize(width: filter.contentRect.width * scale, height: filter.contentRect.height * scale)
            let output = CaptureOutput(tap) { [weak self] output, isByPlayer in Task { await self?.stopped(output, isByPlayer) } }
            let stream = SCStream(filter: filter, configuration: Self.configuration(size, of: pixels), delegate: output)
            try stream.addStreamOutput(output, type: .screen, sampleHandlerQueue: output.queue)
            try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: output.queue)
            try await stream.startCapture()
            guard self.turn == turn else {
                try? await stream.stopCapture()
                return
            }
            running = Running(stream: stream, output: output, pid: pid, pixels: pixels, size: size)
        } catch {
            throw Self.reason(error)
        }
    }

    /// The system stops a capture when the game changes its window, and when the player says so in
    /// the menu bar.
    private func stopped(_ output: CaptureOutput, _ isByPlayer: Bool) async {
        guard let ended = running, ended.output === output else { return }
        running = nil
        let turn = turn
        if !isByPlayer {
            try? await Task.sleep(for: Self.secondTry)
            guard self.turn == turn else { return }
            do throws(Reason) { return try await open(ended.pid, output.tap, ended.size, in: turn) } catch {
                Self.log.note("phase=capture reason=\(error.code)")
            }
            guard self.turn == turn else { return }
        }
        output.tap.ended()
    }

    private static func rank(_ window: SCWindow) -> CGFloat {
        window.frame.width * window.frame.height * (window.isOnScreen ? 2 : 1)
    }

    private static func reason(_ error: any Error) -> Reason {
        if let reason = error as? Reason { return reason }
        if (error as? SCStreamError)?.code == .userDeclined { return Reason.screenRecordingNotAllowed }
        return Reason.unexpected.with(["cause": GameProcess.cause(of: error)])
    }

    private static func configuration(_ size: GamePictureSize, of pixels: CGSize) -> SCStreamConfiguration {
        let configuration = SCStreamConfiguration()
        (configuration.width, configuration.height) = size.fitting(width: pixels.width, height: pixels.height)
        configuration.scalesToFit = true
        configuration.minimumFrameInterval = CMTime(value: 1, timescale: CMTimeScale(size.framesPerSecond))
        configuration.pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        configuration.colorMatrix = CGDisplayStream.yCbCrMatrix_ITU_R_709_2
        configuration.colorSpaceName = CGColorSpace.itur_709
        configuration.queueDepth = 5
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = true
        configuration.capturesAudio = true
        configuration.sampleRate = CaptureOutput.rate
        configuration.channelCount = CaptureOutput.channels
        return configuration
    }
}

/// Everything but `tap` is only touched on `queue`.
private final class CaptureOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    static let rate = 48_000
    static let channels = 2

    let tap: any GameTap
    let queue = DispatchQueue(label: "app.potoo.capture", qos: .userInteractive)
    private let stopped: @Sendable (CaptureOutput, Bool) -> Void
    private var last: CVPixelBuffer?
    private var samples: [Int16] = []

    init(_ tap: any GameTap, stopped: @escaping @Sendable (CaptureOutput, Bool) -> Void) {
        self.tap = tap
        self.stopped = stopped
    }

    func stream(_ stream: SCStream, didStopWithError error: any Error) {
        stopped(self, (error as? SCStreamError)?.code == .userStopped)
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        let time = CMTimeConvertScale(sample.presentationTimeStamp, timescale: 1_000_000_000, method: .default)
        guard sample.isValid, time.isValid, time.value > 0 else { return }
        switch type {
        case .screen: picture(sample, at: UInt64(time.value))
        case .audio: sound(sample, at: UInt64(time.value))
        default: break
        }
    }

    /// A game standing still brings no new picture, but someone may have just begun to watch.
    private func picture(_ sample: CMSampleBuffer, at time: UInt64) {
        let facts = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]]
        guard let raw = facts?.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
        switch status {
        case .complete, .started: last = sample.imageBuffer ?? last
        case .idle: break
        default: return
        }
        if let last { tap.picture(last, at: time) }
    }

    private func sound(_ sample: CMSampleBuffer, at time: UInt64) {
        guard let format = sample.formatDescription?.audioStreamBasicDescription, format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else { return }
        let frames = sample.numSamples, channels = Int(format.mChannelsPerFrame)
        guard frames > 0, channels > 0 else { return }
        samples = [Int16](repeating: 0, count: frames * channels)
        try? sample.withAudioBufferList { list, _ in
            var channel = 0
            for buffer in list {
                let held = Int(buffer.mNumberChannels)
                guard let from = buffer.mData?.assumingMemoryBound(to: Float.self), channel + held <= channels, Int(buffer.mDataByteSize) >= frames * held * 4 else { return }
                for frame in 0..<frames {
                    for part in 0..<held {
                        samples[frame * channels + channel + part] = Int16(max(-1, min(1, from[frame * held + part])) * 32_767)
                    }
                }
                channel += held
            }
        }
        samples.withUnsafeBufferPointer { samples in
            guard let base = samples.baseAddress else { return }
            tap.sound(GameSoundPiece(output: 0, samples: base, frames: frames, channels: channels, rate: Int(format.mSampleRate), time: time))
        }
    }
}
#else
/// Only Macs run games in processes of their own that people see.
package struct GameCapture: Sendable {
    package init() {}

    package func check(_ pid: Int32?) async throws(Reason) { throw Reason.unsupported.with(["command": "share"]) }

    package func share(_ pid: Int32?, with tap: (any GameTap)?, at size: GamePictureSize) async throws(Reason) {
        throw Reason.unsupported.with(["command": "share"])
    }
}
#endif
