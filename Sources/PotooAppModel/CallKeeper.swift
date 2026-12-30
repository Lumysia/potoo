import BurrowCore
import Foundation
import Observation
import PotooBell
import PotooBurrow
import PotooInterface

/// Keeps the system's call screen, Burrow's ringing calls and the voice that runs in step: one
/// call of the system's for each conversation, whoever hears of it first.
@MainActor @Observable
final class CallKeeper {
    typealias Tell = @MainActor (_ scope: Scope, _ caller: PersonID?, _ isMissed: Bool) async -> Void

    private enum Input: Sendable {
        case ringing([RingingCall])
        case system(SystemCallEvent)
        case running(RunningCall?)
        case late(UUID)
        case overdue(UUID)
        case looked(UUID, isLast: Bool)
    }

    private struct Kept {
        var call: SystemCall
        var caller: PersonID?
        /// Whether Burrow knows the call too, and not just the extension that reported it.
        var wasRinging = false
        /// Whether this device joined, or is about to.
        var isTaken = false
        var hasRun = false
        var isConnected = false
        var isMuted = false
        /// Whether the system rings for it, and not only is about to because the extension asked.
        var isShown = true
        var alarm: Task<Void, Never>?
        var looks: Task<Void, Never>?
    }

    /// A call that a notification tells of.
    private struct Told {
        var call: RingingCall
        var id: UUID?
        /// Whether the player wants calls to ring.
        var isWanted = true
    }

    /// How long things outside Potoo may take before it goes on without them.
    struct Patience: Sendable {
        /// The extension asked the system to ring, which then tells the app.
        var handover = Duration.seconds(3)
        /// The caller's device is reached, after Burrow caught up.
        var reaching = Duration.seconds(10)
        /// A call that was answered runs or fails.
        var joining = Duration.seconds(15)
    }

    private static let log = Log("calls")
    private static let slack: TimeInterval = 1

    private let services: AppServices
    private let name: @MainActor (Scope) -> String
    private let rings: @MainActor () async -> Bool
    private let tell: Tell
    private let withdraw: @MainActor (Scope) async -> Void
    var patience = Patience()
    private var kept: [Scope: Kept] = [:]
    private var told: [Scope: Told] = [:]
    private var over: Set<UUID> = []
    private var input: AsyncStream<Input>.Continuation?

    /// `rings` says whether the player wants calls to ring, `tell` posts a notification for one.
    init(services: AppServices, name: @escaping @MainActor (Scope) -> String, rings: @escaping @MainActor () async -> Bool, tell: @escaping Tell, withdraw: @escaping @MainActor (Scope) async -> Void) {
        self.services = services
        self.name = name
        self.rings = rings
        self.tell = tell
        self.withdraw = withdraw
    }

    /// Without a voice nobody could answer, so the system isn't asked to ring.
    private var system: (any SystemCalls)? { services.voice == nil ? nil : services.system.calls }

    func follow(_ burrow: Burrow) async {
        let (inputs, input) = AsyncStream.makeStream(of: Input.self)
        self.input = input
        await withTaskGroup { group in
            group.addTask { for await calls in burrow.calls.ringing { input.yield(.ringing(calls)) } }
            if let system {
                group.addTask { for await event in await system.events() { input.yield(.system(event)) } }
            }
            if let voice = services.voice {
                group.addTask { for await call in voice.running { input.yield(.running(call)) } }
            }
            group.addTask { for await next in inputs { await self.take(next, on: burrow) } }
        }
        await close()
    }

    private func take(_ input: Input, on burrow: Burrow) async {
        switch input {
        case .ringing(let calls): await show(calls, on: burrow)
        case .system(.reported(let call)): await adopt(call, on: burrow)
        case .system(.reset): await reset()
        case .system(.asked(let request)): await answer(request, on: burrow)
        case .system(.audio(let isOn)): if isOn { await services.voice?.audioActivated() } else { await services.voice?.audioDeactivated() }
        case .running(let call): await follow(call)
        case .late(let id): await late(id, on: burrow)
        case .overdue(let id): if let scope = scope(of: id), kept[scope]?.isShown == false { await present(scope) }
        case .looked(let id, let isLast): await look(at: id, isLast: isLast, on: burrow)
        }
    }

    func isTold(of scope: Scope) -> Bool { told[scope] != nil }
    /// The calls that ring without the system's screen.
    var ringing: [RingingCall] { told.values.filter(\.isWanted).map(\.call).sorted { $0.until < $1.until } }
    func ringingEnd(in scope: Scope) -> Date? { kept[scope]?.call.until }

    private func scope(of call: UUID) -> Scope? { kept.first { $0.value.call.id == call }?.key }

    // MARK: Ringing

