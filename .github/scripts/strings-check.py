#!/usr/bin/env python3
"""Checks the app's String Catalogs.

Without arguments: every row has every language, with the placeholders of its source text and the
plural forms its language needs, every text the packages register has a row, and every reason the
app gives the system for a permission belongs to one it shows, and every permission is handed over.
With folders holding a finished build (`strings-check.py <derived data>...`): also that the
catalog has exactly the strings the compiler found in the app's code. A row the compiler didn't
report still counts as used when its text stands in the source, since Xcode 26 misses some.
"""
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
CATALOGS = {path.stem: json.loads(path.read_text(encoding="utf-8")) for path in sorted((ROOT / "App/Common").glob("*.xcstrings"))}
CATALOGS |= {f"{path.parent.name}/InfoPlist": json.loads(path.read_text(encoding="utf-8")) for path in sorted((ROOT / "App").glob("*/InfoPlist.xcstrings"))}
PLURAL_FORMS = {
    "en": {"one", "other"}, "de": {"one", "other"}, "es": {"one", "other"}, "fr": {"one", "other"}, "pt-BR": {"one", "other"},
    "ja": {"other"}, "ko": {"other"}, "zh-Hans": {"other"}, "zh-Hant": {"other"},
}
PLACEHOLDER = re.compile(r"%(?:(\d+)\$)?(?:#@(\w+)@|(arg|lld|llu|lf|d|@)|%)")
REGISTRATIONS = {"SettingDefinition": ("title", "summary", "group"), "SettingOption": ("title",), "Permission": ("title", "purpose"), "WorkshopKind": ("name",)}


def placeholders(text, substitutions):
    found, following = {}, 0
    for position, name, kind in PLACEHOLDER.findall(text):
        if name:
            rule = substitutions.get(name)
            if rule is None:
                raise ValueError(f"no substitution named {name}")
            found[rule.get("argNum", following + 1)] = rule["formatSpecifier"]
        elif kind and kind != "arg":
            following += 1
            found[int(position) if position else following] = kind
    return found


def texts(localization):
    if "stringUnit" in localization:
        yield localization["stringUnit"]
    for forms in localization.get("variations", {}).values():
        for form in forms.values():
            yield from texts(form)


def plurals(localization):
    for holder in (localization, *localization.get("substitutions", {}).values()):
        if "plural" in holder.get("variations", {}):
            yield holder["variations"]["plural"]


def row_problems(key, row, languages):
    localizations = row.get("localizations", {})
    source = localizations.get("en", {"stringUnit": {"state": "translated", "value": key}})
    needed = max((placeholders(unit["value"], source.get("substitutions", {})) for unit in texts(source)), key=len)
    for language in sorted(languages):
        localization = source if language == "en" else localizations.get(language)
        if localization is None:
            yield f"no {language}"
            continue
        units = list(texts(localization))
        if not units or any(not unit["value"].strip() or (language != "en" and unit["state"] != "translated") for unit in units):
            yield f"{language} isn't translated"
        for unit in units:
            try:
                has = placeholders(unit["value"], localization.get("substitutions", {}))
            except ValueError as problem:
                yield f"{language}: {problem}"
                continue
            if has != needed and not (len(units) > 1 and has.items() <= needed.items()):
                yield f"{language} has placeholders {has}, the source {needed}"
        for forms in plurals(localization):
            if missing := PLURAL_FORMS[language] - forms.keys():
                yield f"{language} lacks the plural {', '.join(sorted(missing))}"


def call_arguments(source, start):
    depth, index, in_text = 0, start, False
    while index < len(source):
        character = source[index]
        if in_text:
            if character == "\\":
                index += 1
            elif character == '"':
                in_text = False
        elif character == '"':
            in_text = True
        elif character == "(":
            depth += 1
        elif character == ")":
            depth -= 1
            if depth == 0:
                return source[start:index]
        index += 1
    return ""


def package_sources():
    for path in sorted((ROOT / "Sources").rglob("*.swift")):
        if path.relative_to(ROOT / "Sources").parts[0] not in ("PotooFakes", "PotooTestWorld"):
            yield path, path.read_text(encoding="utf-8")


def registered_texts():
    for path, source in package_sources():
        for name, labels in REGISTRATIONS.items():
            for call in re.finditer(rf"\b{name}\(", source):
                arguments = call_arguments(source, call.end() - 1)
                for text in re.findall(rf'\b(?:{"|".join(labels)}): "((?:[^"\\]|\\.)*)"', arguments):
                    yield path.relative_to(ROOT), text


