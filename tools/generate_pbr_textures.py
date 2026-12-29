"""
Offline 2K Seamless PBR Texture Generator for Backrooms Level 0 (Godot 4.8 Forward+).
Generates physically calibrated Albedo, Normal (OpenGL +Y up), Roughness, and AO maps
under res://assets/textures/, faithfully reproducing Backrooms Wiki Level 0 ("Threshold")
and OGLevel0.jpg's 4-wallpaper family, brownish-beige Berber carpet, bumper rail,
pale perimeter baseboard, HVAC ceiling louvers, commercial handrail, and aged T8 troffers.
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
    """Fast quintic-interpolated periodic 2D value noise (exact tileability)."""
    rng = np.random.default_rng(seed)
    grid = rng.random((grid_y, grid_x), dtype=np.float32)

    ys = np.linspace(0, grid_y, h, endpoint=False, dtype=np.float32)
    xs = np.linspace(0, grid_x, w, endpoint=False, dtype=np.float32)
    yi = np.floor(ys).astype(np.int32)
    xi = np.floor(xs).astype(np.int32)
    yf = ys - yi
    xf = xs - xi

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
    dx = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * 0.5
    dy = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * 0.5
    nx = -dx * strength
    ny = dy * strength
    nz = np.ones_like(height, dtype=np.float32)
    inv_len = 1.0 / np.sqrt(nx * nx + ny * ny + nz * nz + 1e-8)
    nx *= inv_len
    ny *= inv_len
    nz *= inv_len
    normal = np.stack([nx * 0.5 + 0.5, ny * 0.5 + 0.5, nz * 0.5 + 0.5], axis=-1)
    return np.clip(normal, 0.0, 1.0)


def _wallpaper_substrate(S: int, seed_offset: int, seam_period: float = 0.5):
    """Shared commercial vinyl-coated wallpaper paper grain, plaster wave, mottling, and strip seams."""
    x = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[None, :]
    rng = np.random.default_rng(100 + seed_offset)
    fine_grain = rng.normal(0.0, 0.022, (S, S)).astype(np.float32)
    paper_v = tileable_fbm(S, S, 16, 128, 3, 0.55, 111 + seed_offset) - 0.5
    paper_h = tileable_fbm(S, S, 128, 16, 3, 0.55, 112 + seed_offset) - 0.5
    plaster_undul = tileable_fbm(S, S, 8, 8, 4, 0.5, 113 + seed_offset) - 0.5
    age_mottle = tileable_fbm(S, S, 6, 6, 4, 0.55, 114 + seed_offset) - 0.5

    half_p = seam_period * 0.5
    seam_dist = np.minimum(np.abs(((x + half_p) % seam_period) - half_p), seam_period)
    seam_groove = np.exp(-(seam_dist / 0.0010) ** 2)
    seam_lip = np.exp(-((seam_dist - 0.0018) / 0.0015) ** 2)
    return fine_grain, paper_v, paper_h, plaster_undul, age_mottle, seam_groove, seam_lip


def generate_wallpaper_arrow() -> None:
    """
    2048x2048 OGLevel0.jpg Foreground-Right Wallpaper: Iconic Backrooms Level 0 arrow/chevron damask.
    1.2m x 1.2m tile (two 0.6m commercial wallpaper strips).
    """
    print("Generating 2K OG Wallpaper #1 (Iconic Arrow/Chevron Damask)...")
    S = 2048
    y = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[:, None]
    x = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[None, :]

    cols = 8.0
    rows = 8.0
    u_col = (x * cols) % 1.0
    col_idx = np.floor(x * cols).astype(np.int32)
    v_shifted = (y * rows + 0.5 * (col_idx % 2)) % 1.0

    # Framing vertical dotted/dashed double stripes
    stripe_a = np.exp(-((u_col - 0.08) / 0.011) ** 2) + np.exp(-((u_col - 0.145) / 0.008) ** 2)
    stripe_b = np.exp(-((u_col - 0.92) / 0.011) ** 2) + np.exp(-((u_col - 0.855) / 0.008) ** 2)
    dash_mask = 0.55 + 0.45 * np.cos(y * rows * 12.0 * 2.0 * math.pi)
    pinstripes = np.clip((stripe_a + stripe_b) * (0.65 + 0.35 * dash_mask), 0.0, 1.0)

    # Central upward arrow/chevron motif
    cu = np.abs(u_col - 0.5)
    cv = v_shifted
    arrow_line1 = np.exp(-((cv - (0.19 + cu * 0.95)) / 0.022) ** 2) * (cu < 0.24)
    arrow_line2 = np.exp(-((cv - (0.31 + cu * 0.95)) / 0.018) ** 2) * (cu < 0.20)
    stem = np.exp(-(cu / 0.021) ** 2) * ((cv > 0.28) & (cv < 0.78))
    diamond_dist = np.abs(cu * 1.45) + np.abs((cv - 0.72) * 1.15)
    diamond_ring = np.exp(-((diamond_dist - 0.17) / 0.020) ** 2)
    diamond_dot = np.exp(-(diamond_dist / 0.055) ** 2)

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

    fine_grain, paper_v, paper_h, plaster_undul, age_mottle, seam_groove, seam_lip = _wallpaper_substrate(S, 1)

    # Calibrated pale ochre-cream base so low-CRI fluorescent light yields authentic OGLevel0 yellow-green cast
    base_rgb = np.array([0.765, 0.715, 0.485], dtype=np.float32)
    motif_rgb = np.array([0.620, 0.560, 0.355], dtype=np.float32)
    stain_rgb = np.array([0.665, 0.605, 0.395], dtype=np.float32)

    albedo = base_rgb[None, None, :] * (1.0 - pattern[:, :, None]) + motif_rgb[None, None, :] * pattern[:, :, None]
    mottle_mix = np.clip(age_mottle * 0.42 + 0.16, 0.0, 0.42)
    albedo = albedo * (1.0 - mottle_mix[:, :, None]) + stain_rgb[None, None, :] * mottle_mix[:, :, None]
    albedo += (paper_v * 0.026 + paper_h * 0.018 + fine_grain * 0.34)[:, :, None]
    albedo *= (1.0 - seam_groove * 0.22)[:, :, None]
    albedo = np.clip(albedo, 0.05, 0.92)

    height = (
        0.5
        + pattern * 0.085
        + paper_v * 0.07
        + paper_h * 0.055
        + plaster_undul * 0.14
        + fine_grain * 0.28
        - seam_groove * 0.28
        + seam_lip * 0.05
    )
    normal = height_to_normal(height, strength=3.4)
    roughness = np.clip(0.86 - pattern * 0.13 + age_mottle * 0.07 + fine_grain * 0.38 + seam_groove * 0.10, 0.62, 0.96)
    ao = np.clip(1.0 - seam_groove * 0.42 - np.abs(paper_v) * 0.08 - (1.0 - pattern) * 0.02, 0.45, 1.0)

    save_rgb(albedo, "wallpaper_albedo.png")
    save_rgb(normal, "wallpaper_normal.png")
    save_gray(roughness, "wallpaper_roughness.png")
    save_gray(ao, "wallpaper_ao.png")


def generate_wallpaper_dots() -> None:
    """
    2048x2048 OGLevel0.jpg Foreground-Left Wallpaper: Pale yellow paper with staggered
    fine ochre-olive micro-dot / diamond fleck grid (authentic 1970s/80s commercial print).
    """
    print("Generating 2K OG Wallpaper #2 (Staggered Micro-Dot Print)...")
    S = 2048
    y = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[:, None]
    x = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[None, :]

    # Staggered diamond lattice of small soft-ink dots (~18 dots per 1.2m horizontally -> ~6.6cm pitch)
    gx, gy = 18.0, 18.0
    col_i = np.floor(x * gx).astype(np.int32)
    u = (x * gx) % 1.0 - 0.5
    v = ((y * gy + 0.5 * (col_i % 2)) % 1.0) - 0.5
    dist_main = np.sqrt(u * u + v * v)

    # Small cluster of 1 primary dot + 4 tiny faint satellite flecks (vintage commercial print look)
    dot_main = np.exp(-(dist_main / 0.072) ** 2)
    sat_r = 0.135
    sat = (
        np.exp(-(((u - sat_r) ** 2 + v * v) / (0.036 ** 2)))
        + np.exp(-(((u + sat_r) ** 2 + v * v) / (0.036 ** 2)))
        + np.exp(-((u * u + (v - sat_r) ** 2) / (0.036 ** 2)))
        + np.exp(-((u * u + (v + sat_r) ** 2) / (0.036 ** 2)))
    )
    # Very faint vertical woven background rib
    bg_rib = 0.5 + 0.5 * np.cos(x * 72.0 * 2.0 * math.pi)
    pattern = np.clip(dot_main * 0.92 + sat * 0.42 + bg_rib * 0.06, 0.0, 1.0)

    fine_grain, paper_v, paper_h, plaster_undul, age_mottle, seam_groove, seam_lip = _wallpaper_substrate(S, 25)

    base_rgb = np.array([0.755, 0.710, 0.465], dtype=np.float32)
    dot_rgb = np.array([0.555, 0.505, 0.295], dtype=np.float32)
    stain_rgb = np.array([0.655, 0.600, 0.380], dtype=np.float32)

    albedo = base_rgb[None, None, :] * (1.0 - pattern[:, :, None]) + dot_rgb[None, None, :] * pattern[:, :, None]
    mottle_mix = np.clip(age_mottle * 0.40 + 0.15, 0.0, 0.40)
    albedo = albedo * (1.0 - mottle_mix[:, :, None]) + stain_rgb[None, None, :] * mottle_mix[:, :, None]
    albedo += (paper_v * 0.025 + paper_h * 0.020 + fine_grain * 0.32)[:, :, None]
    albedo *= (1.0 - seam_groove * 0.20)[:, :, None]
    albedo = np.clip(albedo, 0.05, 0.92)

    height = (
        0.5
        + dot_main * 0.055
        + paper_v * 0.065
        + paper_h * 0.055
        + plaster_undul * 0.15
        + fine_grain * 0.26
        - seam_groove * 0.26
        + seam_lip * 0.05
    )
    normal = height_to_normal(height, strength=3.1)
    roughness = np.clip(0.87 - dot_main * 0.11 + age_mottle * 0.06 + fine_grain * 0.36 + seam_groove * 0.10, 0.64, 0.96)
    ao = np.clip(1.0 - seam_groove * 0.40 - np.abs(paper_v) * 0.07, 0.48, 1.0)

    save_rgb(albedo, "wallpaper_dots_albedo.png")
    save_rgb(normal, "wallpaper_dots_normal.png")
    save_gray(roughness, "wallpaper_dots_roughness.png")
    save_gray(ao, "wallpaper_dots_ao.png")


def generate_wallpaper_stripes() -> None:
    """
    2048x2048 OGLevel0.jpg Midground Partition Wallpaper: Dense soft vertical commercial pinstripes.
    Uses soft low-contrast harmonic bands (32/1.2m = 3.75cm pitch) so it reads authentically
    without harsh aliasing or moire at distance.
    """
    print("Generating 2K OG Wallpaper #3 (Vertical Commercial Pinstripes)...")
    S = 2048
    x = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[None, :]
    y = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[:, None]

    # 32 vertical stripe bands across 1.2m (~3.75cm repeat) with soft-edged double pinstripe cadence
    u = (x * 32.0) % 1.0
    broad_band = 0.5 + 0.5 * np.cos(u * 2.0 * math.pi)
    narrow_pin = np.exp(-((u - 0.50) / 0.085) ** 2)
    flank_pin = np.exp(-((u - 0.25) / 0.055) ** 2) + np.exp(-((u - 0.75) / 0.055) ** 2)
    # Very gentle vertical linen break so lines feel ink-printed rather than synthetic digital bars
    ink_var = 0.86 + 0.14 * tileable_fbm(S, S, 32, 8, 3, 0.55, 166)
    pattern = np.clip((broad_band * 0.42 + narrow_pin * 0.65 + flank_pin * 0.28) * ink_var, 0.0, 1.0)

    fine_grain, paper_v, paper_h, plaster_undul, age_mottle, seam_groove, seam_lip = _wallpaper_substrate(S, 50)

    base_rgb = np.array([0.765, 0.720, 0.495], dtype=np.float32)
    stripe_rgb = np.array([0.565, 0.515, 0.315], dtype=np.float32)
    stain_rgb = np.array([0.660, 0.605, 0.395], dtype=np.float32)

    albedo = base_rgb[None, None, :] * (1.0 - pattern[:, :, None]) + stripe_rgb[None, None, :] * pattern[:, :, None]
    mottle_mix = np.clip(age_mottle * 0.38 + 0.14, 0.0, 0.38)
    albedo = albedo * (1.0 - mottle_mix[:, :, None]) + stain_rgb[None, None, :] * mottle_mix[:, :, None]
    albedo += (paper_v * 0.028 + paper_h * 0.015 + fine_grain * 0.30)[:, :, None]
    albedo *= (1.0 - seam_groove * 0.20)[:, :, None]
    albedo = np.clip(albedo, 0.05, 0.92)

    height = (
        0.5
        + pattern * 0.06
        + paper_v * 0.08
        + paper_h * 0.04
        + plaster_undul * 0.14
        + fine_grain * 0.25
        - seam_groove * 0.26
        + seam_lip * 0.05
    )
    normal = height_to_normal(height, strength=3.0)
    roughness = np.clip(0.86 - pattern * 0.10 + age_mottle * 0.07 + fine_grain * 0.35 + seam_groove * 0.10, 0.64, 0.96)
    ao = np.clip(1.0 - seam_groove * 0.40 - np.abs(paper_v) * 0.08, 0.48, 1.0)

    save_rgb(albedo, "wallpaper_stripes_albedo.png")
    save_rgb(normal, "wallpaper_stripes_normal.png")
    save_gray(roughness, "wallpaper_stripes_roughness.png")
    save_gray(ao, "wallpaper_stripes_ao.png")


def generate_wallpaper_plain() -> None:
    """
    2048x2048 OGLevel0.jpg Far-Wall / Perimeter Plain Yellowed Commercial Vinyl/Drywall.
    Subtle fine vertical linen-embossed vinyl sheen + orange-peel plaster + faint 0.6m panel seams.
    """
    print("Generating 2K OG Wallpaper #4 (Plain Aged Commercial Vinyl/Drywall)...")
    S = 2048
    fine_grain, paper_v, paper_h, plaster_undul, age_mottle, seam_groove, seam_lip = _wallpaper_substrate(S, 75, seam_period=0.5)
    orange_peel = tileable_fbm(S, S, 96, 96, 3, 0.62, 188) - 0.5
    subtle_cloud = tileable_fbm(S, S, 4, 4, 4, 0.55, 189) - 0.5

    base_rgb = np.array([0.775, 0.735, 0.530], dtype=np.float32)
    stain_rgb = np.array([0.675, 0.625, 0.425], dtype=np.float32)

    mottle_mix = np.clip(age_mottle * 0.45 + subtle_cloud * 0.25 + 0.18, 0.0, 0.48)
    albedo = base_rgb[None, None, :] * (1.0 - mottle_mix[:, :, None]) + stain_rgb[None, None, :] * mottle_mix[:, :, None]
    albedo += (paper_v * 0.022 + paper_h * 0.016 + orange_peel * 0.024 + fine_grain * 0.26)[:, :, None]
    albedo *= (1.0 - seam_groove * 0.16)[:, :, None]
    albedo = np.clip(albedo, 0.05, 0.92)

    height = (
        0.5
        + orange_peel * 0.11
        + paper_v * 0.055
        + paper_h * 0.045
        + plaster_undul * 0.18
        + fine_grain * 0.22
        - seam_groove * 0.22
        + seam_lip * 0.04
    )
    normal = height_to_normal(height, strength=2.9)
    roughness = np.clip(0.84 + age_mottle * 0.08 + orange_peel * 0.06 + fine_grain * 0.34 + seam_groove * 0.08, 0.66, 0.96)
    ao = np.clip(1.0 - seam_groove * 0.34 - np.abs(orange_peel) * 0.10, 0.52, 1.0)

    save_rgb(albedo, "wallpaper_plain_albedo.png")
    save_rgb(normal, "wallpaper_plain_normal.png")
    save_gray(roughness, "wallpaper_plain_roughness.png")
    save_gray(ao, "wallpaper_plain_ao.png")


def generate_carpet() -> None:
    """
    2048x2048 seamless OG Level 0 commercial short-pile heathered carpet (1.2m x 1.2m tile).
    Calibrated to OGLevel0.jpg: matte, faded warm dusty-khaki / ochre-tan commercial broadloom
    with tight, soft, isotropic short-pile yarn fibers (3-9mm grain; zero corduroy stripes,
    zero coarse stucco mottling, zero moire aliasing) that retain subtle dry textile grain into midground.
    """
    print("Generating 2K OG Matte Dusty-Khaki Commercial Carpet PBR set...")
    S = 2048
    rng = np.random.default_rng(203)

    # Tight, soft isotropic commercial short-pile yarn fibers (no corduroy ribs, no coarse 4cm sponge blobs!)
    # - 320 (~3.7mm) & 192 (~6.2mm): fine tight commercial carpet yarn tufts & loop crowns
    # - 112 (~1.1cm): subtle low-contrast fibrous stipple that survives Mip 2-3 into midground
    # - 36 (~3.3cm) & 10 (~12cm): ultra-gentle soft pile-nap undulation
    tuft_micro = tileable_fbm(S, S, 320, 320, 2, 0.62, 211)
    tuft_fine = tileable_fbm(S, S, 192, 192, 2, 0.62, 207)
    tuft_stipple = tileable_fbm(S, S, 112, 112, 2, 0.58, 204)
    nap_soft = tileable_fbm(S, S, 36, 36, 2, 0.55, 214)
    broad_nap = tileable_fbm(S, S, 10, 10, 3, 0.52, 205)

    # Fine commercial multi-tone heathered yarn flecks (3-6mm scale, subtle textile contrast)
    fleck_dark_n = tileable_fbm(S, S, 256, 256, 2, 0.64, 208)
    fleck_light_n = tileable_fbm(S, S, 224, 224, 2, 0.62, 219)

    # Crisp per-pixel short fiber micro-fuzz (soft textile sheen break)
    fiber_micro = rng.normal(0.0, 0.028, (S, S)).astype(np.float32)

    tuft = np.clip(
        tuft_micro * 0.42
        + tuft_fine * 0.34
        + tuft_stipple * 0.18
        + nap_soft * 0.06,
        0.0,
        1.0,
    )

    # OGLevel0.jpg warm faded dusty-khaki / muted ochre-tan broadloom palette:
    # Balanced R/G so cyan-tinted OG fluorescent rows yield authentic warm dusty tan (never cool concrete grey!)
    # while staying noticeably more desaturated & brighter than dark amber-chocolate.
    deep_tuft = np.array([0.468, 0.408, 0.278], dtype=np.float32)
    mid_yarn = np.array([0.586, 0.518, 0.360], dtype=np.float32)
    light_tip = np.array([0.648, 0.578, 0.412], dtype=np.float32)
    dark_fleck = np.array([0.432, 0.376, 0.256], dtype=np.float32)
    dusty_fleck = np.array([0.626, 0.560, 0.402], dtype=np.float32)

    albedo = deep_tuft[None, None, :] * (1.0 - tuft[:, :, None]) + mid_yarn[None, None, :] * tuft[:, :, None]

    # Soft dry yarn tips across fine isotropic tufts
    tip_mask = np.clip((tuft - 0.55) * 1.95 * (0.55 + 0.45 * tuft_stipple), 0.0, 1.0)
    albedo = albedo * (1.0 - tip_mask[:, :, None]) + light_tip[None, None, :] * tip_mask[:, :, None]

    # Fine tight commercial heather speckles (low-contrast textile flecking, zero coarse granite look)
    dark_fleck_m = np.clip((fleck_dark_n - 0.65) * 2.8, 0.0, 0.34)
    light_fleck_m = np.clip((fleck_light_n - 0.66) * 2.5, 0.0, 0.28)
    albedo = albedo * (1.0 - dark_fleck_m[:, :, None]) + dark_fleck[None, None, :] * dark_fleck_m[:, :, None]
    albedo = albedo * (1.0 - light_fleck_m[:, :, None]) + dusty_fleck[None, None, :] * light_fleck_m[:, :, None]

    # Very subtle soft nap variation (keeps 1.2m tile seamlessly smooth & textile)
    albedo *= (0.96 + 0.065 * broad_nap + 0.03 * (nap_soft - 0.5))[:, :, None]
    albedo += fiber_micro[:, :, None] * 0.14
    albedo = np.clip(albedo, 0.06, 0.88)

    height = (
        tuft_micro * 0.38
        + tuft_fine * 0.34
        + tuft_stipple * 0.17
        + nap_soft * 0.05
        - dark_fleck_m * 0.04
        + fiber_micro * 0.12
    )
    normal = height_to_normal(height, strength=2.6)
    # Authentic dry matte commercial broadloom roughness (zero oily/plastic sheen!)
    roughness = np.clip(
        0.968 - tuft * 0.028 + (broad_nap - 0.5) * 0.02 + fiber_micro * 0.07,
        0.92,
        0.99,
    )
    ao = np.clip(0.74 + 0.26 * tuft - dark_fleck_m * 0.05, 0.58, 1.0)

    save_rgb(albedo, "carpet_albedo.png")
    save_rgb(normal, "carpet_normal.png")
    save_gray(roughness, "carpet_roughness.png")
    save_gray(ao, "carpet_ao.png")


def generate_ceiling_tile() -> None:
    """
    1024x2048 acoustic drop-ceiling mineral board (0.60m x 1.20m exact 1:2 aspect).
    Classic Armstrong Cortega / Random Fissured commercial mineral-fiber ceiling tile
    matching OGLevel0.jpg: tactile multi-scale porous fissures & stippled pinholes that
    stay readable at grazing viewing angles, with flush borders (zero dark CG frame lines).
    """
    print("Generating 1K x 2K OG Acoustic Ceiling Tile PBR set...")
    W, H = 1024, 2048
    rng = np.random.default_rng(301)

    # Multi-scale pressed mineral-wool board grain (reads as dry matte stipple even at Mip 2-3)
    pebble_coarse = tileable_fbm(H, W, 36, 18, 4, 0.62, 302)
    pebble_fine = tileable_fbm(H, W, 128, 64, 3, 0.65, 306)
    micro_grit = rng.normal(0.0, 0.055, (H, W)).astype(np.float32)

    # Organic meandering commercial mineral fissures (medium 4-16mm worm-tracks + finer pockets)
    # Broad porous worm-fissure clusters (survive grazing mipmaps like OGLevel0.jpg's grainy ceiling!)
    fissure_med_a = tileable_fbm(H, W, 28, 14, 4, 0.58, 303)
    fissure_med_b = tileable_fbm(H, W, 44, 22, 3, 0.60, 304)
    ridge_med = 1.0 - np.abs(fissure_med_a * 2.0 - 1.0)
    fissures_med = np.clip((ridge_med - 0.855) / 0.145, 0.0, 1.0) ** 1.35 * np.clip((fissure_med_b - 0.44) * 2.5, 0.0, 1.0)

    # Finer crisp porous fissures
    fissure_fine_a = tileable_fbm(H, W, 64, 32, 3, 0.58, 309)
    fissure_fine_b = tileable_fbm(H, W, 96, 48, 3, 0.60, 310)
    ridge_fine = 1.0 - np.abs(fissure_fine_a * 2.0 - 1.0)
    fissures_fine = np.clip((ridge_fine - 0.875) / 0.125, 0.0, 1.0) ** 1.25 * np.clip((fissure_fine_b - 0.46) * 2.4, 0.0, 1.0)

    # Irregular multi-scale acoustic pores & punched pinholes (1.2-3.4px radii = 0.7-2.0mm)
    pinholes = np.zeros((H, W), dtype=np.float32)
    num_pins = 3800
    py = rng.integers(10, H - 10, size=num_pins)
    px = rng.integers(10, W - 10, size=num_pins)
    # Mix of fine needle pinholes and slightly larger porous mineral pockets
    pr = np.where(rng.random(num_pins) < 0.76, rng.uniform(1.1, 2.3, size=num_pins), rng.uniform(2.3, 3.8, size=num_pins))
    for cy, cx, r in zip(py, px, pr):
        ir = int(math.ceil(r)) + 1
        yy, xx = np.ogrid[-ir : ir + 1, -ir : ir + 1]
        d = np.sqrt(yy * yy + xx * xx)
        mask = np.clip(1.0 - d / r, 0.0, 1.0) ** 1.55
        pinholes[cy - ir : cy + ir + 1, cx - ir : cx + ir + 1] = np.maximum(
            pinholes[cy - ir : cy + ir + 1, cx - ir : cx + ir + 1], mask
        )

    # Irregular porous pockmarks (3-8mm shallow mineral craters for authentic Cortega stipple at distance)
    pocks = np.zeros((H, W), dtype=np.float32)
    num_pocks = 520
    ky = rng.integers(14, H - 14, size=num_pocks)
    kx = rng.integers(14, W - 14, size=num_pocks)
    kr_y = rng.uniform(3.0, 8.5, size=num_pocks)
    kr_x = rng.uniform(2.2, 5.8, size=num_pocks)
    for cy, cx, ry, rx in zip(ky, kx, kr_y, kr_x):
        iry = int(math.ceil(ry)) + 1
        irx = int(math.ceil(rx)) + 1
        yy, xx = np.ogrid[-iry : iry + 1, -irx : irx + 1]
        d = np.sqrt((yy / ry) ** 2 + (xx / rx) ** 2)
        mask = np.clip(1.0 - d, 0.0, 1.0) ** 1.4
        pocks[cy - iry : cy + iry + 1, cx - irx : cx + irx + 1] = np.maximum(
            pocks[cy - iry : cy + iry + 1, cx - irx : cx + irx + 1], mask * 0.65
        )
    pocks *= np.clip((pebble_fine - 0.34) * 2.2, 0.15, 1.0)

    # Flush edge feather only inside the 4mm flange seat (ZERO dark CG border frame on visible ceiling!)
    y_edge = np.minimum(np.linspace(0, 1, H, dtype=np.float32), np.linspace(1, 0, H, dtype=np.float32))[:, None]
    x_edge = np.minimum(np.linspace(0, 1, W, dtype=np.float32), np.linspace(1, 0, W, dtype=np.float32))[None, :]
    edge_dist = np.minimum(x_edge, y_edge * 2.0)
    edge_flush = np.clip(edge_dist / 0.006, 0.0, 1.0)

    # Dusty matte warm-cream commercial mineral-fiber board (pit depth reads cleanly under golden carpet bounce)
    base_col = np.array([0.875, 0.855, 0.775], dtype=np.float32)
    pit_col = np.array([0.555, 0.520, 0.415], dtype=np.float32)

    pits = np.clip(fissures_med * 0.72 + fissures_fine * 0.55 + pinholes * 0.78 + pocks * 0.62, 0.0, 1.0)
    age = tileable_fbm(H, W, 6, 3, 3, 0.52, 305)
    mottle_med = tileable_fbm(H, W, 18, 9, 3, 0.55, 311)

    albedo = base_col[None, None, :] * (1.0 - pits[:, :, None]) + pit_col[None, None, :] * pits[:, :, None]
    albedo *= (
        0.945
        + 0.065 * age
        + (mottle_med - 0.5) * 0.075
        + (pebble_coarse - 0.5) * 0.085
        + (pebble_fine - 0.5) * 0.060
        + micro_grit * 0.16
    )[:, :, None]
    albedo *= (0.985 + 0.015 * edge_flush)[:, :, None]
    albedo = np.clip(albedo, 0.12, 0.94)

    height = (
        0.66
        + (pebble_coarse - 0.5) * 0.13
        + (pebble_fine - 0.5) * 0.10
        + micro_grit * 0.16
        - fissures_med * 0.30
        - fissures_fine * 0.24
        - pinholes * 0.32
        - pocks * 0.24
    )
    normal = height_to_normal(height, strength=3.0)

    roughness = np.clip(0.935 + pits * 0.045 + (pebble_coarse - 0.5) * 0.035, 0.89, 0.99)
    ao = np.clip(1.0 - pits * 0.38 - (1.0 - edge_flush) * 0.04, 0.48, 1.0)

    save_rgb(albedo, "ceiling_tile_albedo.png")
    save_rgb(normal, "ceiling_tile_normal.png")
    save_gray(roughness, "ceiling_tile_roughness.png")
    save_gray(ao, "ceiling_tile_ao.png")


def generate_troffer_and_tbar() -> None:
    """
    Prismatic K-12 acrylic diffuser normal/roughness + realistic two-tube T8 AreaLight3D textures
    (healthy & aged single-tube-weak variants), plus matte painted off-white T-bar maps.
    """
    print("Generating Troffer Diffusers (Healthy + Aged) and Matte Painted Off-White T-Bar...")
    S = 1024
    y = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[:, None]
    x = np.linspace(0.0, 1.0, S, endpoint=False, dtype=np.float32)[None, :]

    freq = 64.0
    u = ((x + y) * freq) % 1.0
    v = ((x - y) * freq) % 1.0
    pyramid = 1.0 - 2.0 * np.maximum(np.abs(u - 0.5), np.abs(v - 0.5))
    rng = np.random.default_rng(401)
    frost = rng.normal(0.0, 0.025, (S, S)).astype(np.float32)

    prism_normal = height_to_normal(pyramid * 0.65 + frost, strength=3.2)
    prism_rough = np.clip(0.20 + (1.0 - pyramid) * 0.14 + frost * 0.4, 0.14, 0.42)
    save_rgb(prism_normal, "troffer_prism_normal.png")
    save_gray(prism_rough, "troffer_prism_roughness.png")

    # Healthy two-tube T8 luminance texture (crisp even milky-white acrylic matching OGLevel0.jpg's bright white rectangles)
    W, H = 512, 1024
    yy = np.linspace(0.0, 1.0, H, endpoint=False, dtype=np.float32)[:, None]
    xx = np.linspace(0.0, 1.0, W, endpoint=False, dtype=np.float32)[None, :]

    tube_l = np.exp(-((xx - 0.31) / 0.19) ** 2)
    tube_r = np.exp(-((xx - 0.69) / 0.19) ** 2)
    # Clean bright milky-acrylic diffusion with crisp edges and subtle dual-tube core up close
    tube_glow = np.clip(0.80 + 0.22 * np.maximum(tube_l, tube_r) + 0.08 * (tube_l + tube_r), 0.0, 1.0)

    end_fade_y = np.clip(np.minimum(yy, 1.0 - yy) / 0.022, 0.0, 1.0) ** 0.38
    end_fade_x = np.clip(np.minimum(xx, 1.0 - xx) / 0.020, 0.0, 1.0) ** 0.38
    dust_var = 0.96 + 0.04 * tileable_fbm(H, W, 6, 4, 3, 0.5, 405)

    lum = np.clip(tube_glow * end_fade_y * end_fade_x * dust_var, 0.0, 1.0)
    core_col = np.array([1.00, 1.00, 0.98], dtype=np.float32)
    edge_col = np.array([0.94, 0.97, 0.90], dtype=np.float32)
    area_rgb = (edge_col[None, None, :] * (1.0 - lum[:, :, None]) + core_col[None, None, :] * lum[:, :, None]) * lum[:, :, None]
    save_rgb(np.clip(area_rgb, 0.0, 1.0), "troffer_area_tex.png")

    # Aged asymmetric two-tube T8 troffer (one healthy warm tube + one dim failing amber tube + cathode end soot)
    cathode_dark = 1.0 - 0.42 * np.exp(-((yy - 0.04) / 0.06) ** 2) - 0.36 * np.exp(-((yy - 0.96) / 0.06) ** 2)
    aged_glow = np.clip(0.24 + 0.74 * tube_l + 0.32 * tube_r, 0.0, 1.0) * end_fade_y * end_fade_x * dust_var * cathode_dark
    aged_core = np.array([1.00, 0.94, 0.74], dtype=np.float32)
    aged_edge = np.array([0.84, 0.76, 0.52], dtype=np.float32)
    aged_rgb = (aged_edge[None, None, :] * (1.0 - aged_glow[:, :, None]) + aged_core[None, None, :] * aged_glow[:, :, None]) * aged_glow[:, :, None]
    save_rgb(np.clip(aged_rgb, 0.0, 1.0), "troffer_area_aged_tex.png")

    # Clean Matte-Enameled Off-White Commercial Ceiling Grid T-Bar (paler & cleaner than porous tiles, just like OGLevel0!)
    T = 512
    brush = tileable_fbm(T, T, 8, 128, 3, 0.55, 408) - 0.5
    oxidize = tileable_fbm(T, T, 8, 8, 3, 0.5, 409) - 0.5
    tbar_albedo = np.zeros((T, T, 3), dtype=np.float32)
    tbar_albedo[:, :, 0] = 0.945 + brush * 0.012 + oxidize * 0.016
    tbar_albedo[:, :, 1] = 0.938 + brush * 0.012 + oxidize * 0.016
    tbar_albedo[:, :, 2] = 0.890 + brush * 0.010 + oxidize * 0.014
    tbar_normal = height_to_normal(0.5 + brush * 0.04 + oxidize * 0.02, strength=0.8)
    tbar_rough = np.clip(0.78 + brush * 0.04 + oxidize * 0.05, 0.68, 0.88)
    save_rgb(np.clip(tbar_albedo, 0.0, 1.0), "tbar_albedo.png")
    save_rgb(tbar_normal, "tbar_normal.png")
    save_gray(tbar_rough, "tbar_roughness.png")


def generate_trim_and_architectural_hardware() -> None:
    """
    1. Dark walnut cove baseboard (preserved for Room 0 archive)
    2. OGLevel0 horizontal pale-ochre/tan wooden wall bumper rail
    3. OGLevel0 pale beige painted corridor baseboard/curb
    4. Ivory commercial duplex wall outlet
    5. Commercial 4-way louvered steel ceiling HVAC vent/return grille
    6. Brushed warm-aluminum/brass stairwell handrail
    """
    print("Generating Trim, Bumper Rail, Pale Baseboard, Outlet, HVAC Vent, and Handrail PBR sets...")
    H, W = 512, 1024
    y = np.linspace(0.0, 1.0, H, endpoint=False, dtype=np.float32)[:, None]

    # 1) Dark brown Room 0 cove baseboard
    grain = tileable_fbm(H, W, 64, 8, 3, 0.55, 501) - 0.5
    scuff_n = tileable_fbm(H, W, 16, 16, 4, 0.6, 502)
    bottom_weight = np.clip((y - 0.45) / 0.55, 0.0, 1.0)
    scuffs = np.clip((scuff_n - 0.62) * 3.0, 0.0, 1.0) * bottom_weight

    base = np.array([0.34, 0.28, 0.19], dtype=np.float32)
    scuff_col = np.array([0.42, 0.37, 0.28], dtype=np.float32)
    albedo = base[None, None, :] * (1.0 - scuffs[:, :, None] * 0.45) + scuff_col[None, None, :] * (scuffs[:, :, None] * 0.45)
    albedo += grain[:, :, None] * 0.025
    albedo *= (0.82 + 0.18 * (1.0 - bottom_weight * 0.65))[:, :, None]
    save_rgb(np.clip(albedo, 0.05, 0.85), "baseboard_albedo.png")
    save_rgb(height_to_normal(0.5 + grain * 0.08 - scuffs * 0.06, strength=2.4), "baseboard_normal.png")
    save_gray(np.clip(0.44 + grain * 0.06 + scuffs * 0.26, 0.34, 0.78), "baseboard_roughness.png")

    # 2) OGLevel0 Horizontal Yellowish-Tan Wooden Bumper Rail (rub strip at ~22cm height)
    wood_g = tileable_fbm(H, W, 48, 6, 4, 0.58, 511) - 0.5
    wear_g = tileable_fbm(H, W, 12, 12, 3, 0.55, 512)
    edge_bevel = np.clip(np.minimum(y, 1.0 - y) / 0.12, 0.0, 1.0)
    bump_base = np.array([0.59, 0.51, 0.27], dtype=np.float32)
    bump_dark = np.array([0.46, 0.39, 0.20], dtype=np.float32)
    bump_alb = bump_base[None, None, :] * (0.82 + 0.18 * edge_bevel)[:, :, None]
    bump_alb = bump_alb * (0.90 + 0.16 * wear_g)[:, :, None] + (bump_dark - bump_base)[None, None, :] * np.clip(-wood_g * 0.8, 0.0, 0.35)[:, :, None]
    save_rgb(np.clip(bump_alb, 0.06, 0.88), "bumper_rail_albedo.png")
    save_rgb(height_to_normal(0.5 + wood_g * 0.14 + edge_bevel * 0.12, strength=2.6), "bumper_rail_normal.png")
    save_gray(np.clip(0.46 + wood_g * 0.08 + (1.0 - wear_g) * 0.12, 0.34, 0.72), "bumper_rail_roughness.png")

    # 3) OGLevel0 Pale Beige Matte Commercial Corridor Baseboard (grounded carpet-tuck shadow along bottom edge!)
    p_grain = tileable_fbm(H, W, 48, 12, 3, 0.55, 521) - 0.5
    p_scuff = np.clip((tileable_fbm(H, W, 16, 16, 4, 0.6, 522) - 0.60) * 2.8, 0.0, 1.0) * bottom_weight
    p_base = np.array([0.65, 0.61, 0.44], dtype=np.float32)
    p_scuff_col = np.array([0.48, 0.44, 0.31], dtype=np.float32)
    p_alb = p_base[None, None, :] * (1.0 - p_scuff[:, :, None] * 0.42) + p_scuff_col[None, None, :] * (p_scuff[:, :, None] * 0.42)
    p_alb += p_grain[:, :, None] * 0.018
    # Realistic dark carpet-pile tuck shadow across bottom 22% of baseboard
    carpet_tuck = np.clip((y - 0.76) / 0.24, 0.0, 1.0) ** 1.4
    p_alb *= (0.86 + 0.14 * (1.0 - bottom_weight * 0.55))[:, :, None]
    p_alb *= (1.0 - carpet_tuck * 0.44)[:, :, None]
    save_rgb(np.clip(p_alb, 0.06, 0.85), "baseboard_pale_albedo.png")
    save_rgb(height_to_normal(0.5 + p_grain * 0.06 - p_scuff * 0.04, strength=2.0), "baseboard_pale_normal.png")
    save_gray(np.clip(0.74 + p_grain * 0.05 + p_scuff * 0.16, 0.64, 0.92), "baseboard_pale_roughness.png")

    # 4) Ivory Commercial Duplex Wall Outlet (512x512)
    S = 512
    yy, xx = np.mgrid[0:S, 0:S].astype(np.float32) / S
    plate_col = np.array([0.81, 0.78, 0.63], dtype=np.float32)
    slot_col = np.array([0.06, 0.055, 0.045], dtype=np.float32)
    outlet_rgb = np.broadcast_to(plate_col, (S, S, 3)).copy()
    outlet_h = np.ones((S, S), dtype=np.float32) * 0.75

    border = np.minimum(np.minimum(xx, 1.0 - xx), np.minimum(yy, 1.0 - yy))
    bevel = np.clip(border / 0.05, 0.0, 1.0)
    outlet_h *= (0.65 + 0.35 * bevel)
    outlet_rgb *= (0.86 + 0.14 * bevel)[:, :, None]

    for cy in (0.31, 0.69):
        dx = (xx - 0.5) / 0.22
        dy = (yy - cy) / 0.13
        rec = (dx * dx + dy * dy) < 1.0
        rec_edge = np.clip(1.0 - np.abs(np.sqrt(dx * dx + dy * dy) - 1.0) / 0.08, 0.0, 1.0)
        outlet_h[rec] = 0.58
        outlet_rgb[rec] *= 0.94
        outlet_rgb *= (1.0 - rec_edge * 0.22)[:, :, None]

        slot_l = (np.abs(xx - 0.415) < 0.016) & (np.abs(yy - (cy - 0.02)) < 0.048)
        slot_r = (np.abs(xx - 0.585) < 0.016) & (np.abs(yy - (cy - 0.018)) < 0.040)
        gnd = ((xx - 0.5) ** 2 + (yy - (cy + 0.058)) ** 2) < (0.024 ** 2)
        slots = slot_l | slot_r | gnd
        outlet_rgb[slots] = slot_col
        outlet_h[slots] = 0.08

    screw_r = np.sqrt((xx - 0.5) ** 2 + (yy - 0.5) ** 2)
    screw = screw_r < 0.028
    screw_slot = screw & (np.abs(xx - 0.5) < 0.005)
    outlet_h[screw] = 0.85
    outlet_rgb[screw] *= 0.90
    outlet_rgb[screw_slot] = slot_col
    outlet_h[screw_slot] = 0.45

    save_rgb(np.clip(outlet_rgb, 0.0, 1.0), "outlet_albedo.png")
    save_rgb(height_to_normal(outlet_h, strength=4.5), "outlet_normal.png")

    # 5) Commercial 60x60cm 4-Way Louvered Steel Ceiling HVAC Diffuser (1024x1024)
    V = 1024
    vy, vx = np.mgrid[0:V, 0:V].astype(np.float32) / V
    # Chebyshev distance from center (0 at center, 0.5 at edge) drives concentric square louver cones!
    cheb = np.maximum(np.abs(vx - 0.5), np.abs(vy - 0.5))
    diag_dist = np.abs(np.abs(vx - 0.5) - np.abs(vy - 0.5))
    dust = tileable_fbm(V, V, 12, 12, 4, 0.55, 540)

    # Outer flange (cheb > 0.42), 3 concentric square stepped louver cones, central solid core plate (cheb < 0.10)
    vent_h = np.ones((V, V), dtype=np.float32) * 0.82
    vent_ao = np.ones((V, V), dtype=np.float32)
    paint_col = np.array([0.80, 0.785, 0.71], dtype=np.float32)
    cavity_col = np.array([0.055, 0.052, 0.045], dtype=np.float32)
    vent_rgb = np.broadcast_to(paint_col, (V, V, 3)).copy()

    # 3 nested louver slots between outer frame and inner diffuser plate
    slots_mask = np.zeros((V, V), dtype=bool)
    for r_in, r_out in ((0.125, 0.175), (0.225, 0.275), (0.325, 0.380)):
        in_slot = (cheb >= r_in) & (cheb <= r_out)
        # Diagonal structural support bars across the 4 corners hold the cones in place
        is_strut = (diag_dist < 0.011) & (cheb > 0.10) & (cheb < 0.42)
        open_gap = in_slot & (~is_strut)
        slots_mask |= open_gap
        # Soft bevel slope on inner louver edges
        slope_band = (cheb >= r_out) & (cheb < r_out + 0.035)
        t_sl = np.clip((cheb - r_out) / 0.035, 0.0, 1.0)
        vent_h[slope_band] = 0.55 + 0.25 * t_sl[slope_band]
        vent_ao[slope_band] = np.minimum(vent_ao[slope_band], 0.72 + 0.28 * t_sl[slope_band])

    vent_h[slots_mask] = 0.08
    vent_ao[slots_mask] = 0.16
    vent_rgb[slots_mask] = cavity_col

    # Subtle dark airflow dust halo streaking outward onto outer painted flange
    air_dust = np.clip((cheb - 0.36) / 0.12, 0.0, 1.0) * (1.0 - np.clip((cheb - 0.47) / 0.04, 0.0, 1.0)) * dust
    vent_rgb *= (1.0 - air_dust * 0.18)[:, :, None]
    vent_rgb *= (0.94 + 0.08 * dust)[:, :, None]
    vent_rough = np.clip(0.42 + air_dust * 0.32 + (dust - 0.5) * 0.10 + slots_mask.astype(np.float32) * 0.45, 0.30, 0.96)

    save_rgb(np.clip(vent_rgb, 0.02, 0.92), "hvac_vent_albedo.png")
    save_rgb(height_to_normal(vent_h, strength=5.0), "hvac_vent_normal.png")
    save_gray(vent_rough, "hvac_vent_roughness.png")
    save_gray(np.clip(vent_ao, 0.12, 1.0), "hvac_vent_ao.png")

    # 6) Aged Commercial Satin Stairwell Handrail (512x512 brushed warm-anodized metal)
    R = 512
    h_brush = tileable_fbm(R, R, 8, 96, 3, 0.55, 560) - 0.5
    h_patina = tileable_fbm(R, R, 8, 8, 3, 0.52, 561) - 0.5
    hr_alb = np.zeros((R, R, 3), dtype=np.float32)
    hr_alb[:, :, 0] = 0.74 + h_brush * 0.03 + h_patina * 0.05
    hr_alb[:, :, 1] = 0.70 + h_brush * 0.03 + h_patina * 0.05
    hr_alb[:, :, 2] = 0.58 + h_brush * 0.02 + h_patina * 0.04
    save_rgb(np.clip(hr_alb, 0.05, 0.95), "handrail_albedo.png")
    save_rgb(height_to_normal(0.5 + h_brush * 0.14 + h_patina * 0.04, strength=2.0), "handrail_normal.png")
    save_gray(np.clip(0.32 + h_brush * 0.08 + h_patina * 0.12, 0.20, 0.55), "handrail_roughness.png")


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

    def norm01(a: np.ndarray) -> np.ndarray:
        lo, hi = float(np.percentile(a, 1.0)), float(np.percentile(a, 99.0))
        return np.clip((a - lo) / max(hi - lo, 1e-5), 0.0, 1.0)

    mask = np.stack([norm01(ch_r), norm01(ch_g), norm01(ch_b)], axis=-1)
    save_rgb(mask, "organic_mask.png")


def generate_floor_contact_ao_decals() -> None:
    """
    Soft, zero-seam RGBA floor-contact hemisphere AO maps for view-independent blend_mul floor skirts:
    1. wall_floor_ao_strip.png: 0..0.36m outward gradient from wall face (v=0 at wall face, v=1 at 0.36m)
    2. endcap_floor_ao_cap.png: exact half-stadium cap (x in [0..0.52], z in [-0.52..+0.52], zero overlap at x=0!)
    3. corner16_floor_ao.png: exact outer L-corner quadrant (x in [0..0.52], z in [0..0.52], zero overlap at x=0/z=0!)
    4. pillar_floor_ao_radial.png: rounded-square SDF cushion for 0.48m square columns (1.20m x 1.20m)
    """
    print("Generating View-Independent Floor Contact AO Skirt Maps...")
    tint = np.array([1.0, 1.0, 1.0], dtype=np.float32)

    def ao_profile(dist_m: np.ndarray) -> np.ndarray:
        t_outer = np.clip(dist_m / 0.22, 0.0, 1.0)
        # Crisp 2-4.5cm carpet-tuck crevice right at wall insertion + clean compact outer falloff (zero wide muddy halo!)
        tuck = np.exp(-((dist_m / 0.028) ** 1.35)) * 0.78
        hemi = ((1.0 - t_outer) ** 2.80) * 0.22
        return np.clip(tuck + hemi, 0.0, 1.0)

    def save_rgba(alpha_arr: np.ndarray, name: str) -> None:
        rgb_arr = np.broadcast_to(tint, (alpha_arr.shape[0], alpha_arr.shape[1], 3)).copy()
        rgba = np.concatenate([rgb_arr, alpha_arr[:, :, None]], axis=-1)
        u8 = np.clip(rgba * 255.0 + 0.5, 0, 255).astype(np.uint8)
        Image.fromarray(u8, mode="RGBA").save(os.path.join(OUT_DIR, name), optimize=False)
        print(f"  saved {name} ({u8.shape[1]}x{u8.shape[0]} RGBA)")

    # 1) Wall strip skirt (v=0 right at wall face d=0, v=1 at outer edge d=0.36m)
    H, W = 256, 32
    d_wall = np.linspace(0.0, 0.36, H, dtype=np.float32)[:, None]
    alpha_wall = np.broadcast_to(ao_profile(d_wall), (H, W)).copy()
    alpha_wall[-2:, :] = 0.0
    save_rgba(alpha_wall, "wall_floor_ao_strip.png")

    # 2) Endcap half-stadium skirt (u=0 -> x=0, u=1 -> x=+0.52; v=0 -> z=-0.52, v=1 -> z=+0.52)
    EH, EW = 256, 128
    ex = np.linspace(0.0, 0.52, EW, dtype=np.float32)[None, :]
    ez = np.linspace(-0.52, 0.52, EH, dtype=np.float32)[:, None]
    dx = np.maximum(0.0, ex - 0.16)
    dz = np.maximum(0.0, np.abs(ez) - 0.16)
    alpha_end = ao_profile(np.sqrt(dx * dx + dz * dz))
    alpha_end[0:2, :] = 0.0
    alpha_end[-2:, :] = 0.0
    alpha_end[:, -2:] = 0.0
    save_rgba(alpha_end, "endcap_floor_ao_cap.png")

    # 3) Outer L-corner quadrant skirt (u=0..1 -> x=0..+0.52, v=0..1 -> z=0..+0.52; solid corner is [0..0.16]^2)
    CS = 256
    cx = np.linspace(0.0, 0.52, CS, dtype=np.float32)[None, :]
    cz = np.linspace(0.0, 0.52, CS, dtype=np.float32)[:, None]
    cdx = np.maximum(0.0, cx - 0.16)
    cdz = np.maximum(0.0, cz - 0.16)
    alpha_cor = ao_profile(np.sqrt(cdx * cdx + cdz * cdz))
    alpha_cor[-2:, :] = 0.0
    alpha_cor[:, -2:] = 0.0
    save_rgba(alpha_cor, "corner16_floor_ao.png")

    # 4) Pillar radial skirt (u,v in [0..1] -> x,z in [-0.60, +0.60]; pillar is [-0.24, +0.24]^2)
    PS = 256
    px = np.linspace(-0.60, 0.60, PS, dtype=np.float32)[None, :]
    pz = np.linspace(-0.60, 0.60, PS, dtype=np.float32)[:, None]
    pdx = np.maximum(0.0, np.abs(px) - 0.24)
    pdz = np.maximum(0.0, np.abs(pz) - 0.24)
    alpha_pil = ao_profile(np.sqrt(pdx * pdx + pdz * pdz))
    alpha_pil[0:2, :] = 0.0
    alpha_pil[-2:, :] = 0.0
    alpha_pil[:, 0:2] = 0.0
    alpha_pil[:, -2:] = 0.0
    save_rgba(alpha_pil, "pillar_floor_ao_radial.png")


if __name__ == "__main__":
    print(f"Output directory: {OUT_DIR}")
    generate_wallpaper_arrow()
    generate_wallpaper_dots()
    generate_wallpaper_stripes()
    generate_wallpaper_plain()
    generate_carpet()
    generate_ceiling_tile()
    generate_troffer_and_tbar()
    generate_trim_and_architectural_hardware()
    generate_organic_mask()
    generate_floor_contact_ao_decals()
    print("All 2K PBR textures generated successfully!")
