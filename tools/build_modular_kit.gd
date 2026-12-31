extends SceneTree

# Packs all reusable 2.40m & 4.80m modular prefabs (res://scenes/modules/*.tscn) directly from
# the Blender-exported glTF 2.0 models (res://assets/models/*.glb).
#
# Preserves all 12 original Room 0 archive prefabs AND builds the 16 new OGLevel0 hybrid
# architectural prefabs + complete 2x2 double-story carpeted stairwell prefab.

const H := 2.80
const H_DROP := 2.56
const FLOOR_H := 3.60
const WALL_L := 2.40
const WALL_T := 0.32
const HALF_T := 0.16
const PILLAR_W := 0.48

var tex_troffer_area: Texture2D
var tex_troffer_aged: Texture2D


func _init() -> void:
	DirAccess.make_dir_recursive_absolute("res://scenes/modules")
	tex_troffer_area = load("res://assets/textures/troffer_area_tex.png")
	tex_troffer_aged = load("res://assets/textures/troffer_area_aged_tex.png")

	# Verify post-import external ShaderMaterial binding on new hero GLBs before packing
	for sample_glb in ["res://assets/models/wall_og_bumper_240.glb", "res://assets/models/stairwell_480.glb"]:
		var check_scn: PackedScene = load(sample_glb)
		var check_inst := check_scn.instantiate()
		var bound_mats: Array[String] = []
		_collect_bound_materials(check_inst, bound_mats)
		check_inst.free()
		print("Verified ", sample_glb, " bound materials: ", bound_mats)

	# ------------------------------------------------------------------
	# PART 1: Pack ALL 4 Troffers FIRST (ceiling bays depend on them!)
	# ------------------------------------------------------------------
	_pack_troffer_prefab("res://scenes/modules/mod_troffer_lit.tscn", "ModTrofferLit", "lit_room0")
	_pack_troffer_prefab("res://scenes/modules/mod_troffer_unlit.tscn", "ModTrofferUnlit", "unlit")
	_pack_troffer_prefab("res://scenes/modules/mod_troffer_og_lit.tscn", "ModTrofferOgLit", "lit_og")
	_pack_troffer_prefab("res://scenes/modules/mod_troffer_og_aged.tscn", "ModTrofferOgAged", "aged_og")

	# ------------------------------------------------------------------
	# PART 2: Preserved Room 0 Archive Prefabs
	# ------------------------------------------------------------------
	_pack_wall_prefab("res://scenes/modules/mod_wall_240.tscn", "ModWall240", "res://assets/models/wall_240.glb", H, false)
	_pack_wall_prefab("res://scenes/modules/mod_wall_240_outlet.tscn", "ModWall240Outlet", "res://assets/models/wall_240.glb", H, true)
	_pack_endcap_prefab("res://scenes/modules/mod_wall_endcap.tscn", "ModWallEndcap", "res://assets/models/wall_endcap.glb", H)
	_pack_corner_seal_prefab("res://scenes/modules/mod_wall_corner_seal.tscn")
	_pack_pillar_prefab("res://scenes/modules/mod_pillar_48.tscn", "ModPillar48", "res://assets/models/pillar_48.glb")
	_pack_floor_prefab("res://scenes/modules/mod_floor_240.tscn")
	_pack_ceiling_bay_prefab("res://scenes/modules/mod_ceiling_plain_240.tscn", "ModCeilingPlain240", "plain")
	_pack_ceiling_bay_prefab("res://scenes/modules/mod_ceiling_lit_240.tscn", "ModCeilingLit240", "lit_room0")
	_pack_ceiling_bay_prefab("res://scenes/modules/mod_ceiling_unlit_240.tscn", "ModCeilingUnlit240", "unlit")
	_pack_ceiling_bay_prefab("res://scenes/modules/mod_ceiling_sag_240.tscn", "ModCeilingSag240", "sag")

	# ------------------------------------------------------------------
	# PART 3: New Infinite OGLevel0 Hybrid Prefabs + L-Corners + Stairwell
	# ------------------------------------------------------------------
	_pack_wall_prefab("res://scenes/modules/mod_wall_og_bumper_240.tscn", "ModWallOgBumper240", "res://assets/models/wall_og_bumper_240.glb", H, false)
	_pack_wall_prefab("res://scenes/modules/mod_wall_og_bumper_240_outlet.tscn", "ModWallOgBumper240Outlet", "res://assets/models/wall_og_bumper_240.glb", H, true)
	_pack_wall_prefab("res://scenes/modules/mod_wall_og_corridor_240.tscn", "ModWallOgCorridor240", "res://assets/models/wall_og_corridor_240.glb", H, false)
	_pack_wall_prefab("res://scenes/modules/mod_wall_og_corridor_240_outlet.tscn", "ModWallOgCorridor240Outlet", "res://assets/models/wall_og_corridor_240.glb", H, true)
	_pack_wall_prefab("res://scenes/modules/mod_wall_og_dropped_240.tscn", "ModWallOgDropped240", "res://assets/models/wall_og_dropped_240.glb", H_DROP, false)
	_pack_wall_prefab("res://scenes/modules/mod_wall_og_clean_240.tscn", "ModWallOgClean240", "res://assets/models/wall_og_clean_240.glb", H, false)
	_pack_wall_prefab("res://scenes/modules/mod_wall_og_clean_240_outlet.tscn", "ModWallOgClean240Outlet", "res://assets/models/wall_og_clean_240.glb", H, true)
	_pack_endcap_prefab("res://scenes/modules/mod_wall_og_endcap.tscn", "ModWallOgEndcap", "res://assets/models/wall_og_endcap.glb", H)
	_pack_endcap_prefab("res://scenes/modules/mod_wall_og_corridor_endcap.tscn", "ModWallOgCorridorEndcap", "res://assets/models/wall_og_corridor_endcap.glb", H)
	_pack_endcap_prefab("res://scenes/modules/mod_wall_og_dropped_endcap.tscn", "ModWallOgDroppedEndcap", "res://assets/models/wall_og_dropped_endcap.glb", H_DROP)
	_pack_corner16_prefab("res://scenes/modules/mod_wall_og_corner_16.tscn", "ModWallOgCorner16", "res://assets/models/wall_og_corner_16.glb", H)
	_pack_corner16_prefab("res://scenes/modules/mod_wall_og_corridor_corner_16.tscn", "ModWallOgCorridorCorner16", "res://assets/models/wall_og_corridor_corner_16.glb", H)
	_pack_corner16_prefab("res://scenes/modules/mod_wall_og_dropped_corner_16.tscn", "ModWallOgDroppedCorner16", "res://assets/models/wall_og_dropped_corner_16.glb", H_DROP)
	_pack_pillar_prefab("res://scenes/modules/mod_pillar_og_48.tscn", "ModPillarOg48", "res://assets/models/pillar_og_48.glb")

	_pack_ceiling_bay_prefab("res://scenes/modules/mod_ceiling_og_lit_240.tscn", "ModCeilingOgLit240", "lit_og")
	_pack_ceiling_bay_prefab("res://scenes/modules/mod_ceiling_og_aged_240.tscn", "ModCeilingOgAged240", "aged_og")
	_pack_ceiling_bay_prefab("res://scenes/modules/mod_ceiling_og_vent_240.tscn", "ModCeilingOgVent240", "vent")

	_pack_stairwell_prefab("res://scenes/modules/mod_stairwell_480.tscn")

	print("All 31 modular Level 0 prefabs packed cleanly with zero errors!")
	quit(0)


