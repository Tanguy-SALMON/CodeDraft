#!/usr/bin/env python3
"""
CodeDraft wallpaper generator.

Renders example desktop wallpapers from the app icon's gradient colors, one per
technique, so a screenshot taken on the desktop shares the icon's palette.

Three techniques designers use for premium gradient backgrounds:
  1. Mesh / blurred-blob ("aurora")      -> tech1_mesh.png
  2. Perceptual (OKLab) interpolation    -> tech2_perceptual.png
  3. Grain / noise dithering             -> tech3_grain.png
  + all three stacked                    -> combined.png

Colors are taken from CodeDraft/Resources/AppIcon.icon/icon.json (the two
linear-gradient stops). Pure numpy + Pillow; runs headless.

Usage: python3 tools/wallpaper_gen.py [WIDTHxHEIGHT]
"""
import os
import sys
import json
import numpy as np
from PIL import Image, ImageFilter

OUT_DIR = "wallpapers"

# --- The icon's gradient stops, read LIVE from the app icon ----------------------
# icon.json stores the (randomly re-rolled at build time) gradient as
# "linear-gradient": ["srgb:R,G,B,A", "srgb:R,G,B,A"]. We parse it so the
# wallpaper always matches the icon's *current* color. Falls back to green.
_REPO_ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
_ICON_JSON = os.path.join(_REPO_ROOT, "CodeDraft/Resources/AppIcon.icon/icon.json")
_FALLBACK = [(0.25, 0.97, 0.09), (0.71, 0.86, 0.05)]   # the old green, if parsing fails

def _parse_srgb(stop):
    # "srgb:0.73,0.13,0.98,1.00" -> (0.73, 0.13, 0.98)
    nums = [float(x) for x in stop.split(":", 1)[1].split(",")]
    return tuple(nums[:3])

def read_icon_stops(path=_ICON_JSON):
    try:
        data = json.load(open(path))
    except Exception:
        return _FALLBACK
    found = []
    def walk(o):
        if isinstance(o, dict):
            for k, v in o.items():
                if k == "linear-gradient" and isinstance(v, list):
                    found.append(v)
                walk(v)
        elif isinstance(o, list):
            for x in o:
                walk(x)
    walk(data)
    for grad in found:
        stops = [_parse_srgb(s) for s in grad if isinstance(s, str) and s.startswith("srgb:")]
        if len(stops) >= 2:
            return stops
    return _FALLBACK

_STOPS = read_icon_stops()
ICON_A, ICON_B = _STOPS[0], _STOPS[1]

# --- sRGB <-> linear <-> OKLab (Björn Ottosson) ---------------------------------
def srgb_to_linear(c):
    c = np.asarray(c, dtype=np.float64)
    return np.where(c <= 0.04045, c / 12.92, ((c + 0.055) / 1.055) ** 2.4)

def linear_to_srgb(c):
    c = np.clip(np.asarray(c, dtype=np.float64), 0.0, 1.0)
    return np.where(c <= 0.0031308, 12.92 * c, 1.055 * (c ** (1 / 2.4)) - 0.055)

def linear_to_oklab(rgb):
    r, g, b = rgb[..., 0], rgb[..., 1], rgb[..., 2]
    l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
    m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
    s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b
    l_, m_, s_ = np.cbrt(l), np.cbrt(m), np.cbrt(s)
    return np.stack([
        0.2104542553 * l_ + 0.7936177850 * m_ - 0.0040720468 * s_,
        1.9779984951 * l_ - 2.4285922050 * m_ + 0.4505937099 * s_,
        0.0259040371 * l_ + 0.7827717662 * m_ - 0.8086757660 * s_,
    ], axis=-1)

def oklab_to_linear(lab):
    L, a, b = lab[..., 0], lab[..., 1], lab[..., 2]
    l_ = L + 0.3963377774 * a + 0.2158037573 * b
    m_ = L - 0.1055613458 * a - 0.0638541728 * b
    s_ = L - 0.0894841775 * a - 1.2914855480 * b
    l, m, s = l_ ** 3, m_ ** 3, s_ ** 3
    return np.stack([
        +4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s,
        -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s,
        -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s,
    ], axis=-1)

