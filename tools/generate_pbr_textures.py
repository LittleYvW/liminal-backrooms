"""
Offline 2K Seamless PBR Texture Generator for Backrooms Level 0 (Godot 4.8 Forward+).
Generates physically calibrated Albedo, Normal (OpenGL +Y up), Roughness, and AO maps
as standard PNG files under res://assets/textures/, allowing effortless drop-in replacement
with real photo-scanned PBR maps later.
"""

import os
import math
import numpy as np
from PIL import Image

OUT_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "textures")
os.makedirs(OUT_DIR, exist_ok=True)


def save_rgb(arr: np.ndarray, name: str) -> None:
    arr_u8 = np.clip(arr * 255.0 + 0.5, 0, 255).astype(np.uint8)
    Image.fromarray(arr_u8, mode="RGB").save(os.path.join(OUT_DIR, name), optimize=False)
    print(f"  saved {name} ({arr_u8.shape[1]}x{arr_u8.shape[0]})")


def save_gray(arr: np.ndarray, name: str) -> None:
    arr_u8 = np.clip(arr * 255.0 + 0.5, 0, 255).astype(np.uint8)
    Image.fromarray(arr_u8, mode="L").save(os.path.join(OUT_DIR, name), optimize=False)
    print(f"  saved {name} ({arr_u8.shape[1]}x{arr_u8.shape[0]})")


def tileable_value_noise(h: int, w: int, grid_y: int, grid_x: int, seed: int) -> np.ndarray:
    """Fast bicubic/cosine interpolated periodic 2D value noise (exact tileability)."""
    rng = np.random.default_rng(seed)
    grid = rng.random((grid_y, grid_x), dtype=np.float32)

    ys = np.linspace(0, grid_y, h, endpoint=False, dtype=np.float32)
    xs = np.linspace(0, grid_x, w, endpoint=False, dtype=np.float32)
    yi = np.floor(ys).astype(np.int32)
    xi = np.floor(xs).astype(np.int32)
    yf = ys - yi
    xf = xs - xi

    # Quintic smoothstep
    u = xf * xf * xf * (xf * (xf * 6.0 - 15.0) + 10.0)
    v = yf * yf * yf * (yf * (yf * 6.0 - 15.0) + 10.0)

    y0 = yi % grid_y
    y1 = (yi + 1) % grid_y
    x0 = xi % grid_x
    x1 = (xi + 1) % grid_x

    c00 = grid[np.ix_(y0, x0)]
    c10 = grid[np.ix_(y0, x1)]
    c01 = grid[np.ix_(y1, x0)]
    c11 = grid[np.ix_(y1, x1)]

    top = c00 * (1.0 - u[None, :]) + c10 * u[None, :]
    bot = c01 * (1.0 - u[None, :]) + c11 * u[None, :]
    return top * (1.0 - v[:, None]) + bot * v[:, None]


def tileable_fbm(h: int, w: int, base_y: int, base_x: int, octaves: int, persistence: float, seed: int) -> np.ndarray:
    out = np.zeros((h, w), dtype=np.float32)
    amp = 1.0
    norm = 0.0
    gy, gx = base_y, base_x
    for i in range(octaves):
        if gy > h or gx > w:
            break
        out += amp * tileable_value_noise(h, w, gy, gx, seed + i * 97)
        norm += amp
        amp *= persistence
        gy *= 2
        gx *= 2
    return out / max(norm, 1e-6)


def height_to_normal(height: np.ndarray, strength: float = 2.0) -> np.ndarray:
    """Convert periodic heightmap [0..1] to OpenGL (+Y up) RGB normal map [0..1]."""
    # Sobel / central periodic difference
    dx = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * 0.5
    dy = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * 0.5
    # In OpenGL/Godot texture UV: +U is right (+X), +V goes down in image array so +Y up means +dy
    nx = -dx * strength
    ny = dy * strength
    nz = np.ones_like(height, dtype=np.float32)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    nx *= inv_len
    ny *= inv_len
    nz *= inv_len
    normal = np.stack([nx * 0.5 + 0.5, ny * 0.5 + 0.5, nz * 0.5 + 0.5], axis=-1)
    return np.clip(normal, 0.0, 1.0)


