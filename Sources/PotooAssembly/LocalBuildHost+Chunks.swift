#if os(macOS)
import Foundation
import PotooInterface

extension LocalBuildHost: ThisMacChunks {
    func storedFiles(of chunks: [Chunk], from host: PersonRef) async -> [Digest: URL] {
        guard Self.card()?.person == host.rawValue,
              let data = try? Data(contentsOf: LocalHostSettings.home.appending(path: HostActivity.folderName).appending(path: HostStoreIndex.fileName)),
              let index = try? JSONDecoder().decode(HostStoreIndex.self, from: data) else { return [:] }
        return index.files(for: chunks)
    }
}
#endif
