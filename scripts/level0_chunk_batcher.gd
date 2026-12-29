extends RefCounted
class_name Level0ChunkBatcher

## Thread-safe runtime chunk static geometry, single-surface shadow proxy & occluder batcher.
##
## Loads raw vertex/normal/tangent/UV/index arrays from authoritative Blender-exported
## res://assets/models/*.glb files ONCE on the main thread, precomputes the 4 cardinal
## Y-rotations for zero-cost C++ memcpy batching on WorkerThreadPool threads, and commits
## each chunk into:
##   - ArchVisualMesh    (cast_shadow=OFF,          gi_mode=GI_MODE_STATIC)
##   - ChunkShadowProxy  (cast_shadow=SHADOWS_ONLY, gi_mode=GI_MODE_DISABLED, 1 single surface!)
##   - DetailNoShadow    (cast_shadow=OFF,          gi_mode=GI_MODE_STATIC)
##   - FloorContactAO    (cast_shadow=OFF,          gi_mode=GI_MODE_DISABLED)

const BUCKET_SHADOW_ARCH := 0
const BUCKET_NO_SHADOW := 1
const BUCKET_FLOOR_AO := 2

const GLB_PATHS := {
	"floor_240": "res://assets/models/floor_240.glb",
	"ceiling_tbar_240": "res://assets/models/ceiling_tbar_240.glb",
	"ceiling_tbar_centered_240": "res://assets/models/ceiling_tbar_centered_240.glb",
	"ceiling_tbar_vent_240": "res://assets/models/ceiling_tbar_vent_240.glb",
	"ceiling_plenum_240": "res://assets/models/ceiling_plenum_240.glb",
	"ceiling_tile_60x120": "res://assets/models/ceiling_tile_60x120.glb",
	"ceiling_tile_60x60": "res://assets/models/ceiling_tile_60x60.glb",
	"ceiling_hvac_60x60": "res://assets/models/ceiling_hvac_60x60.glb",
	"troffer_housing": "res://assets/models/troffer_housing.glb",
	"troffer_diffuser_unlit": "res://assets/models/troffer_diffuser_unlit.glb",
	"wall_og_bumper_240": "res://assets/models/wall_og_bumper_240.glb",
	"wall_og_corridor_240": "res://assets/models/wall_og_corridor_240.glb",
	"wall_og_dropped_240": "res://assets/models/wall_og_dropped_240.glb",
	"wall_og_clean_240": "res://assets/models/wall_og_clean_240.glb",
	"wall_og_endcap": "res://assets/models/wall_og_endcap.glb",
	"wall_og_corridor_endcap": "res://assets/models/wall_og_corridor_endcap.glb",
	"wall_og_dropped_endcap": "res://assets/models/wall_og_dropped_endcap.glb",
	"wall_og_corner_16": "res://assets/models/wall_og_corner_16.glb",
	"wall_og_corridor_corner_16": "res://assets/models/wall_og_corridor_corner_16.glb",
	"wall_og_dropped_corner_16": "res://assets/models/wall_og_dropped_corner_16.glb",
	"pillar_og_48": "res://assets/models/pillar_og_48.glb",
	"wall_outlet": "res://assets/models/wall_outlet.glb",
	"stairwell_480": "res://assets/models/stairwell_480.glb",
	"floor_ao_wall_240": "res://assets/models/floor_ao_wall_240.glb",
	"floor_ao_endcap": "res://assets/models/floor_ao_endcap.glb",
	"floor_ao_corner_16": "res://assets/models/floor_ao_corner_16.glb",
	"floor_ao_pillar_48": "res://assets/models/floor_ao_pillar_48.glb",
}


class SurfaceAccum extends RefCounted:
	var verts := PackedVector3Array()
	var normals := PackedVector3Array()
	var tangents := PackedFloat32Array()
	var uvs := PackedVector2Array()
	var indices := PackedInt32Array()
	var has_n := false
	var has_t := false
	var has_u := false


# model_key -> Array[Dictionary] of cached surface templates (read-only after load_library!)
var _models: Dictionary = {}


func load_library() -> void:
	_models.clear()
	for key in GLB_PATHS:
		var path: String = GLB_PATHS[key]
		var scn := load(path) as PackedScene
		assert(scn != null, "Level0ChunkBatcher: missing GLB " + path)
		var root_node := scn.instantiate() as Node3D
		var surf_list: Array = []
		_extract_node_meshes(root_node, Transform3D.IDENTITY, surf_list)
		root_node.free()
		_models[key] = surf_list


