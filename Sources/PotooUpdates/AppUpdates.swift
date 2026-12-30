#if os(macOS)
import AppKit
import Combine
import Observation
import PotooInterface
import Sparkle

/// The updates of a Mac app, for a copy whose `UpdateOffer` is `feed`.
@Observable
@MainActor
public final class AppUpdates {
    public private(set) var canCheck = false
    public private(set) var lastCheck: Date?
    public private(set) var frequency = UpdateFrequency.daily
    public private(set) var installsByItself = false

    @ObservationIgnored private let updater: SPUUpdater
    @ObservationIgnored private let controller: SPUStandardUpdaterController
    @ObservationIgnored private let manners: UpdateManners
    @ObservationIgnored private var following: Set<AnyCancellable> = []

    /// `isBusy` tells whether quitting would cut something off, and `waits` asks the person whether
    /// an update they started should wait until it wouldn't.
    public init(isBusy: @escaping @MainActor () async -> Bool, waits: @escaping @MainActor () -> Bool) {
        let manners = UpdateManners(isBusy: isBusy, waits: waits)
        self.manners = manners
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: manners, userDriverDelegate: manners)
        updater = controller.updater
        manners.show = { [weak self] in self?.check() }
        updater.publisher(for: \.canCheckForUpdates).sink { [weak self] in self?.canCheck = $0 }.store(in: &following)
        updater.publisher(for: \.lastUpdateCheckDate).sink { [weak self] in self?.lastCheck = $0 }.store(in: &following)
        updater.publisher(for: \.automaticallyChecksForUpdates).combineLatest(updater.publisher(for: \.updateCheckInterval))
            .sink { [weak self] checks, interval in self?.frequency = checks ? UpdateFrequency(every: interval) : .manually }
            .store(in: &following)
        updater.publisher(for: \.automaticallyDownloadsUpdates).sink { [weak self] in self?.installsByItself = $0 }.store(in: &following)
    }

    public func check() {
        updater.checkForUpdates()
    }

    public func setFrequency(_ frequency: UpdateFrequency) {
        if let interval = frequency.interval { updater.updateCheckInterval = interval }
        updater.automaticallyChecksForUpdates = frequency != .manually
    }

    public func setInstallsByItself(_ on: Bool) {
        updater.automaticallyDownloadsUpdates = on
    }
}

@MainActor
private final class UpdateManners: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    private static let log = Log("updates")
    private static let pause: Duration = .seconds(5)

    var show: () -> Void = {}
    private let isBusy: @MainActor () async -> Bool
    private let waits: @MainActor () -> Bool
    private var showing: Task<Void, Never>?

    init(isBusy: @escaping @MainActor () async -> Bool, waits: @escaping @MainActor () -> Bool) {
        self.isBusy = isBusy
        self.waits = waits
    }

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        false
    }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        showing?.cancel()
        guard !handleShowingUpdate else { return }
        Self.log.note("version \(update.displayVersionString) found")
        showing = Task {
            while await !isInFrontAndFree() {
                guard (try? await Task.sleep(for: Self.pause)) != nil else { return }
            }
            guard !Task.isCancelled else { return }
            show()
        }
    }

    private func isInFrontAndFree() async -> Bool {
        guard NSApp.isActive, !isInSheet else { return false }
        return await !isBusy()
    }

    private var isInSheet: Bool {
        NSApp.windows.contains { $0.attachedSheet != nil }
    }

    func standardUserDriverWillFinishUpdateSession() {
        showing?.cancel()
    }

    func updater(_ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem, untilInvokingBlock installHandler: @escaping () -> Void) -> Bool {
        Task {
            if await isBusy(), waits() {
                Self.log.note("version \(item.displayVersionString) waits")
                while await isBusy() || isInSheet { try? await Task.sleep(for: Self.pause) }
            }
            installHandler()
        }
        return true
    }

    /// An open sheet makes a Mac app refuse to quit, which would leave the update waiting without
    /// a word.
    func updaterWillRelaunchApplication(_ updater: SPUUpdater) {
        for window in NSApp.windows { window.preventsApplicationTerminationWhenModal = false }
    }

    func updater(_ updater: SPUUpdater, didAbortWithError error: any Error) {
        let error = error as NSError
        guard error.code != Int(SUError.noUpdateError.rawValue) else { return }
        Self.log.problem("update failed: \(error.domain) \(error.code)")
    }

    func updater(_ updater: SPUUpdater, willInstallUpdate item: SUAppcastItem) {
        Self.log.note("installing version \(item.displayVersionString)")
    }
}
#endif
