import EngineReleases
import EngineTools
import Foundation
@testable import NXNativeBuild
import PotooBuildHost
import PotooInterface
import Testing

struct ZstdTests {
    private typealias Decompress = @convention(c) (UnsafeMutableRawPointer, Int, UnsafeRawPointer, Int) -> Int

    private let zstd = CompiledLibrary(
        name: "libzstd",
        source: FetchedTool(
            name: "zstd-source",
            download: Download(
                url: "https://github.com/facebook/zstd/releases/download/v1.6.0/zstd-1.6.0.tar.gz",
                sha256: "sha256:2ba599ae2a257976278e7e71e998433a387bfd18aa7b78678229fd5d84f5e9b8"
            ),
            program: "lib/zstd.h",
            isInFolder: true
        ),
        folders: ["lib/common", "lib/compress", "lib/decompress", "lib/dictBuilder", "lib/legacy"],
        flags: ["-DZSTD_LEGACY_SUPPORT=4", "-DZSTD_DISABLE_ASM"]
    )

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CI"] != nil, "fetches and compiles zstd"), .timeLimit(.minutes(5)))
    func theFetchedZstdReadsAFrameOfItsVersion04() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "zstd-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let environment = ToolEnvironment(path: "/usr/bin:/bin")
        try await zstd.source.prepare(in: root, environment: environment)
        try await zstd.compile(in: root, with: ["/usr/bin/env", "clang"], environment: environment)

        let library = zstd.folder(in: root).appending(path: "libzstd.dylib")
        let symbol = try #require(dlsym(try #require(dlopen(library.path, RTLD_NOW)), "ZSTDv04_decompress"))
        let decompress = unsafeBitCast(symbol, to: Decompress.self)
        let text = Array("one stored block".utf8)
        let frame: [UInt8] = [0x24, 0xb5, 0x2f, 0xfd, 0x08, 0x40, 0, UInt8(text.count)] + text + [0xc0, 0, 0]
        var read = [UInt8](repeating: 0, count: text.count)
        #expect(decompress(&read, read.count, frame, frame.count) == text.count)
        #expect(read == text)
    }
}