    private func show(_ calls: [RingingCall], on burrow: Burrow) async {
        let ringing = Dictionary(calls.map { ($0.scope, $0) }) { first, _ in first }
        for (scope, one) in kept where one.wasRinging && !one.isTaken && ringing[scope] == nil {
            guard let end = await ending(of: scope, on: burrow) else { continue }
            await self.end(scope, as: end)
        }
        for (scope, one) in told where ringing[scope] == nil {
            guard let end = await ending(of: scope, on: burrow) else { continue }
            told[scope] = nil
            if let id = one.id { services.bell?.pocket.stopRing(id, in: scope, for: services.player) }
            if end == .unanswered { await tell(scope, one.call.from, true) } else { await withdraw(scope) }
        }
        for call in calls {
            if let one = kept[call.scope] {
                kept[call.scope]?.wasRinging = true
                kept[call.scope]?.caller = call.from
                guard !one.isTaken, one.call.until != call.until else { continue }
                kept[call.scope]?.call.until = call.until
                kept[call.scope]?.alarm?.cancel()
                kept[call.scope]?.alarm = alarm(.late(one.call.id), at: call.until)
            } else if told[call.scope] == nil {
                await ring(call)
            }
        }
    }

    /// Why a call stopped ringing, or nil when it rings after all.
    private func ending(of scope: Scope, on burrow: Burrow) async -> SystemCallEnd? {
        switch await burrow.calls.standing(of: scope) {
        case .ringing: nil
        case .handled: .answeredElsewhere
        case .muted: .over
        case .missed, .unknown: .unanswered
        }
    }

    private func ring(_ call: RingingCall) async {
        guard services.voice != nil, let link = call.scope.link else { return }
        let isWanted = await rings()
        guard system != nil, isWanted else {
            told[call.scope] = Told(call: call, isWanted: isWanted)
            return await tell(call.scope, call.from, false)
        }
        let ring = services.bell?.pocket.ring(in: call.scope, for: services.player, until: call.until)
        if let ring, ring.isNotice, !ring.isOver {
            told[call.scope] = Told(call: call, id: ring.id)
            return
        }
        let isComing = ring.map { !$0.isFirst && !$0.isOver } ?? false
        let id = ring.flatMap { $0.isOver ? nil : $0.id } ?? UUID()
        let shown = SystemCall(id: id, name: name(call.scope), link: link, player: services.player, until: call.until)
        kept[call.scope] = Kept(call: shown, caller: call.from, wasRinging: true, isShown: false, alarm: alarm(.late(id), at: call.until))
        if isComing { kept[call.scope]?.looks = later(.overdue(id), after: patience.handover) } else { await present(call.scope) }
    }

    private func present(_ scope: Scope) async {
        guard let system, let one = kept[scope] else { return }
        kept[scope]?.isShown = true
        do throws(Reason) {
            try await system.ring(one.call)
            await withdraw(scope)
        } catch {
            Self.log.note("phase=refused reason=\(error.code)")
            forget(scope, isOver: false)
            guard let caller = one.caller else { return }
            services.bell?.pocket.showAsNotice(one.call.id, in: scope, for: services.player)
            told[scope] = Told(call: RingingCall(scope: scope, from: caller, until: one.call.until), id: one.call.id)
            await tell(scope, caller, false)
        }
    }

    /// The system rings for it already, so it can't just be left alone when there is nothing to it.
    private func adopt(_ call: SystemCall, on burrow: Burrow) async {
        let scope = (try? AppRoute(url: call.link))?.conversation
        if let scope, kept[scope]?.call.id == call.id {
            kept[scope]?.isShown = true
            kept[scope]?.looks?.cancel()
            return
        }
        var call = call
        call.until = min(call.until, Date().addingTimeInterval(CallStart.ringing / .seconds(1)))
        guard let scope, call.player == services.player, !over.contains(call.id), kept[scope] == nil, told[scope] == nil, call.until > Date(), await rings() else {
            await system?.end(call.id, as: call.until > Date() ? .over : .unanswered)
            return
        }
        kept[scope] = Kept(call: call, alarm: alarm(.late(call.id), at: call.until))
        let id = call.id
        kept[scope]?.looks = Task { [input, patience] in
            await burrow.catchUp()
            input?.yield(.looked(id, isLast: false))
            guard (try? await Task.sleep(for: patience.reaching)) != nil else { return }
            input?.yield(.looked(id, isLast: true))
        }
    }

    /// Burrow has caught up on a call that only the extension knew. It may be over by now, but
    /// that nobody is in it only counts once their devices had time to be reached.
    private func look(at id: UUID, isLast: Bool, on burrow: Burrow) async {
        guard let scope = scope(of: id), let one = kept[scope], !one.isTaken, !one.wasRinging else { return }
        switch await burrow.calls.standing(of: scope) {
        case .handled: await end(scope, as: .answeredElsewhere)
        case .muted: await end(scope, as: .over)
        case .missed: if isLast { await end(scope, as: .unanswered) }
        case .ringing, .unknown: break
        }
    }

