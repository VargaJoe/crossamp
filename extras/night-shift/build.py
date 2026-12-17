# CrossAmp - Copyright (c) 2026 VargaJoe
# SPDX-License-Identifier: LicenseRef-CrossAmp-1.0
"""Build the CrossAmp Night Shift classic skin from pixel primitives."""

from io import BytesIO
from pathlib import Path
from zipfile import ZipFile, ZipInfo, ZIP_DEFLATED

from PIL import Image, ImageColor, ImageDraw


HERE = Path(__file__).resolve().parent
ASSETS = HERE.parents[1] / "assets"
OUTPUT = HERE / "CrossAmp - Night Shift.wsz"

# Powder-coated steel, glass, illuminated phosphor and printed legends.
EDGE = "#060f15"
BASE = "#11242f"
BEZEL = "#1c3845"
RIDGE = "#366070"
LIGHT = "#609099"
GLASS = "#061418"
DIM = "#6b9397"
SILVER = "#b5d5d4"
PAPER = "#e8fafa"
MINT = "#5bf4c9"
LIME = "#a7ef74"
GOLD = "#ffb54d"

# Original 4 x 5 dot matrix. Each hex nibble is a row, MSB on the left.
FONT = {
    "A": "699f9", "B": "e9e9e", "C": "78887", "D": "e999e",
    "E": "f8e8f", "F": "f8e88", "G": "78b97", "H": "99f99",
    "I": "e444e", "J": "71196", "K": "9aca9", "L": "8888f",
    "M": "9ff99", "N": "9db99", "O": "69996", "P": "e9e88",
    "Q": "699b7", "R": "e9ea9", "S": "7861e", "T": "e4444",
    "U": "99996", "V": "99966", "W": "99ff9", "X": "99699",
    "Y": "99644", "Z": "f124f", " ": "00000", "0": "69b96",
    "1": "4c44e", "2": "e168f", "3": "e161e", "4": "99f11",
    "5": "f8e1e", "6": "68e96", "7": "f1244", "8": "69696",
    "9": "69716", '"': "aa000", "@": "69b87", "…": "0000b",
    ".": "00004", ":": "04040", "(": "48884", ")": "42224",
    "-": "00e00", "'": "44000", "!": "44404", "_": "0000f",
    "+": "04e40", "\\": "88421", "/": "11248", "[": "c888c",
    "]": "62226", "^": "4a000", "&": "4a49f", "%": "91249",
    ",": "00048", "=": "0e0e0", "$": "6c46c", "#": "afafa",
    "?": "e1202", "*": "0aea0",
}


class Sheet(ImageDraw.ImageDraw):
    def __init__(self, w, h, color=BASE):
        self.bitmap = Image.new("RGB", (w, h), color)
        super().__init__(self.bitmap)


def rect(d, x, y, w, h, color):
    if w > 0 and h > 0:
        d.rectangle((x, y, x + w - 1, y + h - 1), color)


def text(d, x, y, label, color=SILVER, advance=5):
    for char in label:
        for dy, row in enumerate(FONT[char]):
            for dx in range(4):
                if int(row, 16) & (8 >> dx):
                    d.point((x + dx, y + dy), color)
        x += advance


def case(d):
    rect(d, 0, 0, 275, 116, EDGE)
    rect(d, 1, 1, 273, 114, RIDGE)
    rect(d, 2, 1, 271, 113, BEZEL)
    rect(d, 3, 1, 269, 112, BASE)
    for x in (4, 268):
        for y in (17, 107):
            rect(d, x, y, 3, 4, RIDGE)
            rect(d, x, y, 3, 3, EDGE)
            d.point((x + 1, y + 1), LIGHT)


def well(d, x, y, w, h):
    rect(d, x, y, w, h, RIDGE)
    rect(d, x, y, w, h - 1, EDGE)
    rect(d, x + 1, y + 2, w - 2, h - 4, GLASS)


