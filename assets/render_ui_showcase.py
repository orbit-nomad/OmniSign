# /// script
# requires-python = ">=3.12,<3.15"
# dependencies = [
#     "numpy==2.4.2",
#     "pillow==12.1.1",
#     "pyobjc-framework-Cocoa==12.1",
# ]
# ///
"""Draw the OmniSign README illustrations in Dark & Light modes with macOS system assets.

Run on macOS with `uv run assets/render_ui_showcase.py`. Coordinates
are in design points. Each scene is rasterized at 3× and exported at 1.5×.
"""

from dataclasses import dataclass
from functools import cache
from io import BytesIO
from math import cos, radians, sin
from pathlib import Path

import AppKit
import numpy as np
from PIL import Image, ImageChops, ImageColor, ImageDraw, ImageFilter, ImageFont


WIDTH, HEIGHT = 1280, 720
SCALE = 3
OUTPUT_SIZE = (1920, 1080)
SYSTEM_FONTS = Path("/System/Library/Fonts")
OUT = Path(__file__).resolve().parent


@dataclass(frozen=True)
class Theme:
    name: str
    is_light: bool
    text: str
    secondary: str
    tertiary: str
    urgent: str
    warning: str
    healthy: str
    renewing: str
    blue: str
    purple: str
    orange: str
    hairline: tuple
    pill_bg: tuple
    active_seg: str
    stage_inactive: str
    gauge_track: str
    glass_default: tuple
    notch_glass: tuple
    notch_chip: tuple
    notch_progress: tuple
    workbench_outer: tuple
    sidebar_glass: tuple
    sidebar_status: tuple
    card_glass: tuple
    card_urgent: tuple
    inspector_glass: tuple
    btn_glass: tuple
    btn_green: tuple
    btn_green_text: str
    btn_blue_text: str
    shadow_color: str
    shadow_alpha: float
    edge_color: str
    edge_default: int
    highlight_default: int
    outer_border: tuple
    menubar_bg: str
    bezel_outer: str
    bezel_mid: str
    chevron_disabled: str
    macbook_icon: str
    inspector_icon: str
    dash_muted: str
    dash_active: str
    sidebar_home_accent: str
    phone_topo_accent: str


DARK = Theme(
    name="dark",
    is_light=False,
    text="#F4F5F8",
    secondary="#B6BECC",
    tertiary="#98A3B6",
    urgent="#FF6961",
    warning="#FFB340",
    healthy="#30D158",
    renewing="#5AD8FF",
    blue="#0A84FF",
    purple="#BF5AF2",
    orange="#FF9F0A",
    hairline=(255, 255, 255, 20),
    pill_bg=(255, 255, 255, 21),
    active_seg="#47505F",
    stage_inactive="#495567",
    gauge_track="#495668",
    glass_default=(22, 26, 36, 206),
    notch_glass=(22, 26, 36, 213),
    notch_chip=(45, 51, 63, 194),
    notch_progress=(40, 46, 58, 179),
    workbench_outer=(24, 27, 34, 225),
    sidebar_glass=(43, 49, 61, 178),
    sidebar_status=(38, 42, 53, 194),
    card_glass=(42, 47, 59, 188),
    card_urgent=(57, 43, 52, 198),
    inspector_glass=(31, 35, 45, 206),
    btn_glass=(45, 50, 62, 185),
    btn_green=(36, 67, 60, 196),
    btn_green_text="#D0F7DF",
    btn_blue_text="#FFFFFF",
    shadow_color="#07090F",
    shadow_alpha=0.48,
    edge_color="white",
    edge_default=28,
    highlight_default=41,
    outer_border=(0, 0, 0, 0),
    menubar_bg="#252C39",
    bezel_outer="#4C535F",
    bezel_mid="#24272F",
    chevron_disabled="#8C95A6",
    macbook_icon="#C3CFE0",
    inspector_icon="#A5CAEE",
    dash_muted="#677285",
    dash_active="#4F8FA5",
    sidebar_home_accent="#6BB5FF",
    phone_topo_accent="#6BB5FF",
)

LIGHT = Theme(
    name="light",
    is_light=True,
    text="#131B26",
    secondary="#526075",
    tertiary="#6D7C92",
    urgent="#DC2626",
    warning="#C27400",
    healthy="#169845",
    renewing="#0284C7",
    blue="#007AFF",
    purple="#9333EA",
    orange="#D97706",
    hairline=(15, 23, 42, 22),
    pill_bg=(15, 23, 42, 14),
    active_seg="#FFFFFF",
    stage_inactive="#C1CCDB",
    gauge_track="#CBD5E1",
    glass_default=(248, 251, 255, 214),
    notch_glass=(246, 250, 255, 224),
    notch_chip=(255, 255, 255, 218),
    notch_progress=(240, 246, 253, 210),
    workbench_outer=(238, 243, 250, 228),
    sidebar_glass=(248, 251, 255, 206),
    sidebar_status=(255, 255, 255, 222),
    card_glass=(255, 255, 255, 214),
    card_urgent=(255, 242, 242, 224),
    inspector_glass=(244, 248, 253, 216),
    btn_glass=(234, 240, 248, 215),
    btn_green=(220, 247, 231, 224),
    btn_green_text="#0E6B38",
    btn_blue_text="#FFFFFF",
    shadow_color="#1B2A3E",
    shadow_alpha=0.17,
    edge_color="white",
    edge_default=115,
    highlight_default=210,
    outer_border=(15, 23, 42, 22),
    menubar_bg="#E4ECF6",
    bezel_outer="#B8C1CE",
    bezel_mid="#3A404B",
    chevron_disabled="#9AA6B8",
    macbook_icon="#4B5B73",
    inspector_icon="#0284C7",
    dash_muted="#94A3B8",
    dash_active="#0284C7",
    sidebar_home_accent="#007AFF",
    phone_topo_accent="#007AFF",
)

