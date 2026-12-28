"""
Ensures every .png.import and .glb.import in res://assets/ complies strictly with AGENTS.md:
- All 3D PBR PNGs: mipmaps/generate=true, compress/mode=2 (high_quality=true)
- Normal maps (*_normal.png): compress/normal_map=1
- Roughness maps (*_roughness.png) with matching *_normal.png:
  roughness/mode=2 + roughness/src_normal="res://assets/textures/<stem>_normal.png"
- All GLBs: import_script/path="res://tools/glb_post_import.gd",
  meshes/generate_lods=false, meshes/create_shadow_meshes=false
"""

import os
import re

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
TEX_DIR = os.path.join(ROOT, "assets", "textures")
MOD_DIR = os.path.join(ROOT, "assets", "models")


def set_kv(text: str, key: str, value: str) -> str:
    pattern = re.compile(rf"^{re.escape(key)}=.*$", re.MULTILINE)
    line = f"{key}={value}"
    if pattern.search(text):
        return pattern.sub(line, text)
    if "[params]" in text:
        return text.replace("[params]", f"[params]\n\n{line}", 1)
    return text + "\n" + line + "\n"


def configure_textures() -> int:
    changed = 0
    for fn in sorted(os.listdir(TEX_DIR)):
        if not fn.endswith(".png.import"):
            continue
        p = os.path.join(TEX_DIR, fn)
        png_name = fn[:-7]  # strip .import
        with open(p, "r", encoding="utf-8") as f:
            orig = f.read()
        txt = orig
        txt = set_kv(txt, "compress/mode", "2")
        txt = set_kv(txt, "compress/high_quality", "true")
        txt = set_kv(txt, "mipmaps/generate", "true")

        if png_name.endswith("_normal.png"):
            txt = set_kv(txt, "compress/normal_map", "1")
        else:
            txt = set_kv(txt, "compress/normal_map", "0")

        if png_name.endswith("_roughness.png"):
            normal_pair = png_name[:-len("_roughness.png")] + "_normal.png"
            if os.path.exists(os.path.join(TEX_DIR, normal_pair)):
                txt = set_kv(txt, "roughness/mode", "2")
                txt = set_kv(txt, "roughness/src_normal", f'"res://assets/textures/{normal_pair}"')

        if txt != orig:
            with open(p, "w", encoding="utf-8", newline="\n") as f:
                f.write(txt)
            changed += 1
            print(f"  configured texture import: {fn}")
    return changed


def configure_models() -> int:
    changed = 0
    for fn in sorted(os.listdir(MOD_DIR)):
        if not fn.endswith(".glb.import"):
            continue
        p = os.path.join(MOD_DIR, fn)
        with open(p, "r", encoding="utf-8") as f:
            orig = f.read()
        txt = orig
        txt = set_kv(txt, "import_script/path", '"res://tools/glb_post_import.gd"')
        txt = set_kv(txt, "meshes/generate_lods", "false")
        txt = set_kv(txt, "meshes/create_shadow_meshes", "false")
        txt = set_kv(txt, "meshes/ensure_tangents", "true")

        if txt != orig:
            with open(p, "w", encoding="utf-8", newline="\n") as f:
                f.write(txt)
            changed += 1
            print(f"  configured model import: {fn}")
    return changed


if __name__ == "__main__":
    tc = configure_textures()
    mc = configure_models()
    print(f"Import compliance check done (updated {tc} texture imports, {mc} model imports).")
