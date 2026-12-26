extends SceneTree

# Builds all high-detail modular ArrayMesh (.res) assets and reusable 2.4m (.tscn) prefabs
# for the Backrooms Level 0 kit, strictly aligned to procedural map generation standards:
# - Cell module: 2.40m x 2.40m (divides 0.60m x 1.20m acoustic ceiling tiles cleanly)
# - Ceiling clear height: 2.80m
# - Solid wall thickness: 0.32m (SDFGI cascade-0 leak-proof)

const H := 2.80
const WALL_L := 2.40
const WALL_T := 0.32
const HALF_T := 0.16
const BASE_H := 0.105
const BASE_D := 0.016
const TRIM_H := 0.014
const TRIM_D := 0.006
const PILLAR_W := 0.48
const TILE_METERS := 1.20

var mat_wallpaper: Material
var mat_carpet: Material
var mat_ceiling_tile: Material
var mat_troffer_lit: Material
var mat_troffer_unlit: Material
var mat_tbar: Material
var mat_baseboard: Material
var mat_outlet: Material
var mat_plenum_black: Material
var tex_troffer_area: Texture2D


func _init() -> void:
	DirAccess.make_dir_recursive_absolute("res://assets/meshes")
	DirAccess.make_dir_recursive_absolute("res://scenes/modules")

	mat_wallpaper = load("res://materials/mat_wallpaper.tres")
	mat_carpet = load("res://materials/mat_carpet.tres")
	mat_ceiling_tile = load("res://materials/mat_ceiling_tile.tres")
	mat_troffer_lit = load("res://materials/mat_troffer_lit.tres")
	mat_troffer_unlit = load("res://materials/mat_troffer_unlit.tres")
	mat_tbar = load("res://materials/mat_tbar.tres")
	mat_baseboard = load("res://materials/mat_baseboard.tres")
	mat_outlet = load("res://materials/mat_outlet.tres")
	mat_plenum_black = load("res://materials/mat_plenum_black.tres")
	tex_troffer_area = load("res://assets/textures/troffer_area_tex.png")

	# 1. Build & save high-detail modular meshes
	var mesh_wall := _build_wall_mesh(WALL_L, H, WALL_T)
	ResourceSaver.save(mesh_wall, "res://assets/meshes/wall_240.res")

	var mesh_endcap := _build_endcap_mesh(HALF_T, H, WALL_T, 0.005)
	ResourceSaver.save(mesh_endcap, "res://assets/meshes/wall_endcap.res")

	var mesh_corner_seal := _build_corner_seal_mesh(WALL_T, H)
	ResourceSaver.save(mesh_corner_seal, "res://assets/meshes/wall_corner_seal.res")

	var mesh_pillar := _build_pillar_mesh(PILLAR_W, H, 0.006)
	ResourceSaver.save(mesh_pillar, "res://assets/meshes/pillar_48.res")

	var mesh_floor := _build_floor_mesh(WALL_L, WALL_L, 0.32)
	ResourceSaver.save(mesh_floor, "res://assets/meshes/floor_240.res")

	var mesh_outlet := _build_outlet_mesh()
	ResourceSaver.save(mesh_outlet, "res://assets/meshes/wall_outlet.res")

	var mesh_tbar_bay := _build_ceiling_tbar_mesh(WALL_L, WALL_L)
	ResourceSaver.save(mesh_tbar_bay, "res://assets/meshes/ceiling_tbar_240.res")

	var mesh_plenum := _build_ceiling_plenum_mesh(WALL_L, WALL_L, 0.35)
	ResourceSaver.save(mesh_plenum, "res://assets/meshes/ceiling_plenum_240.res")

	var mesh_tile := _build_single_ceiling_tile_mesh(0.576, 1.176, 0.018)
	ResourceSaver.save(mesh_tile, "res://assets/meshes/ceiling_tile_60x120.res")

	var mesh_tile_half := _build_single_ceiling_tile_mesh(0.576, 0.576, 0.018)
	ResourceSaver.save(mesh_tile_half, "res://assets/meshes/ceiling_tile_60x60.res")

	var mesh_tbar_centered := _build_ceiling_tbar_centered_mesh(WALL_L, WALL_L)
	ResourceSaver.save(mesh_tbar_centered, "res://assets/meshes/ceiling_tbar_centered_240.res")

	var mesh_troffer_housing := _build_troffer_housing_mesh(0.578, 1.178)
	ResourceSaver.save(mesh_troffer_housing, "res://assets/meshes/troffer_housing.res")

	var mesh_troffer_pane := _build_troffer_diffuser_mesh(0.532, 1.132)
	ResourceSaver.save(mesh_troffer_pane, "res://assets/meshes/troffer_diffuser.res")

	# 2. Pack reusable modular .tscn prefabs
	_pack_wall_prefab("res://scenes/modules/mod_wall_240.tscn", "ModWall240", false)
	_pack_wall_prefab("res://scenes/modules/mod_wall_240_outlet.tscn", "ModWall240Outlet", true)
	_pack_endcap_prefab("res://scenes/modules/mod_wall_endcap.tscn")
	_pack_corner_seal_prefab("res://scenes/modules/mod_wall_corner_seal.tscn")
	_pack_pillar_prefab("res://scenes/modules/mod_pillar_48.tscn")
	_pack_floor_prefab("res://scenes/modules/mod_floor_240.tscn")
	_pack_troffer_prefab("res://scenes/modules/mod_troffer_lit.tscn", "ModTrofferLit", true)
	_pack_troffer_prefab("res://scenes/modules/mod_troffer_unlit.tscn", "ModTrofferUnlit", false)
	_pack_ceiling_bay_prefab("res://scenes/modules/mod_ceiling_plain_240.tscn", "ModCeilingPlain240", "plain")
	_pack_ceiling_bay_prefab("res://scenes/modules/mod_ceiling_lit_240.tscn", "ModCeilingLit240", "lit")
	_pack_ceiling_bay_prefab("res://scenes/modules/mod_ceiling_unlit_240.tscn", "ModCeilingUnlit240", "unlit")
	_pack_ceiling_bay_prefab("res://scenes/modules/mod_ceiling_sag_240.tscn", "ModCeilingSag240", "sag")

	print("All modular meshes and 2.4m prefabs built successfully!")
	quit(0)


# ==============================================================================
# LOW-LEVEL GEOMETRY HELPERS (Exact normals, metric UVs, generated tangents)
# ==============================================================================

