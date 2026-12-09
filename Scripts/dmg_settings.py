"""Finder layout generated without Finder automation or accessibility access."""
from pathlib import Path
import subprocess
import tempfile

app = Path(defines["app"])
files = [str(app)]
symlinks = {"Applications": "/Applications"}

icns_path = app / "Contents/Resources/AppIcon.icns"
if not icns_path.exists():
    tmp_dir = Path(tempfile.mkdtemp())
    icns_path = tmp_dir / "VolumeIcon.icns"
    subprocess.run(
        ["sips", "-s", "format", "icns", str(app), "--out", str(icns_path)],
        check=False,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
    )

if icns_path.exists():
    icon = str(icns_path)

background = defines["background"]
format = "UDZO"
filesystem = "HFS+"
volume_name = defines["volume_name"]
window_rect = ((180, 180), (720, 492))
default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False
show_icon_preview = False
include_icon_view_settings = True
include_list_view_settings = False
arrange_by = None
icon_size = 104
text_size = 14
label_pos = "bottom"
icon_locations = {app.name: (180, 224), "Applications": (540, 224)}

