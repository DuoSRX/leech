# Headless Finder layout settings for dmgbuild (no AppleScript / Finder GUI needed).
# Coordinates match the 660x400 pt Retina background in resources/dmg-background@2x.png.

format = "UDZO"

files = [defines["app"]]
symlinks = {"Applications": "/Applications"}

icon = defines["icon"]
background = defines["background"]

default_view = "icon-view"
show_status_bar = False
show_tab_view = False
show_toolbar = False
show_pathbar = False
show_sidebar = False

# ((left, bottom), (width, height)) in points; Finder adds title bar height automatically.
window_rect = ((200, 200), (660, 400))

arrange_by = None
grid_offset = (0, 0)
grid_spacing = 100
scroll_position = (0, 0)
label_pos = "bottom"
text_size = 13
icon_size = 128

icon_locations = {
    "Transfuse.app": (175, 200),
    "Applications": (485, 200),
}