func _add_quad(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, n: Vector3, uv0: Vector2, uv1: Vector2, uv2: Vector2, uv3: Vector2) -> void:
	# Input p0..p3 are ordered CCW viewed from outside (+n).
	# Godot 4 uses CW front-face winding, so emit (p0, p2, p1) and (p0, p3, p2).
	st.set_normal(n)
	st.set_uv(uv0)
	st.add_vertex(p0)
	st.set_normal(n)
	st.set_uv(uv2)
	st.add_vertex(p2)
	st.set_normal(n)
	st.set_uv(uv1)
	st.add_vertex(p1)

	st.set_normal(n)
	st.set_uv(uv0)
	st.add_vertex(p0)
	st.set_normal(n)
	st.set_uv(uv3)
	st.add_vertex(p3)
	st.set_normal(n)
	st.set_uv(uv2)
	st.add_vertex(p2)


func _add_quad_subdiv(st: SurfaceTool, p0: Vector3, p1: Vector3, p2: Vector3, p3: Vector3, n: Vector3, uv0: Vector2, uv1: Vector2, uv2: Vector2, uv3: Vector2, seg_u: int, seg_v: int) -> void:
	# Subdivides a flat quad into seg_u x seg_v sub-quads so nonlinear paraboloid shadow maps
	# (used by Godot 4.8 180-deg hemisphere AreaLight3D) never suffer straight-edge bowing leaks!
	for iv in range(seg_v):
		var v0 := float(iv) / float(seg_v)
		var v1 := float(iv + 1) / float(seg_v)
		var left0 := p0.lerp(p3, v0)
		var right0 := p1.lerp(p2, v0)
		var left1 := p0.lerp(p3, v1)
		var right1 := p1.lerp(p2, v1)
		var uvl0 := uv0.lerp(uv3, v0)
		var uvr0 := uv1.lerp(uv2, v0)
		var uvl1 := uv0.lerp(uv3, v1)
		var uvr1 := uv1.lerp(uv2, v1)
		for iu in range(seg_u):
			var u0 := float(iu) / float(seg_u)
			var u1 := float(iu + 1) / float(seg_u)
			_add_quad(
				st,
				left0.lerp(right0, u0),
				left0.lerp(right0, u1),
				left1.lerp(right1, u1),
				left1.lerp(right1, u0),
				n,
				uvl0.lerp(uvr0, u0),
				uvl0.lerp(uvr0, u1),
				uvl1.lerp(uvr1, u1),
				uvl1.lerp(uvr1, u0)
			)


func _add_box(st: SurfaceTool, center: Vector3, size: Vector3, uv_scale: float = 1.0) -> void:
	var hx := size.x * 0.5
	var hy := size.y * 0.5
	var hz := size.z * 0.5
	var x0 := center.x - hx
	var x1 := center.x + hx
	var y0 := center.y - hy
	var y1 := center.y + hy
	var z0 := center.z - hz
	var z1 := center.z + hz

	var sx := size.x / uv_scale
	var sy := size.y / uv_scale
	var sz := size.z / uv_scale

	# +Z front
	_add_quad(st, Vector3(x0, y0, z1), Vector3(x1, y0, z1), Vector3(x1, y1, z1), Vector3(x0, y1, z1), Vector3(0, 0, 1),
		Vector2(0, sy), Vector2(sx, sy), Vector2(sx, 0), Vector2(0, 0))
	# -Z back
	_add_quad(st, Vector3(x1, y0, z0), Vector3(x0, y0, z0), Vector3(x0, y1, z0), Vector3(x1, y1, z0), Vector3(0, 0, -1),
		Vector2(0, sy), Vector2(sx, sy), Vector2(sx, 0), Vector2(0, 0))
	# +X right
	_add_quad(st, Vector3(x1, y0, z1), Vector3(x1, y0, z0), Vector3(x1, y1, z0), Vector3(x1, y1, z1), Vector3(1, 0, 0),
		Vector2(0, sy), Vector2(sz, sy), Vector2(sz, 0), Vector2(0, 0))
	# -X left
	_add_quad(st, Vector3(x0, y0, z0), Vector3(x0, y0, z1), Vector3(x0, y1, z1), Vector3(x0, y1, z0), Vector3(-1, 0, 0),
		Vector2(0, sy), Vector2(sz, sy), Vector2(sz, 0), Vector2(0, 0))
	# +Y top
	_add_quad(st, Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y1, z0), Vector3(x0, y1, z0), Vector3(0, 1, 0),
		Vector2(0, sz), Vector2(sx, sz), Vector2(sx, 0), Vector2(0, 0))
	# -Y bottom
	_add_quad(st, Vector3(x0, y0, z0), Vector3(x1, y0, z0), Vector3(x1, y0, z1), Vector3(x0, y0, z1), Vector3(0, -1, 0),
		Vector2(0, sz), Vector2(sx, sz), Vector2(sx, 0), Vector2(0, 0))


func _add_beveled_baseboard_strip(st: SurfaceTool, x0: float, x1: float, z_wall: float, dir_z: float) -> void:
	# 3-segment commercial cove baseboard profile along X from x0..x1 at face z_wall, protruding along dir_z (+1 or -1):
	# Lower vertical cove face (0 -> 0.088m at +BASE_D), angled top bevel (0.088m -> BASE_H back to 0.003m), top micro lip
	var length := absf(x1 - x0)
	var u1 := length / 0.80
	var z_out := z_wall + dir_z * BASE_D
	var z_lip := z_wall + dir_z * 0.002
	var y_mid := BASE_H - 0.015

	var n_front := Vector3(0, 0, dir_z)
	var n_bevel := Vector3(0, 1.0, dir_z).normalized()

	if dir_z > 0.0:
		# Front face
		_add_quad(st, Vector3(x0, 0.0, z_out), Vector3(x1, 0.0, z_out), Vector3(x1, y_mid, z_out), Vector3(x0, y_mid, z_out),
			n_front, Vector2(0, 1.0), Vector2(u1, 1.0), Vector2(u1, 0.16), Vector2(0, 0.16))
		# Top 45-degree chamfer bevel (catches overhead fluorescent rim highlight!)
		_add_quad(st, Vector3(x0, y_mid, z_out), Vector3(x1, y_mid, z_out), Vector3(x1, BASE_H, z_lip), Vector3(x0, BASE_H, z_lip),
			n_bevel, Vector2(0, 0.16), Vector2(u1, 0.16), Vector2(u1, 0.0), Vector2(0, 0.0))
	else:
		_add_quad(st, Vector3(x1, 0.0, z_out), Vector3(x0, 0.0, z_out), Vector3(x0, y_mid, z_out), Vector3(x1, y_mid, z_out),
			n_front, Vector2(0, 1.0), Vector2(u1, 1.0), Vector2(u1, 0.16), Vector2(0, 0.16))
		_add_quad(st, Vector3(x1, y_mid, z_out), Vector3(x0, y_mid, z_out), Vector3(x0, BASE_H, z_lip), Vector3(x1, BASE_H, z_lip),
			n_bevel, Vector2(0, 0.16), Vector2(u1, 0.16), Vector2(u1, 0.0), Vector2(0, 0.0))


