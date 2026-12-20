#if os(iOS)
import BackgroundTasks
import Foundation
import PotooAppModel
import PotooInterface
import UIKit

/// Keeps the work the player started going while the screen is off or Potoo is behind another
/// app. In front the screen stays on while a game is prepared. Each game being prepared also
/// gets a continued processing task, which keeps Potoo running in the background and shows the
/// game, its speed and its time left on the Lock Screen and in the Dynamic Island, with the
/// system's own Stop button. Stopping it, or the system running out of room, ends only that
/// continuation: the preparation itself goes on whenever Potoo runs. The system shows a task
/// as failed when it is ended with an error or with its bar short of full, so only a
/// preparation that really failed ends that way.
@MainActor
final class WorkKeeper {
    static let shared = WorkKeeper()

    private struct Shown: Equatable {
        var name: String
        var line: String
        var units: Int64
    }

    private enum Ending {
        case done, paused, failed
    }

    private static let units: Int64 = 1000

    private var continuations = BackgroundContinuations()
    private var tasks: [DownloadsModel.Task] = []
    private var identifiers: [TitleID: String] = [:]
    private var running: [TitleID: BGContinuedProcessingTask] = [:]
    private var shown: [TitleID: Shown] = [:]
    private let log = Log("work")
    private var becameActive: Task<Void, Never>?

    private init() {
        becameActive = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: UIApplication.didBecomeActiveNotification) {
                self?.update()
            }
        }
    }

    func update(_ tasks: [DownloadsModel.Task]) {
        self.tasks = tasks
        update()
    }

    private func update() {
        let isInFront = UIApplication.shared.applicationState == .active
        UIApplication.shared.isIdleTimerDisabled = isInFront && tasks.contains(where: \.isWorking)
        for command in continuations.reconcile(tasks, isInFront: isInFront) {
            switch command {
            case .submit(let title): submit(title)
            case .finish(let title, let succeeded): finish(title, succeeded: succeeded)
            }
        }
        for task in tasks { show(task) }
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
        guard continuations.started(title) else {
            end(continued, title, tasks.contains { $0.title == title } ? .failed : .done)
            return
        }
        continued.expirationHandler = { [weak self] in
            Task { @MainActor in self?.expired(title, continued) }
        }
        running[title] = continued
        log.note("title=\(title.rawValue) phase=running")
        if let task = tasks.first(where: { $0.title == title }) { show(task) }
    }

    private func expired(_ title: TitleID, _ continued: BGContinuedProcessingTask) {
        guard running[title] === continued else { return }
        log.note("title=\(title.rawValue) phase=ended-by-system")
        running[title] = nil
        shown[title] = nil
        identifiers[title] = nil
        continuations.ended(title)
        end(continued, title, .paused)
    }

    private func finish(_ title: TitleID, succeeded: Bool) {
        shown[title] = nil
        let identifier = identifiers.removeValue(forKey: title)
        if let continued = running.removeValue(forKey: title) {
            end(continued, title, succeeded ? .done : .failed)
            log.note("title=\(title.rawValue) phase=finished succeeded=\(succeeded)")
        } else if let identifier {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: identifier)
            log.note("title=\(title.rawValue) phase=withdrawn")
        }
    }

    private func end(_ continued: BGContinuedProcessingTask, _ title: TitleID, _ ending: Ending) {
        if ending != .failed {
            continued.progress.totalUnitCount = Self.units
            continued.progress.completedUnitCount = Self.units
        }
        let name = tasks.first { $0.title == title }?.name ?? shown[title]?.name
        if let name, ending != .done {
            continued.updateTitle(name, subtitle: ending == .paused ? String(localized: "Paused · open Potoo to continue") : String(localized: "Couldn’t finish · open Potoo to retry"))
        }
        continued.setTaskCompleted(success: ending != .failed)
    }

    private func show(_ task: DownloadsModel.Task) {
        guard let continued = running[task.title] else { return }
        let now = Shown(name: task.name, line: task.preparation.systemLine, units: Int64(task.preparation.workFraction * Double(Self.units)))
        guard shown[task.title] != now else { return }
        shown[task.title] = now
        continued.progress.totalUnitCount = Self.units
        continued.progress.completedUnitCount = now.units
        continued.updateTitle(now.name, subtitle: now.line)
    }
}
#endif
