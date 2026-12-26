"""
Reusable Blender 5.x -> Godot 4.8 glTF 2.0 (.glb) Batch Exporter.

Usage:
    blender --background source_assets/blender/level0_modular_kit.blend --python tools/export_blender_to_glb.py

Exports every MESH object inside the 'ExportKit' collection (or all top-level meshes
if 'ExportKit' does not exist) centered at world origin (0, 0, 0) into res://assets/models/<name>.glb,
using Godot-ready glTF 2.0 settings (+Y Up, Tangents, Placeholder Material Slots so Godot's
external ShaderMaterial overrides apply without duplicating 2K PNGs into every GLB).
"""

import os
import bpy


def get_project_root() -> str:
    return os.path.dirname(os.path.dirname(os.path.abspath(__file__)))


def export_kit_to_glb(out_dir: str | None = None) -> None:
    if out_dir is None:
        out_dir = os.path.join(get_project_root(), "assets", "models")
    os.makedirs(out_dir, exist_ok=True)

    col = bpy.data.collections.get("ExportKit")
    objs = list(col.objects) if col else [o for o in bpy.context.scene.objects if o.type == "MESH"]
    mesh_objs = [o for o in objs if o.type == "MESH"]

    if not mesh_objs:
        raise RuntimeError("No MESH objects found to export!")

    bpy.ops.object.select_all(action="DESELECT")

    for obj in mesh_objs:
        saved_loc = obj.location.copy()
        saved_hide_vp = obj.hide_viewport
        obj.hide_viewport = False

        bpy.ops.object.select_all(action="DESELECT")
        obj.select_set(True)
        bpy.context.view_layer.objects.active = obj

        # Temporarily place at origin so each modular tile exports with pivot at (0, 0, 0)
        obj.location = (0.0, 0.0, 0.0)
        bpy.context.view_layer.update()

        out_path = os.path.join(out_dir, f"{obj.name}.glb")
        bpy.ops.export_scene.gltf(
            filepath=out_path,
            use_selection=True,
            export_format="GLB",
            export_yup=True,
            export_apply=True,
            export_texcoords=True,
            export_normals=True,
            export_tangents=True,
            export_materials="EXPORT",
            export_image_format="NONE",
            export_extras=False,
        )

        # Restore showcase zoo placement
        obj.location = saved_loc
        obj.hide_viewport = saved_hide_vp
        print(f"  exported {os.path.relpath(out_path, get_project_root())}")

    bpy.ops.object.select_all(action="DESELECT")
    print(f"Exported {len(mesh_objs)} glTF 2.0 (.glb) modular assets to {out_dir}")


if __name__ == "__main__":
    export_kit_to_glb()
