#if os(iOS)
import BackgroundTasks
import Foundation
import PotooAppModel
import PotooInterface
import Synchronization
import UIKit

/// The system shows a task as failed when it ends with an error or with its bar short of full, so
/// only a preparation that really failed ends that way.
@MainActor
final class WorkKeeper {
    static let shared = WorkKeeper()

    private nonisolated struct Shown: Equatable {
        var name: String
        var line: String
        var units: Int64
    }

    private nonisolated enum Ending {
        case done, paused, failed

        var line: String? {
            switch self {
            case .done: nil
            case .paused: String(localized: "Paused · open Potoo to continue")
            case .failed: String(localized: "Couldn’t finish · open Potoo to retry")
            }
        }
    }

    /// Ends once, on whichever thread gets there first: the system calls the expiration handler
    /// outside the main actor, and what isn't completed when that returns may be shown as failed.
    private nonisolated final class Lease: @unchecked Sendable {
        static let units: Int64 = 1_000_000

        private let task: BGContinuedProcessingTask
        private let hasEnded = Mutex(false)

        init(_ task: BGContinuedProcessingTask) {
            self.task = task
        }

        func show(_ shown: Shown) {
            guard !hasEnded.withLock({ $0 }) else { return }
            task.progress.totalUnitCount = Self.units
            task.progress.completedUnitCount = shown.units
            task.updateTitle(shown.name, subtitle: shown.line)
        }

        func end(_ ending: Ending, name: String) {
            let isFirst = hasEnded.withLock { hasEnded in
                defer { hasEnded = true }
                return !hasEnded
            }
            guard isFirst else { return }
            if ending != .failed {
                task.progress.totalUnitCount = Self.units
                task.progress.completedUnitCount = Self.units
            }
            if let line = ending.line { task.updateTitle(name, subtitle: line) }
            task.setTaskCompleted(success: ending != .failed)
        }

        func onExpiration(_ handle: @escaping @Sendable () -> Void) {
            task.expirationHandler = handle
        }
    }

    private var continuations = BackgroundContinuations()
    private var tasks: [DownloadsModel.Task] = []
    var isInRoom = false {
        didSet { keepScreenOn() }
    }
    var isTesting = false {
        didSet { keepScreenOn() }
    }
    private var identifiers: [TitleID: String] = [:]
    private var running: [TitleID: Lease] = [:]
    private var shown: [TitleID: Shown] = [:]
    private let log = Log("work")
    private var becameActive: Task<Void, Never>?
    private var ticking: Task<Void, Never>?

    private init() {
        becameActive = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
                self?.cameBack()
            }
        }
    }

    private func cameBack() {
        continuations.cameBack()
        update()
    }

    func update(_ tasks: [DownloadsModel.Task]) {
        self.tasks = tasks
        update()
    }

    private func update() {
        let isInFront = UIApplication.shared.applicationState == .active
        keepScreenOn()
        for command in continuations.reconcile(tasks, isInFront: isInFront) {
            switch command {
            case .submit(let title): submit(title)
            case .finish(let title, let succeeded): finish(title, succeeded: succeeded)
            }
        }
        for task in tasks { show(task) }
    }

    private func keepScreenOn() {
        let isInFront = UIApplication.shared.applicationState == .active
        UIApplication.shared.isIdleTimerDisabled = isInFront && (isInRoom || isTesting || tasks.contains(where: \.isWorking))
    }

    private func keepBarsMoving() {
        guard ticking == nil else { return }
        ticking = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: BackgroundContinuations.longestStill / 2)
                guard let self, !running.isEmpty else { break }
                for task in tasks { show(task) }
            }
            self?.ticking = nil
        }
    }

    private static var identifierPrefix: String? {
        let permitted = Bundle.main.object(forInfoDictionaryKey: "BGTaskSchedulerPermittedIdentifiers") as? [String]
        return permitted?.first { $0.hasSuffix(".*") }.map { String($0.dropLast()) }
    }

    private func submit(_ title: TitleID) {
        guard let task = tasks.first(where: { $0.title == title }), let prefix = Self.identifierPrefix else {
            log.problem("title=\(title.rawValue) phase=not-asked reason=no-permitted-identifier")
            continuations.ended(title)
            return
        }
        let identifier = prefix + title.rawValue + "." + UUID().uuidString
        let scheduler = BGTaskScheduler.shared
        let registered = scheduler.register(forTaskWithIdentifier: identifier, using: .main) { [weak self] launched in
            nonisolated(unsafe) let launched = launched
            MainActor.assumeIsolated { self?.launched(launched, for: title) }
        }
        guard registered else {
            log.problem("title=\(title.rawValue) phase=not-asked reason=not-registered")
            continuations.ended(title)
            return
        }
        identifiers[title] = identifier
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: task.name, subtitle: task.preparation.systemLine)
        do {
            try scheduler.submit(request)
            log.note("title=\(title.rawValue) phase=asked")
        } catch {
            log.problem("title=\(title.rawValue) phase=refused reason=\(error.localizedDescription)")
            identifiers[title] = nil
            continuations.ended(title)
        }
    }

    private func launched(_ launched: BGTask, for title: TitleID) {
        guard let continued = launched as? BGContinuedProcessingTask else { return }
        let lease = Lease(continued)
        let task = tasks.first { $0.title == title }
        let name = task?.name ?? continued.title
        guard continuations.started(title) else {
            lease.end(task == nil ? .done : .paused, name: name)
            return
        }
        lease.onExpiration { [weak self] in
            lease.end(.paused, name: name)
            Task { @MainActor in self?.expired(title, lease) }
        }
        running[title] = lease
        log.note("title=\(title.rawValue) phase=running")
        if let task { show(task) }
        keepBarsMoving()
    }

    private func expired(_ title: TitleID, _ lease: Lease) {
        guard running[title] === lease else { return }
        let bar = Double(shown[title]?.units ?? 0) / Double(Lease.units)
        let uncounted = continuations.uncounted(title, at: .now)?.components.seconds ?? 0
        let isInFront = UIApplication.shared.applicationState == .active
        log.note("title=\(title.rawValue) phase=ended-by-system bar=\(bar) uncounted-s=\(uncounted) in-front=\(isInFront)")
        running[title] = nil
        shown[title] = nil
        identifiers[title] = nil
        continuations.ended(title)
    }

    private func finish(_ title: TitleID, succeeded: Bool) {
        let name = tasks.first { $0.title == title }?.name ?? shown[title]?.name ?? ""
        shown[title] = nil
        let identifier = identifiers.removeValue(forKey: title)
        if let lease = running.removeValue(forKey: title) {
            lease.end(succeeded ? .done : .failed, name: name)
            log.note("title=\(title.rawValue) phase=finished succeeded=\(succeeded)")
        } else if let identifier {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            log.note("title=\(title.rawValue) phase=withdrawn")
        }
    }

    private func show(_ task: DownloadsModel.Task) {
        guard let lease = running[task.title] else { return }
        let bar = continuations.bar(of: task, phaseDone: task.preparation.fraction ?? 0, at: .now)
        let now = Shown(name: task.name, line: task.preparation.systemLine, units: Int64(bar * Double(Lease.units)))
        guard shown[task.title] != now else { return }
        shown[task.title] = now
        lease.show(now)
    }
}
#endif