def generate_wallpaper() -> None:
    """
    2048x2048 seamless iconic Backrooms Level 0 mono-yellow wallpaper.
    Represents 1.2m x 1.2m real-world tile (two 0.6m wallpaper strips side-by-side).
    Features classic vertical dotted/dashed bands + stylized chevron/arrow damask motif,
    paper fiber grain, faint plaster undulation, and crisp vertical wallpaper seams.
    """
    print("Generating 2K Mono-Yellow Wallpaper PBR set...")
    S = 2048
    y = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[:, None]
    x = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[None, :]

    # Iconic repeating vertical column rhythm: 8 motif columns across 1.2m (15cm repeat)
    cols = 8.0
    rows = 8.0
    u_col = (x * cols) % 1.0  # [0, 1) within one 15cm band
    v_row = (y * rows) % 1.0  # [0, 1) within one 15cm vertical repeat

    # Alternating half-drop offset for classic commercial damask wallpaper
    col_idx = np.floor(x * cols).astype(np.int32)
    v_shifted = (y * rows + 0.5 * (col_idx % 2)) % 1.0

    # 1) Fine double hairline vertical pinstripes framing each column
    stripe_a = np.exp(-((u_col - 0.08) / 0.011) ** 2) + np.exp(-((u_col - 0.14) / 0.008) ** 2)
    stripe_b = np.exp(-((u_col - 0.92) / 0.011) ** 2) + np.exp(-((u_col - 0.86) / 0.008) ** 2)
    # Dashed micro-dots running down the framing line
    dash_mask = 0.55 + 0.45 * np.cos(y * rows * 12.0 * 2.0 * math.pi)
    pinstripes = np.clip((stripe_a + stripe_b) * (0.65 + 0.35 * dash_mask), 0.0, 1.0)

    # 2) Central iconic stylized Backrooms Level 0 upward arrow / chevron-diamond motif
    cu = np.abs(u_col - 0.5)  # 0 at center of band, 0.5 at edge
    cv = v_shifted

    # Upper chevron / arrow head pointing up (classic Level 0 wall motif)
    arrow_line1 = np.exp(-((cv - (0.20 + cu * 0.95)) / 0.022) ** 2) * (cu < 0.24)
    arrow_line2 = np.exp(-((cv - (0.31 + cu * 0.95)) / 0.018) ** 2) * (cu < 0.20)
    # Vertical stem inside arrow
    stem = np.exp(-(cu / 0.022) ** 2) * ((cv > 0.28) & (cv < 0.78))
    # Lower diamond / inverted chevron ornament
    diamond_dist = np.abs(cu * 1.45) + np.abs((cv - 0.72) * 1.15)
    diamond_ring = np.exp(-((diamond_dist - 0.17) / 0.020) ** 2)
    diamond_dot = np.exp(-(diamond_dist / 0.055) ** 2)

    # Subtle dotted vertical flanking filigree
    flank_dots_u = np.exp(-((cu - 0.27) / 0.014) ** 2)
    flank_dots_v = np.clip(np.cos(cv * 6.0 * 2.0 * math.pi) * 1.4 - 0.3, 0.0, 1.0)
    flank_dots = flank_dots_u * flank_dots_v

    pattern = np.clip(
        pinstripes * 0.72
        + arrow_line1 * 0.92
        + arrow_line2 * 0.65
        + stem * 0.78
        + diamond_ring * 0.85
        + diamond_dot * 0.75
        + flank_dots * 0.55,
        0.0,
        1.0,
    )

    # Paper fiber & subtle drywall plaster micro-texture
    rng = np.random.default_rng(101)
    fine_grain = rng.normal(0.0, 0.025, (S, S)).astype(np.float32)
    # Vertical woven paper linen streaks
    paper_v = tileable_fbm(S, S, 16, 128, 3, 0.55, 111) - 0.5
    paper_h = tileable_fbm(S, S, 128, 16, 3, 0.55, 112) - 0.5
    plaster_undul = tileable_fbm(S, S, 8, 8, 4, 0.5, 113) - 0.5
    age_mottle = tileable_fbm(S, S, 6, 6, 4, 0.55, 114) - 0.5

    # Two vertical wallpaper strip seams (at x=0.0 and x=0.5 -> every 0.6m)
    seam_dist = np.minimum(np.abs(((x + 0.25) % 0.5) - 0.25), 0.5)
    seam_groove = np.exp(-(seam_dist / 0.0011) ** 2)
    seam_lip = np.exp(-((seam_dist - 0.0018) / 0.0015) ** 2)

    # Physically calibrated muted ochre-yellow sRGB palette (never oversaturated neon!)
    base_rgb = np.array([0.755, 0.680, 0.420], dtype=np.float32)      # Warm aged mono-yellow
    motif_rgb = np.array([0.635, 0.545, 0.310], dtype=np.float32)     # Slightly deeper ochre print
    stain_rgb = np.array([0.650, 0.565, 0.340], dtype=np.float32)     # Aged warmth variation

    albedo = (
        base_rgb[None, None, :] * (1.0 - pattern[:, :, None])
        + motif_rgb[None, None, :] * pattern[:, :, None]
    )
    # Apply subtle mottling, paper fiber and seam darkening
    mottle_mix = np.clip(age_mottle * 0.45 + 0.18, 0.0, 0.45)
    albedo = albedo * (1.0 - mottle_mix[:, :, None]) + stain_rgb[None, None, :] * mottle_mix[:, :, None]
    albedo += (paper_v * 0.028 + paper_h * 0.020 + fine_grain * 0.35)[:, :, None]
    albedo *= (1.0 - seam_groove * 0.22)[:, :, None]
    albedo = np.clip(albedo, 0.05, 0.92)

    # Height for normal map: embossed print ink + paper fibers + subtle plaster waves + seam
    height = (
        0.5
        + pattern * 0.085
        + paper_v * 0.07
        + paper_h * 0.055
        + plaster_undul * 0.14
        + fine_grain * 0.30
        - seam_groove * 0.28
        + seam_lip * 0.05
    )
    normal = height_to_normal(height, strength=3.4)

    # Roughness: printed ink slightly more satin (0.70) than matte paper base (0.86)
    roughness = (
        0.86
        - pattern * 0.14
        + age_mottle * 0.07
        + fine_grain * 0.40
        + seam_groove * 0.10
    )
    roughness = np.clip(roughness, 0.62, 0.96)

    # AO: subtle darkening in paper seams & embossed edges
    ao = np.clip(1.0 - seam_groove * 0.42 - np.abs(paper_v) * 0.08 - (1.0 - pattern) * 0.02, 0.45, 1.0)

    save_rgb(albedo, "wallpaper_albedo.png")
    save_rgb(normal, "wallpaper_normal.png")
    save_gray(roughness, "wallpaper_roughness.png")
    save_gray(ao, "wallpaper_ao.png")