func _add_beveled_baseboard_strip_z(st: SurfaceTool, z0: float, z1: float, x_wall: float, dir_x: float) -> void:
	var length := absf(z1 - z0)
	var u1 := length / 0.80
	var x_out := x_wall + dir_x * BASE_D
	var x_lip := x_wall + dir_x * 0.002
	var y_mid := BASE_H - 0.015

	var n_front := Vector3(dir_x, 0, 0)
	var n_bevel := Vector3(dir_x, 1.0, 0).normalized()

	if dir_x > 0.0:
		_add_quad(st, Vector3(x_out, 0.0, z1), Vector3(x_out, 0.0, z0), Vector3(x_out, y_mid, z0), Vector3(x_out, y_mid, z1),
			n_front, Vector2(0, 1.0), Vector2(u1, 1.0), Vector2(u1, 0.16), Vector2(0, 0.16))
		_add_quad(st, Vector3(x_out, y_mid, z1), Vector3(x_out, y_mid, z0), Vector3(x_lip, BASE_H, z0), Vector3(x_lip, BASE_H, z1),
			n_bevel, Vector2(0, 0.16), Vector2(u1, 0.16), Vector2(u1, 0.0), Vector2(0, 0.0))
	else:
		_add_quad(st, Vector3(x_out, 0.0, z0), Vector3(x_out, 0.0, z1), Vector3(x_out, y_mid, z1), Vector3(x_out, y_mid, z0),
			n_front, Vector2(0, 1.0), Vector2(u1, 1.0), Vector2(u1, 0.16), Vector2(0, 0.16))
		_add_quad(st, Vector3(x_out, y_mid, z0), Vector3(x_out, y_mid, z1), Vector3(x_lip, BASE_H, z1), Vector3(x_lip, BASE_H, z0),
			n_bevel, Vector2(0, 0.16), Vector2(u1, 0.16), Vector2(u1, 0.0), Vector2(0, 0.0))


func _add_chamfered_prism(st: SurfaceTool, x0: float, x1: float, z0: float, z1: float, y0: float, y1: float, c: float, chamfer_x0: bool, chamfer_x1: bool) -> void:
	# Builds a solid vertical prism with architectural chamfered vertical corner beads (catches specular sheen!).
	# Profile points ordered CCW in XZ when viewed from +Y (Wait: in Godot +X right, +Z towards viewer, +Y up:
	# CCW from +Y is: front-left -> front-right -> back-right -> back-left).
	var pts: Array[Vector2] = []
	if chamfer_x0:
		pts.append(Vector2(x0, z1 - c))
		pts.append(Vector2(x0 + c, z1))
	else:
		pts.append(Vector2(x0, z1))
	if chamfer_x1:
		pts.append(Vector2(x1 - c, z1))
		pts.append(Vector2(x1, z1 - c))
		pts.append(Vector2(x1, z0 + c))
		pts.append(Vector2(x1 - c, z0))
	else:
		pts.append(Vector2(x1, z1))
		pts.append(Vector2(x1, z0))
	if chamfer_x0:
		pts.append(Vector2(x0 + c, z0))
		pts.append(Vector2(x0, z0 + c))
	else:
		pts.append(Vector2(x0, z0))

	var u_accum := 0.0
	var v0 := (H - y0) / TILE_METERS
	var v1 := (H - y1) / TILE_METERS
	var count := pts.size()
	for i in range(count):
		var a: Vector2 = pts[i]
		var b: Vector2 = pts[(i + 1) % count]
		var edge := b - a
		var seg_len := edge.length()
		if seg_len < 1e-5:
			continue
		# Outward normal for CCW polygon in (X, Z) with +Y up:
		# Tangent (edge.x, 0, edge.y) x Up(0, 1, 0) = (-edge.y, 0, edge.x)
		var n := Vector3(-edge.y, 0.0, edge.x).normalized()
		var u_next := u_accum + seg_len / TILE_METERS
		var seg_u := maxi(1, int(ceil(seg_len / 0.35)))
		_add_quad_subdiv(st,
			Vector3(a.x, y0, a.y),
			Vector3(b.x, y0, b.y),
			Vector3(b.x, y1, b.y),
			Vector3(a.x, y1, a.y),
			n,
			Vector2(u_accum, v0),
			Vector2(u_next, v0),
			Vector2(u_next, v1),
			Vector2(u_accum, v1),
			seg_u, 8
		)
		u_accum = u_next

	# Top & bottom caps for airtight SDFGI voxelization
	_add_quad(st, Vector3(x0, y1, z1), Vector3(x1, y1, z1), Vector3(x1, y1, z0), Vector3(x0, y1, z0), Vector3(0, 1, 0),
		Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
	_add_quad(st, Vector3(x0, y0, z0), Vector3(x1, y0, z0), Vector3(x1, y0, z1), Vector3(x0, y0, z1), Vector3(0, -1, 0),
		Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))


func _commit_surface(mesh: ArrayMesh, st: SurfaceTool, mat: Material) -> void:
	st.generate_tangents()
	st.set_material(mat)
	st.commit(mesh)


# ==============================================================================
# MODULAR MESH CONSTRUCTORS
# ==============================================================================