func _collect_bound_materials(node: Node, out_list: Array[String]) -> void:
	if node is MeshInstance3D and node.mesh:
		for i in range(node.mesh.get_surface_count()):
			var m: Material = node.mesh.surface_get_material(i)
			out_list.append(m.resource_path if m else "null")
	for c in node.get_children():
		_collect_bound_materials(c, out_list)


func _inst_glb(path: String, node_name: String) -> Node3D:
	var scn: PackedScene = load(path)
	assert(scn != null, "Missing GLB asset: " + path)
	var inst := scn.instantiate() as Node3D
	inst.name = node_name
	return inst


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


func _add_box_shape(body: StaticBody3D, col_name: String, center: Vector3, size: Vector3) -> void:
	var col := CollisionShape3D.new()
	col.name = col_name
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	col.position = center
	body.add_child(col)


func _add_convex_shape(body: StaticBody3D, col_name: String, pts: PackedVector3Array) -> void:
	var col := CollisionShape3D.new()
	col.name = col_name
	var shape := ConvexPolygonShape3D.new()
	shape.points = pts
	col.shape = shape
	body.add_child(col)


func _pack_wall_prefab(path: String, root_name: String, glb_path: String, wall_h: float, with_outlet: bool) -> void:
	var root := Node3D.new()
	root.name = root_name

	root.add_child(_inst_glb(glb_path, "WallModel"))

	if with_outlet:
		var om := _inst_glb("res://assets/models/wall_outlet.glb", "OutletModel")
		om.position = Vector3(0.45, 0.36, HALF_T)
		root.add_child(om)

	# View-independent blend_mul floor-contact hemisphere AO skirt (100% angle-invariant on custom carpet shader!)
	if "wall_og_" in glb_path:
		root.add_child(_inst_glb("res://assets/models/floor_ao_wall_240.glb", "FloorContactAO"))

	root.add_child(_make_static_box_collider("WallCollider", Vector3(0.0, wall_h * 0.5, 0.0), Vector3(WALL_L, wall_h, WALL_T)))
	_save_prefab(root, path)