T: Theme = DARK


def px(value):
    return round(value * SCALE)


def pixels(box):
    return tuple(map(px, box))


def rgba(color, alpha):
    return (*ImageColor.getrgb(color), alpha)


def cubic(start, segments):
    """Sample chained Béziers for Pillow's supersampled path masks."""
    points = [start]
    for first, second, end in segments:
        ax, ay = points[-1]
        bx, by = first
        cx, cy = second
        dx, dy = end
        for step in range(1, 25):
            t = step / 24
            u = 1 - t
            points.append((
                u**3 * ax + 3 * u**2 * t * bx + 3 * u * t**2 * cx + t**3 * dx,
                u**3 * ay + 3 * u**2 * t * by + 3 * u * t**2 * cy + t**3 * dy,
            ))
    return points


def continuous(box, radius):
    """Rounded rectangle with a slower transition into the straight edges."""
    x, y, right, bottom = box
    r = radius
    k = r * 0.66
    corners = (
        ((right - r, y), ((right - r + k, y), (right, y + r - k), (right, y + r))),
        ((right, bottom - r), ((right, bottom - r + k), (right - r + k, bottom), (right - r, bottom))),
        ((x + r, bottom), ((x + r - k, bottom), (x, bottom - r + k), (x, bottom - r))),
        ((x, y + r), ((x, y + r - k), (x + r - k, y), (x + r, y))),
    )
    return [point for start, curve in corners for point in cubic(start, [curve])]


def shape(draw, box, radius, fill, path=None):
    if path is not None:
        draw.polygon([pixels(point) for point in path], fill=fill)
    elif radius >= min(box[2] - box[0], box[3] - box[1]) / 2:
        draw.rounded_rectangle(pixels(box), radius=px(radius), fill=fill)
    else:
        draw.polygon([pixels(point) for point in continuous(box, radius)], fill=fill)


@cache
def font(size, weight, family):
    file = {"system": "SFNS.ttf", "mono": "SFNSMono.ttf", "rounded": "SFCompactRounded.ttf"}[family]
    face = ImageFont.truetype(SYSTEM_FONTS / file, px(size))
    axes = face.get_variation_axes()
    values = {b"Weight": weight, b"Optical Size": size}
    face.set_variation_by_axes([
        max(axis["minimum"], min(axis["maximum"], values.get(axis["name"], axis["default"])))
        for axis in axes
    ])
    return face


@cache
def symbol_mask(name, size):
    image = AppKit.NSImage.imageWithSystemSymbolName_accessibilityDescription_(name, None)
    if image is None:
        raise ValueError(f"SF Symbol unavailable on this macOS version: {name}")
    config = AppKit.NSImageSymbolConfiguration.configurationWithPointSize_weight_scale_(
        px(size) * 1.3, AppKit.NSFontWeightMedium, AppKit.NSImageSymbolScaleMedium
    )
    representation = image.imageWithSymbolConfiguration_(config).TIFFRepresentation()
    alpha = Image.open(BytesIO(bytes(representation))).convert("RGBA").getchannel("A")
    alpha = alpha.crop(alpha.getbbox())
    alpha.thumbnail((px(size), px(size)), Image.Resampling.LANCZOS)
    return alpha


def wallpaper(theme: Theme):
    """Matte slate dusk (dark) or luminous coastal mist (light) backdrop."""
    y, x = np.mgrid[0:1:540j, 0:1:960j].astype(np.float32)
    dusk = np.exp(-(((x - 0.27) / 0.49) ** 2 + ((y - 0.40) / 0.53) ** 2))
    highland = 1 / (1 + np.exp(-(y - (0.72 - 0.21 * x + 0.045 * np.sin(7 * x))) / 0.027))
    foreground = 1 / (1 + np.exp(-(y - (0.78 + 0.09 * np.sin(4 * x - 0.2))) / 0.021))
    if theme.is_light:
        sky = np.asarray((192, 212, 232)) + y[..., None] * np.asarray((38, 28, 16))
        colors = (
            sky + dusk[..., None] * np.asarray((20, 18, 14))
            - highland[..., None] * np.asarray((36, 30, 22))
            - foreground[..., None] * np.asarray((32, 26, 20))
        )
    else:
        sky = np.asarray((14, 20, 32)) + y[..., None] * np.asarray((10, 14, 21))
        colors = (
            sky + dusk[..., None] * np.asarray((11, 15, 22))
            - highland[..., None] * np.asarray((4, 6, 10))
            - foreground[..., None] * np.asarray((3, 4, 8))
        )
    colors = np.clip(colors, 0, 255)
    dither = np.random.default_rng(26).uniform(-0.5, 0.5, x.shape)
    source = Image.fromarray(np.uint8(np.clip(np.rint(colors + dither[..., None]), 0, 255)))
    return source.resize((px(WIDTH), px(HEIGHT)), Image.Resampling.BICUBIC)