def reasons_without_text():
    declared = (ROOT / "Sources/PotooInterface/Foundation/Reason.swift").read_text(encoding="utf-8")
    texts = (ROOT / "App/Common/Shared/ReasonText.swift").read_text(encoding="utf-8")
    return [name for name in re.findall(r"static let (\w+) = declare\(", declared) if f"Reason.{name}.code" not in texts]


def permission_problems():
    """Every reason the app gives the system stands for a Permission, and every Permission is handed over."""
    plists = [ROOT / "App/project.yml", *(ROOT / "App/Config").glob("*.plist")]
    asked = {name for path in plists for name in re.findall(r"NS(\w+)UsageDescription", path.read_text(encoding="utf-8"))}
    sources = "\n".join(source for _, source in package_sources())
    named = dict(re.findall(r'static let (\w+): Self = "(\w+)"', sources))
    declared = {literal or named.get(name) for name, literal in re.findall(r'\bPermission\(\s*(?:\.(\w+)|"(\w+)")', sources)}
    for name in sorted(asked - declared):
        yield f"NS{name}UsageDescription belongs to no Permission, so the page of permissions doesn't show it"
    assembly = (ROOT / "Sources/PotooAssembly/Assembly.swift").read_text(encoding="utf-8")
    lists = "\n".join(re.findall(r"func permissions\(.*?\n    }", assembly, re.DOTALL) + re.findall(r"\.permissions\.append\(.*?\)", sources))
    for name in re.findall(r"static (?:let|func) (\w+)(?: = Permission\(|\(.*\) -> Permission \{)", sources):
        if not re.search(rf"\.{name}\b", lists):
            yield f"Permission.{name} is handed over neither in Assembly.permissions nor by an engine"


def extracted_keys(folders):
    keys = {}
    files = [file for folder in folders for file in Path(folder).rglob("*.stringsdata")]
    for file in files:
        data = json.loads(file.read_text(encoding="utf-8"))
        for table, rows in data["tables"].items():
            for row in rows:
                keys.setdefault((table, row["key"]), Path(data["source"]).name)
    if not keys:
        sys.exit(f"no extracted strings under {', '.join(map(str, folders))}: build with SWIFT_EMIT_LOC_STRINGS first")
    return keys


def has_words(key):
    return any(character.isalpha() for character in PLACEHOLDER.sub("", key))


def main():
    languages = {language for catalog in CATALOGS.values() for row in catalog["strings"].values() for language in row.get("localizations", {})} | {"en"}
    problems = [f"{language}: add its plural forms to PLURAL_FORMS" for language in sorted(languages - PLURAL_FORMS.keys())]
    languages &= PLURAL_FORMS.keys()
    for name, catalog in CATALOGS.items():
        for key, row in catalog["strings"].items():
            if row.get("shouldTranslate", True):
                problems += [f"{name}: {key!r}: {problem}" for problem in row_problems(key, row, languages)]
    for path, text in registered_texts():
        if text not in CATALOGS["RegisteredText"]["strings"]:
            problems.append(f"RegisteredText: {text!r} has no row ({path})")
    problems += [f"ReasonText.swift: Reason.{name} has no text" for name in reasons_without_text()]
    problems += permission_problems()
    if folders := sys.argv[1:]:
        extracted = extracted_keys(folders)
        for (table, key), place in sorted(extracted.items()):
            if has_words(key) and key not in CATALOGS.get(table, {"strings": {}})["strings"]:
                problems.append(f"{table}: {key!r} has no row ({place})")
        sources = "\n".join(path.read_text(encoding="utf-8") for path in (ROOT / "App").rglob("*.swift") if "build" not in path.relative_to(ROOT).parts)
        for key, row in CATALOGS["Localizable"]["strings"].items():
            literal = '"' + key.replace("\\", "\\\\").replace('"', '\\"') + '"'
            if row.get("extractionState") != "manual" and ("Localizable", key) not in extracted and literal not in sources:
                problems.append(f"Localizable: {key!r} is no longer in the code")
    if problems:
        sys.exit("\n".join([*problems, f"{len(problems)} problems"]))
    rows = sum(len(catalog["strings"]) for catalog in CATALOGS.values())
    print(f"{rows} rows in {len(CATALOGS)} catalogs, complete in {', '.join(sorted(languages))}")


if __name__ == "__main__":
    main()
