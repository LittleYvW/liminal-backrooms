"""
Blender 5.3.1 Authoring Kit Generator for Backrooms Level 0 (Godot 4.8 Unified Pipeline).

Run with:
    blender --background --python tools/build_blender_kit.py

Creates:
    1. source_assets/blender/level0_modular_kit.blend
       Editable Blender source project with all 26 modular 2.40m & 4.80m architectural assets
       inside the 'ExportKit' collection (14 Room 0 archive modules + 12 OGLevel0 & multi-floor
       stairwell modules), complete with Principled BSDF PBR preview materials.
    2. assets/models/*.glb
       All 26 standard glTF 2.0 (.glb) exports (+Y Up, MikkTSpace tangents, named material slots)
       ready for Godot 4.8 import with automatic external ShaderMaterial mapping.
"""

import math
import os
import sys
import bpy
import bmesh
from mathutils import Vector

SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJECT_ROOT = os.path.dirname(SCRIPT_DIR)
TEX_DIR = os.path.join(PROJECT_ROOT, "assets", "textures")
BLEND_OUT = os.path.join(PROJECT_ROOT, "source_assets", "blender", "level0_modular_kit.blend")
GLB_OUT_DIR = os.path.join(PROJECT_ROOT, "assets", "models")

sys.path.insert(0, SCRIPT_DIR)
from export_blender_to_glb import export_kit_to_glb

# Rigid architectural constants matching Godot modular grid & anti-leak rules
H = 2.80
H_DROP = 2.56
FLOOR_H = 3.60
WALL_L = 2.40
WALL_T = 0.32
HALF_T = 0.16
BASE_H = 0.105
BASE_D = 0.016
PALE_BASE_H = 0.095
PALE_BASE_D = 0.014
BUMPER_Y0 = 0.205
BUMPER_Y1 = 0.255
BUMPER_D = 0.014
TRIM_H = 0.014
TRIM_D = 0.006
PILLAR_W = 0.48
TILE_METERS = 1.20


def g2b(v: tuple[float, float, float]) -> Vector:
    """Convert Godot (+X right, +Y up, +Z toward viewer) -> Blender (+X right, +Y away, +Z up).
    Exact inverse of glTF export_yup=True; det = +1 (preserves right-handedness & CCW winding).
    """
    return Vector((v[0], -v[2], v[1]))


def uv_g2b(u: float, v: float) -> tuple[float, float]:
    """Convert Godot/glTF UV (V=0 top) -> Blender UV (V=0 bottom) so glTF export restores exact V."""
    return (u, 1.0 - v)


def lerp3(a: tuple[float, float, float], b: tuple[float, float, float], t: float) -> tuple[float, float, float]:
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t, a[2] + (b[2] - a[2]) * t)


def lerp2(a: tuple[float, float], b: tuple[float, float], t: float) -> tuple[float, float]:
    return (a[0] + (b[0] - a[0]) * t, a[1] + (b[1] - a[1]) * t)


# ==============================================================================
# BLENDER PRINCIPLED BSDF PREVIEW MATERIALS (Exact Godot Slot Names!)
# ==============================================================================

def _load_img(filename: str, colorspace: str = "sRGB"):
    path = os.path.join(TEX_DIR, filename)
    if not os.path.exists(path):
        return None
    img = bpy.data.images.load(path, check_existing=True)
    try:
        img.colorspace_settings.name = colorspace
    except Exception:
        pass
    return img


def _make_pbr_mat(
    name: str,
    base_color: tuple[float, float, float, float],
    roughness: float = 0.85,
    metallic: float = 0.0,
    albedo_file: str | None = None,
    normal_file: str | None = None,
    rough_file: str | None = None,
    emission_file: str | None = None,
    emission_strength: float = 0.0,
) -> bpy.types.Material:
    mat = bpy.data.materials.new(name=name)
    if not mat.node_tree:
        mat.use_nodes = True
    nt = mat.node_tree
    nt.nodes.clear()

    out = nt.nodes.new("ShaderNodeOutputMaterial")
    out.location = (400, 0)

    bsdf = nt.nodes.new("ShaderNodeBsdfPrincipled")
    bsdf.location = (80, 0)
    bsdf.inputs["Base Color"].default_value = base_color
    bsdf.inputs["Roughness"].default_value = roughness
    bsdf.inputs["Metallic"].default_value = metallic
    nt.links.new(bsdf.outputs["BSDF"], out.inputs["Surface"])

    if albedo_file:
        img = _load_img(albedo_file, "sRGB")
        if img:
            tex = nt.nodes.new("ShaderNodeTexImage")
            tex.image = img
            tex.location = (-320, 220)
            nt.links.new(tex.outputs["Color"], bsdf.inputs["Base Color"])

    if rough_file:
        img = _load_img(rough_file, "Non-Color")
        if img:
            tex = nt.nodes.new("ShaderNodeTexImage")
            tex.image = img
            tex.location = (-320, -40)
            nt.links.new(tex.outputs["Color"], bsdf.inputs["Roughness"])

    if normal_file:
        img = _load_img(normal_file, "Non-Color")
        if img:
            tex = nt.nodes.new("ShaderNodeTexImage")
            tex.image = img
            tex.location = (-420, -320)
            nmap = nt.nodes.new("ShaderNodeNormalMap")
            nmap.location = (-140, -320)
            nt.links.new(tex.outputs["Color"], nmap.inputs["Color"])
            nt.links.new(nmap.outputs["Normal"], bsdf.inputs["Normal"])

    if emission_file and emission_strength > 0.0:
        img = _load_img(emission_file, "sRGB")
        if img:
            tex = nt.nodes.new("ShaderNodeTexImage")
            tex.image = img
            tex.location = (-320, -560)
            if "Emission Color" in bsdf.inputs:
                nt.links.new(tex.outputs["Color"], bsdf.inputs["Emission Color"])
                bsdf.inputs["Emission Strength"].default_value = emission_strength

    return mat


def create_materials() -> dict[str, bpy.types.Material]:
    return {
        "mat_wallpaper": _make_pbr_mat(
            "mat_wallpaper", (0.76, 0.71, 0.48, 1.0), 0.85, 0.0,
            "wallpaper_albedo.png", "wallpaper_normal.png", "wallpaper_roughness.png",
        ),
        "mat_wallpaper_arrow": _make_pbr_mat(
            "mat_wallpaper_arrow", (0.76, 0.71, 0.48, 1.0), 0.85, 0.0,
            "wallpaper_albedo.png", "wallpaper_normal.png", "wallpaper_roughness.png",
        ),
        "mat_wallpaper_dots": _make_pbr_mat(
            "mat_wallpaper_dots", (0.75, 0.71, 0.46, 1.0), 0.86, 0.0,
            "wallpaper_dots_albedo.png", "wallpaper_dots_normal.png", "wallpaper_dots_roughness.png",
        ),
        "mat_wallpaper_stripes": _make_pbr_mat(
            "mat_wallpaper_stripes", (0.76, 0.72, 0.50, 1.0), 0.85, 0.0,
            "wallpaper_stripes_albedo.png", "wallpaper_stripes_normal.png", "wallpaper_stripes_roughness.png",
        ),
        "mat_wallpaper_plain_base": _make_pbr_mat(
            "mat_wallpaper_plain_base", (0.77, 0.73, 0.53, 1.0), 0.85, 0.0,
            "wallpaper_plain_albedo.png", "wallpaper_plain_normal.png", "wallpaper_plain_roughness.png",
        ),
        "mat_carpet": _make_pbr_mat(
            "mat_carpet", (0.52, 0.46, 0.33, 1.0), 0.92, 0.0,
            "carpet_albedo.png", "carpet_normal.png", "carpet_roughness.png",
        ),
        "mat_ceiling_tile": _make_pbr_mat(
            "mat_ceiling_tile", (0.83, 0.80, 0.72, 1.0), 0.92, 0.0,
            "ceiling_tile_albedo.png", "ceiling_tile_normal.png", "ceiling_tile_roughness.png",
        ),
        "mat_troffer_lit": _make_pbr_mat(
            "mat_troffer_lit", (0.95, 0.94, 0.80, 1.0), 0.25, 0.0,
            "troffer_area_tex.png", "troffer_prism_normal.png", "troffer_prism_roughness.png",
            "troffer_area_tex.png", 5.0,
        ),
        "mat_troffer_aged": _make_pbr_mat(
            "mat_troffer_aged", (0.92, 0.86, 0.68, 1.0), 0.28, 0.0,
            "troffer_area_aged_tex.png", "troffer_prism_normal.png", "troffer_prism_roughness.png",
            "troffer_area_aged_tex.png", 4.0,
        ),
        "mat_troffer_unlit": _make_pbr_mat(
            "mat_troffer_unlit", (0.36, 0.35, 0.30, 1.0), 0.32, 0.0,
            None, "troffer_prism_normal.png", "troffer_prism_roughness.png",
        ),
        "mat_tbar": _make_pbr_mat(
            "mat_tbar", (0.79, 0.78, 0.70, 1.0), 0.36, 0.58,
            "tbar_albedo.png", "tbar_normal.png", "tbar_roughness.png",
        ),
        "mat_baseboard": _make_pbr_mat(
            "mat_baseboard", (0.34, 0.28, 0.19, 1.0), 0.46, 0.0,
            "baseboard_albedo.png", "baseboard_normal.png", "baseboard_roughness.png",
        ),
        "mat_baseboard_pale": _make_pbr_mat(
            "mat_baseboard_pale", (0.74, 0.70, 0.54, 1.0), 0.52, 0.0,
            "baseboard_pale_albedo.png", "baseboard_pale_normal.png", "baseboard_pale_roughness.png",
        ),
        "mat_bumper_rail": _make_pbr_mat(
            "mat_bumper_rail", (0.59, 0.51, 0.27, 1.0), 0.48, 0.0,
            "bumper_rail_albedo.png", "bumper_rail_normal.png", "bumper_rail_roughness.png",
        ),
        "mat_hvac_vent": _make_pbr_mat(
            "mat_hvac_vent", (0.80, 0.78, 0.71, 1.0), 0.45, 0.25,
            "hvac_vent_albedo.png", "hvac_vent_normal.png", "hvac_vent_roughness.png",
        ),
        "mat_handrail": _make_pbr_mat(
            "mat_handrail", (0.74, 0.70, 0.58, 1.0), 0.34, 0.62,
            "handrail_albedo.png", "handrail_normal.png", "handrail_roughness.png",
        ),
        "mat_outlet": _make_pbr_mat(
            "mat_outlet", (0.81, 0.78, 0.63, 1.0), 0.42, 0.0,
            "outlet_albedo.png", "outlet_normal.png", None,
        ),
        "mat_plenum_black": _make_pbr_mat(
            "mat_plenum_black", (0.025, 0.024, 0.02, 1.0), 0.95, 0.0,
        ),
        "mat_floor_ao_wall": _make_pbr_mat("mat_floor_ao_wall", (0.2, 0.18, 0.12, 1.0), 1.0, 0.0),
        "mat_floor_ao_endcap": _make_pbr_mat("mat_floor_ao_endcap", (0.2, 0.18, 0.12, 1.0), 1.0, 0.0),
        "mat_floor_ao_corner16": _make_pbr_mat("mat_floor_ao_corner16", (0.2, 0.18, 0.12, 1.0), 1.0, 0.0),
        "mat_floor_ao_pillar": _make_pbr_mat("mat_floor_ao_pillar", (0.2, 0.18, 0.12, 1.0), 1.0, 0.0),
    }


# ==============================================================================
# BMESH GEOMETRY BUILDER
# ==============================================================================

