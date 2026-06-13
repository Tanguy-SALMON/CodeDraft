#!/usr/bin/env python3
"""
Randomized sibling-mesh wallpaper (the "sibling_m30" look, made generative).

Palette  = the icon's live colors (icon.json) + a -30 deg OKLCH analogous sibling.
Layout   = color "elements" (blobs) placed randomly, biased to the BORDERS:
           each border element's center sits on a random edge (L/R/T/B) at a
           random position, so its color pools inward from that edge; then a
           couple of elements are dropped randomly in the middle. Every run is a
           new composition. Soft blob-weighted blend in OKLab -> blur -> grain.

Usage: python3 tools/wallpaper_sibling.py [WIDTHxHEIGHT] [--seed N]
"""
import sys
import math
import numpy as np
from PIL import Image, ImageFilter

import wallpaper_gen as w   # live icon colors + verified color math (same tools/ dir)


def rotate_hue(lab, deg):
    """Rotate an OKLab color's hue by `deg` degrees (OKLCH), keeping L and chroma."""
    L, a, b = lab
    C = math.hypot(a, b)
    h = math.atan2(b, a) + math.radians(deg)
    return np.array([L, C * math.cos(h), C * math.sin(h)])


def build_palette(sibling_deg=-30):
    """Icon base + analogous sibling, with light/dark variants for depth."""
    A, B = w.A, w.B
    sib_a = rotate_hue(A, sibling_deg)
    sib_b = rotate_hue(B, sibling_deg)
    return {
        "base": [A, B, w.lighten(A, 0.10)],
        "sibling": [sib_a, sib_b, w.lighten(sib_a, 0.08)],
        "dark": [w.darken(A, 0.45), w.darken(sib_b, 0.40)],
    }


def place_blobs(rng, aspect):
    """Return a list of (cx, cy, sigma, color_lab).

    Border elements first: center pinned to a random edge at a random position;
    then a couple of center elements dropped randomly in the middle.
    """
    pal = build_palette()
    blobs = []

    # --- border elements: come in from L / R / T / B ---------------------------
    n_border = int(rng.integers(3, 6))           # 3..5 edge pools
    edges = ["left", "right", "top", "bottom"]
    for i in range(n_border):
        edge = edges[int(rng.integers(0, 4))]
        t = float(rng.uniform(0.0, 1.0))          # position along that edge
        if edge == "left":   cx, cy = 0.0, t
        elif edge == "right": cx, cy = aspect, t
        elif edge == "top":   cx, cy = t * aspect, 0.0
        else:                 cx, cy = t * aspect, 1.0
        sigma = float(rng.uniform(0.32, 0.62))
        # ensure the sibling hue shows up on at least one border element
        group = "sibling" if i == 0 else rng.choice(["base", "sibling", "dark"], p=[0.45, 0.35, 0.20])
        color = pal[group][int(rng.integers(0, len(pal[group])))]
        blobs.append((cx, cy, sigma, color))

    # --- a couple of center elements, dropped randomly in the middle -----------
    n_center = int(rng.integers(1, 3))            # 1..2
    for _ in range(n_center):
        cx = float(rng.uniform(0.30, 0.70)) * aspect
        cy = float(rng.uniform(0.30, 0.70))
        sigma = float(rng.uniform(0.22, 0.40))
        group = rng.choice(["base", "sibling"], p=[0.6, 0.4])
        color = pal[group][int(rng.integers(0, len(pal[group])))]
        blobs.append((cx, cy, sigma, color))

    return blobs, pal


def render(W, H, seed):
    rng = np.random.default_rng(seed)
    aspect = W / H
    X, Y = np.meshgrid(np.linspace(0, aspect, W), np.linspace(0, 1, H))

    blobs, pal = place_blobs(rng, aspect)

    # blob-weighted blend in OKLab: each pixel = sum of nearby element colors,
    # gaussian-weighted by distance. A faint base keeps far areas from going null.
    base_color = w.darken(pal["base"][0], 0.30)
    acc = np.broadcast_to(base_color, (H, W, 3)).astype(np.float64) * 0.05
    wsum = np.full((H, W), 0.05)
    for cx, cy, sigma, color in blobs:
        d2 = (X - cx) ** 2 + (Y - cy) ** 2
        wt = np.exp(-d2 / (2.0 * sigma * sigma))
        acc = acc + wt[..., None] * np.asarray(color)
        wsum = wsum + wt
    lab = acc / wsum[..., None]

    img = Image.fromarray(w.oklab_img_to_pixels(lab))
    img = img.filter(ImageFilter.GaussianBlur(radius=max(W, H) / 40))   # melt seams
    return w.grain(W, H, base=img, sigma=0.009, seed=int(seed) ^ 0x5bd1e995), blobs


def main():
    W, H = 3840, 2160
    seed = None
    args = sys.argv[1:]
    for i, a in enumerate(args):
        if "x" in a and a.replace("x", "").isdigit():
            W, H = (int(n) for n in a.lower().split("x"))
        elif a == "--seed" and i + 1 < len(args):
            seed = int(args[i + 1])
    if seed is None:
        seed = int(np.random.SeedSequence().entropy) % (2 ** 32)

    import os
    os.makedirs("wallpapers", exist_ok=True)
    img, blobs = render(W, H, seed)
    out = "wallpapers/sibling_random.png"
    img.save(out)
    print(f"seed={seed}  elements={len(blobs)}  ({W}x{H})")
    for cx, cy, s, _ in blobs:
        print(f"   center=({cx:.2f},{cy:.2f}) sigma={s:.2f}")
    print(f"wrote {out}   (re-run for a new layout; reproduce with --seed {seed})")


if __name__ == "__main__":
    main()
