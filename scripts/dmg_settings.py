from pathlib import Path

app = Path(defines["app"])
format = defines["format"]
files = [str(app)]
symlinks = {"Applications": "/Applications"}
icon = str(app / "Contents/Resources/AppIcon.icns")

background = defines["background"]
window_rect = ((120, 140), (720, 480))
icon_locations = {
    app.name: (196, 238),
    "Applications": (524, 238),
    # Keep support files below the initial view when Finder shows hidden items.
    ".background.tiff": (196, 720),
    ".fseventsd": (360, 720),
    ".VolumeIcon.icns": (524, 720),
}
icon_size = 112
text_size = 13
show_status_bar = False
show_pathbar = False
show_sidebar = False
show_toolbar = False