class Canvas:
    def __init__(self, theme: Theme):
        self.theme = theme
        self.image = wallpaper(theme)
        self.draw = ImageDraw.Draw(self.image, "RGBA")

    def fill(self, box, radius, color, *, path=None):
        shape(self.draw, box, radius, color, path)

    def line(self, points, color=None, width=1):
        self.draw.line(
            [pixels(point) for point in points],
            fill=self.theme.hairline if color is None else color,
            width=px(width),
        )

    def dot(self, x, y, radius, color):
        self.draw.ellipse(pixels((x - radius, y - radius, x + radius, y + radius)), fill=color)

    def text(self, x, y, label, size, color=None, *, weight=400, align="l", family="system"):
        self.draw.text(
            pixels((x, y)), label, font=font(size, weight, family),
            fill=self.theme.text if color is None else color, anchor=align + "m",
        )

    def icon(self, x, y, name, size, color=None):
        alpha = symbol_mask(name, size)
        self.image.paste(
            self.theme.text if color is None else color,
            (px(x) - alpha.width // 2, px(y) - alpha.height // 2),
            alpha,
        )

    def glass(self, box, radius, *, tint=None, blur=10, shadow=0,
              edge=None, highlight=None, path=None):
        """Sample the painted backdrop, blur it and clip it to the surface."""
        if tint is None:
            tint = self.theme.glass_default
        if edge is None:
            edge = self.theme.edge_default
        if highlight is None:
            highlight = self.theme.highlight_default
        x, y, right, bottom = box
        pad = 3 * max(shadow, blur, 1) + 2
        bounds = pixels((x - pad, y - pad, right + pad, bottom + pad))
        origin_x, origin_y = x - pad, y - pad
        size = (bounds[2] - bounds[0], bounds[3] - bounds[1])
        local_box = (pad, pad, right - origin_x, bottom - origin_y)
        local_path = None if path is None else [(a - origin_x, b - origin_y) for a, b in path]
        mask = Image.new("L", size)
        shape(ImageDraw.Draw(mask), local_box, radius, 255, local_path)

        backdrop = self.image.crop(bounds)
        if shadow:
            shade = mask.filter(ImageFilter.GaussianBlur(px(shadow)))
            self.image.paste(
                self.theme.shadow_color,
                (bounds[0], bounds[1] + px(shadow / 2)),
                shade.point(lambda value: round(value * self.theme.shadow_alpha)),
            )
        if blur:
            backdrop = backdrop.filter(ImageFilter.GaussianBlur(px(blur)))
        tint_strip = Image.new("RGB", (1, size[1]))
        height = bottom - y
        boost = 4 if self.theme.is_light else 6
        tint_strip.putdata([
            tuple(min(255, channel + round(boost * max(0, min(1, 1 - (row / SCALE - pad) / height)) ** 2))
                  for channel in tint[:3])
            for row in range(size[1])
        ])
        surface = Image.blend(backdrop, tint_strip.resize(size), tint[3] / 255)
        self.image.paste(surface, bounds[:2], mask)

        if edge:
            thickness = 1 / 1.5
            if path is None:
                inner_box = tuple(
                    coordinate + offset
                    for coordinate, offset in zip(local_box, (thickness, thickness, -thickness, -thickness))
                )
                inside = Image.new("L", size)
                shape(ImageDraw.Draw(inside), inner_box, max(0, radius - thickness), 255)
            else:
                inside = mask.filter(ImageFilter.MinFilter(2 * px(thickness) + 1))
            outline = ImageChops.subtract(mask, inside)
            levels = [
                round(edge + (highlight - edge) * max(0, 1 - (row / SCALE - pad) / 48))
                for row in range(size[1])
            ]
            profile = Image.new("L", (1, size[1]))
            profile.putdata([min(highlight, level) for level in levels])
            spec = ImageChops.multiply(outline, profile.resize(size))
            self.image.paste(self.theme.edge_color, bounds[:2], spec)
            if self.theme.is_light and self.theme.outer_border[3] > 0:
                outer = mask.filter(ImageFilter.MaxFilter(2 * px(thickness) + 1))
                ring = ImageChops.subtract(outer, mask)
                ring_alpha = ring.point(lambda v: round(v * self.theme.outer_border[3] / 255))
                self.image.paste(self.theme.outer_border[:3], bounds[:2], ring_alpha)

    def button(self, box, label, *, icon=None, style="glass", size=15):
        x, y, right, bottom = box
        cx, cy = (x + right) / 2, (y + bottom) / 2
        radius = (bottom - y) / 2
        if style == "blue":
            self.fill(box, radius, self.theme.blue)
        elif style == "green":
            self.glass(box, radius, tint=self.theme.btn_green, blur=4)
        else:
            self.glass(box, radius, tint=self.theme.btn_glass, blur=4)
        if style == "blue":
            color = self.theme.btn_blue_text
        elif style == "green":
            color = self.theme.btn_green_text
        else:
            color = self.theme.text
        if icon:
            if label:
                width = font(size, 550, "system").getlength(label) / SCALE
                left = cx - (width + size + 8) / 2
                self.icon(left + size / 2, cy, icon, size, color)
                self.text(left + size + 8, cy, label, size, color, weight=550)
            else:
                self.icon(cx, cy, icon, size, color)
        else:
            self.text(cx, cy, label, size, color, weight=550, align="m")

    def badge(self, box, label, color, *, size=14, status_dot=False):
        x, y, right, bottom = box
        self.fill(box, (bottom - y) / 2, rgba(color, 30 if self.theme.is_light else 26))
        cy = (y + bottom) / 2
        center = (x + right) / 2
        if status_dot:
            label_width = font(size, 550, "system").getlength(label) / SCALE
            self.dot(center - label_width / 2 - 4, cy, 2.5, color)
            center += 5
        self.text(center, cy, label, size, color, weight=550, align="m")

    def arc(self, x, y, radius, start, sweep, width, color):
        angles = [radians(start + sweep * step / 180) for step in range(181)]
        unit = [(cos(angle), sin(angle)) for angle in angles]
        half = width / 2
        outside = [(x + (radius + half) * a, y + (radius + half) * b) for a, b in unit]
        inside = [(x + (radius - half) * a, y + (radius - half) * b) for a, b in reversed(unit)]
        self.draw.polygon([pixels(point) for point in outside + inside], fill=color)
        for a, b in (unit[0], unit[-1]):
            self.dot(x + radius * a, y + radius * b, half, color)

    def ring(self, x, y, radius, ratio, color, *, width=4, label=None, size=14, icon=None):
        bounds = (x - radius, y - radius, x + radius, y + radius)
        self.draw.ellipse(pixels(bounds), outline=rgba(color, 53), width=px(width))
        if ratio > 0:
            self.arc(x, y, radius - width / 2, -90, 360 * ratio, width, color)
        if icon:
            self.icon(x, y, icon, size)
        if label:
            self.text(x, y, label, size, color, weight=630, align="m", family="mono")

    def stages(self, x, y, active=3, *, spacing=18, radius=3.5):
        for index in range(6):
            self.dot(
                x + index * spacing, y, radius,
                self.theme.renewing if index < active else self.theme.stage_inactive,
            )

    def write(self, filename):
        path = OUT / filename
        self.image.resize(OUTPUT_SIZE, Image.Resampling.LANCZOS).save(path, optimize=True)
        print(f"{filename}  {OUTPUT_SIZE[0]} × {OUTPUT_SIZE[1]}  {path.stat().st_size:,} bytes")


def app_icon_spec(theme: Theme, app: str):
    return {
        "FocusTimer": ("timer", theme.urgent),
        "HabitLoop": ("infinity", theme.purple),
        "OmniDemo": ("square.3.layers.3d", theme.healthy),
        "SketchBook": ("pencil", theme.renewing),
        "Notes+": ("note.text", theme.warning),
    }[app]


def icon_tile(canvas, x, y, symbol, color, side):
    half = side / 2
    canvas.fill((x - half, y - half, x + half, y + half), side * 0.25, rgba(color, 32))
    canvas.icon(x, y, symbol, side * 0.54, color)


def app_icon(canvas, x, y, app, side):
    symbol, color = app_icon_spec(canvas.theme, app)
    icon_tile(canvas, x, y, symbol, color, side)


def notice(canvas, box, color, title, *, subtitle=None, retry=False, progress=None):
    x, y, right, bottom = box
    canvas.glass(box, 24, shadow=13)
    canvas.fill((x + 20, y + 20, x + 23, bottom - 20), 1.5, color)
    canvas.text(x + 39, y + (35 if subtitle else 29), title, 23, weight=620)
    if subtitle:
        canvas.text(x + 39, y + 62, subtitle, 19, canvas.theme.secondary)
    if retry:
        canvas.button((right - 103, y + 28, right - 22, y + 64), "Retry", size=17)
    if progress is not None:
        start, end, bar_y = x + 39, right - 22, bottom - 22
        track = (15, 23, 42, 26) if canvas.theme.is_light else (255, 255, 255, 33)
        canvas.fill((start, bar_y, end, bar_y + 4), 2, track)
        canvas.fill((start, bar_y, start + (end - start) * progress, bar_y + 4), 2, color)


def menu_bar(canvas):
    t = canvas.theme
    canvas.fill((7, 7, 1273, 790), 52, t.bezel_outer)
    canvas.fill((9, 9, 1271, 790), 50, t.bezel_mid)
    canvas.fill((11, 11, 1269, 790), 48, "#070809")
    screen = wallpaper(t)
    mask = Image.new("L", screen.size)
    shape(ImageDraw.Draw(mask), (29, 29, 1251, 770), 28, 255)
    canvas.image.paste(screen, (0, 0), mask)
    menu = Image.new("RGB", screen.size, t.menubar_bg)
    menu_mask = Image.new("L", screen.size)
    ImageDraw.Draw(menu_mask).rectangle(pixels((0, 0, WIDTH, 68)), fill=255)
    canvas.image.paste(menu, (0, 0), ImageChops.multiply(menu_mask, mask))
    canvas.line(((31, 68), (1249, 68)), t.hairline)
    canvas.icon(61, 49, "apple.logo", 17)
    for x, label in ((92, "OmniSign"), (186, "File"), (229, "Edit"),
                     (274, "View"), (326, "Window"), (401, "Help")):
        canvas.text(x, 49, label, 16, weight=630 if x == 92 else 450)
    for x, icon, size in ((1000, "wifi", 19), (1038, "battery.75", 24),
                          (1077, "magnifyingglass", 15), (1113, "switch.2", 19)):
        canvas.icon(x, 49, icon, size)
    canvas.text(1230, 49, "Fri 14:24", 16, weight=500, align="r")


def notch_scene(theme: Theme):
    t = theme
    canvas = Canvas(t)
    menu_bar(canvas)
    hud = cubic((300, 68), [
        ((317, 68), (327, 92), (327, 115)),
        ((327, 205), (327, 385), (327, 472)),
        ((327, 500), (334, 510), (365, 510)),
        ((464, 510), (816, 510), (915, 510)),
        ((946, 510), (953, 500), (953, 472)),
        ((953, 385), (953, 205), (953, 115)),
        ((953, 92), (963, 68), (980, 68)),
    ])
    canvas.glass((300, 68, 980, 510), 38, tint=t.notch_glass, shadow=19, path=hud)
    housing = cubic((526, 29), [
        ((542, 29), (548, 34), (548, 47)),
        ((548, 60), (553, 68), (566, 68)),
        ((609, 68), (671, 68), (714, 68)),
        ((727, 68), (732, 60), (732, 47)),
        ((732, 34), (738, 29), (754, 29)),
    ])
    canvas.fill((526, 29, 754, 68), 0, "#070809", path=housing)
    canvas.dot(640, 47, 6, "#101219")
    canvas.dot(640, 47, 3, "#1D2938")
    canvas.dot(641, 46, 1, "#455366")

    canvas.ring(408, 162, 53, 6.2 / (24 * 7), t.urgent, width=6, label="6h", size=35)
    canvas.line(((486, 120), (486, 203)), t.hairline)
    canvas.text(514, 133, "Shortest · 6h 12m", 31, weight=660)
    canvas.text(514, 170, "FocusTimer · iPhone 16 Pro", 23, weight=500)
    canvas.text(514, 199, "Next check 14:30 · Threshold 48h", 19, t.secondary)

    for index, (title, detail, platform, status) in enumerate((
        ("iPhone", "6h · 3/3", t.blue, t.urgent),
        ("iPad", "24h · 2/3", t.purple, t.renewing),
        ("Watch", "Via iPhone", t.orange, t.healthy),
    )):
        x = 351 + index * 196
        canvas.glass((x, 239, x + 186, 321), 16, tint=t.notch_chip, blur=6)
        canvas.dot(x + 22, 267, 4, platform)
        canvas.text(x + 35, 266, title, 22, weight=610)
        canvas.text(x + 35, 295, detail, 17, status, weight=520)

    canvas.glass((351, 337, 929, 393), 16, tint=t.notch_progress, blur=6)
    canvas.text(371, 365, "SketchBook", 21, weight=590)
    canvas.stages(568, 365, spacing=20, radius=4)
    canvas.line(((700, 354), (700, 376)))
    canvas.text(907, 365, "Signing · 42%", 19, t.renewing, align="r")
    canvas.button((351, 416, 632, 470), "Renew All", icon="arrow.clockwise", style="green", size=20)
    canvas.button((648, 416, 929, 470), "Open Workbench", icon="arrow.up.right.square", size=20)

    glow = Image.new("L", (px(592), px(32)))
    glow_draw = ImageDraw.Draw(glow)
    glow_draw.rounded_rectangle(pixels((28, 15, 564, 17)), radius=px(1), fill=105)
    canvas.image.paste(t.urgent, pixels((344, 493)), glow.filter(ImageFilter.GaussianBlur(px(4))))
    canvas.fill((372, 508, 908, 510), 1, rgba(t.urgent, 165 if t.is_light else 147))
    notice(canvas, (316, 540, 964, 632), t.urgent, "Device Locked",
           subtitle="Unlock iPhone 16 Pro to resume automatic renewal", retry=True)
    return canvas


def edge_scene(theme: Theme):
    t = theme
    canvas = Canvas(t)
    canvas.glass((446, 104, 1124, 522), 30, shadow=20)
    canvas.glass((1144, 104, 1256, 484), 56, shadow=16)
    rim = Image.new("L", (px(118), px(386)))
    ImageDraw.Draw(rim).rounded_rectangle(
        pixels((4, 4, 114, 382)), radius=px(55), outline=72 if t.is_light else 63, width=px(1)
    )
    canvas.image.paste(t.renewing, pixels((1141, 101)), rim.filter(ImageFilter.GaussianBlur(px(1.3))))
    for y, symbol, color, fraction in (
        (174, "iphone", t.urgent, 6.2 / (24 * 7)),
        (294, "ipad.landscape", t.renewing, 0.42),
        (414, "applewatch", t.healthy, 0.86),
    ):
        canvas.ring(1200, y, 38, fraction, color, width=4, icon=symbol, size=28)

    icon_tile(canvas, 497, 153, "iphone", t.blue, 42)
    canvas.text(535, 153, "iPhone 16 Pro", 32, weight=650)
    canvas.button((1056, 134, 1096, 174), "", icon="xmark", size=14)
    for index, (app, remaining, status, color) in enumerate((
        ("FocusTimer", "6h 12m", "Urgent", t.urgent),
        ("HabitLoop", "1d 4h", "Warning", t.warning),
        ("OmniDemo", "5d 3h", "Healthy", t.healthy),
    )):
        y = 226 + index * 72
        canvas.line(((476, y - 36), (1096, y - 36)))
        app_icon(canvas, 497, y, app, 39)
        canvas.text(535, y, app, 23, weight=610)
        canvas.text(760, y, remaining, 18, t.secondary, family="mono")
        canvas.badge((878, y - 14, 975, y + 14), status, color, status_dot=True)
        canvas.button((993, y - 17, 1096, y + 17), "Renew", size=16)
    canvas.line(((476, 406), (1096, 406)))
    canvas.button((476, 430, 1096, 484), "Open Workbench", icon="arrow.up.right.square", size=20)
    notice(canvas, (552, 548, 1124, 631), t.renewing, "SketchBook · Signing 42%", progress=0.42)
    return canvas


def workbench(theme: Theme, title, *, inspector=False):
    t = theme
    canvas = Canvas(t)
    canvas.glass((38, 32, 1242, 688), 24, tint=t.workbench_outer, shadow=22)
    canvas.glass((49, 43, 276, 677), 19, tint=t.sidebar_glass, blur=16, shadow=5)
    for x, color in ((69, "#FF5F57"), (91, "#FEBC2E"), (113, "#28C840")):
        canvas.dot(x, 64, 6.5, color)
    icon_tile(canvas, 84, 119, "square.3.layers.3d", t.healthy, 39)
    canvas.text(113, 119, "OmniSign", 24, weight=660)
    canvas.text(67, 173, "Workspace", 14, t.tertiary, weight=620)

    for y, name, symbol, accent in (
        (203, "Overview", "house", t.sidebar_home_accent),
        (244, "Devices & Apps", "iphone.gen3", t.purple),
        (285, "Renewal Logs", "clock", t.renewing),
        (326, "Environment Doctor", "waveform.path.ecg", t.healthy),
        (412, "Settings", "gearshape", t.secondary),
    ):
        selected = name == title
        if selected:
            canvas.fill((59, y - 17, 266, y + 17), 17, t.blue)
            canvas.icon(78, y, symbol, 16, "#FFFFFF")
            canvas.text(97, y, name, 15, "#FFFFFF", weight=570)
        else:
            canvas.icon(78, y, symbol, 16, accent)
            canvas.text(97, y, name, 15, t.text, weight=470)
        if name == "Renewal Logs":
            canvas.badge((236, y - 10, 256, y + 10), "1", t.renewing, size=12)
    canvas.line(((68, 352), (256, 352)))
    canvas.text(67, 378, "System", 14, t.tertiary, weight=620)

    canvas.glass((61, 596, 264, 665), 13, tint=t.sidebar_status, blur=8)
    canvas.dot(79, 616, 3.5, t.urgent)
    canvas.text(92, 616, "Urgent", 15, weight=620)
    canvas.text(78, 642, "Next check 14:30", 15, t.secondary)

    canvas.fill((308, 53, 377, 87), 17, t.pill_bg)
    canvas.icon(327, 70, "chevron.left", 12, t.text)
    canvas.line(((343, 61), (343, 79)), t.hairline)
    canvas.icon(359, 70, "chevron.right", 12, t.chevron_disabled)
    canvas.text(396, 70 if inspector else 62, title, 27, weight=660)
    if not inspector:
        canvas.text(397, 87, "Renewing · 3 Devices · 6 Apps", 14, t.secondary, weight=460)
        canvas.fill((769, 53, 934, 87), 17, t.pill_bg)
        canvas.icon(786, 70, "magnifyingglass", 13, t.secondary)
        canvas.text(800, 70, "Search", 14, t.secondary)
        canvas.button((946, 53, 1082, 87), "Scan Devices", icon="antenna.radiowaves.left.and.right", size=14)
        canvas.button((1094, 53, 1216, 87), "Renew All", icon="arrow.clockwise", style="blue", size=14)
    else:
        canvas.button((1178, 53, 1216, 87), "", icon="sidebar.right", size=16)
    canvas.line(((308, 108), (1216, 108)))
    return canvas


def card(canvas, box, *, tint=None, radius=16):
    canvas.glass(
        box, radius,
        tint=canvas.theme.card_glass if tint is None else tint,
        blur=9,
    )


def topology(canvas):
    t = canvas.theme
    canvas.text(310, 140, "Architecture Topology", 20, weight=640)
    y = 245
    for left, right, color in ((564, 608, t.dash_muted), (914, 958, t.dash_active)):
        for start in range(left, right, 9):
            canvas.line(((start, y), (min(start + 4, right), y)), color, 1.5)
    canvas.dot(938, y, 3, t.renewing)
    for box in ((308, 161, 564, 337), (608, 161, 914, 337), (958, 161, 1216, 337)):
        card(canvas, box)

    canvas.icon(436, 208, "macbook", 44, t.macbook_icon)
    canvas.text(436, 248, "Mac Host", 21, weight=630, align="m")
    canvas.text(436, 274, "Xcode 16.2 · Personal Team", 16, t.secondary, align="m")

    canvas.icon(761, 208, "arrow.trianglehead.clockwise.rotate.90", 36, t.renewing)
    canvas.text(761, 248, "Auto-Renewal Service", 21, weight=630, align="m")
    canvas.text(761, 274, "Sign Check · Scheduled Renew", 16, t.secondary, align="m")
    canvas.text(761, 295, "Wireless Deploy", 16, t.secondary, align="m")
    canvas.stages(726, 316, spacing=14, radius=3)

    for x, symbol, color, size in ((1047, "iphone", t.phone_topo_accent, 30),
                                    (1087, "ipad.landscape", t.purple, 43),
                                    (1128, "applewatch", t.orange, 25)):
        canvas.icon(x, 208, symbol, size, color)
    canvas.text(1087, 248, "Apple Devices", 21, weight=630, align="m")
    canvas.text(1087, 274, "iPhone 1 · iPad 1", 16, t.secondary, align="m")
    canvas.text(1087, 295, "Watch Companion", 16, t.secondary, align="m")


def overview_scene(theme: Theme):
    t = theme
    canvas = workbench(t, "Overview")
    topology(canvas)
    for index, (label, main, caption, color) in enumerate((
        ("Shortest Expiry", "6h", "FocusTimer", t.urgent),
        ("Managed", "6 Apps", "3 Devices", t.text),
        ("7-Day App IDs", "4 / 10", None, t.text),
        ("Next Check", "14:30", "Every 15 min", t.text),
    )):
        x = 308 + index * 230
        tint = t.card_urgent if index == 0 else t.card_glass
        card(canvas, (x, 353, x + 218, 458), tint=tint)
        canvas.text(x + 16, 375, label, 15, t.secondary, weight=560)
        canvas.text(x + 16, 407, main, 32, color, weight=670,
                    family="rounded" if index == 0 else "system")
        if caption:
            canvas.text(x + 16, 437, caption, 15, t.secondary)
        else:
            canvas.arc(x + 168, 411, 24, 135, 270, 5, t.gauge_track)
            canvas.arc(x + 168, 411, 24, 135, 270 * 0.4, 5, t.healthy)

    card(canvas, (308, 476, 1216, 662))
    canvas.text(328, 499, "Upcoming Expirations", 20, weight=640)
    for y, name, device, symbol, label, color, ratio in (
        (551, "FocusTimer", "iPhone 16 Pro", "iphone", "6h", t.urgent, 6.2 / (24 * 7)),
        (619, "SketchBook", "iPad Pro 13-inch M4", "ipad.landscape", "42%", t.renewing, 0.42),
    ):
        canvas.line(((328, y - 33), (1196, y - 33)))
        canvas.ring(350, y, 22, ratio, color, width=3.5, label=label, size=13)
        app_icon(canvas, 400, y, name, 33)
        canvas.text(430, y, name, 18, weight=610)
        canvas.icon(704, y, symbol, 20, t.secondary)
        canvas.text(724, y, device, 17, t.secondary)
        if name == "FocusTimer":
            canvas.button((1074, y - 16, 1196, y + 16), "Renew Now", style="blue", size=15)
        else:
            canvas.badge((1074, y - 16, 1196, y + 16), "Signing", t.renewing, status_dot=True)
    return canvas


def device_card(canvas, top, name, connection, count, symbol, accent, apps):
    t = canvas.theme
    left, right = 308, 894
    header_height, row_height = 52, 48
    card(canvas, (left, top, right, top + header_height + row_height * len(apps) + 4))
    icon_tile(canvas, 343, top + 27, symbol, accent, 33)
    canvas.text(370, top + 20, name, 19, weight=640)
    canvas.text(370, top + 38, connection, 13, t.secondary)
    canvas.badge((717, top + 14, 877, top + 39), count,
                 t.warning if count.startswith("3") else t.secondary, size=13)

    for row, (app, slug, label, fraction, color, action) in enumerate(apps):
        divider = top + header_height + row * row_height
        y = divider + row_height / 2
        canvas.line(((325, divider), (877, divider)))
        app_icon(canvas, 343, y, app, 31)
        canvas.text(370, y - 9 if slug else y, app, 16, weight=600)
        if slug:
            canvas.text(370, y + 9, f"com.omnisign.demo.{slug}", 13, t.secondary, family="mono")
        canvas.ring(733, y, 18, fraction, color, width=2.5,
                    label=label if label != "Expired" else None, size=10.5)
        if label == "Expired":
            canvas.icon(733, y, "exclamationmark", 11, t.urgent)
            canvas.text(758, y, "Expired", 12, t.urgent)
        if action == "Via iPhone":
            canvas.badge((801, y - 13, 877, y + 13), action, t.secondary, size=12)
        else:
            canvas.button((806, y - 13, 877, y + 13), action, size=13)


def inspector(canvas):
    t = canvas.theme
    canvas.glass((909, 122, 1227, 672), 16, tint=t.inspector_glass, blur=13)
    card(canvas, (921, 134, 1215, 365), radius=13)
    canvas.icon(944, 158, "person.text.rectangle", 19, t.inspector_icon)
    canvas.text(962, 158, "Provisioning Profile", 18, weight=640)
    for y, label, value, color in (
        (194, "Name", "iOS Team Provisioning Profile", t.text),
        (243, "Team ID", "DEMO123456", t.text),
        (274, "Expires", "In 6h 12m", t.warning),
        (305, "Devices", "3 Registered", t.text),
        (336, "Entitlements", "get-task-allow · true", t.text),
    ):
        canvas.line(((935, y - 16), (1201, y - 16)))
        canvas.text(935, y, label, 13, t.secondary)
        if label == "Name":
            canvas.text(935, y + 18, value, 14, color, weight=510)
        else:
            canvas.text(1201, y, value, 13, color, align="r",
                        family="mono" if label in ("Team ID", "Entitlements") else "system")

    card(canvas, (921, 381, 1215, 564), radius=13)
    canvas.icon(944, 405, "hammer", 18, t.inspector_icon)
    canvas.text(962, 405, "Build Settings", 18, weight=640)
    canvas.line(((935, 426), (1201, 426)))
    for y, label, value in ((448, "Scheme", "FocusTimer"), (483, "Config", "Debug")):
        canvas.text(935, y, label, 14, t.secondary)
        canvas.fill((1006, y - 13, 1201, y + 13), 7, t.pill_bg)
        canvas.text(1017, y, value, 14)
        canvas.icon(1188, y, "chevron.up.chevron.down", 10, t.secondary)
    canvas.button((1109, 517, 1201, 548), "Save", style="blue", size=14)


def devices_scene(theme: Theme):
    t = theme
    canvas = workbench(t, "Devices & Apps", inspector=True)
    canvas.fill((308, 121, 592, 151), 15, t.pill_bg)
    canvas.fill((310, 123, 379, 149), 13, t.active_seg)
    for index, label in enumerate(("All", "iPhone", "iPad", "Watch")):
        canvas.text(344 + index * 71, 136, label, 14, t.text if index == 0 else t.secondary,
                    align="m", weight=540)
        if index >= 2:
            x = 308 + index * 71
            canvas.line(((x, 129), (x, 143)))
    canvas.button((773, 120, 894, 152), "Add App…", icon="plus", style="blue", size=14)
    phone_apps = (
        ("FocusTimer", "focustimer", "6h", 6.2 / (24 * 7), t.urgent, "Renew"),
        ("HabitLoop", "habitloop", "28h", 28 / (24 * 7), t.warning, "Renew"),
        ("OmniDemo", "omnidemo", "5d", 123 / (24 * 7), t.healthy, "Renew"),
    )
    tablet_apps = (
        ("SketchBook", "sketchbook", "42%", 0.42, t.renewing, "Cancel"),
        ("Notes+", "notes", "Expired", 0, t.urgent, "Renew"),
    )
    watch_apps = (("FocusTimer", None, None, 0.86, t.healthy, "Via iPhone"),)
    device_card(canvas, 164, "iPhone 16 Pro", "Wi-Fi · iOS 18.2", "3 / 3 Active Apps",
                "iphone", t.blue, phone_apps)
    device_card(canvas, 376, "iPad Pro 13-inch (M4)", "Wi-Fi · iPadOS 18.2", "2 / 3 Active Apps",
                "ipad.landscape", t.purple, tablet_apps)
    device_card(canvas, 540, "Apple Watch Ultra 2", "Companion · watchOS 11.2", "Deployed via iPhone",
                "applewatch", t.orange, watch_apps)
    inspector(canvas)
    return canvas


def main():
    scenes = (
        ("ui-notch-hud", notch_scene),
        ("ui-edge-pill", edge_scene),
        ("ui-workbench-overview", overview_scene),
        ("ui-workbench-devices", devices_scene),
    )
    for theme in (DARK, LIGHT):
        for stem, render in scenes:
            canvas = render(theme)
            canvas.write(f"{stem}-{theme.name}.png")
            if theme is DARK:
                canvas.write(f"{stem}.png")


if __name__ == "__main__":
    main()