func _build_wall_mesh(length: float, height: float, thickness: float) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var hl := length * 0.5
	var ht := thickness * 0.5

	# Surface 0: Main Wallpapered Solid Drywall Body (exact 1.2m metric UVs, 8x8 subdivided against paraboloid bowing)
	var st_wall := SurfaceTool.new()
	st_wall.begin(Mesh.PRIMITIVE_TRIANGLES)
	var u_max := length / TILE_METERS
	var v_bot := height / TILE_METERS
	var v_top := 0.0
	# +Z face
	_add_quad_subdiv(st_wall, Vector3(-hl, 0, ht), Vector3(hl, 0, ht), Vector3(hl, height, ht), Vector3(-hl, height, ht),
		Vector3(0, 0, 1), Vector2(0, v_bot), Vector2(u_max, v_bot), Vector2(u_max, v_top), Vector2(0, v_top), 8, 8)
	# -Z face
	_add_quad_subdiv(st_wall, Vector3(hl, 0, -ht), Vector3(-hl, 0, -ht), Vector3(-hl, height, -ht), Vector3(hl, height, -ht),
		Vector3(0, 0, -1), Vector2(0, v_bot), Vector2(u_max, v_bot), Vector2(u_max, v_top), Vector2(0, v_top), 8, 8)
	# End caps (+X, -X) & Top/Bottom caps for 100% solid SDFGI & paraboloid shadow occlusion
	var u_side := thickness / TILE_METERS
	_add_quad_subdiv(st_wall, Vector3(hl, 0, ht), Vector3(hl, 0, -ht), Vector3(hl, height, -ht), Vector3(hl, height, ht),
		Vector3(1, 0, 0), Vector2(0, v_bot), Vector2(u_side, v_bot), Vector2(u_side, v_top), Vector2(0, v_top), 2, 8)
	_add_quad_subdiv(st_wall, Vector3(-hl, 0, -ht), Vector3(-hl, 0, ht), Vector3(-hl, height, ht), Vector3(-hl, height, -ht),
		Vector3(-1, 0, 0), Vector2(0, v_bot), Vector2(u_side, v_bot), Vector2(u_side, v_top), Vector2(0, v_top), 2, 8)
	_add_quad_subdiv(st_wall, Vector3(-hl, height, ht), Vector3(hl, height, ht), Vector3(hl, height, -ht), Vector3(-hl, height, -ht),
		Vector3(0, 1, 0), Vector2(0, 0), Vector2(u_max, 0), Vector2(u_max, u_side), Vector2(0, u_side), 8, 2)
	_add_quad_subdiv(st_wall, Vector3(-hl, 0, -ht), Vector3(hl, 0, -ht), Vector3(hl, 0, ht), Vector3(-hl, 0, ht),
		Vector3(0, -1, 0), Vector2(0, 0), Vector2(u_max, 0), Vector2(u_max, u_side), Vector2(0, u_side), 8, 2)
	_commit_surface(mesh, st_wall, mat_wallpaper)

	# Surface 1: Commercial Beveled Cove Baseboards on both faces
	var st_base := SurfaceTool.new()
	st_base.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_beveled_baseboard_strip(st_base, -hl, hl, ht, 1.0)
	_add_beveled_baseboard_strip(st_base, -hl, hl, -ht, -1.0)
	_commit_surface(mesh, st_base, mat_baseboard)

	# Surface 2: Upper ceiling perimeter aluminum wall-angle trim (sits right under 2.80m drop ceiling)
	var st_trim := SurfaceTool.new()
	st_trim.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_box(st_trim, Vector3(0.0, height - TRIM_H * 0.5, ht + TRIM_D * 0.5), Vector3(length, TRIM_H, TRIM_D), 0.5)
	_add_box(st_trim, Vector3(0.0, height - TRIM_H * 0.5, -ht - TRIM_D * 0.5), Vector3(length, TRIM_H, TRIM_D), 0.5)
	_commit_surface(mesh, st_trim, mat_tbar)

	# Surface 3: Hidden Above-Ceiling Plenum Baffle (Y=2.825..3.36m, safely hidden above the 2.814m ceiling tiles!)
	# & Subfloor Skirt (Y=-0.20..-0.01m)
	var st_baffle := SurfaceTool.new()
	st_baffle.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_box(st_baffle, Vector3(0.0, height + 0.295, 0.0), Vector3(length, 0.54, thickness - 0.02), 1.0)
	_add_box(st_baffle, Vector3(0.0, -0.11, 0.0), Vector3(length, 0.20, thickness - 0.02), 1.0)
	_commit_surface(mesh, st_baffle, mat_plenum_black)

	return mesh


func _build_endcap_mesh(depth_x: float, height: float, thickness_z: float, chamfer: float) -> ArrayMesh:
	# Mounted flush at X=0 extending to X=+depth_x (+0.16m) with chamfered exposed tip corners & 3-sided baseboard wrap
	var mesh := ArrayMesh.new()
	var ht := thickness_z * 0.5

	var st_wall := SurfaceTool.new()
	st_wall.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_chamfered_prism(st_wall, 0.0, depth_x, -ht, ht, 0.0, height, chamfer, false, true)
	_commit_surface(mesh, st_wall, mat_wallpaper)

	# Continuous 3-sided beveled baseboard around the exposed partition end (+Z, -Z, +X)
	var st_base := SurfaceTool.new()
	st_base.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_beveled_baseboard_strip(st_base, 0.0, depth_x + BASE_D, ht, 1.0)
	_add_beveled_baseboard_strip(st_base, 0.0, depth_x + BASE_D, -ht, -1.0)
	_add_beveled_baseboard_strip_z(st_base, -ht - BASE_D, ht + BASE_D, depth_x, 1.0)
	_commit_surface(mesh, st_base, mat_baseboard)

	# Ceiling trim wrapping endcap
	var st_trim := SurfaceTool.new()
	st_trim.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_box(st_trim, Vector3(depth_x * 0.5 + TRIM_D * 0.5, height - TRIM_H * 0.5, ht + TRIM_D * 0.5), Vector3(depth_x + TRIM_D, TRIM_H, TRIM_D), 0.5)
	_add_box(st_trim, Vector3(depth_x * 0.5 + TRIM_D * 0.5, height - TRIM_H * 0.5, -ht - TRIM_D * 0.5), Vector3(depth_x + TRIM_D, TRIM_H, TRIM_D), 0.5)
	_add_box(st_trim, Vector3(depth_x + TRIM_D * 0.5, height - TRIM_H * 0.5, 0.0), Vector3(TRIM_D, TRIM_H, thickness_z + TRIM_D * 2.0), 0.5)
	_commit_surface(mesh, st_trim, mat_tbar)

	# Above-ceiling plenum baffle for endcap (hidden safely above ceiling tiles at Y=2.825+)
	var st_baffle := SurfaceTool.new()
	st_baffle.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_box(st_baffle, Vector3(depth_x * 0.5, height + 0.295, 0.0), Vector3(depth_x - 0.01, 0.54, thickness_z - 0.02), 1.0)
	_commit_surface(mesh, st_baffle, mat_plenum_black)

	return mesh


func _build_corner_seal_mesh(thickness: float, height: float) -> ArrayMesh:
	# Airtight exterior 0.32x0.32 corner block sealing perimeter wall corners (prevents any SDFGI sky leak)
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_box(st, Vector3(0.0, height * 0.5, 0.0), Vector3(thickness, height + 0.35, thickness), 1.0)
	_commit_surface(mesh, st, mat_plenum_black)
	return mesh