def srgb_tuple_to_oklab(rgb):
    lin = srgb_to_linear(np.array(rgb).reshape(1, 1, 3))
    return linear_to_oklab(lin)[0, 0]

def oklab_img_to_pixels(lab):
    srgb = linear_to_srgb(oklab_to_linear(lab))
    return (np.clip(srgb, 0, 1) * 255 + 0.5).astype(np.uint8)

# --- A green-family palette derived from the two icon stops ----------------------
def lighten(lab, amount):  # nudge OKLab L toward white, keep hue
    out = lab.copy(); out[0] = min(1.0, out[0] + amount); return out

def darken(lab, amount):
    out = lab.copy(); out[0] = max(0.0, out[0] - amount); return out

A = srgb_tuple_to_oklab(ICON_A)
B = srgb_tuple_to_oklab(ICON_B)
A_dark, B_dark = darken(A, 0.40), darken(B, 0.45)
A_light = lighten(A, 0.10)

# --- Technique 1: mesh (bilinear over a color grid, in OKLab) + soft blur ---------
def mesh(W, H):
    grid = np.array([
        [A_light, B,       B_dark],
        [A,       A_light, B     ],
        [A_dark,  A,       B_dark],
    ])  # (3,3,3) in OKLab
    gh, gw = grid.shape[:2]
    u = np.linspace(0, 1, W); v = np.linspace(0, 1, H)
    U, V = np.meshgrid(u, v)
    gx, gy = U * (gw - 1), V * (gh - 1)
    x0 = np.floor(gx).astype(int); x1 = np.minimum(x0 + 1, gw - 1); fx = (gx - x0)[..., None]
    y0 = np.floor(gy).astype(int); y1 = np.minimum(y0 + 1, gh - 1); fy = (gy - y0)[..., None]
    top = grid[y0, x0] * (1 - fx) + grid[y0, x1] * fx
    bot = grid[y1, x0] * (1 - fx) + grid[y1, x1] * fx
    mesh_lab = top * (1 - fy) + bot * fy

    # Blend in a directional gradient: a diagonal A->B sweep (in OKLab) overlaid
    # on the organic mesh, so the result has a clear gradient flow plus the blobs.
    grad_t = (0.62 * U + 0.38 * V)[..., None]
    grad_lab = A * (1 - grad_t) + B * grad_t
    grad_mix = 0.5                                   # 0 = pure mesh, 1 = pure gradient
    lab = mesh_lab * (1 - grad_mix) + grad_lab * grad_mix

    img = Image.fromarray(oklab_img_to_pixels(lab))
    return img.filter(ImageFilter.GaussianBlur(radius=max(W, H) / 28))  # melt the seams

# --- Technique 2: perceptual diagonal gradient (interpolate in OKLab) -------------
def perceptual(W, H):
    u = np.linspace(0, 1, W); v = np.linspace(0, 1, H)
    U, V = np.meshgrid(u, v)
    t = (0.65 * U + 0.35 * V)[..., None]            # diagonal sweep
    lab = A * (1 - t) + B * t                       # the key: blend in OKLab, not sRGB
    return Image.fromarray(oklab_img_to_pixels(lab))

# --- Technique 3: grain / noise dithering over a smooth gradient ------------------
def grain(W, H, base=None, sigma=0.012, seed=7):
    if base is None:
        base = perceptual(W, H)
    arr = np.asarray(base, dtype=np.float64) / 255.0
    rng = np.random.default_rng(seed)
    noise = rng.normal(0.0, sigma, (H, W, 1))       # monochrome luminance grain
    out = np.clip(arr + noise, 0, 1)
    return Image.fromarray((out * 255 + 0.5).astype(np.uint8))

# --- Combined: mesh -> grain (the stack designers actually ship) -----------------
def combined(W, H):
    return grain(W, H, base=mesh(W, H), sigma=0.010)

