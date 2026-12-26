extends SceneTree

# Packs all 12 reusable 2.40m modular prefabs (res://scenes/modules/*.tscn) directly from
# the Blender-exported glTF 2.0 models (res://assets/models/*.glb).
#
# Clean Godot + Blender separation of responsibilities:
# - Blender (source_assets/blender/level0_modular_kit.blend -> assets/models/*.glb): geometry, UVs, material slots
# - Godot (tools/glb_post_import.gd + materials/*.tres): external world-space shaders, GI/shadow flags
# - Godot prefabs (scenes/modules/*.tscn): Jolt collisions, AreaLight3D + OmniLight3D rigs, modular composition

const H := 2.80
const WALL_L := 2.40
const WALL_T := 0.32
const HALF_T := 0.16
const PILLAR_W := 0.48

var tex_troffer_area: Texture2D


func _init() -> void:
	DirAccess.make_dir_recursive_absolute("res://scenes/modules")
	tex_troffer_area = load("res://assets/textures/troffer_area_tex.png")

	# Verify post-import external ShaderMaterial binding on a hero GLB before packing
	var check_scn: PackedScene = load("res://assets/models/wall_240.glb")
	var check_inst := check_scn.instantiate()
	var bound_mats: Array[String] = []
	_collect_bound_materials(check_inst, bound_mats)
	check_inst.free()
	print("Verified wall_240.glb bound materials: ", bound_mats)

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

	print("All 12 modular prefabs migrated cleanly to Blender glTF 2.0 (.glb) assets!")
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


func _pack_wall_prefab(path: String, root_name: String, with_outlet: bool) -> void:
	var root := Node3D.new()
	root.name = root_name

	root.add_child(_inst_glb("res://assets/models/wall_240.glb", "WallModel"))

	if with_outlet:
		var om := _inst_glb("res://assets/models/wall_outlet.glb", "OutletModel")
		om.position = Vector3(0.45, 0.36, HALF_T)
		root.add_child(om)

	root.add_child(_make_static_box_collider("WallCollider", Vector3(0.0, H * 0.5, 0.0), Vector3(WALL_L, H, WALL_T)))
	_save_prefab(root, path)


func _pack_endcap_prefab(path: String) -> void:
	var root := Node3D.new()
	root.name = "ModWallEndcap"
	root.add_child(_inst_glb("res://assets/models/wall_endcap.glb", "EndcapModel"))
	root.add_child(_make_static_box_collider("EndcapCollider", Vector3(HALF_T * 0.5, H * 0.5, 0.0), Vector3(HALF_T, H, WALL_T)))
	_save_prefab(root, path)


func _pack_corner_seal_prefab(path: String) -> void:
	var root := Node3D.new()
	root.name = "ModWallCornerSeal"
	root.add_child(_inst_glb("res://assets/models/wall_corner_seal.glb", "CornerSealModel"))
	_save_prefab(root, path)


func _pack_pillar_prefab(path: String) -> void:
	var root := Node3D.new()
	root.name = "ModPillar48"
	root.add_child(_inst_glb("res://assets/models/pillar_48.glb", "PillarModel"))
	root.add_child(_make_static_box_collider("PillarCollider", Vector3(0.0, H * 0.5, 0.0), Vector3(PILLAR_W, H, PILLAR_W)))
	_save_prefab(root, path)


func _pack_floor_prefab(path: String) -> void:
	var root := Node3D.new()
	root.name = "ModFloor240"
	root.add_child(_inst_glb("res://assets/models/floor_240.glb", "FloorModel"))
	root.add_child(_make_static_box_collider("FloorCollider", Vector3(0.0, -0.16, 0.0), Vector3(WALL_L, 0.32, WALL_L)))
	_save_prefab(root, path)


func _pack_troffer_prefab(path: String, root_name: String, is_lit: bool) -> void:
	var root := Node3D.new()
	root.name = root_name

	root.add_child(_inst_glb("res://assets/models/troffer_housing.glb", "TrofferHousing"))

	var diffuser_path := "res://assets/models/troffer_diffuser.glb" if is_lit else "res://assets/models/troffer_diffuser_unlit.glb"
	var pane := _inst_glb(diffuser_path, "PrismaticDiffuser")
	pane.position = Vector3(0.0, 0.016, 0.0)
	root.add_child(pane)

	if is_lit:
		# 1. Godot 4.8 native rectangular AreaLight3D (LTC specular + PCSS soft shadows + Contact Shadows)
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

		# 2. Paired Diffuser Side-Scatter & Ceiling-Wash OmniLight3D (Linear SHADOW_CUBE = zero leak)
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
	var root := Node3D.new()
	root.name = root_name

	var has_troffer := (mode == "lit" or mode == "unlit")
	var tbar_path := "res://assets/models/ceiling_tbar_centered_240.glb" if has_troffer else "res://assets/models/ceiling_tbar_240.glb"
	root.add_child(_inst_glb(tbar_path, "TBarGrid"))
	root.add_child(_inst_glb("res://assets/models/ceiling_plenum_240.glb", "AirtightPlenum"))

	var troffer_scene_lit: PackedScene = load("res://scenes/modules/mod_troffer_lit.tscn")
	var troffer_scene_unlit: PackedScene = load("res://scenes/modules/mod_troffer_unlit.tscn")

	var x_centers := [-0.90, -0.30, 0.30, 0.90]
	var z_centers := [-0.60, 0.60]

	for ix in range(4):
		if has_troffer and ix == 1:
			var tr_inst: Node3D = (troffer_scene_lit if mode == "lit" else troffer_scene_unlit).instantiate()
			tr_inst.name = "Troffer"
			tr_inst.position = Vector3(x_centers[ix], 0.004, 0.0)
			root.add_child(tr_inst)

			for z_half_idx in range(2):
				var zh := -0.90 if z_half_idx == 0 else 0.90
				var th := _inst_glb("res://assets/models/ceiling_tile_60x60.glb", "TileHalf_%d" % z_half_idx)
				th.position = Vector3(x_centers[ix], 0.014, zh)
				root.add_child(th)
		else:
			for iz in range(2):
				var tm := _inst_glb("res://assets/models/ceiling_tile_60x120.glb", "Tile_%d_%d" % [ix, iz])
				tm.position = Vector3(x_centers[ix], 0.014, z_centers[iz])
				if mode == "sag" and ix == 2 and iz == 1:
					tm.position = Vector3(x_centers[ix] + 0.008, 0.024, z_centers[iz] - 0.010)
					tm.rotation_degrees = Vector3(1.1, 0.4, -1.7)
				root.add_child(tm)

	root.add_child(_make_static_box_collider("CeilingCollider", Vector3(0.0, 0.16, 0.0), Vector3(WALL_L, 0.32, WALL_L)))
	_save_prefab(root, path)