func _build_pillar_mesh(width: float, height: float, chamfer: float) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var hw := width * 0.5

	var st_wall := SurfaceTool.new()
	st_wall.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_chamfered_prism(st_wall, -hw, hw, -hw, hw, 0.0, height, chamfer, true, true)
	_commit_surface(mesh, st_wall, mat_wallpaper)

	# 4-sided wrapped cove baseboard
	var st_base := SurfaceTool.new()
	st_base.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_beveled_baseboard_strip(st_base, -hw - BASE_D, hw + BASE_D, hw, 1.0)
	_add_beveled_baseboard_strip(st_base, -hw - BASE_D, hw + BASE_D, -hw, -1.0)
	_add_beveled_baseboard_strip_z(st_base, -hw - BASE_D, hw + BASE_D, hw, 1.0)
	_add_beveled_baseboard_strip_z(st_base, -hw - BASE_D, hw + BASE_D, -hw, -1.0)
	_commit_surface(mesh, st_base, mat_baseboard)

	# 4-sided ceiling collar trim
	var st_trim := SurfaceTool.new()
	st_trim.begin(Mesh.PRIMITIVE_TRIANGLES)
	var outer := width + TRIM_D * 2.0
	_add_box(st_trim, Vector3(0.0, height - TRIM_H * 0.5, hw + TRIM_D * 0.5), Vector3(outer, TRIM_H, TRIM_D), 0.5)
	_add_box(st_trim, Vector3(0.0, height - TRIM_H * 0.5, -hw - TRIM_D * 0.5), Vector3(outer, TRIM_H, TRIM_D), 0.5)
	_add_box(st_trim, Vector3(hw + TRIM_D * 0.5, height - TRIM_H * 0.5, 0.0), Vector3(TRIM_D, TRIM_H, width), 0.5)
	_add_box(st_trim, Vector3(-hw - TRIM_D * 0.5, height - TRIM_H * 0.5, 0.0), Vector3(TRIM_D, TRIM_H, width), 0.5)
	_commit_surface(mesh, st_trim, mat_tbar)

	return mesh


func _build_floor_mesh(sx: float, sz: float, thickness: float) -> ArrayMesh:
	var mesh := ArrayMesh.new()
	var hx := sx * 0.5
	var hz := sz * 0.5

	# Surface 0: Top damp carpet surface at exact Y = 0.0 (+Y normal, aligned tangent)
	var st_top := SurfaceTool.new()
	st_top.begin(Mesh.PRIMITIVE_TRIANGLES)
	var u_max := sx / TILE_METERS
	var v_max := sz / TILE_METERS
	_add_quad(st_top,
		Vector3(-hx, 0.0, hz), Vector3(hx, 0.0, hz), Vector3(hx, 0.0, -hz), Vector3(-hx, 0.0, -hz),
		Vector3(0, 1, 0),
		Vector2(0, v_max), Vector2(u_max, v_max), Vector2(u_max, 0), Vector2(0, 0)
	)
	_commit_surface(mesh, st_top, mat_carpet)

	# Surface 1: Solid 0.32m subfloor slab for airtight SDFGI blocking
	var st_sub := SurfaceTool.new()
	st_sub.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_box(st_sub, Vector3(0.0, -thickness * 0.5 - 0.001, 0.0), Vector3(sx, thickness, sz), 1.0)
	_commit_surface(mesh, st_sub, mat_plenum_black)

	return mesh


func _build_outlet_mesh() -> ArrayMesh:
	# Commercial US duplex electrical wall outlet (0.072m x 0.115m x 0.008m beveled plate)
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var w := 0.074
	var h := 0.118
	var d := 0.008
	var hw := w * 0.5
	var hh := h * 0.5
	var bev := 0.004

	# Front recessed plate face
	_add_quad(st, Vector3(-hw + bev, -hh + bev, d), Vector3(hw - bev, -hh + bev, d), Vector3(hw - bev, hh - bev, d), Vector3(-hw + bev, hh - bev, d),
		Vector3(0, 0, 1), Vector2(0.05, 0.95), Vector2(0.95, 0.95), Vector2(0.95, 0.05), Vector2(0.05, 0.05))
	# 4 beveled plate sides (consistent CCW p0=BL, p1=BR, p2=TR, p3=TL viewed from outside)
	# Top bevel (+Y, +Z)
	_add_quad(st, Vector3(-hw + bev, hh - bev, d), Vector3(hw - bev, hh - bev, d), Vector3(hw, hh, 0), Vector3(-hw, hh, 0),
		Vector3(0, 1, 1).normalized(), Vector2(0.05, 0.05), Vector2(0.95, 0.05), Vector2(1, 0), Vector2(0, 0))
	# Bottom bevel (-Y, +Z)
	_add_quad(st, Vector3(-hw, -hh, 0), Vector3(hw, -hh, 0), Vector3(hw - bev, -hh + bev, d), Vector3(-hw + bev, -hh + bev, d),
		Vector3(0, -1, 1).normalized(), Vector2(0, 1), Vector2(1, 1), Vector2(0.95, 0.95), Vector2(0.05, 0.95))
	# Right bevel (+X, +Z)
	_add_quad(st, Vector3(hw - bev, -hh + bev, d), Vector3(hw, -hh, 0), Vector3(hw, hh, 0), Vector3(hw - bev, hh - bev, d),
		Vector3(1, 0, 1).normalized(), Vector2(0.95, 0.95), Vector2(1, 1), Vector2(1, 0), Vector2(0.95, 0.05))
	# Left bevel (-X, +Z)
	_add_quad(st, Vector3(-hw, -hh, 0), Vector3(-hw + bev, -hh + bev, d), Vector3(-hw + bev, hh - bev, d), Vector3(-hw, hh, 0),
		Vector3(-1, 0, 1).normalized(), Vector2(0, 1), Vector2(0.05, 0.95), Vector2(0.05, 0.05), Vector2(0, 0))
	_commit_surface(mesh, st, mat_outlet)
	return mesh


