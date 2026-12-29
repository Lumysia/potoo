#!/usr/bin/env python3
"""Writes every colour Potoo picks for itself into App/Common/Assets.xcassets/Palette and checks it.

Each hue is an OKLCH angle with a low chroma. A player's colour is a pastel fill with its symbol
in a deep tone of the same hue; an accent or a role has one tone per appearance, the lightest (in
light mode) or darkest (in dark mode) that still reads as words on the background.
Run it after changing a hue, then commit the assets it wrote: `python3 .github/scripts/palette.py`.
`--check` only verifies that the assets on disk are what it would write.
"""
import json
import math
import pathlib
import sys

PLAYER_HUES = {
    "red": 26, "orange": 58, "yellow": 92, "green": 138, "mint": 166,
    "teal": 196, "blue": 238, "indigo": 276, "purple": 306, "pink": 352,
}
PASTEL = (0.84, 0.085)
INK = (0.43, 0.095)

ACCENT_CHROMA = 0.125
ACCENTS = {
    "AccentColor": 238, "AccentPersimmon": 46, "AccentPlum": 306,
    "AccentRose": 2, "AccentTeal": 180, "AccentGraphite": (255, 0.025),
}

ROLE_CHROMA = 0.14
ROLES = {
    "RoleDestructive": 25, "RoleWarning": 62, "RoleSuccess": 150, "RolePlaying": 148,
    "RoleMute": 280, "RoleUnread": 240, "RoleLike": 12,
}
FAVORITE = ("RoleFavorite", 92, 0.80, 0.13)

WHITE = (1.0, 1.0, 1.0)
LIGHT_BACKGROUND = WHITE
DARK_BACKGROUNDS = [(0x1C / 255, 0x1C / 255, 0x1E / 255)]
WORDS = 4.5
STRONG_WORDS = 7.0
WHITE_LABEL_IN_DARK = 3.0
SYMBOL_ON_PASTEL = 4.5

ROOT = pathlib.Path(__file__).resolve().parents[2] / "App/Common/Assets.xcassets/Palette"


def srgb(L, C, h):
    a, b = C * math.cos(math.radians(h)), C * math.sin(math.radians(h))
    l_ = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3
    m_ = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3
    s_ = (L - 0.0894841775 * a - 1.2914855480 * b) ** 3
    linear = (
        4.0767416621 * l_ - 3.3077115913 * m_ + 0.2309699292 * s_,
        -1.2684380046 * l_ + 2.6097574011 * m_ - 0.3413193965 * s_,
        -0.0041960863 * l_ - 0.7034186147 * m_ + 1.7076147010 * s_,
    )
    if any(c < -1e-4 or c > 1 + 1e-4 for c in linear):
        return None
    encode = lambda c: 12.92 * c if c <= 0.0031308 else 1.055 * c ** (1 / 2.4) - 0.055
    return tuple(round(max(0.0, min(1.0, encode(c))) * 255) / 255 for c in linear)


def color(L, C, h):
    while (rgb := srgb(L, C, h)) is None:
        C -= 0.002
    return rgb


def luminance(rgb):
    lin = lambda c: c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4
    r, g, b = (lin(c) for c in rgb)
    return 0.2126 * r + 0.7152 * g + 0.0722 * b


def contrast(x, y):
    a, b = luminance(x), luminance(y)
    return (max(a, b) + 0.05) / (min(a, b) + 0.05)


def lightest(h, C, against, ratio):
    L = 0.95
    while contrast(color(L, C, h), against) < ratio:
        L -= 0.002
    return color(L, C, h)


def darkest(h, C, against, ratio):
    L = 0.3
    while min(contrast(color(L, C, h), bg) for bg in against) < ratio:
        L += 0.002
    return color(L, C, h)


def tones(h, C):
    light = lightest(h, C, LIGHT_BACKGROUND, WORDS + 0.1)
    dark = darkest(h, C, DARK_BACKGROUNDS, WORDS + 0.1)
    strong_light = lightest(h, C, LIGHT_BACKGROUND, STRONG_WORDS + 0.1)
    strong_dark = darkest(h, C, DARK_BACKGROUNDS, STRONG_WORDS + 0.1)
    return {"any": light, "dark": dark, "high": strong_light, "dark,high": strong_dark}


def hexcode(rgb):
    return "".join(f"{round(c * 255):02X}" for c in rgb)


def colorset(values):
    entries = []
    for appearance, rgb in values.items():
        components = {"alpha": "1.000", "red": f"0x{hexcode(rgb)[0:2]}", "green": f"0x{hexcode(rgb)[2:4]}", "blue": f"0x{hexcode(rgb)[4:6]}"}
        entry = {"color": {"color-space": "srgb", "components": components}, "idiom": "universal"}
        marks = []
        if "dark" in appearance:
            marks.append({"appearance": "luminosity", "value": "dark"})
        if "high" in appearance:
            marks.append({"appearance": "contrast", "value": "high"})
        if marks:
            entry["appearances"] = marks
        entries.append(entry)
    return {"colors": entries, "info": {"author": "xcode", "version": 1}}


def palette():
    sets = {}
    for name, h in PLAYER_HUES.items():
        pastel, ink = color(*PASTEL, h), color(*INK, h)
        if contrast(pastel, ink) < SYMBOL_ON_PASTEL:
            sys.exit(f"palette.py: {name} symbol reads {contrast(pastel, ink):.2f}:1 on its fill")
        title = name.capitalize()
        sets[f"Player{title}"] = {"any": pastel}
        sets[f"Player{title}Ink"] = {"any": ink}
    for name, spec in ACCENTS.items():
        h, C = spec if isinstance(spec, tuple) else (spec, ACCENT_CHROMA)
        sets[name] = tones(h, C)
    for name, h in ROLES.items():
        sets[name] = tones(h, ROLE_CHROMA)
    name, h, L, C = FAVORITE
    sets[name] = {"any": color(L, C, h)}
    for name, values in sets.items():
        if "dark" in values and contrast(values["dark"], WHITE) < WHITE_LABEL_IN_DARK:
            sys.exit(f"palette.py: white on {name} in dark mode reads {contrast(values['dark'], WHITE):.2f}:1")
    return sets


def main():
    sets = palette()
    check = "--check" in sys.argv
    stale = []
    for name, values in sets.items():
        path = ROOT / f"{name}.colorset/Contents.json"
        text = json.dumps(colorset(values), indent=2) + "\n"
        if check:
            if not path.exists() or path.read_text() != text:
                stale.append(name)
            continue
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(text)
    known = {p.stem for p in ROOT.glob("*.colorset")}
    extra = known - set(sets)
    if check and (stale or extra):
        sys.exit(f"palette.py: assets differ from the palette: {sorted(stale + list(extra))}")
    if not check:
        for name in extra:
            for f in (ROOT / f"{name}.colorset").iterdir():
                f.unlink()
            (ROOT / f"{name}.colorset").rmdir()
        (ROOT / "Contents.json").write_text(json.dumps({"info": {"author": "xcode", "version": 1}}, indent=2) + "\n")
        for name, values in sets.items():
            print(name, " ".join(f"{k}={hexcode(v)}" for k, v in values.items()))


if __name__ == "__main__":
    main()