def generate_carpet() -> None:
    """
    2048x2048 seamless damp commercial office tufted carpet (1.2m x 1.2m tile).
    Uses stochastic multi-scale yarn tufts + gentle irregular weave (NO sharp periodic cosine grating!)
    so moving at grazing angles never triggers pixel-grid moire interference.
    """
    print("Generating 2K Moire-Free Commercial Tufted Carpet PBR set...")
    S = 2048
    y = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[:, None]
    x = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[None, :]

    # Very subtle organic weave broken by multi-frequency warp so there is NO strict periodic grating
    wobble_x = (tileable_fbm(S, S, 16, 16, 4, 0.55, 201) - 0.5) * 0.018
    wobble_y = (tileable_fbm(S, S, 16, 16, 4, 0.55, 202) - 0.5) * 0.018

    # Soft low-amplitude woven rib (96/m instead of razor-sharp 256 cosine grating)
    soft_rib = 0.5 + 0.5 * np.cos((x + wobble_x) * 112.0 * 2.0 * math.pi)
    soft_cross = 0.5 + 0.5 * np.cos((y + wobble_y) * 96.0 * 2.0 * math.pi)
    gentle_weave = 0.55 * soft_rib + 0.45 * (soft_rib * 0.5 + soft_cross * 0.5)

    # Stochastic multi-scale commercial wool tufts & speckled yarn clusters (authentic non-moire texture!)
    tuft_fine = tileable_fbm(S, S, 128, 128, 3, 0.62, 207)
    tuft_med = tileable_fbm(S, S, 48, 48, 3, 0.60, 204)
    traffic_mottle = tileable_fbm(S, S, 6, 6, 4, 0.55, 205)
    subtle_track = tileable_fbm(S, S, 12, 12, 3, 0.55, 206)

    rng = np.random.default_rng(203)
    fiber_micro = rng.normal(0.0, 0.045, (S, S)).astype(np.float32)

    # Blend 70% organic tufted pile + 30% gentle weave so close-up feels richly woven with zero moire at range
    tuft = np.clip(tuft_fine * 0.52 + tuft_med * 0.24 + gentle_weave * 0.24, 0.0, 1.0)

    # Dusty brownish-ochre commercial carpet palette
    dark_groove = np.array([0.36, 0.305, 0.175], dtype=np.float32)
    mid_yarn = np.array([0.54, 0.47, 0.29], dtype=np.float32)
    light_tip = np.array([0.63, 0.55, 0.345], dtype=np.float32)

    albedo = (
        dark_groove[None, None, :] * (1.0 - tuft[:, :, None])
        + mid_yarn[None, None, :] * tuft[:, :, None]
    )
    tip_mask = np.clip((tuft - 0.56) * 1.9 * tuft_med, 0.0, 1.0)
    albedo = albedo * (1.0 - tip_mask[:, :, None]) + light_tip[None, None, :] * tip_mask[:, :, None]

    # Subtle wear & organic fiber variation
    albedo *= (0.87 + 0.22 * traffic_mottle + 0.07 * (subtle_track - 0.5))[:, :, None]
    albedo += fiber_micro[:, :, None] * 0.22
    albedo = np.clip(albedo, 0.04, 0.85)

    # Clean, well-behaved height -> rich close-up tufted normal without harsh aliasing spikes
    height = (
        tuft_fine * 0.42
        + tuft_med * 0.26
        + gentle_weave * 0.16
        + traffic_mottle * 0.10
        + fiber_micro * 0.18
    )
    normal = height_to_normal(height, strength=3.0)

    # Dry carpet is matte (0.89..0.97); wet patches modulated smoothly in world-space shader
    roughness = np.clip(0.95 - tuft * 0.045 + (traffic_mottle - 0.5) * 0.05 + fiber_micro * 0.10, 0.86, 0.98)

    # Soft micro-crevice AO between carpet tufts
    ao = np.clip(0.64 + 0.36 * tuft + (tuft_med - 0.5) * 0.08, 0.48, 1.0)

    save_rgb(albedo, "carpet_albedo.png")
    save_rgb(normal, "carpet_normal.png")
    save_gray(roughness, "carpet_roughness.png")
    save_gray(ao, "carpet_ao.png")