func _build_ceiling_tbar_mesh(sx: float, sz: float) -> ArrayMesh:
	# Real 3D aluminum T-bar grid dividing a 2.40m x 2.40m bay into 4 (X=0.6m) x 2 (Z=1.2m) cells.
	# Lower visible T-flange sits from Y=0.000 to Y=0.006, vertical web rises to Y=0.032.
	# Acoustic tiles rest recessed at Y=+0.014 above the T-bar face -> real 3D recessed shadow pockets!
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var flange_w := 0.026
	var flange_h := 0.006
	var web_w := 0.006
	var web_h := 0.028

	# Main runners along Z at X = -1.2, -0.6, 0.0, +0.6, +1.2
	for ix in range(5):
		var x_pos := -1.2 + float(ix) * 0.60
		var fw := flange_w if (ix > 0 and ix < 4) else flange_w * 0.5
		var x_shift := 0.0
		if ix == 0:
			x_shift = fw * 0.5
		elif ix == 4:
			x_shift = -fw * 0.5
		_add_box(st, Vector3(x_pos + x_shift, flange_h * 0.5, 0.0), Vector3(fw, flange_h, sz), 0.5)
		_add_box(st, Vector3(x_pos + x_shift, flange_h + web_h * 0.5, 0.0), Vector3(web_w, web_h, sz), 0.5)

	# Cross tees along X at Z = -1.2, 0.0, +1.2
	for iz in range(3):
		var z_pos := -1.2 + float(iz) * 1.20
		var fw := flange_w if (iz == 1) else flange_w * 0.5
		var z_shift := 0.0
		if iz == 0:
			z_shift = fw * 0.5
		elif iz == 2:
			z_shift = -fw * 0.5
		_add_box(st, Vector3(0.0, flange_h * 0.5, z_pos + z_shift), Vector3(sx, flange_h, fw), 0.5)
		_add_box(st, Vector3(0.0, flange_h + web_h * 0.5, z_pos + z_shift), Vector3(sx, web_h, web_w), 0.5)

	_commit_surface(mesh, st, mat_tbar)
	return mesh


func _build_ceiling_tbar_centered_mesh(sx: float, sz: float) -> ArrayMesh:
	# Variant T-bar grid for lit/unlit troffer bays where the 0.60m x 1.20m troffer sits
	# cleanly centered at Z=0.0 (inset 0.60m from perimeter walls -> smooth scalloped wall wash!)
	# Column ix=1 (X=-0.6..0.0) has cross-tees at Z=-0.6 and Z=+0.6 instead of Z=0.0.
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var flange_w := 0.026
	var flange_h := 0.006
	var web_w := 0.006
	var web_h := 0.028

	# Main runners along Z at X = -1.2, -0.6, 0.0, +0.6, +1.2
	for ix in range(5):
		var x_pos := -1.2 + float(ix) * 0.60
		var fw := flange_w if (ix > 0 and ix < 4) else flange_w * 0.5
		var x_shift := 0.0
		if ix == 0:
			x_shift = fw * 0.5
		elif ix == 4:
			x_shift = -fw * 0.5
		_add_box(st, Vector3(x_pos + x_shift, flange_h * 0.5, 0.0), Vector3(fw, flange_h, sz), 0.5)
		_add_box(st, Vector3(x_pos + x_shift, flange_h + web_h * 0.5, 0.0), Vector3(web_w, web_h, sz), 0.5)

	# Perimeter cross-tees at Z = -1.2 and Z = +1.2
	for iz in [0, 2]:
		var z_pos := -1.2 + float(iz) * 1.20
		var fw := flange_w * 0.5
		var z_shift := fw * 0.5 if iz == 0 else -fw * 0.5
		_add_box(st, Vector3(0.0, flange_h * 0.5, z_pos + z_shift), Vector3(sx, flange_h, fw), 0.5)
		_add_box(st, Vector3(0.0, flange_h + web_h * 0.5, z_pos + z_shift), Vector3(sx, web_h, web_w), 0.5)

	# Center Z=0.0 cross-tees ONLY in non-troffer columns (X=-1.2..-0.6 and X=0.0..+1.2)
	_add_box(st, Vector3(-0.90, flange_h * 0.5, 0.0), Vector3(0.60, flange_h, flange_w), 0.5)
	_add_box(st, Vector3(-0.90, flange_h + web_h * 0.5, 0.0), Vector3(0.60, web_h, web_w), 0.5)
	_add_box(st, Vector3(0.60, flange_h * 0.5, 0.0), Vector3(1.20, flange_h, flange_w), 0.5)
	_add_box(st, Vector3(0.60, flange_h + web_h * 0.5, 0.0), Vector3(1.20, web_h, web_w), 0.5)

	# Troffer column (X=-0.6..0.0) framing cross-tees at Z = -0.60 and Z = +0.60
	for z_tr in [-0.60, 0.60]:
		_add_box(st, Vector3(-0.30, flange_h * 0.5, z_tr), Vector3(0.60, flange_h, flange_w), 0.5)
		_add_box(st, Vector3(-0.30, flange_h + web_h * 0.5, z_tr), Vector3(0.60, web_h, web_w), 0.5)

	_commit_surface(mesh, st, mat_tbar)
	return mesh


func _build_ceiling_plenum_mesh(sx: float, sz: float, plenum_h: float) -> ArrayMesh:
	# Airtight solid ceiling cap sitting well above the drop ceiling (Y = +0.26m..+0.61m)
	# Gives >0.24m clearance above acoustic tiles so SDFGI 0.20m ceiling voxels stay bright and un-occluded!
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	_add_box(st, Vector3(0.0, 0.26 + plenum_h * 0.5, 0.0), Vector3(sx, plenum_h, sz), 1.0)
	_commit_surface(mesh, st, mat_plenum_black)
	return mesh


func _build_single_ceiling_tile_mesh(sx: float, sz: float, thick: float) -> ArrayMesh:
	# Individual 0.576m x 1.176m mineral fiber acoustic board, bottom face at Y=0.0 facing -Y
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hx := sx * 0.5
	var hz := sz * 0.5
	# Bottom visible face (-Y normal, exact [0..1] UV matching 1024x2048 ceiling_tile_albedo!)
	_add_quad(st,
		Vector3(-hx, 0.0, -hz), Vector3(hx, 0.0, -hz), Vector3(hx, 0.0, hz), Vector3(-hx, 0.0, hz),
		Vector3(0, -1, 0),
		Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)
	)
	# Perimeter thickness & top face
	_add_quad(st, Vector3(-hx, thick, hz), Vector3(hx, thick, hz), Vector3(hx, thick, -hz), Vector3(-hx, thick, -hz),
		Vector3(0, 1, 0), Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1))
	_add_quad(st, Vector3(-hx, 0, hz), Vector3(hx, 0, hz), Vector3(hx, thick, hz), Vector3(-hx, thick, hz),
		Vector3(0, 0, 1), Vector2(0, 0), Vector2(1, 0), Vector2(1, 0.05), Vector2(0, 0.05))
	_add_quad(st, Vector3(hx, 0, -hz), Vector3(-hx, 0, -hz), Vector3(-hx, thick, -hz), Vector3(hx, thick, -hz),
		Vector3(0, 0, -1), Vector2(0, 0), Vector2(1, 0), Vector2(1, 0.05), Vector2(0, 0.05))
	_add_quad(st, Vector3(hx, 0, hz), Vector3(hx, 0, -hz), Vector3(hx, thick, -hz), Vector3(hx, thick, hz),
		Vector3(1, 0, 0), Vector2(0, 0), Vector2(1, 0), Vector2(1, 0.05), Vector2(0, 0.05))
	_add_quad(st, Vector3(-hx, 0, -hz), Vector3(-hx, 0, hz), Vector3(-hx, thick, hz), Vector3(-hx, thick, -hz),
		Vector3(-1, 0, 0), Vector2(0, 0), Vector2(1, 0), Vector2(1, 0.05), Vector2(0, 0.05))
	_commit_surface(mesh, st, mat_ceiling_tile)
	return mesh