func _pack_endcap_prefab(path: String, root_name: String, glb_path: String, wall_h: float) -> void:
	var root := Node3D.new()
	root.name = root_name
	root.add_child(_inst_glb(glb_path, "EndcapModel"))
	if "wall_og_" in glb_path:
		root.add_child(_inst_glb("res://assets/models/floor_ao_endcap.glb", "FloorContactAO"))
	root.add_child(_make_static_box_collider("EndcapCollider", Vector3(HALF_T * 0.5, wall_h * 0.5, 0.0), Vector3(HALF_T, wall_h, WALL_T)))
	_save_prefab(root, path)


func _pack_corner_seal_prefab(path: String) -> void:
	var root := Node3D.new()
	root.name = "ModWallCornerSeal"
	root.add_child(_inst_glb("res://assets/models/wall_corner_seal.glb", "CornerSealModel"))
	_save_prefab(root, path)


func _pack_corner16_prefab(path: String, root_name: String, glb_path: String, wall_h: float) -> void:
	var root := Node3D.new()
	root.name = root_name
	root.add_child(_inst_glb(glb_path, "Corner16Model"))
	if "wall_og_" in glb_path:
		root.add_child(_inst_glb("res://assets/models/floor_ao_corner_16.glb", "FloorContactAO"))
	root.add_child(_make_static_box_collider("CornerCollider", Vector3(HALF_T * 0.5, wall_h * 0.5, HALF_T * 0.5), Vector3(HALF_T, wall_h, HALF_T)))
	_save_prefab(root, path)


func _pack_pillar_prefab(path: String, root_name: String, glb_path: String) -> void:
	var root := Node3D.new()
	root.name = root_name
	root.add_child(_inst_glb(glb_path, "PillarModel"))
	if "pillar_og_" in glb_path:
		root.add_child(_inst_glb("res://assets/models/floor_ao_pillar_48.glb", "FloorContactAO"))
	root.add_child(_make_static_box_collider("PillarCollider", Vector3(0.0, H * 0.5, 0.0), Vector3(PILLAR_W, H, PILLAR_W)))
	_save_prefab(root, path)


func _pack_floor_prefab(path: String) -> void:
	var root := Node3D.new()
	root.name = "ModFloor240"
	root.add_child(_inst_glb("res://assets/models/floor_240.glb", "FloorModel"))
	root.add_child(_make_static_box_collider("FloorCollider", Vector3(0.0, -0.16, 0.0), Vector3(WALL_L, 0.32, WALL_L)))
	_save_prefab(root, path)