def generate_ceiling_tile() -> None:
    """
    1024x2048 acoustic drop-ceiling mineral board (0.60m x 1.20m exact 1:2 aspect).
    Classic Armstrong fissured & pinholed commercial mineral fiber ceiling tile.
    """
    print("Generating 1K x 2K Acoustic Ceiling Tile PBR set...")
    W, H = 1024, 2048
    rng = np.random.default_rng(301)

    # Fine mineral plaster grain
    sand = tileable_fbm(H, W, 64, 32, 4, 0.65, 302)
    micro_grit = rng.normal(0.0, 0.04, (H, W)).astype(np.float32)

    # Organic worm-like acoustic fissures (thresholded ridge noise)
    fissure_base = tileable_fbm(H, W, 24, 12, 4, 0.55, 303)
    fissure_detail = tileable_fbm(H, W, 48, 24, 3, 0.6, 304)
    ridge = 1.0 - np.abs(fissure_base * 2.0 - 1.0)
    fissures = np.clip((ridge - 0.875) / 0.125, 0.0, 1.0) * np.clip((fissure_detail - 0.42) * 2.5, 0.0, 1.0)

    # Pinholes (classic perforated acoustic ceiling tiles)
    pinholes = np.zeros((H, W), dtype=np.float32)
    num_pins = 1800
    py = rng.integers(8, H - 8, size=num_pins)
    px = rng.integers(8, W - 8, size=num_pins)
    pr = rng.uniform(1.2, 3.2, size=num_pins)
    for cy, cx, r in zip(py, px, pr):
        ir = int(math.ceil(r)) + 1
        yy, xx = np.ogrid[-ir : ir + 1, -ir : ir + 1]
        d = np.sqrt(yy * yy + xx * xx)
        mask = np.clip(1.0 - d / r, 0.0, 1.0) ** 1.6
        pinholes[cy - ir : cy + ir + 1, cx - ir : cx + ir + 1] = np.maximum(
            pinholes[cy - ir : cy + ir + 1, cx - ir : cx + ir + 1], mask
        )

    # Subtle edge shadow bevel where tile rests inside T-bar metal flange
    y_edge = np.minimum(np.linspace(0, 1, H, dtype=np.float32), np.linspace(1, 0, H, dtype=np.float32))[:, None]
    x_edge = np.minimum(np.linspace(0, 1, W, dtype=np.float32), np.linspace(1, 0, W, dtype=np.float32))[None, :]
    edge_dist = np.minimum(x_edge, y_edge * 2.0)  # normalized to physical border width
    edge_darken = np.clip(edge_dist / 0.025, 0.0, 1.0)

    # Warm dusty off-white mineral board color
    base_col = np.array([0.84, 0.805, 0.710], dtype=np.float32)
    pit_col = np.array([0.42, 0.39, 0.32], dtype=np.float32)

    pits = np.clip(fissures * 0.9 + pinholes * 0.95, 0.0, 1.0)
    age = tileable_fbm(H, W, 6, 3, 3, 0.5, 305)

    albedo = base_col[None, None, :] * (1.0 - pits[:, :, None]) + pit_col[None, None, :] * pits[:, :, None]
    albedo *= (0.93 + 0.09 * age + (sand - 0.5) * 0.08 + micro_grit * 0.25)[:, :, None]
    albedo *= (0.84 + 0.16 * edge_darken)[:, :, None]
    albedo = np.clip(albedo, 0.08, 0.92)

    height = 0.65 + (sand - 0.5) * 0.14 + micro_grit * 0.25 - fissures * 0.38 - pinholes * 0.45 - (1.0 - edge_darken) * 0.10
    normal = height_to_normal(height, strength=4.2)

    roughness = np.clip(0.90 + pits * 0.08 + (sand - 0.5) * 0.06, 0.82, 0.98)
    ao = np.clip(1.0 - pits * 0.62 - (1.0 - edge_darken) * 0.25, 0.25, 1.0)

    save_rgb(albedo, "ceiling_tile_albedo.png")
    save_rgb(normal, "ceiling_tile_normal.png")
    save_gray(roughness, "ceiling_tile_roughness.png")
    save_gray(ao, "ceiling_tile_ao.png")