func _build_troffer_housing_mesh(sx: float, sz: float) -> ArrayMesh:
	# Recessed anodized aluminum troffer frame bezel + sealed top metal box
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)

	var frame_w := 0.024
	var frame_h := 0.022
	var hx := sx * 0.5
	var hz := sz * 0.5

	# 4 stepped bezel bars surrounding the recessed prismatic lens
	_add_box(st, Vector3(-hx + frame_w * 0.5, frame_h * 0.5, 0.0), Vector3(frame_w, frame_h, sz), 0.5)
	_add_box(st, Vector3(hx - frame_w * 0.5, frame_h * 0.5, 0.0), Vector3(frame_w, frame_h, sz), 0.5)
	_add_box(st, Vector3(0.0, frame_h * 0.5, -hz + frame_w * 0.5), Vector3(sx - frame_w * 2.0, frame_h, frame_w), 0.5)
	_add_box(st, Vector3(0.0, frame_h * 0.5, hz - frame_w * 0.5), Vector3(sx - frame_w * 2.0, frame_h, frame_w), 0.5)
	# Top reflector metal backpan
	_add_box(st, Vector3(0.0, 0.058, 0.0), Vector3(sx, 0.014, sz), 0.5)

	_commit_surface(mesh, st, mat_tbar)
	return mesh


func _build_troffer_diffuser_mesh(sx: float, sz: float) -> ArrayMesh:
	# Recessed K-12 prismatic acrylic diffuser lens facing straight downward (-Y)
	var mesh := ArrayMesh.new()
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var hx := sx * 0.5
	var hz := sz * 0.5
	_add_quad(st,
		Vector3(-hx, 0.0, -hz), Vector3(hx, 0.0, -hz), Vector3(hx, 0.0, hz), Vector3(-hx, 0.0, hz),
		Vector3(0, -1, 0),
		Vector2(0, 0), Vector2(1, 0), Vector2(1, 1), Vector2(0, 1)
	)
	_commit_surface(mesh, st, mat_troffer_lit)
	return mesh


# ==============================================================================
# MODULAR PREFAB (.TSCN) PACKERS
# ==============================================================================

func _set_owner_recursive(node: Node, owner_root: Node) -> void:
	for child in node.get_children():
		child.owner = owner_root
		if child.scene_file_path.is_empty():
			_set_owner_recursive(child, owner_root)


func _save_prefab(root: Node, path: String) -> void:
	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	var err := packed.pack(root)
	assert(err == OK, "Failed to pack scene: " + path)
	var save_err := ResourceSaver.save(packed, path)
	assert(save_err == OK, "Failed to save scene: " + path)
	root.free()
	print("  packed ", path)


func _make_static_box_collider(name_str: String, center: Vector3, size: Vector3) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.name = name_str
	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	col.position = center
	body.add_child(col)
	return body


func _pack_wall_prefab(path: String, root_name: String, with_outlet: bool) -> void:
	var root := Node3D.new()
	root.name = root_name

	var mi := MeshInstance3D.new()
	mi.name = "WallMesh"
	mi.mesh = load("res://assets/meshes/wall_240.res")
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	root.add_child(mi)

	if with_outlet:
		var om := MeshInstance3D.new()
		om.name = "OutletMesh"
		om.mesh = load("res://assets/meshes/wall_outlet.res")
		om.gi_mode = GeometryInstance3D.GI_MODE_STATIC
		om.position = Vector3(0.45, 0.36, HALF_T)
		root.add_child(om)

	root.add_child(_make_static_box_collider("WallCollider", Vector3(0.0, H * 0.5, 0.0), Vector3(WALL_L, H, WALL_T)))
	_save_prefab(root, path)


func _pack_endcap_prefab(path: String) -> void:
	var root := Node3D.new()
	root.name = "ModWallEndcap"

	var mi := MeshInstance3D.new()
	mi.name = "EndcapMesh"
	mi.mesh = load("res://assets/meshes/wall_endcap.res")
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	root.add_child(mi)

	root.add_child(_make_static_box_collider("EndcapCollider", Vector3(HALF_T * 0.5, H * 0.5, 0.0), Vector3(HALF_T, H, WALL_T)))
	_save_prefab(root, path)


func _pack_corner_seal_prefab(path: String) -> void:
	var root := Node3D.new()
	root.name = "ModWallCornerSeal"

	var mi := MeshInstance3D.new()
	mi.name = "CornerSealMesh"
	mi.mesh = load("res://assets/meshes/wall_corner_seal.res")
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	root.add_child(mi)

	_save_prefab(root, path)


func _pack_pillar_prefab(path: String) -> void:
	var root := Node3D.new()
	root.name = "ModPillar48"

	var mi := MeshInstance3D.new()
	mi.name = "PillarMesh"
	mi.mesh = load("res://assets/meshes/pillar_48.res")
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	root.add_child(mi)

	root.add_child(_make_static_box_collider("PillarCollider", Vector3(0.0, H * 0.5, 0.0), Vector3(PILLAR_W, H, PILLAR_W)))
	_save_prefab(root, path)


func _pack_floor_prefab(path: String) -> void:
	var root := Node3D.new()
	root.name = "ModFloor240"

	var mi := MeshInstance3D.new()
	mi.name = "FloorMesh"
	mi.mesh = load("res://assets/meshes/floor_240.res")
	mi.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	root.add_child(mi)

	root.add_child(_make_static_box_collider("FloorCollider", Vector3(0.0, -0.16, 0.0), Vector3(WALL_L, 0.32, WALL_L)))
	_save_prefab(root, path)


