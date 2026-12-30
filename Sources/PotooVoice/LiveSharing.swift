import BurrowCore
import BurrowVoice
import Foundation
import PotooBurrow
import PotooInterface
#if os(iOS)
import UIKit
#endif

/// Shares the running game with the call `LiveVoice` is in, and shows what the others share.
public actor LiveSharing: GameSharing {
    private struct Own {
        let number: Int
        let line: any ShareLine
        let feed: ShareFeed
        var pace: PicturePace
        var following: [Task<Void, Never>] = []
        var sending: Task<Void, Never>?
        var guests: [PeerDevice: Guest] = [:]
    }

    private struct Guest {
        let number: Int
        /// Whether Burrow has shown the viewer with a controller, so that one without has lost it.
        var isSeen = false
        /// What the game has not been told yet. Only the newest counts.
        var next: PadState?
        var isTelling = false
    }

    private struct Watched {
        let number: Int
        let share: any WatchedShare
        let following: Task<Void, Never>
    }

    private static let log = Log("sharing")
    private static let start = 8_000_000
    private static let mostGuests = 7

    private let lines: AsyncStream<(any VoiceLine)?>
    private let speaker: GameSpeaker
    private let sessions: any PlaySessions
    private let name: @Sendable (TitleID) async -> String
    private let makeEncoder: @Sendable () -> any PictureEncoder
    private nonisolated let hub = EventHub<Sharing>()
    private var line: (any VoiceLine)?
    private var call = 0
    private var shown = Sharing()
    private var own: Own?
    private var watched: Watched?
    private var number = 0
    private var isStarting = false
    private var turn: Task<Void, Never>?
    private var guestTurn: Task<Void, Never>?

    /// `name` is what a game is called for the others.
    package init(voice: LiveVoice, sessions: any PlaySessions, name: @escaping @Sendable (TitleID) async -> String, makeEncoder: @escaping @Sendable () -> any PictureEncoder) {
        lines = voice.lines
        speaker = voice.speaker
        self.sessions = sessions
        self.name = name
        self.makeEncoder = makeEncoder
    }

    public nonisolated var sharing: AsyncStream<Sharing> {
        let changes = hub.subscribe()
        return AsyncStream { continuation in
            let following = Task {
                continuation.yield(await self.shown)
                for await change in changes { continuation.yield(change) }
                continuation.finish()
            }
            continuation.onTermination = { _ in following.cancel() }
        }
    }

    /// Follows the call and the game until it is cancelled.
    public func follow() async {
        let changes = sessions.changes()
        await withTaskGroup { group in
            group.addTask { for await change in changes { if case .ended = change { await self.stop() } } }
            #if os(iOS)
            group.addTask {
                for await _ in await NotificationCenter.default.notifications(named: UIApplication.didEnterBackgroundNotification).map({ _ in () }) { await self.stop() }
            }
            #endif
            group.addTask {
                var following: Task<Void, Never>?
                for await line in self.lines {
                    following?.cancel()
                    let call = await self.use(line)
                    following = line.map { line in Task { for await shares in line.shares { await self.show(shares, in: call) } } }
                }
                following?.cancel()
            }
        }
        await stop()
        stopWatching()
    }

    private func use(_ line: (any VoiceLine)?) async -> Int {
        self.line = line
        call += 1
        let call = call
        stopWatching()
        show { $0.offered = [] }
        await stop()
        return call
    }

    private func show(_ shares: [GameShare], in call: Int) {
        guard self.call == call else { return }
        let offered = shares.compactMap { share -> SharedGame? in
            guard let details = try? JSONDecoder().decode(ShareDetails.self, from: share.details) else { return nil }
            return SharedGame(from: share.from, title: TitleID(details.title), name: details.name, needsDirectPath: share.needsDirectPath)
        }
        show { $0.offered = offered }
    }

    private func show(_ change: (inout Sharing) -> Void) {
        let before = shown
        change(&shown)
        if shown != before { hub.send(shown) }
    }

    // MARK: Showing one's own

    public func start() async throws(Reason) {
        guard own == nil, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        guard let line else { throw .callDropped }
        let call = call
        guard let session = await sessions.current() else { throw .sessionEnded }
        guard session.capabilities.contains(.sharing) else { throw Reason.unsupported.with(["command": "share"]) }
        let details = ShareDetails(title: session.title.rawValue, name: await name(session.title))
        do throws(Reason) { try await sessions.checkSharing() } catch {
            Self.log.problem("phase=start reason=\(error.code)")
            throw error
        }
        await turn?.value
        guard self.call == call else { throw .callDropped }
        guard await sessions.current()?.id == session.id else { throw .sessionEnded }
        guard self.call == call else { throw .callDropped }
        let share: any ShareLine
        do throws(BurrowError) { share = try line.share(details.bytes) } catch { throw Reason(burrow: error) }
        number += 1
        let number = number
        let feed = ShareFeed(share, encoder: makeEncoder(), whenEnded: { [weak self] in Task { await self?.stop(number) } })
        own = Own(number: number, line: share, feed: feed, pace: PicturePace(bitrate: Self.start))
        show { $0.own = OwnShare(title: session.title) }
        own?.following = [
            Task {
                for await viewers in share.viewers { await self.meet(viewers, number) }
                await self.stop(number)
            },
            Task { for await wish in share.wishes { await self.take(wish, number) } },
            Task { for await input in share.inputs { self.take(input, number) } },
        ]
    }

    public func stop() async {
        guard let number = own?.number else { return }
        await stop(number)
    }

    private func stop(_ number: Int) async {
        guard let ended = own, ended.number == number else { return }
        own = nil
        for task in ended.following { task.cancel() }
        ended.sending?.cancel()
        ended.line.stop()
        show { $0.own = nil }
        await settle()
        for guest in ended.guests.values { try? await tell(guest.number, nil) }
        ended.feed.encoder.end()
    }

    /// The engine draws and encodes only while someone watches.
    private func meet(_ viewers: [ShareViewer], _ number: Int) async {
        guard let share = own, share.number == number else { return }
        show {
            $0.own?.viewers = viewers.map(\.peer)
            $0.own?.players = Set(viewers.filter(\.hasPad).map(\.peer))
        }
        for viewer in viewers where viewer.hasPad { own?.guests[viewer.peer]?.isSeen = true }
        for (peer, guest) in own?.guests ?? [:] {
            let viewer = viewers.first { $0.peer == peer }
            if viewer == nil || (guest.isSeen && viewer?.hasPad == false) { await dismiss(peer, number) }
        }
        guard own?.number == number, viewers.isEmpty == (share.sending != nil) else { return }
        share.sending?.cancel()
        own?.sending = viewers.isEmpty ? nil : Task(priority: .high) { await share.feed.sendSound() }
        own?.feed.encoder.setWorking(!viewers.isEmpty)
        await settle()
    }

    private func take(_ wish: ShareWish, _ number: Int) async {
        guard let share = own, share.number == number else { return }
        switch wish {
        case .wholePicture: share.feed.encoder.makeWhole()
        case .bitrate(let bitrate):
            own?.pace.follow(bitrate)
            guard let size = own?.pace.size else { return }
            share.feed.encoder.setBitrate(bitrate, framesPerSecond: size.framesPerSecond)
            if size != share.pace.size, share.sending != nil { await settle() }
        }
    }

    // MARK: Playing along

    public func letPlay(_ viewer: PeerDevice, _ plays: Bool) async throws(Reason) {
        guard let share = own else { throw .sessionEnded }
        guard plays else {
            share.line.setPad(viewer, false)
            return await dismiss(viewer, share.number)
        }
        guard share.guests[viewer] == nil else { return }
        let taken = Set(share.guests.values.map(\.number))
        guard let number = (1...Self.mostGuests).first(where: { !taken.contains($0) }) else { throw .busy }
        own?.guests[viewer] = Guest(number: number)
        do throws(Reason) { try await tell(number, PadState()) } catch {
            if own?.number == share.number { own?.guests[viewer] = nil }
            throw error
        }
        guard own?.number == share.number, own?.guests[viewer]?.number == number else { return }
        share.line.setPad(viewer, true)
    }

    private func dismiss(_ viewer: PeerDevice, _ number: Int) async {
        guard own?.number == number, let guest = own?.guests.removeValue(forKey: viewer) else { return }
        try? await tell(guest.number, nil)
    }

    func take(_ input: PadInput, _ number: Int) {
        guard own?.number == number, let guest = own?.guests[input.from] else { return }
        own?.guests[input.from]?.next = input.state.flatMap(PadBytes.unpack) ?? PadState()
        guard !guest.isTelling else { return }
        own?.guests[input.from]?.isTelling = true
        Task { await tellNewest(from: input.from, guest.number, number) }
    }

    private func tellNewest(from viewer: PeerDevice, _ guest: Int, _ number: Int) async {
        while own?.number == number, own?.guests[viewer]?.number == guest, let pad = own?.guests[viewer]?.next {
            own?.guests[viewer]?.next = nil
            try? await tell(guest, pad)
        }
        if own?.number == number, own?.guests[viewer]?.number == guest { own?.guests[viewer]?.isTelling = false }
    }

    /// One after the other, so what a guest let go stays let go.
    private func tell(_ guest: Int, _ pad: PadState?) async throws(Reason) {
        let before = guestTurn
        let sessions = sessions
        let next = Task { () -> Reason? in
            await before?.value
            do throws(Reason) { try await sessions.guest(guest, holds: pad) } catch { return error }
            return nil
        }
        guestTurn = Task { _ = await next.value }
        if let reason = await next.value { throw reason }
    }

    /// Tells the engine what is wanted now, one after the other, so the last word is the newest.
    private func settle() async {
        let before = turn
        let next = Task {
            await before?.value
            let share = own?.sending == nil ? nil : own
            do throws(Reason) {
                try await sessions.share(with: share?.feed, at: share?.pace.size ?? PicturePace(bitrate: 0).size)
            } catch {
                guard let share else { return }
                Self.log.problem("phase=engine reason=\(error.code)")
                Task { await stop(share.number) }
            }
        }
        turn = next
        await next.value
    }

    // MARK: Watching

    public func watch(_ sharer: PeerDevice) async -> WatchedGame? {
        guard let line, shown.offered.contains(where: { $0.from == sharer }) else { return nil }
        stopWatching()
        number += 1
        let number = number
        let share = line.watch(sharer)
        let player = GameSoundPlayer()
        speaker.play(player)
        let (pictures, picture) = AsyncStream.makeStream(of: SharedPicture.self)
        let following = Task {
            await withTaskGroup { group in
                group.addTask { for await sound in share.sounds { player.receive(sound) } }
                group.addTask {
                    var last: SharedPicture?
                    for await next in share.pictures {
                        guard let shown = PictureBytes.unpack(next, after: last) else {
                            share.askForWholePicture()
                            continue
                        }
                        last = shown
                        picture.yield(shown)
                    }
                    picture.finish()
                }
            }
            self.stopWatching(number)
        }
        picture.onTermination = { _ in Task { await self.stopWatching(number) } }
        watched = Watched(number: number, share: share, following: following)
        return WatchedGame(pictures: pictures, askForWholePicture: { share.askForWholePicture() }, mayPlay: share.hasPad, hold: { share.sendInput(PadBytes.pack($0)) })
    }

    public func stopWatching() {
        guard let number = watched?.number else { return }
        stopWatching(number)
    }

    private func stopWatching(_ number: Int) {
        guard let ended = watched, ended.number == number else { return }
        watched = nil
        speaker.play(nil)
        ended.share.stop()
        ended.following.cancel()
    }
}