def cap(d, x, y, w, h, pressed=False, accent=False):
    """Key with chamfered face and distinct up/down profiles."""
    rect(d, x, y, w, h, EDGE)
    if pressed:
        rect(d, x + 1, y + 2, w - 2, h - 3, "#23605e" if accent else BEZEL)
        rect(d, x + 2, y + h - 2, w - 4, 1, MINT if accent else RIDGE)
        return
    rect(d, x + 1, y + 1, w - 2, h - 2, "#438764" if accent else "#1c414e")
    rect(d, x + 1, y + 2, w - 2, h - 5, LIME if accent else "#2b505f")
    rect(d, x + 2, y + 1, w - 4, 1, "#e1ffbf" if accent else LIGHT)
    rect(d, x + 2, y + h - 3, w - 4, 1, "#8bd660" if accent else "#244554")


def key(d, x, y, w, h, label, pressed=False, selected=False, ink=SILVER):
    cap(d, x, y, w, h, pressed)
    if selected:
        rect(d, x + 3, y + h - 3, w - 6, 1, LIME)
    text(d, x + (w - len(label) * 5 + 2) // 2, y + (h - 5) // 2 + pressed,
         label, LIME if selected else ink)


def chrome(d, x, y, kind, pressed=False):
    rect(d, x, y, 9, 9, RIDGE if pressed else BASE)
    ink = GOLD if kind == "close" else PAPER
    if kind == "close":
        d.line((x + 2, y + 2, x + 6, y + 6), ink)
        d.line((x + 6, y + 2, x + 2, y + 6), ink)
    elif kind == "menu":
        for i in [2, 4, 6]:
            rect(d, x + 1, y + i, 7, 1, MINT)
    elif kind == "minimize":
        rect(d, x + 2, y + 6, 5, 1, ink)
    else:
        d.rectangle((x + 1, y + 2, x + 7, y + (6 if kind == "expand" else 4)),
                    outline=ink)