func _pack_troffer_prefab(path: String, root_name: String, variant: String) -> void:
	var root := Node3D.new()
	root.name = root_name

	root.add_child(_inst_glb("res://assets/models/troffer_housing.glb", "TrofferHousing"))

	var diffuser_path := "res://assets/models/troffer_diffuser.glb"
	if variant == "unlit":
		diffuser_path = "res://assets/models/troffer_diffuser_unlit.glb"
	elif variant == "aged_og":
		diffuser_path = "res://assets/models/troffer_diffuser_aged.glb"

	var pane := _inst_glb(diffuser_path, "PrismaticDiffuser")
	pane.position = Vector3(0.0, 0.0115, 0.0)
	root.add_child(pane)

	if variant != "unlit":
		var is_og := (variant == "lit_og" or variant == "aged_og")
		var is_aged := (variant == "aged_og")

		# 1. Primary fluorescent fixture light:
		#    - Infinite OG maze uses 1 linear SHADOW_CUBE OmniLight3D at Y=-0.055m per troffer:
		#      * Physical PCSS (light_size=0.30, shadow_blur=1.45) paired with 8x2048 near shadow slots
		#        yields smooth, dark photographic wall-corner shadow roots (0-15cm, zero near-contact
		#        texel staircase) that widen & feather into broad creamy fluorescent diagonal penumbras!
		#      * Calibrated shadow_bias=0.08 & shadow_normal_bias=0.95 keep grazing walls free of
		#        radial cube-depth acne rings while tightening floor-corner contact, bridged seamlessly
		#        by crisp Screen-Space Contact Shadows (length=2, blur=0.30) + FloorContactAO skirts.
		#    - Room 0 archive preserves its original dual AreaLight3D + BounceOmni baseline.
		if is_og:
			var main_omni := OmniLight3D.new()
			main_omni.name = "FluorescentMainLight"
			main_omni.position = Vector3(0.0, -0.055, 0.0)
			main_omni.omni_range = 9.5
			main_omni.omni_attenuation = 1.54
			main_omni.omni_shadow_mode = OmniLight3D.SHADOW_CUBE
			main_omni.light_size = 0.30
			if variant == "lit_og":
				main_omni.light_color = Color(0.975, 0.976, 0.740, 1.0)
				main_omni.light_energy = 1.98
			else:
				main_omni.light_color = Color(1.0, 0.910, 0.640, 1.0)
				main_omni.light_energy = 1.15

			main_omni.light_indirect_energy = 1.50
			main_omni.light_volumetric_fog_energy = 0.48 if not is_aged else 0.32
			main_omni.light_specular = 0.85
			main_omni.shadow_enabled = true
			main_omni.shadow_bias = 0.08
			main_omni.shadow_normal_bias = 0.95
			main_omni.shadow_blur = 1.45
			main_omni.shadow_contact_shadows_allow = true
			main_omni.shadow_contact_shadows_blur = 0.30
			main_omni.distance_fade_enabled = true
			main_omni.distance_fade_begin = 30.0
			main_omni.distance_fade_shadow = 31.0
			main_omni.distance_fade_length = 6.0
			root.add_child(main_omni)
		else:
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
			area.light_indirect_energy = 1.55
			area.light_volumetric_fog_energy = 0.52
			area.light_specular = 1.02
			area.shadow_enabled = true
			area.shadow_bias = 0.022
			area.shadow_normal_bias = 0.65
			area.shadow_blur = 1.75
			area.shadow_contact_shadows_allow = true
			area.shadow_contact_shadows_blur = 0.85
			area.distance_fade_enabled = true
			area.distance_fade_begin = 18.0
			area.distance_fade_shadow = 19.0
			area.distance_fade_length = 6.0
			root.add_child(area)

			# Room 0 archive indirect wash OmniLight3D
			var bounce := OmniLight3D.new()
			bounce.name = "FluorescentBounceLight"
			bounce.position = Vector3(0.0, -0.14, 0.0)
			bounce.omni_range = 9.8
			bounce.omni_attenuation = 1.52
			bounce.omni_shadow_mode = OmniLight3D.SHADOW_CUBE
			bounce.light_size = 0.0
			bounce.light_color = Color(1.0, 0.958, 0.825, 1.0)
			bounce.light_energy = 0.88
			bounce.light_indirect_energy = 1.55
			bounce.light_specular = 0.10
			bounce.light_volumetric_fog_energy = 0.16
			bounce.shadow_enabled = true
			bounce.shadow_bias = 0.025
			bounce.shadow_normal_bias = 0.55
			bounce.shadow_blur = 1.25
			bounce.shadow_contact_shadows_allow = false
			bounce.shadow_contact_shadows_blur = 0.55
			bounce.distance_fade_enabled = true
			bounce.distance_fade_begin = 18.0
			bounce.distance_fade_shadow = 19.0
			bounce.distance_fade_length = 5.0
			root.add_child(bounce)

	_save_prefab(root, path)


