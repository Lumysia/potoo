import EngineTools
import Foundation
@testable import MacNativeBuild
import PotooBuildHost
import PotooInterface
import PotooMacNative
import PotooTestSupport

struct FakeEngine {
    static let title: TitleID = "0100000000010000"
    static let keys = "secret-keys"

    private static let files: [String: String] = [
        "tools/__init__.py": "",
        "tools/macos_sdk.py": """
        NEEDED = 26
        def sdk(env, folders=None):
            version = env['DEVELOPER_DIR'].rsplit('-', 1)[1]
            return version, {} if int(version.split('.')[0]) >= NEEDED else None
        """,
        "tools/open_packages.py": """
        import os, sys
        COMPRESSED = {'.nsz': '.nsp', '.xcz': '.xci'}
        def python():
            os.environ['PYTHONPATH'] = os.path.abspath('own-packages')
            return sys.executable
        """,
        "own-packages/cryptography.py": "",
        "tools/builder/__init__.py": "",
        "tools/builder/games.py": """
        class Page:
            data_folder = 'Lantern'
        PAGE_GAMES = {'lantern': Page}
        """,
        "tools/builder_jobs/__init__.py": "",
        "tools/builder_jobs/repo.py": """
        class App:
            VERSIONS = {'lantern': {'title_id': '0100000000010000'}, 'kite': {'title_id': '0100000000020000'}, 'moth': {'title_id': '0100000000030000'}}
            NS2 = ()
            def title_kind(self, title):
                return title[:-3] + '000', 'base'
        GAMES = ('lantern', 'kite', 'moth')
        def build_app():
            return App()
        def game_of_title(title):
            return {'0100000000010000': 'lantern', '0100000000020000': 'kite', '0100000000030000': 'moth'}[title]
        """,
        "tools/builder_jobs/classify.py": """
        WITHOUT_UPDATE = ('kite',)
        def _supported(game):
            return {'lantern': {0, 65536}, 'kite': None, 'moth': set()}[game]
        """,
        "tools/builder_jobs/identify.py": """
        from pathlib import Path
        SCRIPTS = Path('scripts').resolve()
        class Meta:
            def __init__(self, kind, title, version):
                self.kind, self.title, self.version = kind, title, int(version)
        class Reader:
            def container_entries(self, file, size): return None, []
            def common_tickets(self, file, entries): return {}
            def nca_inventory(self, file, entries, keys): return [({'content_type': 2, 'nca_offset': 0}, None)]
        def _reader(): return Reader()
        def load_keys(path): return Path(path).read_text(), None
        def contents(path, keys):
            words = Path(path).read_text().split()
            return ([Meta(*words)] if len(words) == 3 else None), None
        """,
        "tools/builder_jobs/__main__.py": """
        import importlib.util, json, os, plistlib, sys
        from pathlib import Path
        def say(**event): print(json.dumps({'t': 1.0, **event}), flush=True)
        verb, rest = sys.argv[1], sys.argv[2:]
        shared = Path(os.environ['HOME'], 'Library/Application Support/MacNativeGames')
        assert all((shared / name).is_file() for name in ('usage-stats-off', 'build-errors-off', 'crash-reports-off'))
        if verb == 'classify':
            files = rest[:rest.index('--work')]
            found = {Path(f).read_text().split()[0]: f for f in files if Path(f).is_file() and len(Path(f).read_text().split()) == 3}
            blocks = [] if 'base' in found else ['the game itself is missing']
            reads = importlib.util.find_spec('cryptography') is not None
            print(json.dumps({'items': [], 'plan': {'game': 'lantern', 'base': found.get('base'), 'update': found.get('update'), 'update_version': 65536 if 'update' in found and reads else None, 'blocks': blocks, 'extra': 7}}))
        else:
            request = json.loads(Path(rest[0]).read_text())
            assert request['plan']['update'] is None or request['plan']['update_version'] == 65536
            assert request['plan']['extra'] == 7 and request['platform'] == 'macos'
            say(event='stage', index=1, total=2, name='code', text='')
            if Path(request['plan']['base']).read_text().endswith('!'):
                say(event='done', ok=False, message='the game is damaged')
                sys.exit(1)
            say(event='progress', step_done=5, step_total=10, step_left=2)
            app = Path(request['output_dir'], 'Lantern Night.app/Contents')
            (app / 'MacOS').mkdir(parents=True)
            (app / 'Resources').mkdir()
            (app / 'Info.plist').write_bytes(plistlib.dumps({'CFBundleExecutable': 'lantern', 'CFBundleIdentifier': 'org.macnativegames.lantern'}))
            (app / 'MacOS/lantern').write_bytes(b'code %s/save/device\\0')
            (app / 'MacOS/lantern').chmod(0o755)
            (app / 'Helpers').mkdir()
            with open(app / 'Helpers/romfs.bin', 'wb') as f: f.truncate(64 << 20)
            (app / 'Resources/romfs.bin').symlink_to('../Helpers/romfs.bin')
            say(event='stage', index=2, total=2, name='package', text='')
            say(event='done', ok=True, message='')
        """,
        "scripts/extract_exefs.py": exefs(anyTitle: true),
        "scripts/extract_romfs.py": "def index_romfs(image): return [{'path': '/control.nacp', 'offset': 0, 'size': 4}, {'path': '/icon_AmericanEnglish.dat', 'offset': 4, 'size': 4}]\n",
        "scripts/extract_shared_fonts.py": """
        class Slice:
            def __init__(self, path, offset): pass
        def nca_romfs(part, keys, image, tickets): image.write_bytes(b'nacpjpeg')
        """,
    ]

