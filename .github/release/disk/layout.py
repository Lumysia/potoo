import pathlib
import plistlib

app = pathlib.Path(defines["app"])
info = plistlib.loads((app / "Contents/Info.plist").read_bytes())

filesystem = "APFS"
files = [str(app)]
symlinks = {"Applications": "/Applications"}
icon = str(app / "Contents/Resources" / info["CFBundleIconFile"]) + ".icns"

background = defines["background"]
window_rect = ((240, 160), (720, 448))
icon_size = 144
text_size = 14
icon_locations = {app.name: (180, 190), "Applications": (540, 190)}
# Out of the window for people whose Finder shows hidden files.
icon_locations.update({name: (180, 900) for name in (".background.tiff", ".DS_Store", ".VolumeIcon.icns", ".fseventsd")})
