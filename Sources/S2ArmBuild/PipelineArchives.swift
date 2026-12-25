import Foundation

/// The engine opens a pipeline archive as it is, or unpacks the one named `.lzfse` when a game first
/// needs it.
enum PipelineArchives {
    static func pack(in shaders: URL) throws {
        #if canImport(Darwin)
        for path in try FileManager.default.subpathsOfDirectory(atPath: shaders.path) where path.hasSuffix(".mtl4archive") {
            try autoreleasepool {
                let archive = shaders.appending(path: path)
                try NSData(contentsOf: archive, options: .mappedIfSafe).compressed(using: .lzfse).write(to: archive.appendingPathExtension("lzfse"))
                try FileManager.default.removeItem(at: archive)
            }
        }
        #endif
    }
}