def header(d, x, y, width, label="", center=None):
    rect(d, x, y, width, 14, BASE)
    rect(d, x, y, width, 1, LIGHT)
    rect(d, x, y + 1, width, 1, BEZEL)
    for offset in (4, 7, 10):
        rect(d, x, y + offset, width, 1, RIDGE)
    rect(d, x, y + 13, width, 1, EDGE)
    if label:
        start = x + (center or width // 2) - len(label) * 3
        rect(d, start - 8, y + 2, len(label) * 6 + 14, 11, BASE)
        text(d, start, y + 5, label, PAPER, 6)
        for side in (start - 7, start + len(label) * 6 + 2):
            rect(d, side, y + 5, 2, 5, MINT)


def player():
    d = Sheet(275, 116)
    case(d)
    well(d, 18, 19, 86, 47)
    # Colon remains visible between the four time cells.
    for y in (29, 34):
        rect(d, 72, y, 2, 2, LIME)
    well(d, 106, 20, 163, 19)
    well(d, 106, 40, 163, 14)
    text(d, 129, 43, "KBPS", DIM)
    text(d, 169, 43, "KHZ", DIM)
    for x in range(193, 209, 4):
        rect(d, x, 44, 2, 3, RIDGE)
    for x in range(24, 100, 4):
        rect(d, x, 62, 2, 1, BEZEL)
    for x in range(22, 99, 5):
        d.line((x, 69, x + 2, 67), RIDGE if x > 36 else MINT)
    for x in range(18, 264, 10):
        rect(d, x, 83, 1, 2 if (x - 18) % 50 else 3, RIDGE)
    # The existing project-owned 512 px mark retains its proportions.
    mark = Image.open(ASSETS / "branding/crossamp-mark.png").convert("RGBA")
    mark = mark.resize((16, 16), Image.Resampling.NEAREST)
    d.bitmap.paste(mark, (246, 89), mark)
    return d


def symbol(d, x, y, action, color, small=False):
    """Place transport pictograms by their centre."""
    r = 2 if small else 4
    if action in ("play", "prev", "next"):
        direction = -1 if action == "prev" else 1
        extent = (r - 1) if action == "play" else r
        left = x - direction * extent
        right = x + direction * (r - 1 if action == "play" else r - 2)
        d.polygon([(left, y - r), (left, y + r), (right, y)], color)
        if action != "play":
            rect(d, x + direction * r - (direction > 0 and not small),
                 y - r, 1 if small else 2, r * 2 + 1, color)
    elif action == "pause":
        for i in (-r + 1, 1):
            rect(d, x + i, y - r, 1 if small else 3, r * 2 + 1, color)
    elif action == "stop":
        rect(d, x - r + 1, y - r + 1, 2 * r - 1, 2 * r - 1, color)
    elif action == "eject":
        d.polygon([(x - r, y), (x, y - r), (x + r, y)], color)
        rect(d, x - r, y + 2, 2 * r + 1, 1 if small else 2, color)


ACTIONS = ("prev", "play", "pause", "stop", "next", "eject")


def titlebar():
    d = Sheet(344, 86)
    header(d, 27, 0, 275)
    rect(d, 97, 2, 130, 11, BASE)
    # Amber crescent cut into the nameplate.
    d.ellipse((103, 3, 111, 11), GOLD)
    d.ellipse((106, 2, 112, 8), BASE)
    text(d, 116, 5, "CROSSAMP", PAPER, 6)
    text(d, 168, 5, "NIGHT SHIFT", MINT)
    for i, color in enumerate((GOLD, LIME, MINT, LIGHT, RIDGE)):
        for dy in range(7):
            rect(d, 48 + i * 5 - dy // 2, 4 + dy, 3, 1, color)
    for pressed in (False, True):
        for i, name in enumerate(("menu", "minimize", "close")):
            chrome(d, i * 9, 9 * pressed, name, pressed)
        chrome(d, 9 * pressed, 18, "shade", pressed)
        chrome(d, 9 * pressed, 27, "expand", pressed)
    rect(d, 27, 29, 275, 14, BASE)
    well(d, 43, 30, 151, 12)
    for i, action in enumerate(ACTIONS):
        symbol(d, 200 + i * 9, 36, action, LIME if i == 1 else PAPER, True)
    rect(d, 0, 39, 17, 1, LIGHT)
    rect(d, 20, 36, 3, 7, GOLD)
    for y in range(1, 42, 4):
        rect(d, 306, y, 3, 2, EDGE)
        rect(d, 306, y + 2, 3, 1, RIDGE)
    return d


def transports():
    d = Sheet(136, 36)
    for down in (False, True):
        for i, action in enumerate(ACTIONS):
            x = min(i * 23, 114)
            w = 23 if i < 4 else 22
            h = 16 if i == 5 else 18
            y = h * down
            cap(d, x, y, w, h, down, i == 1)
            ink = EDGE if i == 1 and not down else GOLD if i == 5 else PAPER
            symbol(d, x + w // 2, y + h // 2 - 1 + down, action, ink)
    return d


def indicators():
    d = Sheet(48, 9, GLASS)
    for i, name in enumerate(("play", "pause", "stop")):
        symbol(d, 4 + i * 9, 4, name, (MINT, GOLD, DIM)[i])
    return d


def numbers():
    d = Sheet(108, 13, GLASS)
    # Seven segments with tapered ends. The renderer also samples the
    # centre lines of 1 and 2 as the blank and minus for remaining time.
    for i, segments in enumerate(("abcdef", "bc", "abged", "abgcd", "fgbc",
                                  "afgcd", "afgecd", "abc", "abcdefg", "abfgcd")):
        x = i * 9
        for segment, y in (("a", 0), ("g", 6), ("d", 12)):
            if segment in segments:
                rect(d, x + 2, y, 5, 1, LIME)
                rect(d, x + 2, y + (1 if y < 12 else -1), 5, 1, LIME)
        for segment, left, top in (("f", 0, 1), ("b", 7, 1),
                                   ("e", 0, 7), ("c", 7, 7)):
            if segment in segments:
                rect(d, x + left, top, 2, 5, LIME)
    return d


def marquee():
    d = Sheet(155, 18, GLASS)
    text(d, 0, 0, 'ABCDEFGHIJKLMNOPQRSTUVWXYZ"@', MINT)
    text(d, 0, 6, "0123456789….:()-'!_+\\/[]^&%,=$#", MINT)
    text(d, 15, 12, "?*", MINT)
    return d


def channels():
    d = Sheet(56, 24, GLASS)
    for y in (0, 12):
        text(d, 32, y + 3, "MONO", GOLD if y == 0 else RIDGE)
        text(d, 0, y + 3, "STEREO", GOLD if y == 0 else RIDGE)
    return d


def switches():
    d = Sheet(92, 85)
    for on in (False, True):
        for down in (False, True):
            y = 30 * on + 15 * down
            key(d, 28, y, 47, 15, "SHUFFLE", down, on)
            cap(d, 0, y, 28, 15, down)
            ink = LIME if on else SILVER
            for sign in (-1, 1):
                left = 14 + sign * 5
                top = y + 7 + down - sign * 3
                d.line([(left - 10 * sign, top + sign * 2),
                        (left - 10 * sign, top), (left, top)], ink)
                d.polygon([(left, top - 2), (left, top + 2),
                           (left + 2 * sign, top)], ink)
            for i, name in enumerate(("EQ", "PL")):
                key(d, 23 * i + 46 * down, 61 + 12 * on, 23, 12, name, down, on)
    return d


def seek():
    d = Sheet(307, 10)
    well(d, 0, 1, 248, 9)
    for i in range(81):
        rect(d, 3 + i * 3, 4, 2, 2, LIGHT if i % 5 == 0 else RIDGE)
    for x, color in ((248, MINT), (278, GOLD)):
        cap(d, x, 0, 29, 10)
        for dx in range(8, 22, 3):
            rect(d, x + dx, 3, 1, 4, color)
    return d


def fader(balance=False):
    d = Sheet(47 if balance else 68, 433)
    for frame in range(28):
        y = 15 * frame
        if balance:
            well(d, 9, y + 2, 38, 10)
            rect(d, 12, y + 6, 32, 1, RIDGE)
            for i in range(5):
                rect(d, 12 + i * 7, y + 5, 2, 3, SILVER if i == 2 else LIGHT)
        else:
            well(d, 0, y + 1, 68, 12)
            for i in range(21):
                ink = MINT if i < 13 else LIME if i < 17 else GOLD
                rect(d, 3 + 3 * i, y + 8 - i // 4, 2, 2 + i // 4,
                     ink if i * 27 < frame * 21 else RIDGE)
    for x, color in ((0, GOLD), (15, PAPER if balance else LIME)):
        cap(d, x, 422, 14, 11)
        rect(d, x + 6, 424, 2, 6, color)
    return d


def equalizer():
    d = Sheet(275, 315)
    case(d)
    header(d, 0, 134, 275, "EQUALIZER")
    chrome(d, 254, 137, "shade")
    chrome(d, 0, 116, "close")
    chrome(d, 0, 125, "close", True)
    for x, down, selected in ((10, False, False), (69, False, True),
                              (128, True, False), (187, True, True)):
        key(d, x, 119, 26, 12, "ON", down, selected)
    key(d, 36, 119, 32, 12, "AUTO", ink=DIM)
    key(d, 224, 164, 44, 12, "PRESETS")
    text(d, 21, 104, "PRE", GOLD)
    for i, label in enumerate(("60", "170", "310", "600", "1K", "3K", "6K",
                                "12K", "14K", "16K")):
        text(d, 85 + 18 * i - (len(label) * 5) // 2, 104, label)
    for y, label in ((41, "+12"), (66, "0DB"), (92, "-12")):
        text(d, 49, y, label, MINT if y == 66 else SILVER)
        rect(d, 38, y + 2, 7, 1, RIDGE)
        rect(d, 67, y + 2, 7, 1, RIDGE)
    for x in (11, 265):
        for y in range(43, 95, 4):
            rect(d, x - 1, y, 2, 2, RIDGE)
    for i in range(28):
        x, y = 13 + i % 14 * 15, 164 + i // 14 * 65
        well(d, x, y, 14, 63)
        for t in range(6, 57, 5):
            for side in (2, 10):
                rect(d, x + side, y + t, 2, 1, LIGHT if t == 31 else RIDGE)
        rect(d, x + 6, y + 5, 2, 53, BEZEL)
        pos = round(56 - i * 51 / 27)
        rect(d, x + 6, y + min(31, pos), 2, abs(31 - pos), GOLD if i > 13 else MINT)
    for y, ink in ((164, MINT), (176, GOLD)):
        cap(d, 0, y, 11, 11)
        rect(d, 1, y + 4, 9, 2, ink)
    rect(d, 0, 294, 113, 19, GLASS)
    for x in range(1, 113, 6):
        for y in range(1, 19, 4):
            d.point((x, 294 + y), RIDGE)
    for y in range(19):
        d.point((115, 294 + y), GOLD if y < 5 else LIME if y < 12 else MINT)
    rect(d, 0, 314, 113, 1, RIDGE)
    return d


def playlist():
    d = Sheet(280, 186)
    # The centre plate is anchored independently of the tiled edges.
    for x, w in ((0, 25), (26, 100), (127, 25), (153, 25)):
        header(d, x, 0, w, "PLAYLIST" if x == 26 else "")
        rect(d, x, 18, w, 2, GLASS)
    chrome(d, 157, 5, "shade")
    chrome(d, 167, 5, "close")
    for x, kind in ((52, "close"), (62, "shade"), (150, "expand")):
        chrome(d, x, 42, kind, True)
    for x, y, w in ((72, 42, 25), (99, 42, 50), (72, 57, 25)):
        rect(d, x, y, w, 14, GLASS)
        rect(d, x, y, w, 1, RIDGE)
    chrome(d, 128, 45, "expand")
    chrome(d, 138, 45, "close")
    for x, w in ((0, 12), (31, 20)):
        rect(d, x, 42, w, 29, BASE)
    rect(d, 0, 42, 1, 29, RIDGE)
    rect(d, 9, 42, 3, 29, GLASS)
    rect(d, 31, 42, 3, 29, GLASS)
    rect(d, 36, 42, 8, 29, EDGE)
    rect(d, 50, 42, 1, 29, RIDGE)
    for x, ink in ((52, MINT), (61, GOLD)):
        cap(d, x, 53, 8, 18)
        for y in (59, 62, 65):
            rect(d, x + 2, y, 4, 1, ink)
    # Keep the lower extension tile seamless under the live track count.
    for x, y, w in ((0, 72, 125), (126, 72, 150), (179, 0, 25)):
        rect(d, x, y, w, 3, GLASS)
        rect(d, x, y + 3, w, 1, RIDGE)
        rect(d, x, y + 36, w, 1, RIDGE)
        rect(d, x, y + 37, w, 1, EDGE)
    for x, name in ((14, "ADD"), (43, "REM"), (72, "SEL"),
                    (101, "MOVE"), (232, "LIST")):
        key(d, x, 80, 22, 18, name, ink=MINT if x == 14 else SILVER)
    for i in range(5):
        x = 205 + i * 4
        d.line((x, 89, x + 3, 84), RIDGE if i < 3 else LIGHT if i < 4 else MINT)
    for delta in (4, 8, 12):
        d.line((272 - delta, 106, 272, 106 - delta), LIGHT)
    return d


def build():
    images = {
        "main": player(), "titlebar": titlebar(), "nums_ex": numbers(),
        "text": marquee(), "monoster": channels(), "playpaus": indicators(),
        "cbuttons": transports(), "shufrep": switches(), "posbar": seek(),
        "volume": fader(), "balance": fader(balance=True),
        "eqmain": equalizer(), "pledit": playlist(),
    }
    files = {}
    for name, drawing in images.items():
        bmp = BytesIO()
        drawing.bitmap.save(bmp, format="BMP")
        files[name + ".bmp"] = bmp.getvalue()

    colors = [
        GLASS, BEZEL,
        GOLD, "#ffcb5c", "#e7e968", LIME, "#a2f985", "#8ffb9f",
        "#75f9b9", MINT, "#49edc9", "#3edfc3", "#34cfbb", "#2dbeb0",
        "#2fb1ae", "#29a1a1", "#218d95", "#1a7c86",
        PAPER, SILVER, MINT, LIGHT, RIDGE, GOLD,
    ]
    files["viscolor.txt"] = "".join(
        "{},{},{}\r\n".format(*ImageColor.getrgb(color)) for color in colors
    ).encode("ascii")
    files["pledit.txt"] = (
        f"[Text]\r\nNormal={SILVER}\r\nCurrent={LIME}\r\n"
        f"NormalBG={GLASS}\r\nSelectedBG=#254c59\r\n"
    ).encode("ascii")
    license_file = ASSETS.parent / "licenses/CrossAmp-artwork.txt"
    files["LICENSE.txt"] = license_file.read_text(encoding="utf-8").encode("utf-8")

    with ZipFile(OUTPUT, "w") as archive:
        for name, data in files.items():
            entry = ZipInfo(name, date_time=(2026, 12, 12, 0, 0, 0))
            entry.create_system = 0
            archive.writestr(entry, data, compress_type=ZIP_DEFLATED, compresslevel=9)
    print(OUTPUT.name)


if __name__ == "__main__":
    build()