def generate_troffer_and_tbar() -> None:
    """
    Prismatic K-12 acrylic diffuser normal/roughness + realistic two-tube T8 AreaLight3D texture,
    plus brushed anodized aluminum T-bar ceiling grid maps.
    """
    print("Generating Troffer Prismatic Diffuser, AreaLight Texture, and Aluminum T-Bar...")
    # 1) K-12 Diamond prismatic acrylic lens (1024x1024 seamless)
    S = 1024
    y = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[:, None]
    x = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[None, :]

    # Rotated 45-degree pyramid prism grid (~64 prisms across width)
    freq = 64.0
    u = ((x + y) * freq) % 1.0
    v = ((x - y) * freq) % 1.0
    pyramid = 1.0 - 2.0 * np.maximum(np.abs(u - 0.5), np.abs(v - 0.5))
    # Tiny secondary frosted acrylic grain
    rng = np.random.default_rng(401)
    frost = rng.normal(0.0, 0.025, (S, S)).astype(np.float32)

    prism_normal = height_to_normal(pyramid * 0.65 + frost, strength=3.2)
    prism_rough = np.clip(0.20 + (1.0 - pyramid) * 0.14 + frost * 0.4, 0.14, 0.42)
    save_rgb(prism_normal, "troffer_prism_normal.png")
    save_gray(prism_rough, "troffer_prism_roughness.png")

    # 2) Two-tube T8 fluorescent luminance texture for AreaLight3D.area_texture & diffuser shader (512x1024)
    W, H = 512, 1024
    yy = np.linspace(0.0, 1.0, H, endpoint=False, dtype=np.float32)[:, None]
    xx = np.linspace(0.0, 1.0, W, endpoint=False, dtype=np.float32)[None, :]

    # Two parallel fluorescent tubes running lengthwise along Y (at X=0.30 and X=0.70)
    tube_l = np.exp(-((xx - 0.30) / 0.145) ** 2)
    tube_r = np.exp(-((xx - 0.70) / 0.145) ** 2)
    tube_glow = np.clip(0.32 + 0.78 * np.maximum(tube_l, tube_r) + 0.25 * (tube_l + tube_r), 0.0, 1.0)

    # Tube ends naturally dim slightly near electrode sockets + subtle frame bezel falloff
    end_fade_y = np.clip(np.minimum(yy, 1.0 - yy) / 0.075, 0.0, 1.0) ** 0.55
    end_fade_x = np.clip(np.minimum(xx, 1.0 - xx) / 0.065, 0.0, 1.0) ** 0.55
    # Slight realistic aged tube unevenness / dust near one corner
    dust_var = 0.90 + 0.10 * tileable_fbm(H, W, 6, 4, 3, 0.5, 405)

    lum = np.clip(tube_glow * end_fade_y * end_fade_x * dust_var, 0.0, 1.0)
    # Warm-fluorescent 4200K tint with faint classic green-yellow commercial peak
    core_col = np.array([1.00, 0.985, 0.89], dtype=np.float32)
    edge_col = np.array([0.92, 0.89, 0.70], dtype=np.float32)
    area_rgb = (edge_col[None, None, :] * (1.0 - lum[:, :, None]) + core_col[None, None, :] * lum[:, :, None]) * lum[:, :, None]
    save_rgb(np.clip(area_rgb, 0.0, 1.0), "troffer_area_tex.png")

    # 3) Brushed Commercial Painted/Anodized Aluminum T-Bar (512x512)
    T = 512
    brush = tileable_fbm(T, T, 8, 128, 3, 0.55, 408) - 0.5
    oxidize = tileable_fbm(T, T, 8, 8, 3, 0.5, 409) - 0.5
    tbar_albedo = np.zeros((T, T, 3), dtype=np.float32)
    tbar_albedo[:, :, 0] = 0.79 + brush * 0.03 + oxidize * 0.04
    tbar_albedo[:, :, 1] = 0.77 + brush * 0.03 + oxidize * 0.04
    tbar_albedo[:, :, 2] = 0.70 + brush * 0.03 + oxidize * 0.03
    tbar_normal = height_to_normal(0.5 + brush * 0.12 + oxidize * 0.05, strength=2.2)
    tbar_rough = np.clip(0.36 + brush * 0.08 + oxidize * 0.10, 0.24, 0.54)
    save_rgb(np.clip(tbar_albedo, 0.0, 1.0), "tbar_albedo.png")
    save_rgb(tbar_normal, "tbar_normal.png")
    save_gray(tbar_rough, "tbar_roughness.png")


