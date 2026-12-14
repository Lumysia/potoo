import Foundation
import Observation
import PotooBurrow
import PotooInterface
import class BurrowCore.Burrow
import struct BurrowCore.FileLocation

/// The photos people use as their pictures. One chosen here is kept the moment it is chosen;
/// a friend's (and the photo the player's own identity got on another device) is fetched from
/// Burrow once and read from the pictures folder after that, offline too.
@Observable
public final class Pictures {
    private let photos: any PlayerPhotos
    private var fetching: [PlayerPhoto: Task<Void, Never>] = [:]
    private var failed: Set<PlayerPhoto> = []
    private var arrivals = 0

    /// Where photos are fetched from: the open player's Burrow, nil while none is open.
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

    /// The photo's bytes once its file is on this device; a fetch finishing updates what read it.
    public func jpeg(of photo: PlayerPhoto) -> Data? {
        _ = arrivals
        return photos.jpeg(of: photo)
    }

    /// Cuts a picked image down to a photo and keeps it, or nil when it can't be read.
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

    /// Fetches the photo unless it is here, being fetched, or failed since Burrow opened; a
    /// finished fetch is seen through `jpeg(of:)`. The fetch waits for a device that has it.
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

    /// Deletes a photo nobody on this device uses anymore.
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
