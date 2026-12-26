"""
Blender 5.3.1 Authoring Kit Generator for Backrooms Level 0 (Godot 4.8 Unified Pipeline).

Run with:
    blender --background --python tools/build_blender_kit.py

Creates:
    1. source_assets/blender/level0_modular_kit.blend
       Editable Blender source project with all 13 modular 2.40m architectural assets laid out
       cleanly in an Asset Zoo inside the 'ExportKit' collection, complete with Principled BSDF
       PBR preview materials referencing ../../assets/textures/*.png.
    2. assets/models/*.glb
       13 standard glTF 2.0 (.glb) exports (+Y Up, MikkTSpace tangents, named material slots)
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
WALL_L = 2.40
WALL_T = 0.32
HALF_T = 0.16
BASE_H = 0.105
BASE_D = 0.016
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
            "mat_wallpaper", (0.75, 0.68, 0.42, 1.0), 0.85, 0.0,
            "wallpaper_albedo.png", "wallpaper_normal.png", "wallpaper_roughness.png",
        ),
        "mat_carpet": _make_pbr_mat(
            "mat_carpet", (0.54, 0.47, 0.29, 1.0), 0.92, 0.0,
            "carpet_albedo.png", "carpet_normal.png", "carpet_roughness.png",
        ),
        "mat_ceiling_tile": _make_pbr_mat(
            "mat_ceiling_tile", (0.82, 0.80, 0.72, 1.0), 0.92, 0.0,
            "ceiling_tile_albedo.png", "ceiling_tile_normal.png", "ceiling_tile_roughness.png",
        ),
        "mat_troffer_lit": _make_pbr_mat(
            "mat_troffer_lit", (0.95, 0.92, 0.80, 1.0), 0.25, 0.0,
            "troffer_area_tex.png", "troffer_prism_normal.png", "troffer_prism_roughness.png",
            "troffer_area_tex.png", 5.0,
        ),
        "mat_troffer_unlit": _make_pbr_mat(
            "mat_troffer_unlit", (0.36, 0.35, 0.30, 1.0), 0.32, 0.0,
            None, "troffer_prism_normal.png", "troffer_prism_roughness.png",
        ),
        "mat_tbar": _make_pbr_mat(
            "mat_tbar", (0.79, 0.77, 0.70, 1.0), 0.36, 0.58,
            "tbar_albedo.png", "tbar_normal.png", "tbar_roughness.png",
        ),
        "mat_baseboard": _make_pbr_mat(
            "mat_baseboard", (0.34, 0.28, 0.19, 1.0), 0.46, 0.0,
            "baseboard_albedo.png", "baseboard_normal.png", "baseboard_roughness.png",
        ),
        "mat_outlet": _make_pbr_mat(
            "mat_outlet", (0.82, 0.78, 0.64, 1.0), 0.42, 0.0,
            "outlet_albedo.png", "outlet_normal.png", None,
        ),
        "mat_plenum_black": _make_pbr_mat(
            "mat_plenum_black", (0.025, 0.024, 0.02, 1.0), 0.95, 0.0,
        ),
    }


# ==============================================================================
# BMESH GEOMETRY BUILDER (Exact match to verified Godot modular geometry!)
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

        # +Z front
        self.add_quad((x0, y0, z1), (x1, y0, z1), (x1, y1, z1), (x0, y1, z1), (0, sy), (sx, sy), (sx, 0), (0, 0), mat_name)
        # -Z back
        self.add_quad((x1, y0, z0), (x0, y0, z0), (x0, y1, z0), (x1, y1, z0), (0, sy), (sx, sy), (sx, 0), (0, 0), mat_name)
        # +X right
        self.add_quad((x1, y0, z1), (x1, y0, z0), (x1, y1, z0), (x1, y1, z1), (0, sy), (sz, sy), (sz, 0), (0, 0), mat_name)
        # -X left
        self.add_quad((x0, y0, z0), (x0, y0, z1), (x0, y1, z1), (x0, y1, z0), (0, sy), (sz, sy), (sz, 0), (0, 0), mat_name)
        # +Y top
        self.add_quad((x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (x0, y1, z0), (0, sz), (sx, sz), (sx, 0), (0, 0), mat_name)
        # -Y bottom
        self.add_quad((x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1), (0, sz), (sx, sz), (sx, 0), (0, 0), mat_name)

    def add_beveled_baseboard_x(self, x0: float, x1: float, z_wall: float, dir_z: float) -> None:
        u1 = abs(x1 - x0) / 0.80
        z_out = z_wall + dir_z * BASE_D
        z_lip = z_wall + dir_z * 0.002
        y_mid = BASE_H - 0.015
        if dir_z > 0.0:
            self.add_quad((x0, 0, z_out), (x1, 0, z_out), (x1, y_mid, z_out), (x0, y_mid, z_out), (0, 1.0), (u1, 1.0), (u1, 0.16), (0, 0.16), "mat_baseboard")
            self.add_quad((x0, y_mid, z_out), (x1, y_mid, z_out), (x1, BASE_H, z_lip), (x0, BASE_H, z_lip), (0, 0.16), (u1, 0.16), (u1, 0.0), (0, 0.0), "mat_baseboard")
        else:
            self.add_quad((x1, 0, z_out), (x0, 0, z_out), (x0, y_mid, z_out), (x1, y_mid, z_out), (0, 1.0), (u1, 1.0), (u1, 0.16), (0, 0.16), "mat_baseboard")
            self.add_quad((x1, y_mid, z_out), (x0, y_mid, z_out), (x0, BASE_H, z_lip), (x1, BASE_H, z_lip), (0, 0.16), (u1, 0.16), (u1, 0.0), (0, 0.0), "mat_baseboard")

    def add_beveled_baseboard_z(self, z0: float, z1: float, x_wall: float, dir_x: float) -> None:
        u1 = abs(z1 - z0) / 0.80
        x_out = x_wall + dir_x * BASE_D
        x_lip = x_wall + dir_x * 0.002
        y_mid = BASE_H - 0.015
        if dir_x > 0.0:
            self.add_quad((x_out, 0, z1), (x_out, 0, z0), (x_out, y_mid, z0), (x_out, y_mid, z1), (0, 1.0), (u1, 1.0), (u1, 0.16), (0, 0.16), "mat_baseboard")
            self.add_quad((x_out, y_mid, z1), (x_out, y_mid, z0), (x_lip, BASE_H, z0), (x_lip, BASE_H, z1), (0, 0.16), (u1, 0.16), (u1, 0.0), (0, 0.0), "mat_baseboard")
        else:
            self.add_quad((x_out, 0, z0), (x_out, 0, z1), (x_out, y_mid, z1), (x_out, y_mid, z0), (0, 1.0), (u1, 1.0), (u1, 0.16), (0, 0.16), "mat_baseboard")
            self.add_quad((x_out, y_mid, z0), (x_out, y_mid, z1), (x_lip, BASE_H, z1), (x_lip, BASE_H, z0), (0, 0.16), (u1, 0.16), (u1, 0.0), (0, 0.0), "mat_baseboard")

    def add_chamfered_prism(
        self, x0: float, x1: float, z0: float, z1: float, y0: float, y1: float, c: float, chamfer_x0: bool, chamfer_x1: bool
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
        v0 = (H - y0) / TILE_METERS
        v1 = (H - y1) / TILE_METERS
        n_pts = len(pts)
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
                "mat_wallpaper", seg_u, 8,
            )
            u_accum = u_next

        # Top & bottom solid caps
        self.add_quad((x0, y1, z1), (x1, y1, z1), (x1, y1, z0), (x0, y1, z0), (0, 0), (1, 0), (1, 1), (0, 1), "mat_wallpaper")
        self.add_quad((x0, y0, z0), (x1, y0, z0), (x1, y0, z1), (x0, y0, z1), (0, 0), (1, 0), (1, 1), (0, 1), "mat_wallpaper")

    def finish(self, collection: bpy.types.Collection, zoo_loc: tuple[float, float, float]) -> bpy.types.Object:
        # Weld co-located vertices cleanly ONLY within faces? Keep split sharp normals via flat faces!
        mesh = bpy.data.meshes.new(self.name)
        self.bm.normal_update()
        self.bm.to_mesh(mesh)
        self.bm.free()

        for mat_name in self.mat_slots:
            mesh.materials.append(self.all_mats[mat_name])

        obj = bpy.data.objects.new(self.name, mesh)
        obj.location = g2b(zoo_loc)
        collection.objects.link(obj)
        return obj


# ==============================================================================
# BUILD ALL 13 LEVEL 0 MODULAR ASSETS
# ==============================================================================

def build_all_modules(col: bpy.types.Collection, mats: dict[str, bpy.types.Material]) -> None:
    # 1. wall_240
    mb = MeshBuilder("wall_240", mats)
    hl, ht = WALL_L * 0.5, HALF_T
    u_max, v_bot, u_side = WALL_L / TILE_METERS, H / TILE_METERS, WALL_T / TILE_METERS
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
    mb.add_box((0, H + 0.295, 0), (WALL_L, 0.54, WALL_T - 0.02), "mat_plenum_black", 1.0)
    mb.add_box((0, -0.11, 0), (WALL_L, 0.20, WALL_T - 0.02), "mat_plenum_black", 1.0)
    mb.finish(col, (0.0, 0.0, 0.0))

    # 2. wall_endcap
    mb = MeshBuilder("wall_endcap", mats)
    mb.add_chamfered_prism(0.0, HALF_T, -ht, ht, 0.0, H, 0.005, False, True)
    mb.add_beveled_baseboard_x(0.0, HALF_T + BASE_D, ht, 1.0)
    mb.add_beveled_baseboard_x(0.0, HALF_T + BASE_D, -ht, -1.0)
    mb.add_beveled_baseboard_z(-ht - BASE_D, ht + BASE_D, HALF_T, 1.0)
    mb.add_box((HALF_T * 0.5 + TRIM_D * 0.5, H - TRIM_H * 0.5, ht + TRIM_D * 0.5), (HALF_T + TRIM_D, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((HALF_T * 0.5 + TRIM_D * 0.5, H - TRIM_H * 0.5, -ht - TRIM_D * 0.5), (HALF_T + TRIM_D, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((HALF_T + TRIM_D * 0.5, H - TRIM_H * 0.5, 0.0), (TRIM_D, TRIM_H, WALL_T + TRIM_D * 2.0), "mat_tbar", 0.5)
    mb.add_box((HALF_T * 0.5, H + 0.295, 0.0), (HALF_T - 0.01, 0.54, WALL_T - 0.02), "mat_plenum_black", 1.0)
    mb.finish(col, (3.2, 0.0, 0.0))

    # 3. wall_corner_seal
    mb = MeshBuilder("wall_corner_seal", mats)
    mb.add_box((0.0, H * 0.5, 0.0), (WALL_T, H + 0.35, WALL_T), "mat_plenum_black", 1.0)
    mb.finish(col, (4.8, 0.0, 0.0))

    # 4. pillar_48
    mb = MeshBuilder("pillar_48", mats)
    hw = PILLAR_W * 0.5
    mb.add_chamfered_prism(-hw, hw, -hw, hw, 0.0, H, 0.006, True, True)
    mb.add_beveled_baseboard_x(-hw - BASE_D, hw + BASE_D, hw, 1.0)
    mb.add_beveled_baseboard_x(-hw - BASE_D, hw + BASE_D, -hw, -1.0)
    mb.add_beveled_baseboard_z(-hw - BASE_D, hw + BASE_D, hw, 1.0)
    mb.add_beveled_baseboard_z(-hw - BASE_D, hw + BASE_D, -hw, -1.0)
    outer = PILLAR_W + TRIM_D * 2.0
    mb.add_box((0, H - TRIM_H * 0.5, hw + TRIM_D * 0.5), (outer, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((0, H - TRIM_H * 0.5, -hw - TRIM_D * 0.5), (outer, TRIM_H, TRIM_D), "mat_tbar", 0.5)
    mb.add_box((hw + TRIM_D * 0.5, H - TRIM_H * 0.5, 0), (TRIM_D, TRIM_H, PILLAR_W), "mat_tbar", 0.5)
    mb.add_box((-hw - TRIM_D * 0.5, H - TRIM_H * 0.5, 0), (TRIM_D, TRIM_H, PILLAR_W), "mat_tbar", 0.5)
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

    # 7. ceiling_tbar_240
    mb = MeshBuilder("ceiling_tbar_240", mats)
    flange_w, flange_h, web_w, web_h = 0.026, 0.006, 0.006, 0.028
    for ix in range(5):
        xp = -1.2 + ix * 0.60
        fw = flange_w if (0 < ix < 4) else flange_w * 0.5
        xs = fw * 0.5 if ix == 0 else (-fw * 0.5 if ix == 4 else 0.0)
        mb.add_box((xp + xs, flange_h * 0.5, 0), (fw, flange_h, WALL_L), "mat_tbar", 0.5)
        mb.add_box((xp + xs, flange_h + web_h * 0.5, 0), (web_w, web_h, WALL_L), "mat_tbar", 0.5)
    for iz in range(3):
        zp = -1.2 + iz * 1.20
        fw = flange_w if iz == 1 else flange_w * 0.5
        zs = fw * 0.5 if iz == 0 else (-fw * 0.5 if iz == 2 else 0.0)
        mb.add_box((0, flange_h * 0.5, zp + zs), (WALL_L, flange_h, fw), "mat_tbar", 0.5)
        mb.add_box((0, flange_h + web_h * 0.5, zp + zs), (WALL_L, web_h, web_w), "mat_tbar", 0.5)
    mb.finish(col, (3.6, 0.0, 3.6))

    # 8. ceiling_tbar_centered_240
    mb = MeshBuilder("ceiling_tbar_centered_240", mats)
    for ix in range(5):
        xp = -1.2 + ix * 0.60
        fw = flange_w if (0 < ix < 4) else flange_w * 0.5
        xs = fw * 0.5 if ix == 0 else (-fw * 0.5 if ix == 4 else 0.0)
        mb.add_box((xp + xs, flange_h * 0.5, 0), (fw, flange_h, WALL_L), "mat_tbar", 0.5)
        mb.add_box((xp + xs, flange_h + web_h * 0.5, 0), (web_w, web_h, WALL_L), "mat_tbar", 0.5)
    for iz in (0, 2):
        zp = -1.2 + iz * 1.20
        fw = flange_w * 0.5
        zs = fw * 0.5 if iz == 0 else -fw * 0.5
        mb.add_box((0, flange_h * 0.5, zp + zs), (WALL_L, flange_h, fw), "mat_tbar", 0.5)
        mb.add_box((0, flange_h + web_h * 0.5, zp + zs), (WALL_L, web_h, web_w), "mat_tbar", 0.5)
    mb.add_box((-0.90, flange_h * 0.5, 0), (0.60, flange_h, flange_w), "mat_tbar", 0.5)
    mb.add_box((-0.90, flange_h + web_h * 0.5, 0), (0.60, web_h, web_w), "mat_tbar", 0.5)
    mb.add_box((0.60, flange_h * 0.5, 0), (1.20, flange_h, flange_w), "mat_tbar", 0.5)
    mb.add_box((0.60, flange_h + web_h * 0.5, 0), (1.20, web_h, web_w), "mat_tbar", 0.5)
    for z_tr in (-0.60, 0.60):
        mb.add_box((-0.30, flange_h * 0.5, z_tr), (0.60, flange_h, flange_w), "mat_tbar", 0.5)
        mb.add_box((-0.30, flange_h + web_h * 0.5, z_tr), (0.60, web_h, web_w), "mat_tbar", 0.5)
    mb.finish(col, (7.2, 0.0, 3.6))

    # 9. ceiling_plenum_240
    mb = MeshBuilder("ceiling_plenum_240", mats)
    mb.add_box((0, 0.26 + 0.175, 0), (WALL_L, 0.35, WALL_L), "mat_plenum_black", 1.0)
    mb.finish(col, (10.8, 0.0, 3.6))

    # 10 & 11. ceiling_tile_60x120 & ceiling_tile_60x60
    for name, sx, sz, zx in (("ceiling_tile_60x120", 0.576, 1.176, 0.0), ("ceiling_tile_60x60", 0.576, 0.576, 1.8)):
        mb = MeshBuilder(name, mats)
        th = 0.018
        hxt, hzt = sx * 0.5, sz * 0.5
        mb.add_quad((-hxt, 0, -hzt), (hxt, 0, -hzt), (hxt, 0, hzt), (-hxt, 0, hzt), (0, 0), (1, 0), (1, 1), (0, 1), "mat_ceiling_tile")
        mb.add_quad((-hxt, th, hzt), (hxt, th, hzt), (hxt, th, -hzt), (-hxt, th, -hzt), (0, 0), (1, 0), (1, 1), (0, 1), "mat_ceiling_tile")
        mb.add_quad((-hxt, 0, hzt), (hxt, 0, hzt), (hxt, th, hzt), (-hxt, th, hzt), (0, 0), (1, 0), (1, 0.05), (0, 0.05), "mat_ceiling_tile")
        mb.add_quad((hxt, 0, -hzt), (-hxt, 0, -hzt), (-hxt, th, -hzt), (hxt, th, -hzt), (0, 0), (1, 0), (1, 0.05), (0, 0.05), "mat_ceiling_tile")
        mb.add_quad((hxt, 0, hzt), (hxt, 0, -hzt), (hxt, th, -hzt), (hxt, th, hzt), (0, 0), (1, 0), (1, 0.05), (0, 0.05), "mat_ceiling_tile")
        mb.add_quad((-hxt, 0, -hzt), (-hxt, 0, hzt), (-hxt, th, hzt), (-hxt, th, -hzt), (0, 0), (1, 0), (1, 0.05), (0, 0.05), "mat_ceiling_tile")
        mb.finish(col, (zx, 0.0, 6.8))

    # 12. troffer_housing
    mb = MeshBuilder("troffer_housing", mats)
    sx, sz, fw, fh = 0.578, 1.178, 0.024, 0.022
    hxt, hzt = sx * 0.5, sz * 0.5
    mb.add_box((-hxt + fw * 0.5, fh * 0.5, 0), (fw, fh, sz), "mat_tbar", 0.5)
    mb.add_box((hxt - fw * 0.5, fh * 0.5, 0), (fw, fh, sz), "mat_tbar", 0.5)
    mb.add_box((0, fh * 0.5, -hzt + fw * 0.5), (sx - fw * 2.0, fh, fw), "mat_tbar", 0.5)
    mb.add_box((0, fh * 0.5, hzt - fw * 0.5), (sx - fw * 2.0, fh, fw), "mat_tbar", 0.5)
    mb.add_box((0, 0.058, 0), (sx, 0.014, sz), "mat_tbar", 0.5)
    mb.finish(col, (3.6, 0.0, 6.8))

    # 13 & 14. troffer_diffuser (lit) & troffer_diffuser_unlit (unlit dead fixture)
    hxd, hzd = 0.532 * 0.5, 1.132 * 0.5
    for d_name, d_mat, dx in (
        ("troffer_diffuser", "mat_troffer_lit", 5.4),
        ("troffer_diffuser_unlit", "mat_troffer_unlit", 6.6),
    ):
        mb = MeshBuilder(d_name, mats)
        mb.add_quad((-hxd, 0, -hzd), (hxd, 0, -hzd), (hxd, 0, hzd), (-hxd, 0, hzd), (0, 0), (1, 0), (1, 1), (0, 1), d_mat)
        mb.finish(col, (dx, 0.0, 6.8))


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
    # Save first so Blender knows the .blend path, then convert texture links to clean relative paths & re-save
    bpy.ops.wm.save_as_mainfile(filepath=BLEND_OUT)
    bpy.ops.file.make_paths_relative()
    bpy.ops.wm.save_as_mainfile(filepath=BLEND_OUT)
    print(f"Saved Blender 5.3.1 source kit (relative texture paths): {BLEND_OUT}")

    # Export all 13 standard glTF 2.0 (.glb) assets to assets/models/
    export_kit_to_glb(GLB_OUT_DIR)


if __name__ == "__main__":
    main()
