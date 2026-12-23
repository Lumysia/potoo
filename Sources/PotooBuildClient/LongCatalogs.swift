import BurrowCore
import Foundation
import PotooBurrow
import PotooInterface

/// A catalog whose file is on its way.
struct ArrivingCatalog {
    let published: Date
    let task: Task<Void, Never>
}

extension BurrowBuildClient {
    func take(_ catalog: HostCatalog, from friend: BurrowCore.PersonID) async {
        let host = PotooInterface.PersonID(friend.description)
        if names[host] == nil { await name(friend) }
        if let last = catalogs[host], last.published > catalog.published { return }
        let isNew = !known.contains(host)
        catalogs[host] = catalog
        if isNew { hub.send(.hosts) }
        hub.send(.catalog(host))
    }

    /// Fetches the file of a catalog too long for a message, unless a newer one is here or on
    /// its way. The host's last catalog stays until the new one is complete.
    func fetch(_ catalog: LongHostCatalog, in file: FileRef?, from friend: BurrowCore.PersonID) {
        let host = PotooInterface.PersonID(friend.description)
        guard let file, file.size <= LongHostCatalog.largestFile else { return }
        if let last = catalogs[host], last.published >= catalog.published { return }
        if let arriving = arrivingCatalogs[host] {
            guard arriving.published < catalog.published else { return }
            arriving.task.cancel()
        }
        arrivingCatalogs[host] = ArrivingCatalog(published: catalog.published, task: Task {
            do throws(Reason) {
                await take(try await read(catalog, in: file, of: host), from: friend)
            } catch {
                transferLog.problem("phase=fetch-catalog reason=\(error.logged)")
            }
            if arrivingCatalogs[host]?.published == catalog.published { arrivingCatalogs[host] = nil }
        })
    }

    /// The catalog in a file a host sent, kept in the app's folder so it is fetched once.
    private func read(_ catalog: LongHostCatalog, in file: FileRef, of host: PotooInterface.PersonID) async throws(Reason) -> HostCatalog {
        guard let folder = roots[AppFolder.catalogs.rawValue] else { throw Reason.notFound.with(["folder": AppFolder.catalogs.rawValue]) }
        let kept = folder.appending(path: Self.name(of: file, of: host))
        if !FileManager.default.fileExists(atPath: kept.path) {
            let job = try await connected().files.fetch(file, to: try location(of: kept))
            do throws(Reason) {
                _ = try await Self.follow(job) { _ in }
            } catch {
                await job.cancel()
                throw error
            }
        }
        guard !Task.isCancelled else { throw .cancelled }
        do {
            let read = try HostCatalog.decoded(from: Data(contentsOf: kept), version: catalog.version)
            removeCatalogs(of: host, in: folder, except: kept.lastPathComponent)
            return read
        } catch {
            try? FileManager.default.removeItem(at: kept)
            throw Reason(error)
        }
    }

    private func removeCatalogs(of host: PotooInterface.PersonID, in folder: URL, except kept: String) {
        for name in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where name.hasPrefix(host.rawValue + "-") && name != kept {
            try? FileManager.default.removeItem(at: folder.appending(path: name))
        }
    }

    static func name(of file: FileRef, of host: PotooInterface.PersonID) -> String {
        "\(host.rawValue)-\(file.id.description).json"
    }
}
