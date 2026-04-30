import os

REPO_DIR = os.path.abspath(os.getcwd())

filename = os.path.join(REPO_DIR, 'MacMan.dmg')
volume_name = 'MacMan'
format = 'UDZO'
size = None

files = [
    os.path.join(REPO_DIR, 'dmg', 'MacMan.app'),
]

symlinks = {'Applications': '/Applications'}

icon = os.path.join(REPO_DIR, 'dmg', 'MacMan.app', 'Contents', 'Resources', 'AppIcon.icns')

background = os.path.join(REPO_DIR, 'dmg-background.png')
window_rect = ((200, 120), (540, 380))
icon_size = 80
text_size = 12

icon_locations = {
    'MacMan.app':   (140, 200),
    'Applications': (400, 200),
}

default_view = 'icon-view'
show_icon_preview = False
show_status_bar = False
show_pathbar = False
show_sidebar = False
arrange_by = None
grid_offset = (0, 0)
grid_spacing = 100
scroll_position = (0, 0)
label_pos = 'bottom'