func _extract_node_meshes(node: Node, parent_xform: Transform3D, out_list: Array) -> void:
	var cur_xform := parent_xform
	if node is Node3D:
		cur_xform = parent_xform * (node as Node3D).transform

	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			for s in range(mi.mesh.get_surface_count()):
				var arr := mi.mesh.surface_get_arrays(s)
				if arr.is_empty():
					continue
				var verts: PackedVector3Array = arr[Mesh.ARRAY_VERTEX]
				if verts.is_empty():
					continue
				var normals: PackedVector3Array = arr[Mesh.ARRAY_NORMAL] if arr[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
				var tangents: PackedFloat32Array = arr[Mesh.ARRAY_TANGENT] if arr[Mesh.ARRAY_TANGENT] != null else PackedFloat32Array()
				var uvs: PackedVector2Array = arr[Mesh.ARRAY_TEX_UV] if arr[Mesh.ARRAY_TEX_UV] != null else PackedVector2Array()
				var indices: PackedInt32Array
				if arr[Mesh.ARRAY_INDEX] != null and (arr[Mesh.ARRAY_INDEX] as PackedInt32Array).size() > 0:
					indices = arr[Mesh.ARRAY_INDEX]
				else:
					indices = PackedInt32Array()
					indices.resize(verts.size())
					for vi in range(verts.size()):
						indices[vi] = vi

				if cur_xform != Transform3D.IDENTITY:
					verts = cur_xform * verts
					if not normals.is_empty():
						var nb := cur_xform.basis.inverse().transposed()
						normals = _transform_normals(normals, nb, true)
					if not tangents.is_empty():
						tangents = _transform_tangents(tangents, cur_xform.basis)

				var mat: Material = mi.get_active_material(s)
				var mat_path := mat.resource_path if mat != null else ""
				var is_wp := mat_path.contains("mat_wallpaper")
				# Tiny 6-14mm wall trim/baseboard/bumper strips are handled by Contact Shadows + SSAO,
				# keeping the 1-surface ChunkShadowProxy clean and lean while preserving all 8x8 walls,
				# plenum seals, floors, pillars, and stairwell treads/handrails!
				var cast_in_proxy := not (
					mat_path.contains("mat_tbar")
					or mat_path.contains("mat_bumper_rail")
					or mat_path.contains("mat_baseboard")
				)

				var rot_verts: Array[PackedVector3Array] = []
				var rot_normals: Array[PackedVector3Array] = []
				var rot_tangents: Array[PackedFloat32Array] = []
				for ri in range(4):
					var ang := float(ri) * (PI * 0.5)
					var b := Basis(Vector3.UP, ang)
					var xf := Transform3D(b, Vector3.ZERO)
					rot_verts.append(verts if ri == 0 else (xf * verts))
					if normals.is_empty():
						rot_normals.append(PackedVector3Array())
					else:
						rot_normals.append(normals if ri == 0 else (xf * normals))
					if tangents.is_empty():
						rot_tangents.append(PackedFloat32Array())
					else:
						rot_tangents.append(tangents if ri == 0 else _transform_tangents(tangents, b))

				out_list.append({
					"mat": mat,
					"is_wp": is_wp,
					"cast_in_proxy": cast_in_proxy,
					"uvs": uvs,
					"indices": indices,
					"rot_verts": rot_verts,
					"rot_normals": rot_normals,
					"rot_tangents": rot_tangents,
					"has_normals": not normals.is_empty(),
					"has_tangents": not tangents.is_empty(),
					"has_uvs": not uvs.is_empty(),
				})

	for ch in node.get_children():
		_extract_node_meshes(ch, cur_xform, out_list)


static func _transform_normals(src: PackedVector3Array, normal_basis: Basis, renormalize: bool) -> PackedVector3Array:
	var out := Transform3D(normal_basis, Vector3.ZERO) * src
	if renormalize:
		for i in range(out.size()):
			out[i] = out[i].normalized()
	return out


static func _transform_tangents(src: PackedFloat32Array, basis: Basis) -> PackedFloat32Array:
	var n := src.size()
	var out := PackedFloat32Array()
	out.resize(n)
	var i := 0
	while i < n:
		var t := (basis * Vector3(src[i], src[i + 1], src[i + 2])).normalized()
		out[i] = t.x
		out[i + 1] = t.y
		out[i + 2] = t.z
		out[i + 3] = src[i + 3]
		i += 4
	return out


static func _append_offset_indices(dst: PackedInt32Array, src: PackedInt32Array, base_v: int) -> PackedInt32Array:
	var old_n := dst.size()
	var add_n := src.size()
	dst.resize(old_n + add_n)
	for ii in range(add_n):
		dst[old_n + ii] = src[ii] + base_v
	return dst


## Pure CPU thread-safe mesh + single-surface shadow proxy + occluder assembly (WorkerThreadPool-safe!).
## Each op in `mesh_ops`:
##   [model_key: String, bucket: int, pos: Vector3, rot_idx: int, scale: Vector3, arb_xform: Transform3D, wp_mat: Material]
func build_chunk_geometry_data(mesh_ops: Array, occ_quads: Array) -> Dictionary:
	var bucket_accums: Array[Dictionary] = [{}, {}, {}]
	var shadow_acc := SurfaceAccum.new()
	shadow_acc.has_n = true

	for op in mesh_ops:
		var model_key: String = op[0]
		var bucket_id: int = op[1]
		var pos: Vector3 = op[2]
		var rot_idx: int = op[3]
		var scl: Vector3 = op[4]
		var wp_mat: Material = op[6]

		var surf_list: Array = _models[model_key]
		var is_fast_cardinal := (rot_idx >= 0 and scl == Vector3.ONE)
		var arb_xform: Transform3D
		var arb_norm_basis: Basis
		var need_norm_renorm := false
		if not is_fast_cardinal:
			if rot_idx >= 0:
				var b := Basis(Vector3.UP, float(rot_idx) * (PI * 0.5)).scaled_local(scl)
				arb_xform = Transform3D(b, pos)
			else:
				arb_xform = op[5]
			var s_len := arb_xform.basis.get_scale()
			if s_len.is_equal_approx(Vector3.ONE):
				arb_norm_basis = arb_xform.basis
			else:
				arb_norm_basis = arb_xform.basis.inverse().transposed()
				need_norm_renorm = true

		var b_map: Dictionary = bucket_accums[bucket_id]
		var translate_xf := Transform3D(Basis.IDENTITY, pos)
		var is_shadow_bucket := (bucket_id == BUCKET_SHADOW_ARCH)

		for st in surf_list:
			var mat: Material = wp_mat if (st["is_wp"] and wp_mat != null) else st["mat"]
			var acc: SurfaceAccum
			if b_map.has(mat):
				acc = b_map[mat]
			else:
				acc = SurfaceAccum.new()
				acc.has_n = st["has_normals"]
				acc.has_t = st["has_tangents"]
				acc.has_u = st["has_uvs"]
				b_map[mat] = acc

			var base_v := acc.verts.size()
			var v_chunk: PackedVector3Array
			var n_chunk: PackedVector3Array
			var t_chunk: PackedFloat32Array

			if is_fast_cardinal:
				var rv: PackedVector3Array = st["rot_verts"][rot_idx]
				v_chunk = rv if pos == Vector3.ZERO else (translate_xf * rv)
				n_chunk = st["rot_normals"][rot_idx]
				t_chunk = st["rot_tangents"][rot_idx]
			else:
				var bv: PackedVector3Array = st["rot_verts"][0]
				v_chunk = arb_xform * bv
				if st["has_normals"]:
					n_chunk = _transform_normals(st["rot_normals"][0], arb_norm_basis, need_norm_renorm)
				if st["has_tangents"]:
					t_chunk = _transform_tangents(st["rot_tangents"][0], arb_xform.basis)

			acc.verts.append_array(v_chunk)
			if acc.has_n and not n_chunk.is_empty():
				acc.normals.append_array(n_chunk)
			if acc.has_t and not t_chunk.is_empty():
				acc.tangents.append_array(t_chunk)
			if acc.has_u and st["has_uvs"]:
				acc.uvs.append_array(st["uvs"] as PackedVector2Array)

			var src_idx: PackedInt32Array = st["indices"]
			acc.indices = _append_offset_indices(acc.indices, src_idx, base_v)

			# Simultaneously fold structural shadow blockers into 1 single-surface ChunkShadowProxy!
			if is_shadow_bucket and bool(st["cast_in_proxy"]):
				var s_base := shadow_acc.verts.size()
				shadow_acc.verts.append_array(v_chunk)
				if not n_chunk.is_empty():
					shadow_acc.normals.append_array(n_chunk)
				shadow_acc.indices = _append_offset_indices(shadow_acc.indices, src_idx, s_base)

	# Convert accumulators to ready-to-commit Mesh surface array lists
	var out_buckets: Array = [[], [], []]
	for b_id in range(3):
		var b_map: Dictionary = bucket_accums[b_id]
		var out_list: Array = out_buckets[b_id]
		for mat in b_map:
			var acc: SurfaceAccum = b_map[mat]
			if acc.verts.is_empty():
				continue
			var surf_arr := []
			surf_arr.resize(Mesh.ARRAY_MAX)
			surf_arr[Mesh.ARRAY_VERTEX] = acc.verts
			if acc.normals.size() == acc.verts.size():
				surf_arr[Mesh.ARRAY_NORMAL] = acc.normals
			if acc.tangents.size() == acc.verts.size() * 4:
				surf_arr[Mesh.ARRAY_TANGENT] = acc.tangents
			if acc.uvs.size() == acc.verts.size():
				surf_arr[Mesh.ARRAY_TEX_UV] = acc.uvs
			surf_arr[Mesh.ARRAY_INDEX] = acc.indices
			out_list.append([mat, surf_arr])

	var shadow_arr := []
	if not shadow_acc.verts.is_empty():
		shadow_arr.resize(Mesh.ARRAY_MAX)
		shadow_arr[Mesh.ARRAY_VERTEX] = shadow_acc.verts
		if shadow_acc.normals.size() == shadow_acc.verts.size():
			shadow_arr[Mesh.ARRAY_NORMAL] = shadow_acc.normals
		shadow_arr[Mesh.ARRAY_INDEX] = shadow_acc.indices

	# Build compact software occlusion mesh (double-sided conservative wall/slab quads)
	var occ_verts := PackedVector3Array()
	var occ_indices := PackedInt32Array()
	if not occ_quads.is_empty():
		var total_v := occ_quads.size() * 4
		var total_i := 0
		for q in occ_quads:
			total_i += 12 if bool(q[4]) else 6
		occ_verts.resize(total_v)
		occ_indices.resize(total_i)
		var vo := 0
		var io := 0
		for q in occ_quads:
			occ_verts[vo] = q[0]
			occ_verts[vo + 1] = q[1]
			occ_verts[vo + 2] = q[2]
			occ_verts[vo + 3] = q[3]
			occ_indices[io] = vo
			occ_indices[io + 1] = vo + 1
			occ_indices[io + 2] = vo + 2
			occ_indices[io + 3] = vo
			occ_indices[io + 4] = vo + 2
			occ_indices[io + 5] = vo + 3
			io += 6
			if bool(q[4]):
				occ_indices[io] = vo
				occ_indices[io + 1] = vo + 2
				occ_indices[io + 2] = vo + 1
				occ_indices[io + 3] = vo
				occ_indices[io + 4] = vo + 3
				occ_indices[io + 5] = vo + 2
				io += 6
			vo += 4

	return {
		"buckets": out_buckets,
		"shadow_proxy": shadow_arr,
		"occ_verts": occ_verts,
		"occ_indices": occ_indices,
	}


## Main-thread lightweight commit (< 0.4 ms per chunk).
static func commit_bucket_mesh(
	surface_entries: Array,
	node_name: String,
	cast_shadow_mode: GeometryInstance3D.ShadowCastingSetting,
	gi_mode_val: GeometryInstance3D.GIMode
) -> MeshInstance3D:
	if surface_entries.is_empty():
		return null
	var mesh := ArrayMesh.new()
	for entry in surface_entries:
		var mat: Material = entry[0]
		var surf_arr: Array = entry[1]
		var s_idx := mesh.get_surface_count()
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surf_arr)
		if mat != null:
			mesh.surface_set_material(s_idx, mat)
	var mi := MeshInstance3D.new()
	mi.name = node_name
	mi.mesh = mesh
	mi.cast_shadow = cast_shadow_mode
	mi.gi_mode = gi_mode_val
	return mi


static func commit_shadow_proxy(shadow_arr: Array) -> MeshInstance3D:
	if shadow_arr.is_empty():
		return null
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, shadow_arr)
	var mi := MeshInstance3D.new()
	mi.name = "ChunkShadowProxy"
	mi.mesh = mesh
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_SHADOWS_ONLY
	mi.gi_mode = GeometryInstance3D.GI_MODE_DISABLED
	return mi


static func commit_occluder(occ_verts: PackedVector3Array, occ_indices: PackedInt32Array) -> OccluderInstance3D:
	if occ_verts.is_empty() or occ_indices.is_empty():
		return null
	var occ := ArrayOccluder3D.new()
	occ.set_arrays(occ_verts, occ_indices)
	var inst := OccluderInstance3D.new()
	inst.name = "ChunkOccluder"
	inst.occluder = occ
	return inst