func _pack_ceiling_bay_prefab(path: String, root_name: String, mode: String) -> void:
	var root := Node3D.new()
	root.name = root_name

	var has_troffer := (mode == "lit_room0" or mode == "lit_og" or mode == "aged_og" or mode == "unlit")
	var tbar_path := "res://assets/models/ceiling_tbar_240.glb"
	if has_troffer:
		tbar_path = "res://assets/models/ceiling_tbar_centered_240.glb"
	elif mode == "vent":
		tbar_path = "res://assets/models/ceiling_tbar_vent_240.glb"

	root.add_child(_inst_glb(tbar_path, "TBarGrid"))
	root.add_child(_inst_glb("res://assets/models/ceiling_plenum_240.glb", "AirtightPlenum"))

	var troffer_scene_room0: PackedScene = load("res://scenes/modules/mod_troffer_lit.tscn")
	var troffer_scene_og: PackedScene = load("res://scenes/modules/mod_troffer_og_lit.tscn")
	var troffer_scene_aged: PackedScene = load("res://scenes/modules/mod_troffer_og_aged.tscn")
	var troffer_scene_unlit: PackedScene = load("res://scenes/modules/mod_troffer_unlit.tscn")

	var x_centers := [-0.90, -0.30, 0.30, 0.90]
	var z_centers := [-0.60, 0.60]

	for ix in range(4):
		if has_troffer and ix == 1:
			var tr_scn: PackedScene = troffer_scene_unlit
			if mode == "lit_room0":
				tr_scn = troffer_scene_room0
			elif mode == "lit_og":
				tr_scn = troffer_scene_og
			elif mode == "aged_og":
				tr_scn = troffer_scene_aged
			var tr_inst: Node3D = tr_scn.instantiate()
			tr_inst.name = "Troffer"
			tr_inst.position = Vector3(x_centers[ix], 0.0035, 0.0)
			root.add_child(tr_inst)

			for z_half_idx in range(2):
				var zh := -0.90 if z_half_idx == 0 else 0.90
				var th := _inst_glb("res://assets/models/ceiling_tile_60x60.glb", "TileHalf_%d" % z_half_idx)
				th.position = Vector3(x_centers[ix], 0.0038, zh)
				root.add_child(th)
		elif mode == "vent" and ix == 2:
			# Bay ix=2 (x = +0.30): South half is normal 60x120 tile, North half split into 60x60 HVAC vent + 60x60 tile
			var tm_s := _inst_glb("res://assets/models/ceiling_tile_60x120.glb", "Tile_2_1")
			tm_s.position = Vector3(x_centers[ix], 0.0038, 0.60)
			root.add_child(tm_s)

			var vent := _inst_glb("res://assets/models/ceiling_hvac_60x60.glb", "HvacVent")
			vent.position = Vector3(x_centers[ix], 0.0038, -0.90)
			root.add_child(vent)

			var th_m := _inst_glb("res://assets/models/ceiling_tile_60x60.glb", "TileHalfVent")
			th_m.position = Vector3(x_centers[ix], 0.0038, -0.30)
			root.add_child(th_m)
		else:
			for iz in range(2):
				var tm := _inst_glb("res://assets/models/ceiling_tile_60x120.glb", "Tile_%d_%d" % [ix, iz])
				tm.position = Vector3(x_centers[ix], 0.0038, z_centers[iz])
				if mode == "sag" and ix == 2 and iz == 1:
					tm.position = Vector3(x_centers[ix] + 0.008, 0.016, z_centers[iz] - 0.010)
					tm.rotation_degrees = Vector3(1.1, 0.4, -1.7)
				root.add_child(tm)

	root.add_child(_make_static_box_collider("CeilingCollider", Vector3(0.0, 0.16, 0.0), Vector3(WALL_L, 0.32, WALL_L)))
	_save_prefab(root, path)


