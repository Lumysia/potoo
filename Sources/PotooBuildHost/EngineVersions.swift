import PotooInterface

extension [EngineVersion] {
    /// Adds `commit` as the newest version. Its name is the upstream version it is made from, the last
    /// one's unless `upstream` says otherwise, with `+potoo.N` counted from 1 for each upstream version
    /// unless the commit is upstream's own.
    public mutating func add(_ commit: String, upstream: String? = nil, isUpstream: Bool = false) throws(Reason) -> EngineVersion {
        if let known = first(where: { $0.commit.hasPrefix(commit) || commit.hasPrefix($0.commit) }) {
            throw Reason.alreadyRegistered.with(["version": known.name, "commit": known.commit])
        }
        guard let upstream = upstream ?? last?.base else { throw Reason.malformed.with(["missing": "upstream"]) }
        let made = filter { $0.base == upstream }.map(\.change).max() ?? 0
        let version = EngineVersion(name: isUpstream ? upstream : "\(upstream)\(EngineVersion.marker)\(made + 1)", commit: commit)
        guard !contains(where: { $0.name == version.name }) else { throw Reason.alreadyRegistered.with(["version": version.name]) }
        append(version)
        return version
    }
}

private extension EngineVersion {
    static let marker = "+potoo."

    var base: String { name.firstRange(of: Self.marker).map { String(name[..<$0.lowerBound]) } ?? name }
    var change: Int { name.firstRange(of: Self.marker).flatMap { Int(name[$0.upperBound...]) } ?? 0 }
}
