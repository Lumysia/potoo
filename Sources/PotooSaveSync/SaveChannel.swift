import Foundation
import PotooInterface

/// One way for saves to reach a person's other devices: a folder all of them share. It only carries files; what they mean, who writes them and which save is the newest is the same for every channel and decided outside it.
public protocol SaveChannel: Sendable {
    var files: any ChannelFiles { get }
    func status() async -> SaveCloudStatus
    /// Where everything the channel shares is.
    func folder() async throws(Reason) -> URL
    /// Files another device or this one changed.
    func changes() -> AsyncStream<[URL]>
}

/// How the files of a channel's folder are read and written while it may be changing them itself.
public protocol ChannelFiles: Sendable {
    /// Fails when a file doesn't get here.
    func bringDown(_ files: [URL]) async throws(Reason)
    func read(_ file: URL) throws(Reason) -> Data
    func create(_ folder: URL) throws(Reason)
    func change(_ file: URL, _ body: (URL) throws -> Void) throws(Reason)
}