def generate_baseboard_and_outlet() -> None:
    """
    Commercial dark brown/olive vinyl cove baseboard (1024x512) with subtle scuffs,
    plus clean painted-metal/ivory commercial duplex outlet texture (512x512).
    """
    print("Generating Baseboard and Commercial Wall Outlet PBR sets...")
    H, W = 512, 1024
    y = np.linspace(0.0, 1.0, H, endpoint=False, dtype=np.float32)[:, None]
    grain = tileable_fbm(H, W, 64, 8, 3, 0.55, 501) - 0.5
    scuff_n = tileable_fbm(H, W, 16, 16, 4, 0.6, 502)
    # Scuffs concentrated near bottom half of baseboard
    bottom_weight = np.clip((y - 0.45) / 0.55, 0.0, 1.0)
    scuffs = np.clip((scuff_n - 0.62) * 3.0, 0.0, 1.0) * bottom_weight

    # Aged warm walnut-olive commercial vinyl cove base (catches subtle specular rim)
    base = np.array([0.34, 0.28, 0.19], dtype=np.float32)
    scuff_col = np.array([0.42, 0.37, 0.28], dtype=np.float32)
    albedo = base[None, None, :] * (1.0 - scuffs[:, :, None] * 0.45) + scuff_col[None, None, :] * (scuffs[:, :, None] * 0.45)
    albedo += grain[:, :, None] * 0.025
    # Top lip slight highlight, bottom carpet contact shadow
    albedo *= (0.82 + 0.18 * (1.0 - bottom_weight * 0.65))[:, :, None]
    albedo = np.clip(albedo, 0.05, 0.85)

    height = 0.5 + grain * 0.08 - scuffs * 0.06
    normal = height_to_normal(height, strength=2.4)
    roughness = np.clip(0.44 + grain * 0.06 + scuffs * 0.26, 0.34, 0.78)

    save_rgb(albedo, "baseboard_albedo.png")
    save_rgb(normal, "baseboard_normal.png")
    save_gray(roughness, "baseboard_roughness.png")

    # Ivory commercial duplex wall outlet faceplate (512x512)
    S = 512
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32) / S
    plate_col = np.array([0.82, 0.78, 0.64], dtype=np.float32)  # aged almond/ivory plastic
    slot_col = np.array([0.06, 0.055, 0.045], dtype=np.float32)
    outlet_rgb = np.broadcast_to(plate_col, (S, S, 3)).copy()
    outlet_h = np.ones((S, S), dtype=np.float32) * 0.75

    # Outer beveled border
    border = np.minimum(np.minimum(xx, 1.0 - xx), np.minimum(yy, 1.0 - yy))
    bevel = np.clip(border / 0.05, 0.0, 1.0)
    outlet_h *= (0.65 + 0.35 * bevel)
    outlet_rgb *= (0.86 + 0.14 * bevel)[:, :, None]

    # Two recessed duplex receptacles (upper & lower)
    for cy in (0.31, 0.69):
        # Receptacle oval recess
        dx = (xx - 0.5) / 0.22
        dy = (yy - cy) / 0.13
        rec = (dx * dx + dy * dy) < 1.0
        rec_edge = np.clip(1.0 - np.abs(np.sqrt(dx * dx + dy * dy) - 1.0) / 0.08, 0.0, 1.0)
        outlet_h[rec] = 0.58
        outlet_rgb[rec] *= 0.94
        outlet_rgb *= (1.0 - rec_edge * 0.22)[:, :, None]

        # Left vertical neutral slot, right vertical hot slot, lower U-ground pinhole
        slot_l = (np.abs(xx - 0.415) < 0.016) & (np.abs(yy - (cy - 0.02)) < 0.048)
        slot_r = (np.abs(xx - 0.585) < 0.016) & (np.abs(yy - (cy - 0.018)) < 0.040)
        gnd = ((xx - 0.5) ** 2 + (yy - (cy + 0.058)) ** 2) < (0.024 ** 2)
        slots = slot_l | slot_r | gnd
        outlet_rgb[slots] = slot_col
        outlet_h[slots] = 0.08

    # Center mounting screw
    screw_r = np.sqrt((xx - 0.5) ** 2 + (yy - 0.5) ** 2)
    screw = screw_r < 0.028
    screw_slot = screw & (np.abs(xx - 0.5) < 0.005)
    outlet_h[screw] = 0.85
    outlet_rgb[screw] *= 0.90
    outlet_rgb[screw_slot] = slot_col
    outlet_h[screw_slot] = 0.45

    outlet_normal = height_to_normal(outlet_h, strength=4.5)
    save_rgb(np.clip(outlet_rgb, 0.0, 1.0), "outlet_albedo.png")
    save_rgb(outlet_normal, "outlet_normal.png")


