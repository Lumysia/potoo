import EngineTools
import Foundation
import PotooBuildHost
import PotooInterface

struct NupReader {
    let python: String
    let environment: ToolEnvironment

    private struct Found: Decodable {
        var title: TitleID
        var kind: SourceDescription.Kind
        var version: Int64
        var isLayered: Bool
        var name: String?
        var shown: String?
    }

    static func readsSeveral(_ checkout: URL) -> Bool {
        (try? String(contentsOf: checkout.appending(path: "scripts/pack_nup.py"), encoding: .utf8))?.contains("\nclass Game:") == true
    }

    func describe(_ files: [(nup: URL, control: URL)], with checkout: URL) async throws(Reason) -> [SourceDescription?] {
        let output = try await Tool.output(python, ["-B", "-c", Self.script, checkout.path] + files.flatMap { [$0.nup.path, $0.control.path] }, environment: environment)
        let found: [Found?]
        do {
            found = try JSONDecoder().decode([Found?].self, from: Data(output.utf8))
        } catch {
            throw Reason(error)
        }
        return zip(files, found).map { file, found in
            found.map { found in
                var description = SourceDescription(title: found.title, kind: found.kind, version: found.version, isLayered: found.isLayered)
                ControlFolder(file.control).describe(&description)
                description.displayVersion = description.displayVersion ?? found.shown
                if description.names.isEmpty, let name = found.name { description.names = ["en-US": name] }
                return description
            }
        }
    }

    private static let script = """
    import contextlib, json, sys
    from pathlib import Path

    checkout = Path(sys.argv[1])
    sys.path.insert(0, str(checkout / 'scripts'))
    import pack_nup

    BASE, UPDATE, ADDON = (pack_nup.KINDS.index(kind) for kind in ('base', 'update', 'addon'))

    def is_layered(nup, package):
        return any(nup.child(package.root, name) is not None for name in (b'CHANGED-FILES.txt', b'REMOVED-FILES.txt'))

    def is_whole(nup, package):
        return package.flags & pack_nup.STANDALONE and pack_nup.NO_DIR not in (package.exefs, package.romfs) and not is_layered(nup, package)

    def program(nup, package):
        file = nup.child(package.exefs, b'main.npdm') if package.exefs != pack_nup.NO_DIR else None
        return None if file is None else pack_nup.program_id(nup.read(file), nup.path)

    def profile(title):
        file = checkout / 'dm/games' / f'{title:016X}' / 'game.tsv'
        return [line.split('\\t') for line in file.read_text(encoding='utf-8').splitlines()] if file.is_file() else []

    def shown(nup, package, rows):
        file = nup.child(package.exefs, b'main') if package.exefs != pack_nup.NO_DIR else None
        try:
            build = nup.head(file, 0x60)[0x40:0x50].hex() if file is not None else ''
        except pack_nup.Error:
            build = ''
        known = (row[2] for row in rows if build and row[0] == 'build' and any(field.lower() == 'main=' + build for field in row[3:]))
        return next(known, None) or pack_nup.display_label(package) or None

    def read(nup, control):
        packages = [package for package in nup.packages if nup.tree_bytes(package.root)]
        bases = [package for package in packages if package.kind == BASE and not is_layered(nup, package)]
        updates = [package for package in packages if package.kind == UPDATE or package.kind == BASE and package not in bases]
        addons = [package for package in packages if package.kind == ADDON]
        layered = any(is_layered(nup, package) for package in updates)
        if bases or updates and all(is_whole(nup, package) for package in updates):
            title, base, versions, _ = pack_nup.scan(nup)
            kind, package = 'base', versions[max(versions)] if versions else base
            records = [pack_nup.app_package(nup), base, package]
        elif updates:
            package = max(updates, key=lambda package: package.version)
            title = max((found for update in updates if (found := program(nup, update)) is not None), default=package.title_id & ~0xFFF)
            kind, records = 'update', [package]
        elif addons:
            package = addons[0]
            title = pack_nup.nacp_ids(package)[0] or (package.title_id & ~0xFFF) - 0x1000
            kind, records = 'dlc', [package]
        else:
            return None
        meta = {}
        for record in records:
            if record is not None: meta.update(record.meta())
        control.mkdir(parents=True, exist_ok=True)
        for name, data in (('control.nacp', meta.get(pack_nup.T_NACP)), ('icon_AmericanEnglish.jpg', pack_nup.icon_of(meta))):
            if data: (control / name).write_bytes(data)
        rows = profile(title) if kind != 'dlc' else []
        return {
            'title': f'{title:016X}', 'kind': kind, 'version': package.version, 'isLayered': layered,
            'name': next((row[1] for row in rows if row[0] == 'name'), None), 'shown': shown(nup, package, rows),
        }

    found = []
    with contextlib.redirect_stdout(sys.stderr):
        for path, control in zip(sys.argv[2::2], sys.argv[3::2]):
            try:
                with pack_nup.Nup(path) as nup: found.append(read(nup, Path(control)))
            except (ImportError, OSError):
                raise
            except Exception as error:
                print(f'{path}: {error}', file=sys.stderr)
                found.append(None)
    print(json.dumps(found))
    """
}
