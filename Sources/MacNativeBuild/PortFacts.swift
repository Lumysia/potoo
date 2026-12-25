import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

/// What the engine's own code says about its ports and about game files, asked in its own words so
/// that a new version of it needs nothing here.
struct PortFacts {
    struct Port: Codable, Hashable {
        var game: String
        var dataFolder: String
        /// The game versions it builds; nil when it takes any update.
        var versions: [Int64]?
        var buildsAlone: Bool

        func builds(_ version: Int64) -> Bool {
            if version == 0 { return buildsAlone }
            return versions?.contains(version) ?? true
        }
    }

    struct Content: Decodable {
        var kind: SourceDescription.Kind
        var title: String
        var version: Int64?
    }

    let config: MacNativeConfig
    let checkout: URL
    var developer: String?

    func ports() async throws(Reason) -> [String: Port] {
        try await ask(["ports"])
    }

    func contents(of files: [URL], control: URL) async throws(Reason) -> [Content?] {
        try await ask(["contents", config.keys, control.path] + files.map(\.path))
    }

    /// The main module's build id, as the engine's other tools and mods name a build.
    func buildID(of file: URL, title: String, isUpdate: Bool) async throws(Reason) -> String {
        try await ask(["module", config.keys, file.path, title, isUpdate ? "update" : "base"])
    }

    /// Whether the engine takes the macOS SDK of its developer folder. A library it makes can't be
    /// made with one that has a space in its path.
    func verdict() async throws(Reason) -> XcodeVerdict {
        var verdict: XcodeVerdict = try .read(try await run(Self.compilers, []))
        if developer?.contains(" ") == true { verdict.fits = false }
        return verdict
    }

    private static let compilers = """
    import json
    from tools import macos_sdk
    print(json.dumps({'fits': macos_sdk.sdk(dict(os.environ), ())[1] is not None, 'isTested': False, 'needs': str(macos_sdk.NEEDED)}))
    """

    /// The engine's plan for a set of files. Without its own Python it can't open packages, and plans
    /// them with their versions unknown instead of saying so.
    func classify(_ arguments: [String]) async throws(Reason) -> String {
        try await run(Self.jobs, ["classify"] + arguments)
    }

    private func run(_ script: String, _ arguments: [String]) async throws(Reason) -> String {
        try await Tool.output(config.python, ["-B", "-c", Self.start, Self.ownPython + script] + arguments, in: checkout, environment: config.environment(with: developer))
    }

    private func ask<Answer: Decodable>(_ arguments: [String]) async throws(Reason) -> Answer {
        let output = try await run(Self.script, arguments)
        guard let line = output.split(separator: "\n").last, let answer = try? JSONDecoder().decode(Answer.self, from: Data(line.utf8)) else {
            throw Reason.unexpected.with(["tool": "macnative-facts", "asked": arguments[0]])
        }
        return answer
    }

    /// The script is an argument, so it can start itself again with the engine's own Python.
    private static let start = "import sys; exec(sys.argv[1])"

    private static let ownPython = #"""
    import importlib.util, os, sys

    sys.path.insert(0, ".")


    def use_own_python():
        if importlib.util.find_spec("cryptography") is None:
            from tools import open_packages
            python = str(open_packages.python())
            os.execv(python, [python, "-B", "-c", "import sys; exec(sys.argv[1])"] + sys.argv[1:])


    """#

    private static let jobs = #"""
    import runpy
    use_own_python()
    del sys.argv[1]
    runpy.run_module("tools.builder_jobs", run_name="__main__", alter_sys=True)
    """#

    private static let script = #"""
    import inspect, io, json, re, tempfile
    from contextlib import redirect_stdout
    from pathlib import Path

    from tools import open_packages
    from tools.builder_jobs import classify, identify, repo


