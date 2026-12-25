/// A symbolic link an archive may carry: one that leads to a place inside the same folder.
public enum InsideLink {
    /// Whether `destination`, read where a link at `path` lies, stays below the folder `path` starts
    /// from. It may climb only at its start, since after a name it could climb out of another link.
    public static func isInside(_ destination: String, from path: String) -> Bool {
        let steps = destination.split(separator: "/", omittingEmptySubsequences: true)
        let climbs = steps.prefix { $0 == ".." }.count
        guard !destination.hasPrefix("/"), climbs < steps.count, !steps.dropFirst(climbs).contains("..") else { return false }
        return climbs < path.split(separator: "/", omittingEmptySubsequences: true).count
    }
}