    private static func exefs(anyTitle: Bool) -> String {
        """
        import argparse
        from pathlib import Path
        def main():
            parser = argparse.ArgumentParser()
            parser.add_argument('game', type=Path)
            parser.add_argument('--keys', required=True)
            parser.add_argument('--update', action='store_true')
            parser.add_argument('--output', required=True, type=Path)
            \(anyTitle ? "parser.add_argument('--title-id', required=True)" : "")
            args = parser.parse_args()
            if args.game.read_text().startswith('update') != args.update:
                raise ValueError('Expected base game metadata')
            args.output.mkdir(parents=True)
            (args.output / 'main').write_bytes(bytes(0x40) + bytes(range(16)) + bytes(16) + (b'u' if args.update else b'b'))
        """
    }

    let root = FileManager.default.temporaryDirectory.appending(path: "macnative-\(UUID().uuidString)", directoryHint: .isDirectory)
    let commit: String
    let builder: MacNativeBuilder

    init(xcodes: [Xcode] = [], isOlder: Bool = false) async throws {
        let origin = root.appending(path: "origin")
        let older = ["scripts/extract_exefs.py": Self.exefs(anyTitle: false), "shared/tools/extract_exefs.py": Self.exefs(anyTitle: true)]
        for (path, text) in Self.files.merging(isOlder ? older : [:], uniquingKeysWith: { $1 }) {
            let file = origin.appending(path: path)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: file)
        }
        let environment = ToolEnvironment(path: "/usr/bin:/bin")
        for arguments in [["init", "--quiet"], ["add", "."], ["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false", "commit", "--quiet", "-m", "engine"]] {
            _ = try await Tool.output("/usr/bin/git", ["-C", origin.path] + arguments, environment: environment)
        }
        commit = String(try await Tool.output("/usr/bin/git", ["-C", origin.path, "rev-parse", "HEAD"], environment: environment).prefix(9))
        let keys = root.appending(path: "keys")
        try Data(Self.keys.utf8).write(to: keys)
        builder = MacNativeBuilder(config: MacNativeConfig(repository: origin.path, python: SystemPython.path, keys: keys.path, home: root.appending(path: "home").path, path: "/usr/bin:/bin"), root: root.appending(path: "output"), xcodes: Xcodes(find: { xcodes }))
    }

    func file(_ name: String, _ text: String) throws -> URL {
        let folder = root.appending(path: "packages")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        try Data(text.utf8).write(to: file)
        return file
    }

    func job() -> EngineJob {
        let manifest = BuildManifest(title: Self.title, engine: .macNative, engineCommit: commit, target: BuildTarget(platform: .macOS, minimumOS: OSVersion(26)), base: "base")
        return EngineJob(manifest: manifest, buildKey: "key", workFolder: root.appending(path: "work"), outputFolder: root.appending(path: "made"), packageFolder: root.appending(path: "packages"), codeMods: [])
    }

    func remove() {
        try? FileManager.default.removeItem(at: root)
    }
}