class MeshBuilder:
    def __init__(self, name: str, mats: dict[str, bpy.types.Material]):
        self.name = name
        self.all_mats = mats
        self.bm = bmesh.new()
        self.uv_layer = self.bm.loops.layers.uv.new("UVMap")
        self.mat_slots: list[str] = []
        self.mat_index_map: dict[str, int] = {}

    def _mat_idx(self, mat_name: str) -> int:
        if mat_name not in self.mat_index_map:
            self.mat_index_map[mat_name] = len(self.mat_slots)
            self.mat_slots.append(mat_name)
        return self.mat_index_map[mat_name]

    def add_quad(
        self,
        p0: tuple[float, float, float],
        p1: tuple[float, float, float],
        p2: tuple[float, float, float],
        p3: tuple[float, float, float],
        uv0: tuple[float, float],
        uv1: tuple[float, float],
        uv2: tuple[float, float],
        uv3: tuple[float, float],
        mat_name: str,
    ) -> None:
        verts = [self.bm.verts.new(g2b(p)) for p in (p0, p1, p2, p3)]
        face = self.bm.faces.new(verts)
        face.material_index = self._mat_idx(mat_name)
        face.smooth = False
        uvs = (uv_g2b(*uv0), uv_g2b(*uv1), uv_g2b(*uv2), uv_g2b(*uv3))
        for loop, uv in zip(face.loops, uvs):
            loop[self.uv_layer].uv = uv

    def add_quad_subdiv(
        self,
        p0: tuple[float, float, float],
        p1: tuple[float, float, float],
        p2: tuple[float, float, float],
        p3: tuple[float, float, float],
        uv0: tuple[float, float],
        uv1: tuple[float, float],
        uv2: tuple[float, float],
        uv3: tuple[float, float],
        mat_name: str,
        seg_u: int,
        seg_v: int,
    ) -> None:
        for iv in range(seg_v):
            v0 = iv / seg_v
            v1 = (iv + 1) / seg_v
            l0, r0 = lerp3(p0, p3, v0), lerp3(p1, p2, v0)
            l1, r1 = lerp3(p0, p3, v1), lerp3(p1, p2, v1)
            ul0, ur0 = lerp2(uv0, uv3, v0), lerp2(uv1, uv2, v0)
            ul1, ur1 = lerp2(uv0, uv3, v1), lerp2(uv1, uv2, v1)
            for iu in range(seg_u):
                u0 = iu / seg_u
                u1 = (iu + 1) / seg_u
                self.add_quad(
                    lerp3(l0, r0, u0), lerp3(l0, r0, u1),
                    lerp3(l1, r1, u1), lerp3(l1, r1, u0),
                    lerp2(ul0, ur0, u0), lerp2(ul0, ur0, u1),
                    lerp2(ul1, ur1, u1), lerp2(ul1, ur1, u0),
                    mat_name,
                )

    def add_box(
        self,
        center: tuple[float, float, float],
        size: tuple[float, float, float],
        mat_name: str,
        uv_scale: float = 1.0,
    ) -> None:
        cx, cy, cz = center
        hx, hy, hz = size[0] * 0.5, size[1] * 0.5, size[2] * 0.5
        x0, x1 = cx - hx, cx + hx
        y0, y1 = cy - hy, cy + hy
        z0, z1 = cz - hz, cz + hz
        sx, sy, sz = size[0] / uv_scale, size[1] / uv_scale, size[2] / uv_scale

        self.add_quad((x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1), (0, sy), (sx, sy), (sx, 0), (0, 0), mat_name)
        self.add_quad((x1, y0, z0), (x0, y0, z0), (x0, y1, z0), (x1, y1, z0), (0, sy), (sx, sy), (sx, 0), (0, 0), mat_name)
        self.add_quad((x1, y0, z1), (x1, y0, z0), (x1, y1, z0), (x1, y1, z1), (0, sy), (sz, sy), (sz, 0), (0, 0), mat_name)
        self.add_quad((x0, y0, z0), (x0, y0, z1), (x0, y1, z1), (x0, y1, z0), (0, sy), (sz, sy), (sz, 0), (0, 0), mat_name)
        self.add_quad((x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (x0, y1, z0), (0, sz), (sx, sz), (sx, 0), (0, 0), mat_name)
        self.add_quad((x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1), (0, sz), (sx, sz), (sx, 0), (0, 0), mat_name)

    def add_tbar_box(
        self,
        center: tuple[float, float, float],
        size: tuple[float, float, float],
        mat_name: str = "mat_tbar",
        side_uv_v: float = 1.0,
    ) -> None:
        """Ceiling T-bar / troffer bezel box: bottom/top faces get UV.y=0 (clean painted flange),
        vertical reveal sides get UV.y=side_uv_v so level0_ceiling_tbar.gdshader can shade
        recessed 3.8mm/12.5mm reveal steps without dark CG outlines or grazing sparkles.
        """
        cx, cy, cz = center
        hx, hy, hz = size[0] * 0.5, size[1] * 0.5, size[2] * 0.5
        x0, x1 = cx - hx, cx + hx
        y0, y1 = cy - hy, cy + hy
        z0, z1 = cz - hz, cz + hz
        sv = side_uv_v

        self.add_quad((x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1), (0, sv), (1, sv), (1, sv), (0, sv), mat_name)
        self.add_quad((x1, y0, z0), (x0, y0, z0), (x0, y1, z0), (x1, y1, z0), (0, sv), (1, sv), (1, sv), (0, sv), mat_name)
        self.add_quad((x1, y0, z1), (x1, y0, z0), (x1, y1, z0), (x1, y1, z1), (0, sv), (1, sv), (1, sv), (0, sv), mat_name)
        self.add_quad((x0, y0, z0), (x0, y0, z1), (x0, y1, z1), (x0, y1, z0), (0, sv), (1, sv), (1, sv), (0, sv), mat_name)
        self.add_quad((x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (x0, y1, z0), (0, 0), (1, 0), (1, 0), (0, 0), mat_name)
        self.add_quad((x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1), (0, 0), (1, 0), (1, 0), (0, 0), mat_name)

    def add_subdiv_wall_box(
        self,
        x0: float, x1: float, y0: float, y1: float, z0: float, z1: float,
        mat_name: str, max_step: float = 0.34
    ) -> None:
        """Adds an airtight solid wall volume with every face subdivided <= max_step (anti-AreaLight leak!)."""
        lx, ly, lz = abs(x1 - x0), abs(y1 - y0), abs(z1 - z0)
        sx = max(1, int(math.ceil(lx / max_step)))
        sy = max(1, int(math.ceil(ly / max_step)))
        sz = max(1, int(math.ceil(lz / max_step)))
        ux, uy, uz = lx / TILE_METERS, ly / TILE_METERS, lz / TILE_METERS

        # +Z front
        self.add_quad_subdiv((x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1), (0, uy), (ux, uy), (ux, 0), (0, 0), mat_name, sx, sy)
        # -Z back
        self.add_quad_subdiv((x1, y0, z0), (x0, y0, z0), (x0, y1, z0), (x1, y1, z0), (0, uy), (ux, uy), (ux, 0), (0, 0), mat_name, sx, sy)
        # +X right
        self.add_quad_subdiv((x1, y0, z1), (x1, y0, z0), (x1, y1, z0), (x1, y1, z1), (0, uy), (uz, uy), (uz, 0), (0, 0), mat_name, sz, sy)
        # -X left
        self.add_quad_subdiv((x0, y0, z0), (x0, y0, z1), (x0, y1, z1), (x0, y1, z0), (0, uy), (uz, uy), (uz, 0), (0, 0), mat_name, sz, sy)
        # +Y top
        self.add_quad_subdiv((x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (x0, y1, z0), (0, uz), (ux, uz), (ux, 0), (0, 0), mat_name, sx, sz)
        # -Y bottom
        self.add_quad_subdiv((x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1), (0, uz), (ux, uz), (ux, 0), (0, 0), mat_name, sx, sz)

    def add_beveled_baseboard_x(
        self, x0: float, x1: float, z_wall: float, dir_z: float,
        base_h: float = BASE_H, base_d: float = BASE_D, y_base: float = 0.0, mat_name: str = "mat_baseboard"
    ) -> None:
        u1 = abs(x1 - x0) / 0.80
        z_out = z_wall + dir_z * base_d
        z_lip = z_wall + dir_z * 0.002
        y_mid = y_base + base_h - 0.014
        y_top = y_base + base_h
        if dir_z > 0.0:
            self.add_quad((x0, y_base, z_out), (x1, y_base, z_out), (x1, y_mid, z_out), (x0, y_mid, z_out), (0, 1.0), (u1, 1.0), (u1, 0.16), (0, 0.16), mat_name)
            self.add_quad((x0, y_mid, z_out), (x1, y_mid, z_out), (x1, y_top, z_lip), (x0, y_top, z_lip), (0, 0.16), (u1, 0.16), (u1, 0.0), (0, 0.0), mat_name)
        else:
            self.add_quad((x1, y_base, z_out), (x0, y_base, z_out), (x0, y_mid, z_out), (x1, y_mid, z_out), (0, 1.0), (u1, 1.0), (u1, 0.16), (0, 0.16), mat_name)
            self.add_quad((x1, y_mid, z_out), (x0, y_mid, z_out), (x0, y_top, z_lip), (x1, y_top, z_lip), (0, 0.16), (u1, 0.16), (u1, 0.0), (0, 0.0), mat_name)

    def add_beveled_baseboard_z(
        self, z0: float, z1: float, x_wall: float, dir_x: float,
        base_h: float = BASE_H, base_d: float = BASE_D, y_base: float = 0.0, mat_name: str = "mat_baseboard"
    ) -> None:
        u1 = abs(z1 - z0) / 0.80
        x_out = x_wall + dir_x * base_d
        x_lip = x_wall + dir_x * 0.002
        y_mid = y_base + base_h - 0.014
        y_top = y_base + base_h
        if dir_x > 0.0:
            self.add_quad((x_out, y_base, z1), (x_out, y_base, z0), (x_out, y_mid, z0), (x_out, y_mid, z1), (0, 1.0), (u1, 1.0), (u1, 0.16), (0, 0.16), mat_name)
            self.add_quad((x_out, y_mid, z1), (x_out, y_mid, z0), (x_lip, y_top, z0), (x_lip, y_top, z1), (0, 0.16), (u1, 0.16), (u1, 0.0), (0, 0.0), mat_name)
        else:
            self.add_quad((x_out, y_base, z0), (x_out, y_base, z1), (x_out, y_mid, z1), (x_out, y_mid, z0), (0, 1.0), (u1, 1.0), (u1, 0.16), (0, 0.16), mat_name)
            self.add_quad((x_out, y_mid, z0), (x_out, y_mid, z1), (x_lip, y_top, z1), (x_lip, y_top, z0), (0, 0.16), (u1, 0.16), (u1, 0.0), (0, 0.0), mat_name)

    def add_bumper_rail_x(self, x0: float, x1: float, z_wall: float, dir_z: float, y_base: float = 0.0) -> None:
        """OGLevel0 chamfered horizontal yellowish-tan rub rail mounted ~22cm above floor."""
        u1 = abs(x1 - x0) / 0.90
        y0 = y_base + BUMPER_Y0
        y1 = y_base + BUMPER_Y1
        yb0 = y0 + 0.007
        yb1 = y1 - 0.007
        z_in = z_wall + dir_z * 0.001
        z_out = z_wall + dir_z * BUMPER_D
        m = "mat_bumper_rail"
        if dir_z > 0.0:
            self.add_quad((x0, y0, z_in), (x1, y0, z_in), (x1, yb0, z_out), (x0, yb0, z_out), (0, 1.0), (u1, 1.0), (u1, 0.85), (0, 0.85), m)
            self.add_quad((x0, yb0, z_out), (x1, yb0, z_out), (x1, yb1, z_out), (x0, yb1, z_out), (0, 0.85), (u1, 0.85), (u1, 0.15), (0, 0.15), m)
            self.add_quad((x0, yb1, z_out), (x1, yb1, z_out), (x1, y1, z_in), (x0, y1, z_in), (0, 0.15), (u1, 0.15), (u1, 0.0), (0, 0.0), m)
            # Clean end caps
            self.add_quad((x1, yb0, z_out), (x1, y0, z_in), (x1, y1, z_in), (x1, yb1, z_out), (0, 1), (0.1, 1), (0.1, 0), (0, 0), m)
            self.add_quad((x0, y0, z_in), (x0, yb0, z_out), (x0, yb1, z_out), (x0, y1, z_in), (0, 1), (0.1, 1), (0.1, 0), (0, 0), m)
        else:
            self.add_quad((x1, y0, z_in), (x0, y0, z_in), (x0, yb0, z_out), (x1, yb0, z_out), (0, 1.0), (u1, 1.0), (u1, 0.85), (0, 0.85), m)
            self.add_quad((x1, yb0, z_out), (x0, yb0, z_out), (x0, yb1, z_out), (x1, yb1, z_out), (0, 0.85), (u1, 0.85), (u1, 0.15), (0, 0.15), m)
            self.add_quad((x1, yb1, z_out), (x0, yb1, z_out), (x0, y1, z_in), (x1, y1, z_in), (0, 0.15), (u1, 0.15), (u1, 0.0), (0, 0.0), m)
            self.add_quad((x0, yb0, z_out), (x0, y0, z_in), (x0, y1, z_in), (x0, yb1, z_out), (0, 1), (0.1, 1), (0.1, 0), (0, 0), m)
            self.add_quad((x1, y0, z_in), (x1, yb0, z_out), (x1, yb1, z_out), (x1, y1, z_in), (0, 1), (0.1, 1), (0.1, 0), (0, 0), m)

    def add_bumper_rail_z(self, z0: float, z1: float, x_wall: float, dir_x: float, y_base: float = 0.0) -> None:
        u1 = abs(z1 - z0) / 0.90
        y0 = y_base + BUMPER_Y0
        y1 = y_base + BUMPER_Y1
        yb0 = y0 + 0.007
        yb1 = y1 - 0.007
        x_in = x_wall + dir_x * 0.001
        x_out = x_wall + dir_x * BUMPER_D
        m = "mat_bumper_rail"
        if dir_x > 0.0:
            self.add_quad((x_in, y0, z1), (x_in, y0, z0), (x_out, yb0, z0), (x_out, yb0, z1), (0, 1.0), (u1, 1.0), (u1, 0.85), (0, 0.85), m)
            self.add_quad((x_out, yb0, z1), (x_out, yb0, z0), (x_out, yb1, z0), (x_out, yb1, z1), (0, 0.85), (u1, 0.85), (u1, 0.15), (0, 0.15), m)
            self.add_quad((x_out, yb1, z1), (x_out, yb1, z0), (x_in, y1, z0), (x_in, y1, z1), (0, 0.15), (u1, 0.15), (u1, 0.0), (0, 0.0), m)
        else:
            self.add_quad((x_in, y0, z0), (x_in, y0, z1), (x_out, yb0, z1), (x_out, yb0, z0), (0, 1.0), (u1, 1.0), (u1, 0.85), (0, 0.85), m)
            self.add_quad((x_out, yb0, z0), (x_out, yb0, z1), (x_out, yb1, z1), (x_out, yb1, z0), (0, 0.85), (u1, 0.85), (u1, 0.15), (0, 0.15), m)
            self.add_quad((x_out, yb1, z0), (x_out, yb1, z1), (x_in, y1, z1), (x_in, y1, z0), (0, 0.15), (u1, 0.15), (u1, 0.0), (0, 0.0), m)

    def add_chamfered_prism(
        self, x0: float, x1: float, z0: float, z1: float, y0: float, y1: float, c: float,
        chamfer_x0: bool, chamfer_x1: bool, mat_name: str = "mat_wallpaper"
    ) -> None:
        pts: list[tuple[float, float]] = []
        if chamfer_x0:
            pts.extend([(x0, z1 - c), (x0 + c, z1)])
        else:
            pts.append((x0, z1))
        if chamfer_x1:
            pts.extend([(x1 - c, z1), (x1, z1 - c), (x1, z0 + c), (x1 - c, z0)])
        else:
            pts.extend([(x1, z1), (x1, z0)])
        if chamfer_x0:
            pts.extend([(x0 + c, z0), (x0, z0 + c)])
        else:
            pts.append((x0, z0))

        u_accum = 0.0
        v0 = (y1 - y0) / TILE_METERS
        v1 = 0.0
        n_pts = len(pts)
        seg_v = max(1, int(math.ceil((y1 - y0) / 0.35)))
        for i in range(n_pts):
            ax, az = pts[i]
            bx, bz = pts[(i + 1) % n_pts]
            seg_len = math.hypot(bx - ax, bz - az)
            if seg_len < 1e-5:
                continue
            u_next = u_accum + seg_len / TILE_METERS
            seg_u = max(1, int(math.ceil(seg_len / 0.35)))
            self.add_quad_subdiv(
                (ax, y0, az), (bx, y0, bz), (bx, y1, bz), (ax, y1, az),
                (u_accum, v0), (u_next, v0), (u_next, v1), (u_accum, v1),
                mat_name, seg_u, seg_v,
            )
            u_accum = u_next

        self.add_quad((x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (x0, y1, z0), (0, 0), (1, 0), (1, 1), (0, 1), mat_name)
        self.add_quad((x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1), (0, 0), (1, 0), (1, 1), (0, 1), mat_name)

    def add_tube(
        self, a: tuple[float, float, float], b: tuple[float, float, float],
        radius: float, sides: int, mat_name: str
    ) -> None:
        """Adds an oriented cylindrical/octagonal commercial handrail bar from a -> b (Godot coords)."""
        va = Vector(a)
        vb = Vector(b)
        axis = vb - va
        length = axis.length
        if length < 1e-5:
            return
        fwd = axis / length
        up_ref = Vector((0.0, 1.0, 0.0)) if abs(fwd.y) < 0.9 else Vector((1.0, 0.0, 0.0))
        right = fwd.cross(up_ref).normalized()
        up = right.cross(fwd).normalized()

        ring_a: list[tuple[float, float, float]] = []
        ring_b: list[tuple[float, float, float]] = []
        for i in range(sides):
            ang = (i / sides) * 2.0 * math.pi
            off = (right * math.cos(ang) + up * math.sin(ang)) * radius
            pa = va + off
            pb = vb + off
            ring_a.append((pa.x, pa.y, pa.z))
            ring_b.append((pb.x, pb.y, pb.z))

        for i in range(sides):
            ni = (i + 1) % sides
            u0, u1 = i / sides, (i + 1) / sides
            self.add_quad(
                ring_a[i], ring_a[ni], ring_b[ni], ring_b[i],
                (u0, 0.0), (u1, 0.0), (u1, length), (u0, length),
                mat_name,
            )

    def finish(
        self,
        collection: bpy.types.Collection,
        zoo_loc: tuple[float, float, float],
        downward_normals: bool = False,
    ) -> bpy.types.Object:
        mesh = bpy.data.meshes.new(self.name)
        self.bm.normal_update()
        self.bm.to_mesh(mesh)
        self.bm.free()

        if downward_normals:
            # Keep horizontal ceiling faces exact while tilting sub-2mm vertical flange/rim
            # lips ~99.99% downward so grazing overhead lights never cause 47x sub-pixel white
            # aliasing sparkles, while retaining non-degenerate MikkTSpace tangents.
            loop_normals = []
            for poly in mesh.polygons:
                fn = poly.normal
                if abs(fn.z) < 0.5:
                    n = Vector((fn.x * 0.01, fn.y * 0.01, -1.0)).normalized()
                else:
                    n = fn.copy()
                for _ in poly.loop_indices:
                    loop_normals.append(n)
            mesh.normals_split_custom_set(loop_normals)

        for mat_name in self.mat_slots:
            mesh.materials.append(self.all_mats[mat_name])

        obj = bpy.data.objects.new(self.name, mesh)
        obj.location = g2b(zoo_loc)
        collection.objects.link(obj)
        return obj


# ==============================================================================
# BUILD ALL 26 LEVEL 0 MODULAR ASSETS (14 Room 0 + 12 OG/Infinite/Stairwell)
# ==============================================================================

def _build_stairwell_480(col: bpy.types.Collection, mats: dict[str, bpy.types.Material]) -> None:
    """
    Self-contained 2x2 cell (4.80m x 4.80m) x 2-story (FLOOR_H = 3.60m, ceiling at 6.40m)
    commercial carpeted U-turn stairwell.
    Pivot (0, 0, 0) = center of 2x2 footprint at lower floor y = 0.0.
    - Lower doorway: South face (z = +2.40), West bay x in [-2.24, -0.16], y in [0.0, 2.80]
    - Upper doorway: South face (z = +2.40), East bay x in [+0.16, +2.24], y in [3.60, 6.40]
    - 10 risers x 0.18m + 10 risers x 0.18m = 3.60m exact floor-to-floor rise;
      tread depth = 0.24m (36.87 deg slope, well below player 45 deg floor_max_angle).
    """
    mb = MeshBuilder("stairwell_480", mats)
    wmat = "mat_wallpaper_plain_base"
    cmat = "mat_carpet"
    pmat = "mat_plenum_black"
    hmat = "mat_handrail"

    top_y = FLOOR_H + H          # 6.40m upper ceiling T-bar level
    plenum_top = top_y + 0.54    # 6.94m sealed plenum baffle top

    # ------------------------------------------------------------------
    # 1. AIRTIGHT OUTER ENCLOSURE WALLS (centered on +-2.40 boundaries, thick 0.32m)
    # ------------------------------------------------------------------
    # North full wall: x in [-2.56, +2.56], z in [-2.56, -2.24], y in [0.0, top_y]
    mb.add_subdiv_wall_box(-2.56, 2.56, 0.0, top_y, -2.56, -2.24, wmat)
    mb.add_box((0.0, top_y + 0.27, -2.40), (5.10, 0.54, WALL_T - 0.02), pmat, 1.0)
    mb.add_box((0.0, -0.16, -2.40), (5.10, 0.32, WALL_T - 0.02), pmat, 1.0)

    # West full wall: x in [-2.56, -2.24], z in [-2.24, +2.56], y in [0.0, top_y]
    mb.add_subdiv_wall_box(-2.56, -2.24, 0.0, top_y, -2.24, 2.56, wmat)
    mb.add_box((-2.40, top_y + 0.27, 0.16), (WALL_T - 0.02, 0.54, 4.78), pmat, 1.0)
    mb.add_box((-2.40, -0.16, 0.16), (WALL_T - 0.02, 0.32, 4.78), pmat, 1.0)

    # East full wall: x in [+2.24, +2.56], z in [-2.24, +2.56], y in [0.0, top_y]
    mb.add_subdiv_wall_box(2.24, 2.56, 0.0, top_y, -2.24, 2.56, wmat)
    mb.add_box((2.40, top_y + 0.27, 0.16), (WALL_T - 0.02, 0.54, 4.78), pmat, 1.0)
    mb.add_box((2.40, -0.16, 0.16), (WALL_T - 0.02, 0.32, 4.78), pmat, 1.0)

    # South wall (z in [+2.24, +2.56]):
    # (a) East lower solid section under upper doorway: x in [-0.16, +2.24], y in [0.0, FLOOR_H]
    mb.add_subdiv_wall_box(-0.16, 2.24, 0.0, FLOOR_H, 2.24, 2.56, wmat)
    # (b) West upper solid section above lower doorway: x in [-2.24, +0.16], y in [H, top_y]
    mb.add_subdiv_wall_box(-2.24, 0.16, H, top_y, 2.24, 2.56, wmat)
    # (c) Upper plenum seal across full South wall (raised +0.025m above ceiling so NEVER visible from stairwell!)
    mb.add_box((0.0, top_y + 0.295, 2.40), (5.10, 0.54, WALL_T - 0.02), pmat, 1.0)
    mb.add_box((1.04, -0.16, 2.40), (2.40, 0.32, WALL_T - 0.02), pmat, 1.0)
    # Crisp ceiling soffit quads bridging the 0.32m wall thickness over BOTH doorways (zero black ceiling gaps!)
    mb.add_quad((0.16, top_y, 2.24), (2.24, top_y, 2.24), (2.24, top_y, 2.56), (0.16, top_y, 2.56), (0, 0), (1, 0), (1, 0.25), (0, 0.25), "mat_ceiling_tile")
    mb.add_quad((-2.24, H, 2.24), (-0.16, H, 2.24), (-0.16, H, 2.56), (-2.24, H, 2.56), (0, 0), (1, 0), (1, 0.25), (0, 0.25), "mat_ceiling_tile")

    # Exterior pale baseboards & bumper rails on BOTH floors (y = 0 and y = FLOOR_H) so outside blends seamlessly!
    for y_fl in (0.0, FLOOR_H):
        # North outer face (-Z): meet the lobby panels flush at both ends.
        mb.add_beveled_baseboard_x(-2.56, 2.56, -2.56, -1.0, PALE_BASE_H, PALE_BASE_D, y_fl, "mat_baseboard_pale")
        mb.add_bumper_rail_x(-2.56, 2.56, -2.56, -1.0, y_fl)
        # West outer face (-X)
        mb.add_beveled_baseboard_z(-2.56, 2.56, -2.56, -1.0, PALE_BASE_H, PALE_BASE_D, y_fl, "mat_baseboard_pale")
        mb.add_bumper_rail_z(-2.50, 2.50, -2.56, -1.0, y_fl)
        # East outer face (+X)
        mb.add_beveled_baseboard_z(-2.56, 2.56, 2.56, 1.0, PALE_BASE_H, PALE_BASE_D, y_fl, "mat_baseboard_pale")
        mb.add_bumper_rail_z(-2.50, 2.50, 2.56, 1.0, y_fl)
        # Ceiling edge trim on outside faces
        mb.add_box((0.0, y_fl + H - TRIM_H * 0.5, -2.56 - TRIM_D * 0.5), (5.12, TRIM_H, TRIM_D), "mat_tbar", 0.5)
        mb.add_box((-2.56 - TRIM_D * 0.5, y_fl + H - TRIM_H * 0.5, 0.0), (TRIM_D, TRIM_H, 5.12), "mat_tbar", 0.5)
        mb.add_box((2.56 + TRIM_D * 0.5, y_fl + H - TRIM_H * 0.5, 0.0), (TRIM_D, TRIM_H, 5.12), "mat_tbar", 0.5)

    # South outer trim on closed halves
    mb.add_beveled_baseboard_x(-0.16, 2.56, 2.56, 1.0, PALE_BASE_H, PALE_BASE_D, 0.0, "mat_baseboard_pale")
    mb.add_bumper_rail_x(-0.12, 2.50, 2.56, 1.0, 0.0)
    mb.add_box((0.0, H - TRIM_H * 0.5, 2.56 + TRIM_D * 0.5), (5.12, TRIM_H, TRIM_D), "mat_tbar", 0.5)

    mb.add_beveled_baseboard_x(-2.56, 0.16, 2.56, 1.0, PALE_BASE_H, PALE_BASE_D, FLOOR_H, "mat_baseboard_pale")
    mb.add_bumper_rail_x(-2.50, 0.12, 2.56, 1.0, FLOOR_H)
    mb.add_box((0.0, FLOOR_H + H - TRIM_H * 0.5, 2.56 + TRIM_D * 0.5), (5.12, TRIM_H, TRIM_D), "mat_tbar", 0.5)

    # ------------------------------------------------------------------
    # 2. CENTER DIVIDING WALL & UPPER GUARD PARAPET (x in [-0.16, +0.16], z in [-1.00, +2.24])
    # ------------------------------------------------------------------
    # Solid lower/mid core supporting upper landing + separating flights, rising to parapet height 4.65m!
    parapet_y = FLOOR_H + 1.05  # 4.65m (1.05m commercial code guardrail above upper floor)
    # South segment (z in [+1.40, +2.24]): full parapet height 4.65m
    mb.add_subdiv_wall_box(-0.16, 0.16, 0.0, parapet_y, 1.40, 2.24, wmat)
    # Sloped/stepped center wall alongside flights (z in [-1.00, +1.40]): cleanly rises to parapet_y
    mb.add_subdiv_wall_box(-0.16, 0.16, 0.0, parapet_y, -1.00, 1.40, wmat)
    # Clean wooden/pale cap rail along top of center parapet (y = 4.65 .. 4.70)
    mb.add_box((0.0, parapet_y + 0.024, 0.62), (0.36, 0.048, 3.28), "mat_bumper_rail", 0.9)

    # ------------------------------------------------------------------
    # 3. CARPETED FLOORS, 20 CRISP STEPS (2 FLIGHTS x 10 RISERS), LANDINGS & SEALED UNDERSTRUCTURE
    # ------------------------------------------------------------------
    # Lower entry vestibule floor (x in [-2.24, -0.16], z in [+1.40, +2.56], y = 0.0)
    mb.add_quad((-2.24, 0.0, 2.56), (-0.16, 0.0, 2.56), (-0.16, 0.0, 1.40), (-2.24, 0.0, 1.40), (0, 1), (1, 1), (1, 0), (0, 0), cmat)
    # Solid lower subfloor slab across entire 4.80x4.80 footprint so zero light leaks from floor below
    mb.add_box((0.0, -0.161, 0.0), (4.80, 0.32, 4.80), pmat, 1.0)

    # Lower Flight (West bay x in [-2.24, -0.16], climbing North from z=+1.40 to z=-1.00, y: 0.0 -> 1.80)
    riser_h = 0.18
    tread_d = 0.24
    for k in range(10):
        y_lo = k * riser_h
        y_hi = (k + 1) * riser_h
        z_front = 1.40 - k * tread_d
        z_back = z_front - tread_d
        # Vertical carpeted riser facing +Z (toward ascending walker)
        mb.add_quad(
            (-2.24, y_lo, z_front), (-0.16, y_lo, z_front),
            (-0.16, y_hi, z_front), (-2.24, y_hi, z_front),
            (0, 0.2), (1.7, 0.2), (1.7, 0), (0, 0), cmat,
        )
        # Horizontal carpeted tread facing +Y
        mb.add_quad(
            (-2.24, y_hi, z_front), (-0.16, y_hi, z_front),
            (-0.16, y_hi, z_back), (-2.24, y_hi, z_back),
            (0, 0.2), (1.7, 0.2), (1.7, 0), (0, 0), cmat,
        )
        # Solid plenum backing inset 15mm behind carpet riser & tread (ZERO coplanar Z-fighting!)
        if y_hi > 0.025:
            mb.add_box((-1.20, (y_hi - 0.015) * 0.5, (z_front - 0.015 + z_back) * 0.5), (2.04, y_hi - 0.015, tread_d - 0.015), pmat, 1.0)

    # Mid-Landing (full interior width x in [-2.24, +2.24], z in [-2.24, -1.00], y = 1.80)
    mb.add_quad((-2.24, 1.80, -1.00), (2.24, 1.80, -1.00), (2.24, 1.80, -2.24), (-2.24, 1.80, -2.24), (0, 1), (3.7, 1), (3.7, 0), (0, 0), cmat)
    mb.add_box((0.0, 0.89, -1.62), (4.44, 1.78, 1.22), pmat, 1.0)

    # Upper Flight (East bay x in [+0.16, +2.24], climbing South from z=-1.00 to z=+1.40, y: 1.80 -> 3.60)
    for k in range(10):
        y_lo = 1.80 + k * riser_h
        y_hi = 1.80 + (k + 1) * riser_h
        z_front = -1.00 + k * tread_d
        z_back = z_front + tread_d
        # Vertical carpeted riser facing -Z (toward ascending walker)
        mb.add_quad(
            (2.24, y_lo, z_front), (0.16, y_lo, z_front),
            (0.16, y_hi, z_front), (2.24, y_hi, z_front),
            (0, 0.2), (1.7, 0.2), (1.7, 0), (0, 0), cmat,
        )
        # Horizontal carpeted tread facing +Y
        mb.add_quad(
            (0.16, y_hi, z_back), (2.24, y_hi, z_back),
            (2.24, y_hi, z_front), (0.16, y_hi, z_front),
            (0, 0.2), (1.7, 0.2), (1.7, 0), (0, 0), cmat,
        )
        # Solid sealed cavity inset 15mm behind carpet riser & tread (ZERO coplanar Z-fighting!)
        mb.add_box((1.20, (y_hi - 0.015) * 0.5, (z_front + 0.015 + z_back) * 0.5), (2.04, y_hi - 0.015, tread_d - 0.015), pmat, 1.0)

    # Upper Exit Landing (East bay x in [+0.16, +2.24], z in [+1.40, +2.56], y = 3.60)
    mb.add_quad((0.16, FLOOR_H, 2.56), (2.24, FLOOR_H, 2.56), (2.24, FLOOR_H, 1.40), (0.16, FLOOR_H, 1.40), (0, 1), (1.7, 1), (1.7, 0), (0, 0), cmat)
    # Sealed structural core beneath upper exit landing (inset 15mm below carpet)
    mb.add_box((1.20, (FLOOR_H - 0.015) * 0.5, 1.98), (2.04, FLOOR_H - 0.015, 1.14), pmat, 1.0)

    # Interior pale baseboard trim along landings & vestibules
    mb.add_beveled_baseboard_z(1.40, 2.24, -2.24, 1.0, PALE_BASE_H, PALE_BASE_D, 0.0, "mat_baseboard_pale")
    mb.add_beveled_baseboard_z(1.40, 2.24, -0.16, -1.0, PALE_BASE_H, PALE_BASE_D, 0.0, "mat_baseboard_pale")
    mb.add_beveled_baseboard_x(-2.24, 2.24, -2.24, 1.0, PALE_BASE_H, PALE_BASE_D, 1.80, "mat_baseboard_pale")
    mb.add_beveled_baseboard_z(-2.24, -1.00, -2.24, 1.0, PALE_BASE_H, PALE_BASE_D, 1.80, "mat_baseboard_pale")
    mb.add_beveled_baseboard_z(-2.24, -1.00, 2.24, -1.0, PALE_BASE_H, PALE_BASE_D, 1.80, "mat_baseboard_pale")
    mb.add_beveled_baseboard_z(1.40, 2.24, 2.24, -1.0, PALE_BASE_H, PALE_BASE_D, FLOOR_H, "mat_baseboard_pale")
    mb.add_beveled_baseboard_z(1.40, 2.24, 0.16, 1.0, PALE_BASE_H, PALE_BASE_D, FLOOR_H, "mat_baseboard_pale")

    # ------------------------------------------------------------------
    # 4. MINIMALIST COMMERCIAL WALL-MOUNTED TUBULAR HANDRAILS (mat_handrail)
    # ------------------------------------------------------------------
    hr_r = 0.020
    hr_h = 0.90  # height above pitch line / landing
    # Lower flight West wall handrail (x = -2.24 + 0.075 = -2.165)
    mb.add_tube((-2.165, hr_h, 1.80), (-2.165, hr_h, 1.40), hr_r, 8, hmat)
    mb.add_tube((-2.165, hr_h, 1.40), (-2.165, 1.80 + hr_h, -1.00), hr_r, 8, hmat)
    mb.add_tube((-2.165, 1.80 + hr_h, -1.00), (-2.165, 1.80 + hr_h, -1.90), hr_r, 8, hmat)
    # Lower flight center wall handrail (x = -0.16 - 0.075 = -0.235)
    mb.add_tube((-0.235, hr_h, 1.80), (-0.235, hr_h, 1.40), hr_r, 8, hmat)
    mb.add_tube((-0.235, hr_h, 1.40), (-0.235, 1.80 + hr_h, -0.92), hr_r, 8, hmat)
    # Mid-landing North wall handrail (z = -2.24 + 0.075 = -2.165)
    mb.add_tube((-1.90, 1.80 + hr_h, -2.165), (1.90, 1.80 + hr_h, -2.165), hr_r, 8, hmat)
    # Upper flight East wall handrail (x = +2.24 - 0.075 = +2.165)
    mb.add_tube((2.165, 1.80 + hr_h, -1.90), (2.165, 1.80 + hr_h, -1.00), hr_r, 8, hmat)
    mb.add_tube((2.165, 1.80 + hr_h, -1.00), (2.165, FLOOR_H + hr_h, 1.40), hr_r, 8, hmat)
    mb.add_tube((2.165, FLOOR_H + hr_h, 1.40), (2.165, FLOOR_H + hr_h, 1.90), hr_r, 8, hmat)
    # Upper flight center wall handrail (x = +0.16 + 0.075 = +0.235)
    mb.add_tube((0.235, 1.80 + hr_h, -0.92), (0.235, FLOOR_H + hr_h, 1.40), hr_r, 8, hmat)
    mb.add_tube((0.235, FLOOR_H + hr_h, 1.40), (0.235, FLOOR_H + hr_h, 1.90), hr_r, 8, hmat)

    # Clean commercial wall-return elbows so handrail ends tuck crisply into walls
    return_pts = [
        ((-2.165, hr_h, 1.80), (-2.24, hr_h, 1.80)),
        ((-2.165, 1.80 + hr_h, -1.90), (-2.24, 1.80 + hr_h, -1.90)),
        ((-0.235, hr_h, 1.80), (-0.16, hr_h, 1.80)),
        ((-0.235, 1.80 + hr_h, -0.92), (-0.16, 1.80 + hr_h, -0.92)),
        ((-1.90, 1.80 + hr_h, -2.165), (-1.90, 1.80 + hr_h, -2.24)),
        ((1.90, 1.80 + hr_h, -2.165), (1.90, 1.80 + hr_h, -2.24)),
        ((2.165, 1.80 + hr_h, -1.90), (2.24, 1.80 + hr_h, -1.90)),
        ((2.165, FLOOR_H + hr_h, 1.90), (2.24, FLOOR_H + hr_h, 1.90)),
        ((0.235, 1.80 + hr_h, -0.92), (0.16, 1.80 + hr_h, -0.92)),
        ((0.235, FLOOR_H + hr_h, 1.90), (0.16, FLOOR_H + hr_h, 1.90)),
    ]
    for pa, pb in return_pts:
        mb.add_tube(pa, pb, hr_r, 8, hmat)

    # Subtle cylindrical wall standoff brackets for handrails
    bracket_pts = [
        ((-2.24, hr_h - 0.03, 1.55), (-2.165, hr_h - 0.03, 1.55)),
        ((-2.24, 0.90 + hr_h - 0.03, 0.20), (-2.165, 0.90 + hr_h - 0.03, 0.20)),
        ((-2.24, 1.80 + hr_h - 0.03, -1.15), (-2.165, 1.80 + hr_h - 0.03, -1.15)),
        ((-0.16, hr_h - 0.03, 1.55), (-0.235, hr_h - 0.03, 1.55)),
        ((-0.16, 0.90 + hr_h - 0.03, 0.20), (-0.235, 0.90 + hr_h - 0.03, 0.20)),
        ((-1.20, 1.80 + hr_h - 0.03, -2.24), (-1.20, 1.80 + hr_h - 0.03, -2.165)),
        ((1.20, 1.80 + hr_h - 0.03, -2.24), (1.20, 1.80 + hr_h - 0.03, -2.165)),
        ((2.24, 1.80 + hr_h - 0.03, -1.15), (2.165, 1.80 + hr_h - 0.03, -1.15)),
        ((2.24, 2.70 + hr_h - 0.03, 0.20), (2.165, 2.70 + hr_h - 0.03, 0.20)),
        ((2.24, FLOOR_H + hr_h - 0.03, 1.55), (2.165, FLOOR_H + hr_h - 0.03, 1.55)),
        ((0.16, 2.70 + hr_h - 0.03, 0.20), (0.235, 2.70 + hr_h - 0.03, 0.20)),
        ((0.16, FLOOR_H + hr_h - 0.03, 1.55), (0.235, FLOOR_H + hr_h - 0.03, 1.55)),
    ]
    for pa, pb in bracket_pts:
        mb.add_tube(pa, pb, 0.010, 6, hmat)

    # Interior ceiling trim at top_y = 6.40m around full upper perimeter
    mb.add_box((0.0, top_y - TRIM_H * 0.5, -2.24 + TRIM_D * 0.5), (4.48, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((0.0, top_y - TRIM_H * 0.5, 2.24 - TRIM_D * 0.5), (4.48, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((-2.24 + TRIM_D * 0.5, top_y - TRIM_H * 0.5, 0.0), (TRIM_D, TRIM_H, 4.48), "mat_tbar", 0.5)
    mb.add_box((2.24 - TRIM_D * 0.5, top_y - TRIM_H * 0.5, 0.0), (TRIM_D, TRIM_H, 4.48), "mat_tbar", 0.5)

    mb.finish(col, (14.5, 0.0, 12.0))


def build_all_modules(col: bpy.types.Collection, mats: dict[str, bpy.types.Material]) -> None:
    hl, ht = WALL_L * 0.5, HALF_T
    u_max, v_bot, u_side = WALL_L / TILE_METERS, H / TILE_METERS, WALL_T / TILE_METERS

    # ==========================================================================
    # PART 1: PRESERVED ROOM 0 ARCHIVE MODULES (14 assets)
    # ==========================================================================
    # 1. wall_240
    mb = MeshBuilder("wall_240", mats)
    mb.add_quad_subdiv((-hl, 0, ht), (hl, 0, ht), (hl, H, ht), (-hl, H, ht), (0, v_bot), (u_max, v_bot), (u_max, 0), (0, 0), "mat_wallpaper", 8, 8)
    mb.add_quad_subdiv((hl, 0, -ht), (-hl, 0, -ht), (-hl, H, -ht), (hl, H, -ht), (0, v_bot), (u_max, v_bot), (u_max, 0), (0, 0), "mat_wallpaper", 8, 8)
    mb.add_quad_subdiv((hl, 0, ht), (hl, 0, -ht), (hl, H, -ht), (hl, H, ht), (0, v_bot), (u_side, v_bot), (u_side, 0), (0, 0), "mat_wallpaper", 2, 8)
    mb.add_quad_subdiv((-hl, 0, -ht), (-hl, 0, ht), (-hl, H, ht), (-hl, H, -ht), (0, v_bot), (u_side, v_bot), (u_side, 0), (0, 0), "mat_wallpaper", 2, 8)
    mb.add_quad_subdiv((-hl, H, ht), (hl, H, ht), (hl, H, -ht), (-hl, H, -ht), (0, 0), (u_max, 0), (u_max, u_side), (0, u_side), "mat_wallpaper", 8, 2)
    mb.add_quad_subdiv((-hl, 0, -ht), (hl, 0, -ht), (hl, 0, ht), (-hl, 0, ht), (0, 0), (u_max, 0), (u_max, u_side), (0, u_side), "mat_wallpaper", 8, 2)
    mb.add_beveled_baseboard_x(-hl, hl, ht, 1.0)
    mb.add_beveled_baseboard_x(-hl, hl, -ht, -1.0)
    mb.add_box((0, H - TRIM_H * 0.5, ht + TRIM_D * 0.5), (WALL_L, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((0, H - TRIM_H * 0.5, -ht - TRIM_D * 0.5), (WALL_L, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((0, H + 0.27, 0), (WALL_L, 0.58, WALL_T - 0.012), "mat_plenum_black", 1.0)
    mb.add_box((0, -0.11, 0), (WALL_L, 0.20, WALL_T - 0.02), "mat_plenum_black", 1.0)
    mb.finish(col, (0.0, 0.0, 0.0))

    # 2. wall_endcap
    mb = MeshBuilder("wall_endcap", mats)
    mb.add_chamfered_prism(0.0, HALF_T, -ht, ht, 0.0, H, 0.005, False, True, "mat_wallpaper")
    mb.add_beveled_baseboard_x(0.0, HALF_T + BASE_D, ht, 1.0)
    mb.add_beveled_baseboard_x(0.0, HALF_T + BASE_D, -ht, -1.0)
    mb.add_beveled_baseboard_z(-ht - BASE_D, ht + BASE_D, HALF_T, 1.0)
    mb.add_box((HALF_T * 0.5 + TRIM_D * 0.5, H - TRIM_H * 0.5, ht + TRIM_D * 0.5), (HALF_T + TRIM_D, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((HALF_T * 0.5 + TRIM_D * 0.5, H - TRIM_H * 0.5, -ht - TRIM_D * 0.5), (HALF_T + TRIM_D, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((HALF_T + TRIM_D * 0.5, H - TRIM_H * 0.5, 0.0), (TRIM_D, TRIM_H, WALL_T + TRIM_D * 2.0), "mat_tbar", 0.5)
    mb.add_box(((HALF_T - 0.008) * 0.5, H + 0.27, 0.0), (HALF_T - 0.008, 0.58, WALL_T - 0.016), "mat_plenum_black", 1.0)
    mb.finish(col, (3.2, 0.0, 0.0))

    # 3. wall_corner_seal
    mb = MeshBuilder("wall_corner_seal", mats)
    mb.add_box((0.0, H * 0.5, 0.0), (WALL_T, H + 0.35, WALL_T), "mat_plenum_black", 1.0)
    mb.finish(col, (4.8, 0.0, 0.0))

    # 4. pillar_48
    mb = MeshBuilder("pillar_48", mats)
    hw = PILLAR_W * 0.5
    mb.add_chamfered_prism(-hw, hw, -hw, hw, 0.0, H, 0.006, True, True, "mat_wallpaper")
    mb.add_beveled_baseboard_x(-hw - BASE_D, hw + BASE_D, hw, 1.0)
    mb.add_beveled_baseboard_x(-hw - BASE_D, hw + BASE_D, -hw, -1.0)
    mb.add_beveled_baseboard_z(-hw - BASE_D, hw + BASE_D, hw, 1.0)
    mb.add_beveled_baseboard_z(-hw - BASE_D, hw + BASE_D, -hw, -1.0)
    outer = PILLAR_W + TRIM_D * 2.0
    mb.add_box((0, H - TRIM_H * 0.5, hw + TRIM_D * 0.5), (outer, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((0, H - TRIM_H * 0.5, -hw - TRIM_D * 0.5), (outer, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((hw + TRIM_D * 0.5, H - TRIM_H * 0.5, 0), (TRIM_D, TRIM_H, PILLAR_W), "mat_tbar", 0.5)
    mb.add_box((-hw - TRIM_D * 0.5, H - TRIM_H * 0.5, 0), (TRIM_D, TRIM_H, PILLAR_W), "mat_tbar", 0.5)
    mb.add_box((0, H + 0.27, 0), (PILLAR_W - 0.02, 0.58, PILLAR_W - 0.02), "mat_plenum_black", 1.0)
    mb.finish(col, (6.5, 0.0, 0.0))

    # 5. wall_outlet
    mb = MeshBuilder("wall_outlet", mats)
    w, h_o, d, bev = 0.074, 0.118, 0.008, 0.004
    hwo, hho = w * 0.5, h_o * 0.5
    mb.add_quad((-hwo + bev, -hho + bev, d), (hwo - bev, -hho + bev, d), (hwo - bev, hho - bev, d), (-hwo + bev, hho - bev, d), (0.05, 0.95), (0.95, 0.95), (0.95, 0.05), (0.05, 0.05), "mat_outlet")
    mb.add_quad((-hwo + bev, hho - bev, d), (hwo - bev, hho - bev, d), (hwo, hho, 0), (-hwo, hho, 0), (0.05, 0.05), (0.95, 0.05), (1, 0), (0, 0), "mat_outlet")
    mb.add_quad((-hwo, -hho, 0), (hwo, -hho, 0), (hwo - bev, -hho + bev, d), (-hwo + bev, -hho + bev, d), (0, 1), (1, 1), (0.95, 0.95), (0.05, 0.95), "mat_outlet")
    mb.add_quad((hwo - bev, -hho + bev, d), (hwo, -hho, 0), (hwo, hho, 0), (hwo - bev, hho - bev, d), (0.95, 0.95), (1, 1), (1, 0), (0.95, 0.05), "mat_outlet")
    mb.add_quad((-hwo, -hho, 0), (-hwo + bev, -hho + bev, d), (-hwo + bev, hho - bev, d), (-hwo, hho, 0), (0, 1), (0.05, 0.95), (0.05, 0.05), (0, 0), "mat_outlet")
    mb.finish(col, (8.0, 0.5, 0.0))

    # 6. floor_240
    mb = MeshBuilder("floor_240", mats)
    hx = hz = WALL_L * 0.5
    uv_f = WALL_L / TILE_METERS
    mb.add_quad((-hx, 0, hz), (hx, 0, hz), (hx, 0, -hz), (-hx, 0, -hz), (0, uv_f), (uv_f, uv_f), (uv_f, 0), (0, 0), "mat_carpet")
    mb.add_box((0, -0.161, 0), (WALL_L, 0.32, WALL_L), "mat_plenum_black", 1.0)
    mb.finish(col, (0.0, 0.0, 3.6))

    # 7. ceiling_tbar_240 (physical 22mm x 3.8mm recessed painted off-white commercial T-bar!)
    mb = MeshBuilder("ceiling_tbar_240", mats)
    flange_w, flange_h, web_w, web_h = 0.022, 0.0038, 0.005, 0.024
    for ix in range(5):
        xp = -1.2 + ix * 0.60
        fw = flange_w if (0 < ix < 4) else flange_w * 0.5
        xs = fw * 0.5 if ix == 0 else (-fw * 0.5 if ix == 4 else 0.0)
        mb.add_tbar_box((xp + xs, flange_h * 0.5, 0), (fw, flange_h, WALL_L))
        mb.add_tbar_box((xp + xs, flange_h + web_h * 0.5, 0), (web_w, web_h, WALL_L))
    for iz in range(3):
        zp = -1.2 + iz * 1.20
        fw = flange_w if iz == 1 else flange_w * 0.5
        zs = fw * 0.5 if iz == 0 else (-fw * 0.5 if iz == 2 else 0.0)
        mb.add_tbar_box((0, flange_h * 0.5, zp + zs), (WALL_L, flange_h, fw))
        mb.add_tbar_box((0, flange_h + web_h * 0.5, zp + zs), (WALL_L, web_h, web_w))
    mb.finish(col, (3.6, 0.0, 3.6), downward_normals=True)

    # 8. ceiling_tbar_centered_240
    mb = MeshBuilder("ceiling_tbar_centered_240", mats)
    for ix in range(5):
        xp = -1.2 + ix * 0.60
        fw = flange_w if (0 < ix < 4) else flange_w * 0.5
        xs = fw * 0.5 if ix == 0 else (-fw * 0.5 if ix == 4 else 0.0)
        mb.add_tbar_box((xp + xs, flange_h * 0.5, 0), (fw, flange_h, WALL_L))
        mb.add_tbar_box((xp + xs, flange_h + web_h * 0.5, 0), (web_w, web_h, WALL_L))
    for iz in (0, 2):
        zp = -1.2 + iz * 1.20
        fw = flange_w * 0.5
        zs = fw * 0.5 if iz == 0 else -fw * 0.5
        mb.add_tbar_box((0, flange_h * 0.5, zp + zs), (WALL_L, flange_h, fw))
        mb.add_tbar_box((0, flange_h + web_h * 0.5, zp + zs), (WALL_L, web_h, web_w))
    mb.add_tbar_box((-0.90, flange_h * 0.5, 0), (0.60, flange_h, flange_w))
    mb.add_tbar_box((-0.90, flange_h + web_h * 0.5, 0), (0.60, web_h, web_w))
    mb.add_tbar_box((0.60, flange_h * 0.5, 0), (1.20, flange_h, flange_w))
    mb.add_tbar_box((0.60, flange_h + web_h * 0.5, 0), (1.20, web_h, web_w))
    for z_tr in (-0.60, 0.60):
        mb.add_tbar_box((-0.30, flange_h * 0.5, z_tr), (0.60, flange_h, flange_w))
        mb.add_tbar_box((-0.30, flange_h + web_h * 0.5, z_tr), (0.60, web_h, web_w))
    mb.finish(col, (7.2, 0.0, 3.6), downward_normals=True)

    # 9. ceiling_plenum_240
    mb = MeshBuilder("ceiling_plenum_240", mats)
    mb.add_box((0, 0.26 + 0.175, 0), (WALL_L, 0.35, WALL_L), "mat_plenum_black", 1.0)
    mb.finish(col, (10.8, 0.0, 3.6))

    # 10 & 11. ceiling_tile_60x120 & ceiling_tile_60x60
    # Half-tile shifts U into [2, 3] (wraps seamlessly with repeat_enable while tagging 60x60 for exact 4-edge recess AO!)
    for name, sx, sz, u_off, v_max, zx in (
        ("ceiling_tile_60x120", 0.592, 1.192, 0.0, 1.0, 0.0),
        ("ceiling_tile_60x60", 0.592, 0.592, 2.0, 0.5, 1.8),
    ):
        mb = MeshBuilder(name, mats)
        th = 0.018
        hxt, hzt = sx * 0.5, sz * 0.5
        u0, u1 = u_off, u_off + 1.0
        mb.add_quad((-hxt, 0, -hzt), (hxt, 0, -hzt), (hxt, 0, hzt), (-hxt, 0, hzt), (u0, 0), (u1, 0), (u1, v_max), (u0, v_max), "mat_ceiling_tile")
        mb.add_quad((-hxt, th, hzt), (hxt, th, hzt), (hxt, th, -hzt), (-hxt, th, -hzt), (u0, 0), (u1, 0), (u1, v_max), (u0, v_max), "mat_ceiling_tile")
        mb.add_quad((-hxt, 0, hzt), (hxt, 0, hzt), (hxt, th, hzt), (-hxt, th, hzt), (u0, 0), (u1, 0), (u1, 0.05), (u0, 0.05), "mat_ceiling_tile")
        mb.add_quad((hxt, 0, -hzt), (-hxt, 0, -hzt), (-hxt, th, -hzt), (hxt, th, -hzt), (u0, 0), (u1, 0), (u1, 0.05), (u0, 0.05), "mat_ceiling_tile")
        mb.add_quad((hxt, 0, hzt), (hxt, 0, -hzt), (hxt, th, -hzt), (hxt, th, hzt), (u0, 0), (u1, 0), (u1, 0.05), (u0, 0.05), "mat_ceiling_tile")
        mb.add_quad((-hxt, 0, -hzt), (-hxt, 0, hzt), (-hxt, th, hzt), (-hxt, th, -hzt), (u0, 0), (u1, 0), (u1, 0.05), (u0, 0.05), "mat_ceiling_tile")
        mb.finish(col, (zx, 0.0, 6.8))

    # 12. troffer_housing (physical ~12.5mm recessed painted commercial white troffer bezel + inner diffuser retainer!)
    mb = MeshBuilder("troffer_housing", mats)
    sx, sz, fw, fh = 0.586, 1.186, 0.016, 0.0125
    hxt, hzt = sx * 0.5, sz * 0.5
    mb.add_tbar_box((-hxt + fw * 0.5, fh * 0.5, 0), (fw, fh, sz))
    mb.add_tbar_box((hxt - fw * 0.5, fh * 0.5, 0), (fw, fh, sz))
    mb.add_tbar_box((0, fh * 0.5, -hzt + fw * 0.5), (sx - fw * 2.0, fh, fw))
    mb.add_tbar_box((0, fh * 0.5, hzt - fw * 0.5), (sx - fw * 2.0, fh, fw))
    # Subtle stepped inner retainer lip framing the recessed acrylic lens at Y=11.5mm
    lip_w, lip_h, lip_y = 0.006, 0.0022, fh - 0.0011
    ixt, izt = hxt - fw, hzt - fw
    mb.add_tbar_box((-ixt + lip_w * 0.5, lip_y, 0), (lip_w, lip_h, izt * 2.0))
    mb.add_tbar_box((ixt - lip_w * 0.5, lip_y, 0), (lip_w, lip_h, izt * 2.0))
    mb.add_tbar_box((0, lip_y, -izt + lip_w * 0.5), (ixt * 2.0 - lip_w * 2.0, lip_h, lip_w))
    mb.add_tbar_box((0, lip_y, izt - lip_w * 0.5), (ixt * 2.0 - lip_w * 2.0, lip_h, lip_w))
    mb.add_tbar_box((0, 0.056, 0), (sx, 0.014, sz), side_uv_v=0.0)
    mb.finish(col, (3.6, 0.0, 6.8), downward_normals=True)

    # 13, 14, 15. troffer diffusers (lit, unlit, aged) — tucked 2mm behind inner bezel opening
    hxd, hzd = 0.558 * 0.5, 1.158 * 0.5
    for d_name, d_mat, dx in (
        ("troffer_diffuser", "mat_troffer_lit", 5.4),
        ("troffer_diffuser_unlit", "mat_troffer_unlit", 6.6),
        ("troffer_diffuser_aged", "mat_troffer_aged", 7.8),
    ):
        mb = MeshBuilder(d_name, mats)
        mb.add_quad((-hxd, 0, -hzd), (hxd, 0, -hzd), (hxd, 0, hzd), (-hxd, 0, hzd), (0, 0), (1, 0), (1, 1), (0, 1), d_mat)
        mb.finish(col, (dx, 0.0, 6.8))

    # ==========================================================================
    # PART 2: NEW OG LEVEL 0 HYBRID ARCHITECTURAL KIT & MULTI-FLOOR STAIRWELL
    # ==========================================================================

    # 16. wall_og_bumper_240 (OGLevel0 partition: wallpaper straight to carpet + 22cm bumper rail)
    mb = MeshBuilder("wall_og_bumper_240", mats)
    mb.add_quad_subdiv((-hl, 0, ht), (hl, 0, ht), (hl, H, ht), (-hl, H, ht), (0, v_bot), (u_max, v_bot), (u_max, 0), (0, 0), "mat_wallpaper_arrow", 8, 8)
    mb.add_quad_subdiv((hl, 0, -ht), (-hl, 0, -ht), (-hl, H, -ht), (hl, H, -ht), (0, v_bot), (u_max, v_bot), (u_max, 0), (0, 0), "mat_wallpaper_arrow", 8, 8)
    mb.add_quad_subdiv((hl, 0, ht), (hl, 0, -ht), (hl, H, -ht), (hl, H, ht), (0, v_bot), (u_side, v_bot), (u_side, 0), (0, 0), "mat_wallpaper_arrow", 2, 8)
    mb.add_quad_subdiv((-hl, 0, -ht), (-hl, 0, ht), (-hl, H, ht), (-hl, H, -ht), (0, v_bot), (u_side, v_bot), (u_side, 0), (0, 0), "mat_wallpaper_arrow", 2, 8)
    mb.add_quad_subdiv((-hl, H, ht), (hl, H, ht), (hl, H, -ht), (-hl, H, -ht), (0, 0), (u_max, 0), (u_max, u_side), (0, u_side), "mat_wallpaper_arrow", 8, 2)
    mb.add_quad_subdiv((-hl, 0, -ht), (hl, 0, -ht), (hl, 0, ht), (-hl, 0, ht), (0, 0), (u_max, 0), (u_max, u_side), (0, u_side), "mat_wallpaper_arrow", 8, 2)
    mb.add_bumper_rail_x(-hl, hl, ht, 1.0)
    mb.add_bumper_rail_x(-hl, hl, -ht, -1.0)
    mb.add_box((0, H - TRIM_H * 0.5, ht + TRIM_D * 0.5), (WALL_L, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((0, H - TRIM_H * 0.5, -ht - TRIM_D * 0.5), (WALL_L, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((0, H + 0.27, 0), (WALL_L, 0.58, WALL_T - 0.012), "mat_plenum_black", 1.0)
    mb.add_box((0, -0.115, 0), (WALL_L, 0.27, WALL_T - 0.012), "mat_plenum_black", 1.0)
    mb.finish(col, (0.0, 0.0, 10.4))

    # 17. wall_og_corridor_240 (OG perimeter/corridor wall: pale beige low baseboard + bumper rail)
    mb = MeshBuilder("wall_og_corridor_240", mats)
    mb.add_quad_subdiv((-hl, 0, ht), (hl, 0, ht), (hl, H, ht), (-hl, H, ht), (0, v_bot), (u_max, v_bot), (u_max, 0), (0, 0), "mat_wallpaper_plain_base", 8, 8)
    mb.add_quad_subdiv((hl, 0, -ht), (-hl, 0, -ht), (-hl, H, -ht), (hl, H, -ht), (0, v_bot), (u_max, v_bot), (u_max, 0), (0, 0), "mat_wallpaper_plain_base", 8, 8)
    mb.add_quad_subdiv((hl, 0, ht), (hl, 0, -ht), (hl, H, -ht), (hl, H, ht), (0, v_bot), (u_side, v_bot), (u_side, 0), (0, 0), "mat_wallpaper_plain_base", 2, 8)
    mb.add_quad_subdiv((-hl, 0, -ht), (-hl, 0, ht), (-hl, H, ht), (-hl, H, -ht), (0, v_bot), (u_side, v_bot), (u_side, 0), (0, 0), "mat_wallpaper_plain_base", 2, 8)
    mb.add_quad_subdiv((-hl, H, ht), (hl, H, ht), (hl, H, -ht), (-hl, H, -ht), (0, 0), (u_max, 0), (u_max, u_side), (0, u_side), "mat_wallpaper_plain_base", 8, 2)
    mb.add_quad_subdiv((-hl, 0, -ht), (hl, 0, -ht), (hl, 0, ht), (-hl, 0, ht), (0, 0), (u_max, 0), (u_max, u_side), (0, u_side), "mat_wallpaper_plain_base", 8, 2)
    mb.add_beveled_baseboard_x(-hl, hl, ht, 1.0, PALE_BASE_H, PALE_BASE_D, 0.0, "mat_baseboard_pale")
    mb.add_beveled_baseboard_x(-hl, hl, -ht, -1.0, PALE_BASE_H, PALE_BASE_D, 0.0, "mat_baseboard_pale")
    mb.add_bumper_rail_x(-hl, hl, ht, 1.0)
    mb.add_bumper_rail_x(-hl, hl, -ht, -1.0)
    mb.add_box((0, H - TRIM_H * 0.5, ht + TRIM_D * 0.5), (WALL_L, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((0, H - TRIM_H * 0.5, -ht - TRIM_D * 0.5), (WALL_L, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((0, H + 0.27, 0), (WALL_L, 0.58, WALL_T - 0.012), "mat_plenum_black", 1.0)
    mb.add_box((0, -0.115, 0), (WALL_L, 0.27, WALL_T - 0.012), "mat_plenum_black", 1.0)
    mb.finish(col, (3.2, 0.0, 10.4))

    # 18. wall_og_dropped_240 (OG midground slightly-dropped retail divider wall: 2.56m tall!)
    mb = MeshBuilder("wall_og_dropped_240", mats)
    v_drop = H_DROP / TILE_METERS
    mb.add_quad_subdiv((-hl, 0, ht), (hl, 0, ht), (hl, H_DROP, ht), (-hl, H_DROP, ht), (0, v_drop), (u_max, v_drop), (u_max, 0), (0, 0), "mat_wallpaper_stripes", 8, 8)
    mb.add_quad_subdiv((hl, 0, -ht), (-hl, 0, -ht), (-hl, H_DROP, -ht), (hl, H_DROP, -ht), (0, v_drop), (u_max, v_drop), (u_max, 0), (0, 0), "mat_wallpaper_stripes", 8, 8)
    mb.add_quad_subdiv((hl, 0, ht), (hl, 0, -ht), (hl, H_DROP, -ht), (hl, H_DROP, ht), (0, v_drop), (u_side, v_drop), (u_side, 0), (0, 0), "mat_wallpaper_stripes", 2, 8)
    mb.add_quad_subdiv((-hl, 0, -ht), (-hl, 0, ht), (-hl, H_DROP, ht), (-hl, H_DROP, -ht), (0, v_drop), (u_side, v_drop), (u_side, 0), (0, 0), "mat_wallpaper_stripes", 2, 8)
    mb.add_quad_subdiv((-hl, H_DROP, ht), (hl, H_DROP, ht), (hl, H_DROP, -ht), (-hl, H_DROP, -ht), (0, 0), (u_max, 0), (u_max, u_side), (0, u_side), "mat_wallpaper_stripes", 8, 2)
    mb.add_quad_subdiv((-hl, 0, -ht), (hl, 0, -ht), (hl, 0, ht), (-hl, 0, ht), (0, 0), (u_max, 0), (u_max, u_side), (0, u_side), "mat_wallpaper_stripes", 8, 2)
    # Clean pale painted wood cap molding on top of dropped divider wall
    mb.add_box((0, H_DROP + 0.008, 0), (WALL_L, 0.016, WALL_T + 0.012), "mat_baseboard_pale", 0.8)
    mb.add_bumper_rail_x(-hl, hl, ht, 1.0)
    mb.add_bumper_rail_x(-hl, hl, -ht, -1.0)
    mb.add_box((0, -0.115, 0), (WALL_L, 0.27, WALL_T - 0.012), "mat_plenum_black", 1.0)
    mb.finish(col, (6.4, 0.0, 10.4))

    # 19. wall_og_endcap (clean chamfered wallpaper-to-floor doorway endcap + solid sub-floor shadow seal!)
    mb = MeshBuilder("wall_og_endcap", mats)
    mb.add_chamfered_prism(0.0, HALF_T, -ht, ht, 0.0, H, 0.005, False, True, "mat_wallpaper_arrow")
    mb.add_box((HALF_T * 0.5 + TRIM_D * 0.5, H - TRIM_H * 0.5, ht + TRIM_D * 0.5), (HALF_T + TRIM_D, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((HALF_T * 0.5 + TRIM_D * 0.5, H - TRIM_H * 0.5, -ht - TRIM_D * 0.5), (HALF_T + TRIM_D, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((HALF_T + TRIM_D * 0.5, H - TRIM_H * 0.5, 0.0), (TRIM_D, TRIM_H, WALL_T + TRIM_D * 2.0), "mat_tbar", 0.5)
    mb.add_box(((HALF_T - 0.008) * 0.5, H + 0.27, 0.0), (HALF_T - 0.008, 0.58, WALL_T - 0.016), "mat_plenum_black", 1.0)
    mb.add_box((HALF_T * 0.5 - 0.004, -0.115, 0.0), (HALF_T - 0.012, 0.27, WALL_T - 0.012), "mat_plenum_black", 1.0)
    mb.finish(col, (9.4, 0.0, 10.4))

    # 20. wall_og_corridor_endcap (chamfered endcap with wrapped pale beige baseboard + sub-floor shadow seal!)
    mb = MeshBuilder("wall_og_corridor_endcap", mats)
    mb.add_chamfered_prism(0.0, HALF_T, -ht, ht, 0.0, H, 0.005, False, True, "mat_wallpaper_plain_base")
    mb.add_beveled_baseboard_x(0.0, HALF_T + PALE_BASE_D, ht, 1.0, PALE_BASE_H, PALE_BASE_D, 0.0, "mat_baseboard_pale")
    mb.add_beveled_baseboard_x(0.0, HALF_T + PALE_BASE_D, -ht, -1.0, PALE_BASE_H, PALE_BASE_D, 0.0, "mat_baseboard_pale")
    mb.add_beveled_baseboard_z(-ht - PALE_BASE_D, ht + PALE_BASE_D, HALF_T, 1.0, PALE_BASE_H, PALE_BASE_D, 0.0, "mat_baseboard_pale")
    mb.add_box((HALF_T * 0.5 + TRIM_D * 0.5, H - TRIM_H * 0.5, ht + TRIM_D * 0.5), (HALF_T + TRIM_D, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((HALF_T * 0.5 + TRIM_D * 0.5, H - TRIM_H * 0.5, -ht - TRIM_D * 0.5), (HALF_T + TRIM_D, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((HALF_T + TRIM_D * 0.5, H - TRIM_H * 0.5, 0.0), (TRIM_D, TRIM_H, WALL_T + TRIM_D * 2.0), "mat_tbar", 0.5)
    mb.add_box(((HALF_T - 0.008) * 0.5, H + 0.27, 0.0), (HALF_T - 0.008, 0.58, WALL_T - 0.016), "mat_plenum_black", 1.0)
    mb.add_box((HALF_T * 0.5 - 0.004, -0.115, 0.0), (HALF_T - 0.012, 0.27, WALL_T - 0.012), "mat_plenum_black", 1.0)
    mb.finish(col, (10.6, 0.0, 10.4))

    # 21. wall_og_dropped_endcap (chamfered endcap for 2.56m retail divider wall + sub-floor shadow seal!)
    mb = MeshBuilder("wall_og_dropped_endcap", mats)
    mb.add_chamfered_prism(0.0, HALF_T, -ht, ht, 0.0, H_DROP, 0.005, False, True, "mat_wallpaper_stripes")
    mb.add_box((HALF_T * 0.5 + 0.003, H_DROP + 0.008, 0.0), (HALF_T + 0.006, 0.016, WALL_T + 0.012), "mat_baseboard_pale", 0.8)
    mb.add_box((HALF_T * 0.5 - 0.004, -0.115, 0.0), (HALF_T - 0.012, 0.27, WALL_T - 0.012), "mat_plenum_black", 1.0)
    mb.finish(col, (11.8, 0.0, 10.4))

    # 22. pillar_og_48 (OGLevel0 column: wallpaper straight down to carpet + sub-floor shadow seal!)
    mb = MeshBuilder("pillar_og_48", mats)
    mb.add_chamfered_prism(-hw, hw, -hw, hw, 0.0, H, 0.006, True, True, "mat_wallpaper_arrow")
    mb.add_box((0, H - TRIM_H * 0.5, hw + TRIM_D * 0.5), (outer, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((0, H - TRIM_H * 0.5, -hw - TRIM_D * 0.5), (outer, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((hw + TRIM_D * 0.5, H - TRIM_H * 0.5, 0), (TRIM_D, TRIM_H, PILLAR_W), "mat_tbar", 0.5)
    mb.add_box((-hw - TRIM_D * 0.5, H - TRIM_H * 0.5, 0), (TRIM_D, TRIM_H, PILLAR_W), "mat_tbar", 0.5)
    mb.add_box((0, H + 0.27, 0), (PILLAR_W - 0.02, 0.58, PILLAR_W - 0.02), "mat_plenum_black", 1.0)
    mb.add_box((0, -0.115, 0), (PILLAR_W - 0.016, 0.27, PILLAR_W - 0.016), "mat_plenum_black", 1.0)
    mb.finish(col, (0.0, 0.0, 14.0))

    # 23. ceiling_hvac_60x60 (3D stepped commercial 4-way ceiling HVAC diffuser + recessed dark duct box)
    mb = MeshBuilder("ceiling_hvac_60x60", mats)
    s_v = 0.592
    hv = s_v * 0.5
    # Recessed textured louver diffuser pane facing down (-Y), seating cleanly behind T-bar flange
    mb.add_quad((-hv, 0.0025, -hv), (hv, 0.0025, -hv), (hv, 0.0025, hv), (-hv, 0.0025, hv), (0, 0), (1, 0), (1, 1), (0, 1), "mat_hvac_vent")
    # 3D stepped painted steel outer lip + 2 concentric physical louver rings (downward_normals prevents grazing sparkles!)
    for ring_half, ring_w, y_drop in ((0.282, 0.028, 0.006), (0.195, 0.018, 0.0042), (0.112, 0.014, 0.0026)):
        mb.add_box((0, y_drop * 0.5, -ring_half + ring_w * 0.5), (ring_half * 2.0, y_drop, ring_w), "mat_hvac_vent", 0.6)
        mb.add_box((0, y_drop * 0.5, ring_half - ring_w * 0.5), (ring_half * 2.0, y_drop, ring_w), "mat_hvac_vent", 0.6)
        mb.add_box((-ring_half + ring_w * 0.5, y_drop * 0.5, 0), (ring_w, y_drop, ring_half * 2.0 - ring_w * 2.0), "mat_hvac_vent", 0.6)
        mb.add_box((ring_half - ring_w * 0.5, y_drop * 0.5, 0), (ring_w, y_drop, ring_half * 2.0 - ring_w * 2.0), "mat_hvac_vent", 0.6)
    # Dark interior HVAC plenum box above vent
    mb.add_box((0, 0.09, 0), (s_v - 0.04, 0.16, s_v - 0.04), "mat_plenum_black", 1.0)
    mb.finish(col, (2.2, 0.0, 14.0), downward_normals=True)

    # 24. ceiling_tbar_vent_240 (2.40m T-bar grid with one 60x60cm cross-tee at x=+0.30, z=-0.60)
    mb = MeshBuilder("ceiling_tbar_vent_240", mats)
    for ix in range(5):
        xp = -1.2 + ix * 0.60
        fw = flange_w if (0 < ix < 4) else flange_w * 0.5
        xs = fw * 0.5 if ix == 0 else (-fw * 0.5 if ix == 4 else 0.0)
        mb.add_tbar_box((xp + xs, flange_h * 0.5, 0), (fw, flange_h, WALL_L))
        mb.add_tbar_box((xp + xs, flange_h + web_h * 0.5, 0), (web_w, web_h, WALL_L))
    for iz in range(3):
        zp = -1.2 + iz * 1.20
        fw = flange_w if iz == 1 else flange_w * 0.5
        zs = fw * 0.5 if iz == 0 else (-fw * 0.5 if iz == 2 else 0.0)
        mb.add_tbar_box((0, flange_h * 0.5, zp + zs), (WALL_L, flange_h, fw))
        mb.add_tbar_box((0, flange_h + web_h * 0.5, zp + zs), (WALL_L, web_h, web_w))
    # Extra 0.60m cross-tee splitting bay (ix=2, x=+0.30) at z=-0.60 for square HVAC diffuser
    mb.add_tbar_box((0.30, flange_h * 0.5, -0.60), (0.60, flange_h, flange_w))
    mb.add_tbar_box((0.30, flange_h + web_h * 0.5, -0.60), (0.60, web_h, web_w))
    mb.finish(col, (5.2, 0.0, 14.0), downward_normals=True)

    # 25. wall_og_plain_no_bumper_240 (clean seamless wall with no bumper rail, useful for tight corners/stairs)
    mb = MeshBuilder("wall_og_clean_240", mats)
    mb.add_quad_subdiv((-hl, 0, ht), (hl, 0, ht), (hl, H, ht), (-hl, H, ht), (0, v_bot), (u_max, v_bot), (u_max, 0), (0, 0), "mat_wallpaper_arrow", 8, 8)
    mb.add_quad_subdiv((hl, 0, -ht), (-hl, 0, -ht), (-hl, H, -ht), (hl, H, -ht), (0, v_bot), (u_max, v_bot), (u_max, 0), (0, 0), "mat_wallpaper_arrow", 8, 8)
    mb.add_quad_subdiv((hl, 0, ht), (hl, 0, -ht), (hl, H, -ht), (hl, H, ht), (0, v_bot), (u_side, v_bot), (u_side, 0), (0, 0), "mat_wallpaper_arrow", 2, 8)
    mb.add_quad_subdiv((-hl, 0, -ht), (-hl, 0, ht), (-hl, H, ht), (-hl, H, -ht), (0, v_bot), (u_side, v_bot), (u_side, 0), (0, 0), "mat_wallpaper_arrow", 2, 8)
    mb.add_quad_subdiv((-hl, H, ht), (hl, H, ht), (hl, H, -ht), (-hl, H, -ht), (0, 0), (u_max, 0), (u_max, u_side), (0, u_side), "mat_wallpaper_arrow", 8, 2)
    mb.add_quad_subdiv((-hl, 0, -ht), (hl, 0, -ht), (hl, 0, ht), (-hl, 0, ht), (0, 0), (u_max, 0), (u_max, u_side), (0, u_side), "mat_wallpaper_arrow", 8, 2)
    mb.add_box((0, H - TRIM_H * 0.5, ht + TRIM_D * 0.5), (WALL_L, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((0, H - TRIM_H * 0.5, -ht - TRIM_D * 0.5), (WALL_L, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((0, H + 0.27, 0), (WALL_L, 0.58, WALL_T - 0.012), "mat_plenum_black", 1.0)
    mb.add_box((0, -0.115, 0), (WALL_L, 0.27, WALL_T - 0.012), "mat_plenum_black", 1.0)
    mb.finish(col, (8.6, 0.0, 14.0))

    # 25b. Exact 16cm x 16cm L-corner outer quadrant fillers (zero Z-fighting, 5mm chamfered outside corner!)
    # Canonical quadrant (+X, +Z): x in [0, HALF_T], z in [0, HALF_T], outer chamfered corner at (+HALF_T, +HALF_T)
    def _add_corner_16(c_name: str, w_mat: str, h_c: float, with_pale_base: bool, with_bumper: bool, with_plenum: bool, zx: float) -> None:
        mb_c = MeshBuilder(c_name, mats)
        c = 0.005
        # Perimeter polygon of [0..HALF_T] x [0..HALF_T] with (+HALF_T, +HALF_T) chamfered
        pts = [(0.0, HALF_T), (HALF_T - c, HALF_T), (HALF_T, HALF_T - c), (HALF_T, 0.0), (0.0, 0.0)]
        u_acc = 0.0
        v0 = h_c / TILE_METERS
        seg_v = max(1, int(math.ceil(h_c / 0.35)))
        for i in range(len(pts)):
            ax, az = pts[i]
            bx, bz = pts[(i + 1) % len(pts)]
            slen = math.hypot(bx - ax, bz - az)
            u_next = u_acc + slen / TILE_METERS
            mb_c.add_quad_subdiv((ax, 0.0, az), (bx, 0.0, bz), (bx, h_c, bz), (ax, h_c, az), (u_acc, v0), (u_next, v0), (u_next, 0.0), (u_acc, 0.0), w_mat, 1, seg_v)
            u_acc = u_next
        mb_c.add_quad((0.0, h_c, HALF_T), (HALF_T, h_c, HALF_T), (HALF_T, h_c, 0.0), (0.0, h_c, 0.0), (0, 0), (0.2, 0), (0.2, 0.2), (0, 0.2), w_mat)
        mb_c.add_quad((0.0, 0.0, 0.0), (HALF_T, 0.0, 0.0), (HALF_T, 0.0, HALF_T), (0.0, 0.0, HALF_T), (0, 0), (0.2, 0), (0.2, 0.2), (0, 0.2), w_mat)
        if with_pale_base:
            mb_c.add_beveled_baseboard_x(0.0, HALF_T + PALE_BASE_D, HALF_T, 1.0, PALE_BASE_H, PALE_BASE_D, 0.0, "mat_baseboard_pale")
            mb_c.add_beveled_baseboard_z(0.0, HALF_T + PALE_BASE_D, HALF_T, 1.0, PALE_BASE_H, PALE_BASE_D, 0.0, "mat_baseboard_pale")
        if with_bumper:
            mb_c.add_bumper_rail_x(0.0, HALF_T + BUMPER_D, HALF_T, 1.0)
            mb_c.add_bumper_rail_z(0.0, HALF_T + BUMPER_D, HALF_T, 1.0)
        if with_plenum:
            mb_c.add_box((HALF_T * 0.5 + TRIM_D * 0.5, h_c - TRIM_H * 0.5, HALF_T + TRIM_D * 0.5), (HALF_T + TRIM_D, TRIM_H, TRIM_D), "mat_tbar", 0.5)
            mb_c.add_box((HALF_T + TRIM_D * 0.5, h_c - TRIM_H * 0.5, HALF_T * 0.5), (TRIM_D, TRIM_H, HALF_T), "mat_tbar", 0.5)
            mb_c.add_box(((HALF_T - 0.008) * 0.5, h_c + 0.27, (HALF_T - 0.008) * 0.5), (HALF_T - 0.008, 0.58, HALF_T - 0.008), "mat_plenum_black", 1.0)
        else:
            mb_c.add_box((HALF_T * 0.5 + 0.003, h_c + 0.008, HALF_T * 0.5 + 0.003), (HALF_T + 0.006, 0.016, HALF_T + 0.006), "mat_baseboard_pale", 0.8)
        # Solid sub-floor shadow seal bridging y=-0.25..+0.02 inside corner footprint
        mb_c.add_box((HALF_T * 0.5 - 0.003, -0.115, HALF_T * 0.5 - 0.003), (HALF_T - 0.010, 0.27, HALF_T - 0.010), "mat_plenum_black", 1.0)
        mb_c.finish(col, (zx, 0.0, 14.0))

    _add_corner_16("wall_og_corner_16", "mat_wallpaper_arrow", H, False, True, True, 11.4)
    _add_corner_16("wall_og_corridor_corner_16", "mat_wallpaper_plain_base", H, True, True, True, 12.2)
    _add_corner_16("wall_og_dropped_corner_16", "mat_wallpaper_stripes", H_DROP, False, True, False, 13.0)

    # 26. stairwell_480 (complete 2x2 cell 2-story carpeted commercial switchback stairwell)
    _build_stairwell_480(col, mats)

    # 27-30. View-independent blend_mul floor-contact hemisphere AO skirts (y = +0.0025m above carpet, zero Z-fighting!)
    sy = 0.0025
    skirt_w = 0.36
    # floor_ao_wall_240: two strips strictly outside wall faces (+Z: 0.16..0.52, -Z: -0.52..-0.16), UV v=0 at wall, v=1 outer
    mb = MeshBuilder("floor_ao_wall_240", mats)
    mb.add_quad((-hl, sy, ht + skirt_w), (hl, sy, ht + skirt_w), (hl, sy, ht), (-hl, sy, ht), (0, 1), (1, 1), (1, 0), (0, 0), "mat_floor_ao_wall")
    mb.add_quad((-hl, sy, -ht), (hl, sy, -ht), (hl, sy, -ht - skirt_w), (-hl, sy, -ht - skirt_w), (0, 0), (1, 0), (1, 1), (0, 1), "mat_floor_ao_wall")
    mb.finish(col, (0.0, 0.0, 17.5))

    # floor_ao_endcap: half-stadium strictly on x >= 0 (x in [0..0.52], z in [-0.52..+0.52]), zero overlap with wall strip!
    mb = MeshBuilder("floor_ao_endcap", mats)
    er = ht + skirt_w  # 0.52m
    mb.add_quad((0.0, sy, er), (er, sy, er), (er, sy, -er), (0.0, sy, -er), (0, 1), (1, 1), (1, 0), (0, 0), "mat_floor_ao_endcap")
    mb.finish(col, (3.2, 0.0, 17.5))

    # floor_ao_corner_16: outer L-corner quadrant (x in [0..0.52], z in [0..0.52]), zero overlap with adjacent wall strips!
    mb = MeshBuilder("floor_ao_corner_16", mats)
    mb.add_quad((0.0, sy, er), (er, sy, er), (er, sy, 0.0), (0.0, sy, 0.0), (0, 1), (1, 1), (1, 0), (0, 0), "mat_floor_ao_corner16")
    mb.finish(col, (5.0, 0.0, 17.5))

    # floor_ao_pillar_48: 1.20m x 1.20m radial rounded-box AO cushion around 0.48m square column
    mb = MeshBuilder("floor_ao_pillar_48", mats)
    pr = hw + skirt_w  # 0.60m
    mb.add_quad((-pr, sy, pr), (pr, sy, pr), (pr, sy, -pr), (-pr, sy, -pr), (0, 1), (1, 1), (1, 0), (0, 0), "mat_floor_ao_pillar")
    mb.finish(col, (7.0, 0.0, 17.5))


def main() -> None:
    bpy.ops.wm.read_factory_settings(use_empty=True)
    scene = bpy.context.scene
    scene.unit_settings.system = "METRIC"
    scene.unit_settings.scale_length = 1.0

    export_col = bpy.data.collections.new("ExportKit")
    scene.collection.children.link(export_col)

    mats = create_materials()
    build_all_modules(export_col, mats)

    os.makedirs(os.path.dirname(BLEND_OUT), exist_ok=True)
    bpy.ops.wm.save_as_mainfile(filepath=BLEND_OUT)
    bpy.ops.file.make_paths_relative()
    bpy.ops.wm.save_as_mainfile(filepath=BLEND_OUT)
    print(f"Saved Blender 5.3.1 source kit (relative texture paths): {BLEND_OUT}")

    export_kit_to_glb(GLB_OUT_DIR)


if __name__ == "__main__":
    main()
