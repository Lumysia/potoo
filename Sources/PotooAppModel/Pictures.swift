import BurrowCore
import Foundation
import Observation
import PotooBurrow
import PotooInterface

@Observable
public final class Pictures {
    private let photos: any PlayerPhotos
    private var fetching: [PlayerPhoto: Task<Void, Never>] = [:]
    private var failed: Set<PlayerPhoto> = []
    private var arrivals = 0

    public var burrow: Burrow? {
        didSet {
            guard burrow !== oldValue else { return }
            for task in fetching.values { task.cancel() }
            fetching = [:]
            failed = []
        }
    }

    public init(photos: any PlayerPhotos) {
        self.photos = photos
    }

    public func jpeg(of photo: PlayerPhoto) -> Data? {
        _ = arrivals
        return photos.jpeg(of: photo)
    }

    public func keep(_ image: Data) async -> PlayerPhoto? {
        guard let jpeg = await photos.prepare(image) else { return nil }
        let photo = PlayerPhoto(of: jpeg)
        do throws(Reason) {
            try photos.keep(jpeg, as: photo)
        } catch {
            return nil
        }
        return photo
    }

    public func fetch(_ photo: PlayerPhoto) {
        guard let burrow, let file = photo.file, fetching[photo] == nil, !failed.contains(photo), photos.jpeg(of: photo) == nil else { return }
        let job = burrow.files.fetch(file, to: FileLocation(root: AppFolder.pictures.rawValue, path: photo.fileName))
        fetching[photo] = Task { [weak self] in
            await withTaskCancellationHandler {
                for await progress in job.progress {
                    switch progress.state {
                    case .done: self?.arrived(photo)
                    case .failed: self?.gaveUp(on: photo)
                    case .running, .paused, .waitingForSource, .waitingForDirectPath: continue
                    }
                }
            } onCancel: {
                Task { await job.cancel() }
            }
        }
    }

    public func release(_ photo: PlayerPhoto, usedBy players: [Player]) {
        guard !players.contains(where: { $0.avatar.photo == photo }) else { return }
        photos.remove(photo)
    }

    private func arrived(_ photo: PlayerPhoto) {
        fetching[photo] = nil
        arrivals += 1
    }

    private func gaveUp(on photo: PlayerPhoto) {
        fetching[photo] = nil
        failed.insert(photo)
    }
}