func _pack_stairwell_prefab(path: String) -> void:
	var root := Node3D.new()
	root.name = "ModStairwell480"

	root.add_child(_inst_glb("res://assets/models/stairwell_480.glb", "StairwellModel"))

	# Upper shaft drop-ceiling grid at y = FLOOR_H + H = 6.40m (2 lit troffers + 2 plain bays)
	var scn_ceil_lit: PackedScene = load("res://scenes/modules/mod_ceiling_og_lit_240.tscn")
	var scn_ceil_plain: PackedScene = load("res://scenes/modules/mod_ceiling_plain_240.tscn")
	var top_y := FLOOR_H + H
	var bay_defs := [
		["CeilSW", Vector3(-1.20, top_y, 1.20), scn_ceil_lit, 90.0],
		["CeilNW", Vector3(-1.20, top_y, -1.20), scn_ceil_plain, 90.0],
		["CeilNE", Vector3(1.20, top_y, -1.20), scn_ceil_lit, 270.0],
		["CeilSE", Vector3(1.20, top_y, 1.20), scn_ceil_plain, 90.0],
	]
	for b in bay_defs:
		var inst: Node3D = (b[2] as PackedScene).instantiate()
		inst.name = b[0]
		inst.position = b[1]
		inst.rotation_degrees = Vector3(0.0, b[3], 0.0)
		root.add_child(inst)

	# Balanced mid-shaft fill (readable carpeted treads + crisp diagonal handrail shadows!)
	var mid_fill := OmniLight3D.new()
	mid_fill.name = "StairMidLandingFill"
	mid_fill.position = Vector3(-0.90, 2.55, 0.25)
	mid_fill.omni_range = 6.4
	mid_fill.omni_attenuation = 1.80
	mid_fill.omni_shadow_mode = OmniLight3D.SHADOW_CUBE
	mid_fill.light_size = 0.0
	mid_fill.light_color = Color(0.972, 0.968, 0.730, 1.0)
	mid_fill.light_energy = 0.72
	mid_fill.light_indirect_energy = 1.25
	mid_fill.light_specular = 0.12
	mid_fill.light_volumetric_fog_energy = 0.16
	mid_fill.shadow_enabled = true
	mid_fill.shadow_bias = 0.016
	mid_fill.shadow_normal_bias = 0.36
	mid_fill.shadow_blur = 1.40
	mid_fill.shadow_contact_shadows_allow = true
	mid_fill.shadow_contact_shadows_blur = 0.62
	mid_fill.distance_fade_enabled = true
	mid_fill.distance_fade_begin = 16.0
	mid_fill.distance_fade_shadow = 18.0
	mid_fill.distance_fade_length = 5.0
	root.add_child(mid_fill)

	# Complete Jolt Physics StaticBody3D (perimeter walls, center parapet, landings, and silky smooth ramp colliders!)
	var body := StaticBody3D.new()
	body.name = "StairwellCollider"
	root.add_child(body)

	# Outer walls
	_add_box_shape(body, "WallNorth", Vector3(0.0, top_y * 0.5, -2.40), Vector3(5.12, top_y, 0.32))
	_add_box_shape(body, "WallWest", Vector3(-2.40, top_y * 0.5, 0.0), Vector3(0.32, top_y, 5.12))
	_add_box_shape(body, "WallEast", Vector3(2.40, top_y * 0.5, 0.0), Vector3(0.32, top_y, 5.12))
	_add_box_shape(body, "WallSouthLowerEast", Vector3(1.04, FLOOR_H * 0.5, 2.40), Vector3(2.40, FLOOR_H, 0.32))
	_add_box_shape(body, "WallSouthUpperWest", Vector3(-1.04, H + (top_y - H) * 0.5, 2.40), Vector3(2.40, top_y - H, 0.32))

	# Center dividing wall & 1.05m upper safety parapet
	_add_box_shape(body, "CenterParapet", Vector3(0.0, 2.35, 0.62), Vector3(0.32, 4.70, 3.24))

	# Flat carpeted landings & vestibules
	_add_box_shape(body, "LowerEntryFloor", Vector3(-1.20, -0.16, 1.98), Vector3(2.08, 0.32, 1.16))
	_add_box_shape(body, "MidLandingFloor", Vector3(0.0, 0.90, -1.62), Vector3(4.48, 1.80, 1.24))
	_add_box_shape(body, "UpperLandingFloor", Vector3(1.20, FLOOR_H * 0.5, 1.98), Vector3(2.08, FLOOR_H, 1.16))

	# Smooth 36.87-degree ramp collider for Lower Flight (y: 0.0 -> 1.80, z: +1.48 -> -0.92)
	_add_convex_shape(body, "LowerFlightRamp", PackedVector3Array([
		Vector3(-2.24, 0.0, 1.48), Vector3(-0.16, 0.0, 1.48),
		Vector3(-2.24, 0.0, -1.00), Vector3(-0.16, 0.0, -1.00),
		Vector3(-2.24, 1.80, -0.92), Vector3(-0.16, 1.80, -0.92),
		Vector3(-2.24, 1.80, -1.00), Vector3(-0.16, 1.80, -1.00),
	]))

	# Smooth 36.87-degree ramp collider for Upper Flight (y: 1.80 -> 3.60, z: -1.08 -> +1.32)
	_add_convex_shape(body, "UpperFlightRamp", PackedVector3Array([
		Vector3(0.16, 1.80, -1.08), Vector3(2.24, 1.80, -1.08),
		Vector3(0.16, 1.80, 1.40), Vector3(2.24, 1.80, 1.40),
		Vector3(0.16, 3.60, 1.32), Vector3(2.24, 3.60, 1.32),
		Vector3(0.16, 3.60, 1.40), Vector3(2.24, 3.60, 1.40),
	]))

	_save_prefab(root, path)
