import PotooBuildHost
import PotooInterface
import PotooParts

extension PartList {
    public init(_ parts: [(part: EnginePart, chunk: Chunk)]) {
        self.init(entries: parts.map {
            Entry(path: $0.part.path, chunk: $0.chunk.digest, form: $0.part.isArchive ? .archive : .file, variant: $0.part.variant)
        })
    }
}
