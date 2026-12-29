/// Reads what `launchctl list` prints.
public enum LaunchdJobs {
    /// The jobs of an agent, whichever build of the app registered them: its own label, or that
    /// label with the build after a dot.
    public static func labels(in list: String, of agent: String) -> [String] {
        list.split(separator: "\n").compactMap { $0.split(separator: "\t").last.map(String.init) }.filter { $0 == agent || $0.hasPrefix(agent + ".") }
    }
}
