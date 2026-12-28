import Foundation

/// What Potoo starts on a Mac to live as long as a game does, whether Potoo itself is open or not.
public enum SessionProgram {
    public static func run(_ arguments: [String] = Array(CommandLine.arguments.dropFirst())) -> Never {
        guard arguments.count == 3, arguments[0] == CloudCheck.command else { exit(64) }
        for signal in [SIGHUP, SIGINT, SIGTERM] { Foundation.signal(signal, SIG_IGN) }
        let parent = getppid()
        while getppid() == parent, parent > 1 { sleep(1) }
        CloudCheck(folder: URL(fileURLWithPath: arguments[1], isDirectory: true), report: URL(fileURLWithPath: arguments[2])).run()
        exit(0)
    }
}
