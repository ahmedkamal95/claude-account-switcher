"""Writes the .DS_Store that gives the installer window its size, background and icon positions.

Usage: python3 make-dmg-layout.py <mounted disk>
Finder normally writes this file. Doing it here means the build never opens or changes your Finder windows,
and gives the same result whatever your Finder settings are.
"""
import ctypes, plistlib, struct, sys

disk = sys.argv[1]
picture = f"{disk}/.background/background.tiff"
WINDOW = (660, 448)  # the 660 x 420 background, plus the title bar
ICONS = {"Applications": (480, 232), "Claude Switcher.app": (180, 232)}

core = ctypes.CDLL("/System/Library/Frameworks/CoreServices.framework/CoreServices")


def alias(path):
    """The link Finder uses to find the picture again on another Mac."""
    ref = ctypes.create_string_buffer(80)
    if core.FSPathMakeRef(path.encode(), ref, None):
        raise SystemExit(f"Can't find {path}")
    handle = ctypes.c_void_p()
    if core.FSNewAlias(None, ref, ctypes.byref(handle)) or not handle.value:
        raise SystemExit(f"Can't make a link to {path}")
    core.GetHandleSize.argtypes, core.GetHandleSize.restype = [ctypes.c_void_p], ctypes.c_long
    return ctypes.string_at(ctypes.cast(handle, ctypes.POINTER(ctypes.c_void_p))[0], core.GetHandleSize(handle))


def record(name, key, kind, data):
    return struct.pack(">I", len(name)) + name.encode("utf-16-be") + key + kind + data


def blob(data):
    return struct.pack(">I", len(data)) + data


def plist(values):
    return blob(plistlib.dumps(values, fmt=plistlib.FMT_BINARY))


window = {
    "ContainerShowSidebar": False, "ShowPathbar": False, "ShowSidebar": False, "ShowStatusBar": False,
    "ShowTabView": False, "ShowToolbar": False, "WindowBounds": "{{360, 300}, {%d, %d}}" % WINDOW,
}
view = {
    "viewOptionsVersion": 1, "arrangeBy": "none", "iconSize": 112.0, "textSize": 13.0, "labelOnBottom": True,
    "showIconPreview": True, "showItemInfo": False, "gridSpacing": 100.0, "gridOffsetX": 0.0, "gridOffsetY": 0.0,
    "scrollPositionX": 0.0, "scrollPositionY": 0.0, "backgroundType": 2, "backgroundImageAlias": alias(picture),
    "backgroundColorRed": 1.0, "backgroundColorGreen": 1.0, "backgroundColorBlue": 1.0,
}
# Sorted by name, then key: Finder reads the file as a sorted tree.
records = [
    record(".", b"bwsp", b"blob", plist(window)),
    record(".", b"icvl", b"type", b"icnv"),
    record(".", b"icvp", b"blob", plist(view)),
    record(".", b"vSrn", b"long", struct.pack(">I", 1)),
] + [record(n, b"Iloc", b"blob", blob(struct.pack(">IIII", x, y, 0xFFFFFFFF, 0xFFFF0000))) for n, (x, y) in sorted(ICONS.items())]

PAGE = 0x1000
leaf = struct.pack(">II", 0, len(records)) + b"".join(records)
assert len(leaf) <= PAGE, "the layout no longer fits in one page"

# Three blocks: the index at 0x800, the tree's header at 0x20 and its only page at 0x1000.
# Each address holds the block's offset, with log2 of its size in the low 5 bits.
addresses = [0x800 | 11, 0x20 | 5, 0x1000 | 12]
index = struct.pack(">II", len(addresses), 0) + struct.pack(">256I", *addresses, *[0] * (256 - len(addresses)))
index += struct.pack(">I", 1) + b"\x04DSDB" + struct.pack(">I", 1)
for power in range(32):
    # Everything else is free, one block of each size.
    free = [1 << power] if 6 <= power <= 10 or 13 <= power <= 30 else []
    index += struct.pack(f">I{len(free)}I", len(free), *free)

body = bytearray(0x2000)
body[0:32] = b"Bud1" + struct.pack(">III", 0x800, 0x800, 0x800) + struct.pack(">IIII", 0x100C, 0x87, 0x200B, 0)
body[0x20:0x34] = struct.pack(">IIIII", 2, 0, len(records), 1, PAGE)
body[0x800:0x800 + len(index)] = index
body[0x1000:0x1000 + len(leaf)] = leaf
with open(f"{disk}/.DS_Store", "wb") as f:
    f.write(struct.pack(">I", 1) + body)