# --- Deepest technique: light an *implied form* (fake normals + shading) ----------
def _normalize(v):
    return v / (np.linalg.norm(v) if v.ndim == 1 else
               np.linalg.norm(v, axis=-1, keepdims=True) + 1e-9)

def _smoothstep(e0, e1, x):
    t = np.clip((x - e0) / (e1 - e0), 0, 1)
    return t * t * (3 - 2 * t)

def lit_form(W, H, sigma=0.012, seed=11):
    # 1. An implied surface: a smooth height field = a few low-frequency blobs
    #    (hills) and dips. This is the "form" the light will wrap around.
    aspect = W / H
    x = np.linspace(0, aspect, W); y = np.linspace(0, 1, H)
    X, Y = np.meshgrid(x, y)
    blobs = [  # (cx, cy, sigma, amplitude)  -- fixed so the render is reproducible
        (aspect * 0.30, 0.32, 0.42, 1.00),
        (aspect * 0.74, 0.60, 0.50, 0.85),
        (aspect * 0.52, 0.85, 0.34, -0.55),
        (aspect * 0.10, 0.78, 0.30, -0.35),
    ]
    h = np.zeros((H, W))
    for cx, cy, s, amp in blobs:
        h += amp * np.exp(-((X - cx) ** 2 + (Y - cy) ** 2) / (2 * s * s))
    h /= np.max(np.abs(h))                     # normalize height to [-1, 1]

    # 2. Surface normals from the height gradient: N = normalize(-dh/dx, -dh/dy, 1).
    #    Take the gradient in NORMALIZED coords (not pixels) or the slopes vanish.
    bump = 1.6                                  # steeper form -> harder, sharper light
    dy, dx = 1.0 / (H - 1), aspect / (W - 1)
    gy, gx = np.gradient(h, dy, dx)
    N = _normalize(np.stack([-gx * bump, -gy * bump, np.ones_like(h)], axis=-1))

    # 3. Light it. Key light from upper-left-front; view straight on.
    L = _normalize(np.array([-0.45, -0.55, 0.70]))   # light direction
    Vd = np.array([0.0, 0.0, 1.0])                    # view direction
    Hh = _normalize(L + Vd)                           # Blinn half-vector
    diffuse = np.clip((N * L).sum(-1), 0, 1)                       # Lambert
    diffuse = _smoothstep(0.38, 0.58, diffuse)                    # crisp light/shadow terminator
    spec = np.clip((N * Hh).sum(-1), 0, 1) ** 260.0               # tight, sharp highlight
    fresnel = (1.0 - np.clip(N[..., 2], 0, 1)) ** 4.0            # rim where form turns away
    ambient, kd = 0.05, 1.05                                      # low ambient -> deep shadow
    shade = np.clip(ambient + kd * diffuse, 0, 1)

    # 4. Map shading onto the palette with a warm-light / deep-shadow split (OKLab).
    shadow = darken(A, 0.62)
    light = lighten(B, 0.14)
    t = (shade ** 0.95)[..., None]
    base_lab = shadow * (1 - t) + light * t

    # 5. Composite light additively in LINEAR rgb (how real light accumulates):
    #    a sharp specular core + fresnel rim, a tight bloom, vignette, crisp, grain.
    lin = oklab_to_linear(base_lab)
    spec_color = srgb_to_linear(np.array([1.0, 1.0, 0.95]))      # near-white highlight
    rim_color = srgb_to_linear(np.array([1.0, 0.60, 0.50]))      # warm rim
    lin = lin + spec[..., None] * spec_color * 1.20              # sharp core (unblurred)
    lin = lin + fresnel[..., None] * rim_color * 0.40

    # bloom: a TIGHT blur of the specular energy added back (glow without softening)
    bright = Image.fromarray((np.clip(spec[..., None] * spec_color, 0, 1) * 255 + 0.5).astype(np.uint8))
    bloom = np.asarray(bright.filter(ImageFilter.GaussianBlur(radius=max(W, H) / 200)),
                       dtype=np.float64) / 255.0
    lin = lin + srgb_to_linear(bloom) * 0.45

    # vignette: radial darkening to seat the light
    cx, cy = aspect / 2, 0.5
    r = np.sqrt((X - cx) ** 2 + (Y - cy) ** 2) / np.sqrt(cx ** 2 + cy ** 2)
    vig = (1.0 - 0.34 * np.clip(r, 0, 1) ** 2)[..., None]
    lin = lin * vig

    img = Image.fromarray((np.clip(linear_to_srgb(lin), 0, 1) * 255 + 0.5).astype(np.uint8))
    img = img.filter(ImageFilter.UnsharpMask(radius=3, percent=80, threshold=0))  # crisp edges
    return grain(W, H, base=img, sigma=0.008, seed=seed)