    private func late(_ id: UUID, on burrow: Burrow) async {
        guard let scope = scope(of: id), let one = kept[scope] else { return }
        if !one.isTaken { return await end(scope, as: await ending(of: scope, on: burrow) ?? .unanswered) }
        guard !one.hasRun else { return }
        await end(scope, as: .failed)
        await services.voice?.leave()
    }

    private func alarm(_ input: Input, at end: Date) -> Task<Void, Never> {
        later(input, after: .seconds(max(0, end.timeIntervalSinceNow) + Self.slack))
    }

    private func later(_ next: Input, after delay: Duration) -> Task<Void, Never> {
        Task { [input] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            input?.yield(next)
        }
    }

    // MARK: The system's buttons

    private func answer(_ request: SystemCallRequest, on burrow: Burrow) async {
        guard let voice = services.voice, let scope = kept.first(where: { $0.value.call.id == request.call })?.key, let one = kept[scope] else {
            return await request.finish(false)
        }
        switch request.action {
        case .answer:
            if !one.isTaken {
                kept[scope]?.isTaken = true
                kept[scope]?.alarm?.cancel()
                kept[scope]?.alarm = later(.late(one.call.id), after: patience.joining)
                await voice.join(scope, isMuted: false)
            }
        case .end:
            forget(scope)
            if one.isTaken {
                await voice.leave()
            } else {
                try? await burrow.calls.decline(scope, until: one.call.until)
                await services.system.calls?.stay { await burrow.handOver() }
            }
        case .mute(let isMuted):
            kept[scope]?.isMuted = isMuted
            await voice.setMuted(isMuted)
        }
        await request.finish(true)
    }

    // MARK: The voice

    private func follow(_ running: RunningCall?) async {
        for (scope, one) in kept where one.hasRun && scope != running?.scope { await end(scope, as: .over) }
        guard let running, let system, let scope = running.scope, let link = scope.link else { return }
        if case .ended(let reason) = running.phase {
            if kept[scope]?.isTaken == true { await end(scope, as: reason == nil ? .over : .failed) }
            return
        }
        let before = kept[scope]
        if before == nil {
            let ring = services.bell?.pocket.ring(in: scope, for: services.player, until: Date().addingTimeInterval(CallStart.ringing / .seconds(1)))
            let id = ring.flatMap { $0.isOver ? nil : $0.id } ?? UUID()
            kept[scope] = Kept(call: SystemCall(id: id, name: name(scope), link: link, player: services.player, until: .distantFuture))
            if told.removeValue(forKey: scope) != nil { await withdraw(scope) }
        }
        guard let call = kept[scope]?.call else { return }
        kept[scope]?.isTaken = true
        kept[scope]?.hasRun = true
        kept[scope]?.alarm?.cancel()
        if let before, before.isTaken || before.isShown {
            if !before.isTaken { await system.answer(call.id) }
        } else {
            kept[scope]?.isShown = true
            do throws(Reason) { try await system.start(call) } catch {
                Self.log.problem("phase=start reason=\(error.code)")
                forget(scope)
                await services.voice?.leave()
                return
            }
        }
        if running.phase == .connected, before?.isConnected != true {
            kept[scope]?.isConnected = true
            await system.connected(call.id)
        }
        if kept[scope]?.isMuted != running.isMuted {
            kept[scope]?.isMuted = running.isMuted
            await system.mute(call.id, running.isMuted)
        }
    }

    // MARK: Ending

    private func end(_ scope: Scope, as end: SystemCallEnd) async {
        guard let one = kept[scope] else { return }
        forget(scope)
        await system?.end(one.call.id, as: end)
        if end == .unanswered { await tell(scope, one.caller, true) }
    }

    private func forget(_ scope: Scope, isOver: Bool = true) {
        guard let one = kept.removeValue(forKey: scope) else { return }
        one.alarm?.cancel()
        one.looks?.cancel()
        guard isOver else { return }
        over.insert(one.call.id)
        services.bell?.pocket.stopRing(one.call.id, in: scope, for: services.player)
    }

    /// The system lost all of its calls.
    private func reset() async {
        let wasTaken = kept.values.contains(where: \.isTaken)
        for scope in kept.keys { forget(scope) }
        await services.voice?.audioDeactivated()
        if wasTaken { await services.voice?.leave() }
    }

    private func close() async {
        let wasTaken = kept.values.contains(where: \.isTaken)
        for scope in kept.keys { await end(scope, as: .over) }
        for scope in told.keys { await withdraw(scope) }
        told = [:]
        if wasTaken { await services.voice?.leave() }
    }
}