    def data_folder(game):
        from tools.builder import games
        if game in games.PAGE_GAMES:
            return games.PAGE_GAMES[game].data_folder
        for name, pattern in (("runtime/game_version.h", r'define GAME_FOLDER "([^"/]+)"'), ("app/launcher.m", r'MacNativeGames/([^"/]+)"')):
            file = Path("games", game, name)
            found = re.search(pattern, file.read_text()) if file.is_file() else None
            if found:
                return found[1]
        return None


    def ports():
        app = repo.build_app()
        titles = set(re.findall(r"\b[0-9A-F]{16}\b", inspect.getsource(repo))) | {str(v.get("title_id", "")).upper() for v in app.VERSIONS.values()}
        answer = {}
        for title in sorted(titles - {""}):
            game = repo.game_of_title(title)
            folder = data_folder(game) if game in repo.GAMES else None
            if folder is None or title in app.NS2:
                continue
            versions = classify._supported(game)
            if versions is not None and not versions:
                continue
            answer[title] = {"game": game, "dataFolder": folder, "versions": None if versions is None else sorted(versions - {0}),
                             "buildsAlone": game in classify.WITHOUT_UPDATE or versions == {0}}
        return answer


    def control(path, keys, folder):
        from extract_romfs import index_romfs
        from extract_shared_fonts import Slice, nca_romfs
        reader = identify._reader()
        with path.open("rb") as f:
            _, entries = reader.container_entries(f, path.stat().st_size)
            tickets = reader.common_tickets(f, entries)
            records = [record for record, _ in reader.nca_inventory(f, entries, keys) if record["content_type"] == 2]
        for record in records[:1]:
            with tempfile.TemporaryDirectory() as work:
                image = Path(work, "romfs.bin")
                nca_romfs(Slice(path, record["nca_offset"]), keys, image, tickets)
                folder.mkdir(parents=True, exist_ok=True)
                with image.open("rb") as data:
                    for row in index_romfs(image):
                        name = Path(row["path"]).name
                        if name == "control.nacp" or name.startswith("icon_"):
                            data.seek(row["offset"])
                            (folder / name.replace(".dat", ".jpg")).write_bytes(data.read(row["size"]))


    def contents(keys_file, folder, *paths):
        keys, problem = identify.load_keys(keys_file)
        if keys is None:
            sys.exit(problem or "this Python has no cryptography")
        answer = []
        for index, path in enumerate(paths):
            metas, _ = identify.contents(path, keys_file)
            metas = [meta for meta in metas or [] if meta.version is not None]
            first = next((meta for kind in ("base", "update", "dlc") for meta in metas if meta.kind == kind), None)
            if first and first.kind != "dlc":
                try:
                    control(Path(path), keys, Path(folder, str(index)))
                except Exception as problem:
                    print(f"{Path(path).name}: no title page: {problem}", file=sys.stderr)
            title = first and (repo.build_app().title_kind(first.title)[0] or first.title)
            answer.append(first and {"kind": first.kind, "title": title, "version": first.version})
        return answer


    def module(keys_file, path, title, kind):
        import extract_exefs
        with tempfile.TemporaryDirectory() as work:
            if Path(path).suffix.lower() in open_packages.COMPRESSED:
                path = str(open_packages.decompress(path, Path(work, "opened"), keys_file, open_packages.python(), Path(work)))
            sys.argv = ["extract_exefs.py", path, "--keys", keys_file, "--title-id", title, "--output", str(Path(work, "exefs"))] + (["--update"] if kind == "update" else [])
            extract_exefs.main()
            return Path(work, "exefs", "main").read_bytes()[0x40:0x50].hex().upper()


    sys.path.insert(0, str(identify.SCRIPTS))
    sys.path.append("shared/scripts")
    said = io.StringIO()
    with redirect_stdout(said):
        asked, given = sys.argv[2], sys.argv[3:]
        if asked != "ports":
            use_own_python()
        result = {"ports": ports, "contents": contents, "module": module}[asked](*given)
    print(json.dumps(result))
    """#
}