# --- Sibling palette: an analogous color via OKLCH hue rotation -------------------
def _rotate_hue(lab, deg):
    """Rotate an OKLab color's hue by `deg` degrees (OKLCH), keeping L and chroma."""
    L, a, b = lab
    C = np.hypot(a, b)
    h = np.arctan2(b, a) + np.radians(deg)
    return np.array([L, C * np.cos(h), C * np.sin(h)])

def _mesh_from_grid(grid, W, H, blur_div=26):
    """Bilinear-interpolate a grid of OKLab colors across the canvas, then blur."""
    grid = np.array(grid)
    gh, gw = grid.shape[:2]
    U, V = np.meshgrid(np.linspace(0, 1, W), np.linspace(0, 1, H))
    gx, gy = U * (gw - 1), V * (gh - 1)
    x0 = np.floor(gx).astype(int); x1 = np.minimum(x0 + 1, gw - 1); fx = (gx - x0)[..., None]
    y0 = np.floor(gy).astype(int); y1 = np.minimum(y0 + 1, gh - 1); fy = (gy - y0)[..., None]
    top = grid[y0, x0] * (1 - fx) + grid[y0, x1] * fx
    bot = grid[y1, x0] * (1 - fx) + grid[y1, x1] * fx
    lab = top * (1 - fy) + bot * fy
    img = Image.fromarray(oklab_img_to_pixels(lab))
    return img.filter(ImageFilter.GaussianBlur(radius=max(W, H) / blur_div))

def _sibling_grid(delta):
    """A mesh grid of the icon greens with an analogous sibling (hue +`delta`)."""
    sib = _rotate_hue(A, delta)
    return [[A_light,       lighten(sib, 0.10), sib            ],
            [A,             B,                  darken(sib, 0.42)],
            [A_dark,        A_light,            B_dark         ]]

def sibling(W, H, delta=-30):
    """Wallpaper integrating an analogous sibling color `delta` degrees off the base."""
    return grain(W, H, base=_mesh_from_grid(_sibling_grid(delta), W, H), sigma=0.009)


def main():
    W, H = 3840, 2160
    if len(sys.argv) > 1 and "x" in sys.argv[1]:
        W, H = (int(n) for n in sys.argv[1].lower().split("x"))
    os.makedirs(OUT_DIR, exist_ok=True)
    print(f"icon colors: A={tuple(round(c,2) for c in ICON_A)}  B={tuple(round(c,2) for c in ICON_B)}"
          f"  (from {os.path.relpath(_ICON_JSON, _REPO_ROOT)})")
    jobs = [
        ("tech1_mesh.png", mesh),
        ("tech2_perceptual.png", perceptual),
        ("tech3_grain.png", grain),
        ("combined.png", combined),
        ("tech4_lit_form.png", lit_form),
        ("sibling_m30.png", lambda W, H: sibling(W, H, -30)),
        ("sibling_p30.png", lambda W, H: sibling(W, H, 30)),
        ("sibling_m60.png", lambda W, H: sibling(W, H, -60)),
        ("sibling_p60.png", lambda W, H: sibling(W, H, 60)),
    ]
    for name, fn in jobs:
        path = os.path.join(OUT_DIR, name)
        fn(W, H).save(path)
        print(f"wrote {path}  ({W}x{H})")

if __name__ == "__main__":
    main()