def generate_organic_mask() -> None:
    """
    1024x1024 seamless multi-channel organic noise mask (R=broad damp blobs, G=medium stains, B=fine feather)
    for silky-smooth hardware-filtered world-space carpet dampness & wall weathering without any grid creases.
    """
    print("Generating 1K Seamless Multi-Channel Organic Mask...")
    S = 1024
    ch_r = tileable_fbm(S, S, 3, 3, 4, 0.52, 601)
    ch_g = tileable_fbm(S, S, 6, 6, 4, 0.55, 602)
    ch_b = tileable_fbm(S, S, 12, 12, 3, 0.55, 603)
    # Normalize each channel smoothly across [0.05..0.95] for full 8-bit dynamic range
    def norm01(a: np.ndarray) -> np.ndarray:
        lo, hi = float(np.percentile(a, 1.0)), float(np.percentile(a, 99.0))
        return np.clip((a - lo) / max(hi - lo, 1e-5), 0.0, 1.0)
    mask = np.stack([norm01(ch_r), norm01(ch_g), norm01(ch_b)], axis=-1)
    save_rgb(mask, "organic_mask.png")


if __name__ == "__main__":
    print(f"Output directory: {OUT_DIR}")
    generate_wallpaper()
    generate_carpet()
    generate_ceiling_tile()
    generate_troffer_and_tbar()
    generate_baseboard_and_outlet()
    generate_organic_mask()
    print("All 2K PBR textures generated successfully!")