func _pack_troffer_prefab(path: String, root_name: String, is_lit: bool) -> void:
	var root := Node3D.new()
	root.name = root_name

	var housing := MeshInstance3D.new()
	housing.name = "TrofferHousing"
	housing.mesh = load("res://assets/meshes/troffer_housing.res")
	housing.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	root.add_child(housing)

	var pane := MeshInstance3D.new()
	pane.name = "PrismaticDiffuser"
	pane.mesh = load("res://assets/meshes/troffer_diffuser.res")
	pane.position = Vector3(0.0, 0.016, 0.0)
	pane.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	# Disable shadow casting on the acrylic pane itself so AreaLight3D cleanly illuminates below
	pane.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	pane.material_override = mat_troffer_lit if is_lit else mat_troffer_unlit
	root.add_child(pane)

	if is_lit:
		# 1. Godot 4.8 native rectangular AreaLight3D (LTC specular + PCSS soft shadows + Contact Shadows)
		#    Tight shadow bias & normal bias keep T-junction walls 100% leak-proof.
		var area := AreaLight3D.new()
		area.name = "FluorescentAreaLight"
		area.position = Vector3(0.0, -0.048, 0.0)
		area.rotation_degrees = Vector3(-90.0, 0.0, 0.0)
		area.area_size = Vector2(0.54, 1.14)
		area.area_range = 10.5
		area.area_attenuation = 1.38
		area.area_normalize_energy = true
		area.area_texture = tex_troffer_area
		area.light_color = Color(1.0, 0.970, 0.860, 1.0)
		area.light_energy = 5.2
		area.light_indirect_energy = 1.5
		area.light_volumetric_fog_energy = 0.65
		area.light_specular = 1.15
		area.shadow_enabled = true
		area.shadow_bias = 0.022
		area.shadow_normal_bias = 0.65
		area.shadow_blur = 1.75
		area.shadow_contact_shadows_allow = true
		area.shadow_contact_shadows_blur = 0.85
		area.distance_fade_enabled = true
		area.distance_fade_begin = 18.0
		area.distance_fade_shadow = 14.0
		area.distance_fade_length = 6.0
		root.add_child(area)

		# 2. Paired Diffuser Side-Scatter & Ceiling-Wash OmniLight3D
		#    Uses linear SHADOW_CUBE (eliminates non-linear dual-paraboloid semicircular wall bowing/leaking!)
		#    with zero light_size & tight shadow bias so corners stay razor-clean and leak-free.
		var bounce := OmniLight3D.new()
		bounce.name = "FluorescentBounceLight"
		bounce.position = Vector3(0.0, -0.14, 0.0)
		bounce.omni_range = 9.8
		bounce.omni_attenuation = 1.55
		bounce.omni_shadow_mode = OmniLight3D.SHADOW_CUBE
		bounce.light_size = 0.0
		bounce.light_color = Color(1.0, 0.958, 0.825, 1.0)
		bounce.light_energy = 0.88
		bounce.light_indirect_energy = 1.5
		bounce.light_specular = 0.12
		bounce.light_volumetric_fog_energy = 0.25
		bounce.shadow_enabled = true
		bounce.shadow_bias = 0.025
		bounce.shadow_normal_bias = 0.55
		bounce.shadow_blur = 1.5
		bounce.shadow_contact_shadows_allow = false
		bounce.distance_fade_enabled = true
		bounce.distance_fade_begin = 18.0
		bounce.distance_fade_shadow = 14.0
		bounce.distance_fade_length = 6.0
		root.add_child(bounce)

	_save_prefab(root, path)


func _pack_ceiling_bay_prefab(path: String, root_name: String, mode: String) -> void:
	# 2.40m x 2.40m drop-ceiling unit: 4 columns (X = -0.9, -0.3, +0.3, +0.9)
	# For lit/unlit bays, column ix=1 places the 0.6x1.2m troffer centered at Z=0.0
	# flanked by two 0.6x0.6m acoustic tiles at Z=-0.9 and Z=+0.9 (0.6m clearance from walls!).
	var root := Node3D.new()
	root.name = root_name

	var has_troffer := (mode == "lit" or mode == "unlit")

	var tbar := MeshInstance3D.new()
	tbar.name = "TBarGrid"
	tbar.mesh = load("res://assets/meshes/ceiling_tbar_centered_240.res" if has_troffer else "res://assets/meshes/ceiling_tbar_240.res")
	tbar.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	# Disable shadow-map casting on 6mm thin metal strips (Contact Shadows + SSAO handle micro crevices cleanly!)
	tbar.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(tbar)

	var plenum := MeshInstance3D.new()
	plenum.name = "AirtightPlenum"
	plenum.mesh = load("res://assets/meshes/ceiling_plenum_240.res")
	plenum.gi_mode = GeometryInstance3D.GI_MODE_STATIC
	root.add_child(plenum)

	var tile_mesh: Mesh = load("res://assets/meshes/ceiling_tile_60x120.res")
	var tile_half_mesh: Mesh = load("res://assets/meshes/ceiling_tile_60x60.res")
	var troffer_scene_lit: PackedScene = load("res://scenes/modules/mod_troffer_lit.tscn")
	var troffer_scene_unlit: PackedScene = load("res://scenes/modules/mod_troffer_unlit.tscn")

	var x_centers := [-0.90, -0.30, 0.30, 0.90]
	var z_centers := [-0.60, 0.60]

	for ix in range(4):
		if has_troffer and ix == 1:
			# Centered troffer at Z=0.0 + two flanking 0.6x0.6 tiles at Z=-0.9 and Z=+0.9
			var tr_inst: Node3D = (troffer_scene_lit if mode == "lit" else troffer_scene_unlit).instantiate()
			tr_inst.name = "Troffer"
			tr_inst.position = Vector3(x_centers[ix], 0.004, 0.0)
			root.add_child(tr_inst)

			for z_half_idx in range(2):
				var zh := -0.90 if z_half_idx == 0 else 0.90
				var th := MeshInstance3D.new()
				th.name = "TileHalf_%d" % z_half_idx
				th.mesh = tile_half_mesh
				th.gi_mode = GeometryInstance3D.GI_MODE_STATIC
				th.position = Vector3(x_centers[ix], 0.014, zh)
				root.add_child(th)
		else:
			for iz in range(2):
				var tm := MeshInstance3D.new()
				tm.name = "Tile_%d_%d" % [ix, iz]
				tm.mesh = tile_mesh
				tm.gi_mode = GeometryInstance3D.GI_MODE_STATIC
				tm.position = Vector3(x_centers[ix], 0.014, z_centers[iz])
				if mode == "sag" and ix == 2 and iz == 1:
					tm.position = Vector3(x_centers[ix] + 0.008, 0.024, z_centers[iz] - 0.010)
					tm.rotation_degrees = Vector3(1.1, 0.4, -1.7)
				root.add_child(tm)

	root.add_child(_make_static_box_collider("CeilingCollider", Vector3(0.0, 0.16, 0.0), Vector3(WALL_L, 0.32, WALL_L)))
	_save_prefab(root, path)
