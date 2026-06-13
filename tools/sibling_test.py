#!/usr/bin/env python3
"""
Sibling-color test: introduce an analogous color by rotating the icon green's
hue in OKLCH (perceptual polar space) by +/- 30 degrees, keeping lightness and
chroma. Renders a contact sheet (swatches + three mesh wallpapers: base-only,
+30 integrated, -30 integrated) so the integration can be judged at a glance.

Usage: python3 tools/sibling_test.py
"""
import math
import numpy as np
from PIL import Image, ImageFilter, ImageDraw

import wallpaper_gen as w   # reuse the verified color math (same tools/ dir)

# --- OKLCH hue rotation ----------------------------------------------------------
def rotate_hue(lab, deg):
    """Rotate an OKLab color's hue by `deg` degrees, preserving L and chroma."""
    L, a, b = lab
    C = math.hypot(a, b)
    h = math.atan2(b, a) + math.radians(deg)
    return np.array([L, C * math.cos(h), C * math.sin(h)])

def hue_deg(lab):
    return math.degrees(math.atan2(lab[2], lab[1])) % 360

def lab_to_rgb255(lab):
    px = w.oklab_img_to_pixels(np.array(lab).reshape(1, 1, 3))
    return tuple(int(v) for v in px[0, 0])

# --- parametrized mesh (bilinear over a 3x3 OKLab grid + blur) -------------------
def mesh_grid(grid, W, H, blur_div=26):
    grid = np.array(grid)
    gh, gw = grid.shape[:2]
    U, V = np.meshgrid(np.linspace(0, 1, W), np.linspace(0, 1, H))
    gx, gy = U * (gw - 1), V * (gh - 1)
    x0 = np.floor(gx).astype(int); x1 = np.minimum(x0 + 1, gw - 1); fx = (gx - x0)[..., None]
    y0 = np.floor(gy).astype(int); y1 = np.minimum(y0 + 1, gh - 1); fy = (gy - y0)[..., None]
    top = grid[y0, x0] * (1 - fx) + grid[y0, x1] * fx
    bot = grid[y1, x0] * (1 - fx) + grid[y1, x1] * fx
    lab = top * (1 - fy) + bot * fy
    img = Image.fromarray(w.oklab_img_to_pixels(lab))
    return img.filter(ImageFilter.GaussianBlur(radius=max(W, H) / blur_div))

# Base anchors (icon greens) and their lit/shadow variants
A, B = w.A, w.B
A_dark, B_dark, A_light = w.darken(A, 0.40), w.darken(B, 0.45), w.lighten(A, 0.10)

def base_only_grid():
    return [[A_light, B,       B_dark],
            [A,       A_light, B     ],
            [A_dark,  A,       B_dark]]

def sibling_grid(delta):
    """Same green field, but the top-right region carries the analogous sibling."""
    sib = rotate_hue(A, delta)
    sib_light = w.lighten(sib, 0.10)
    sib_dark = w.darken(sib, 0.42)
    return [[A_light, sib_light, sib    ],
            [A,       B,         sib_dark],
            [A_dark,  A_light,   B_dark ]]

def main():
    import os
    os.makedirs("wallpapers", exist_ok=True)

    print(f"base green hue   = {hue_deg(A):.0f} deg   {lab_to_rgb255(A)}")
    print(f"sibling +30 hue  = {hue_deg(rotate_hue(A, 30)):.0f} deg   {lab_to_rgb255(rotate_hue(A, 30))}")
    print(f"sibling -30 hue  = {hue_deg(rotate_hue(A, -30)):.0f} deg   {lab_to_rgb255(rotate_hue(A, -30))}")

    # full-res integrated wallpapers
    W, H = 3840, 2160
    w.grain(W, H, base=mesh_grid(sibling_grid(30), W, H), sigma=0.009).save("wallpapers/sibling_p30.png")
    w.grain(W, H, base=mesh_grid(sibling_grid(-30), W, H), sigma=0.009).save("wallpapers/sibling_m30.png")
    print("wrote wallpapers/sibling_p30.png, sibling_m30.png  (3840x2160)")

    # --- contact sheet -----------------------------------------------------------
    tw, th = 620, 350
    pad, sw_h = 18, 90
    sheet = Image.new("RGB", (tw * 3 + pad * 4, th + sw_h + pad * 3), (22, 22, 24))
    draw = ImageDraw.Draw(sheet)

    swatches = [("base A", A), ("base B", B), ("+30 sib", rotate_hue(A, 30)), ("-30 sib", rotate_hue(A, -30))]
    cell_w = (tw * 3 + pad * 2) // len(swatches)
    for i, (label, lab) in enumerate(swatches):
        x = pad + i * cell_w
        draw.rectangle([x, pad, x + cell_w - 10, pad + sw_h], fill=lab_to_rgb255(lab))
        draw.text((x + 6, pad + sw_h - 16), f"{label}  {hue_deg(lab):.0f}deg", fill=(0, 0, 0))

    panels = [("base only", base_only_grid()), ("+30 integrated", sibling_grid(30)),
              ("-30 integrated", sibling_grid(-30))]
    y = sw_h + pad * 2
    for i, (label, grid) in enumerate(panels):
        x = pad + i * (tw + pad)
        sheet.paste(mesh_grid(grid, tw, th), (x, y))
        draw.text((x + 8, y + 8), label, fill=(255, 255, 255))

    sheet.save("wallpapers/sibling_test.png")
    print("wrote wallpapers/sibling_test.png")

if __name__ == "__main__":
    main()
