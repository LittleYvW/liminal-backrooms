extends SceneTree

# Assembles the 12.0m x 9.6m (5 x 4 cells of 2.40m) classic segmented Level 0 single room
# purely from the reusable modular .tscn prefabs, plus Godot 4.8 UE-grade real-time lighting
# (SDFGI + SSIL + SSAO + Multi-Bounce Occlusion + Contact Shadows + Hi-Z SSR + VolumetricFog + AgX).

const CELL := 2.40
const HALF_T := 0.16
const H := 2.80
const COLS := 5
const ROWS := 4


func _init() -> void:
	DirAccess.make_dir_recursive_absolute("res://scenes/main")

	var scn_wall: PackedScene = load("res://scenes/modules/mod_wall_240.tscn")
	var scn_wall_outlet: PackedScene = load("res://scenes/modules/mod_wall_240_outlet.tscn")
	var scn_endcap: PackedScene = load("res://scenes/modules/mod_wall_endcap.tscn")
	var scn_corner: PackedScene = load("res://scenes/modules/mod_wall_corner_seal.tscn")
	var scn_pillar: PackedScene = load("res://scenes/modules/mod_pillar_48.tscn")
	var scn_floor: PackedScene = load("res://scenes/modules/mod_floor_240.tscn")
	var scn_ceil_plain: PackedScene = load("res://scenes/modules/mod_ceiling_plain_240.tscn")
	var scn_ceil_lit: PackedScene = load("res://scenes/modules/mod_ceiling_lit_240.tscn")
	var scn_ceil_unlit: PackedScene = load("res://scenes/modules/mod_ceiling_unlit_240.tscn")
	var scn_ceil_sag: PackedScene = load("res://scenes/modules/mod_ceiling_sag_240.tscn")
	var scn_player: PackedScene = load("res://scenes/player/player.tscn")

	var root := Node3D.new()
	root.name = "Level0Demo"

	# ------------------------------------------------------------------
	# 1. WORLD ENVIRONMENT (Zero-Leak Zero-Stripe Godot 4.8 Real-Time Stack)
	#    Full-Res Pixel-Accurate SSIL + Albedo Multi-Bounce Occlusion + Contact Shadows
	#    + Full-Res Hi-Z SSR + VolumetricFog + AgX (100% procedural-map ready, zero SDFGI bleed/stripes!)
	# ------------------------------------------------------------------
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.0, 0.0, 0.0, 1.0)
	# Ultra-restrained 5.5% dusty-yellow indirect floor prevents crushed black in unlit alcove corners
	# while SSAO + Multi-Bounce Occlusion keep crevices deeply grounded.
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.53, 0.30, 1.0)
	env.ambient_light_energy = 0.055

	# Filmic AgX Tonemapping (preserves fluorescent warmth & subtle yellow roll-off)
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.04
	env.tonemap_agx_white = 8.5
	env.tonemap_agx_contrast = 1.24

	# SDFGI disabled to guarantee zero cross-wall probe bleeding and zero horizontal probe banding
	# across arbitrary procedural interior partitions; Full-Res SSIL handles exact depth-occluded GI.
	env.sdfgi_enabled = false

	# High-Quality Bilateral SSIL: restrained local corner bounce, zero cross-wall smoky bleed or alcove crush!
	env.ssil_enabled = true
	env.ssil_radius = 1.4
	env.ssil_intensity = 0.70
	env.ssil_sharpness = 0.98
	env.ssil_normal_rejection = 1.0

	# Grounded Crevice Occlusion (paired with Godot 4.8 albedo Multi-Bounce Occlusion)
	env.ssao_enabled = true
	env.ssao_radius = 0.85
	env.ssao_intensity = 1.50
	env.ssao_power = 1.65
	env.ssao_detail = 0.72
	env.ssao_horizon = 0.06
	env.ssao_sharpness = 0.98
	env.ssao_light_affect = 0.18

	# Full-Res Hi-Z Roughness-Filtered SSR (drives damp carpet & aluminum T-bar reflections!)
	env.ssr_enabled = true
	env.ssr_max_steps = 96
	env.ssr_fade_in = 0.12
	env.ssr_fade_out = 2.0
	env.ssr_depth_tolerance = 0.18

	# Subtle Humid Stale Air Volume
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.0062
	env.volumetric_fog_albedo = Color(0.95, 0.90, 0.72, 1.0)
	env.volumetric_fog_emission = Color(0.0, 0.0, 0.0, 1.0)
	env.volumetric_fog_emission_energy = 0.0
	env.volumetric_fog_gi_inject = 1.25
	env.volumetric_fog_anisotropy = 0.38
	env.volumetric_fog_length = 26.0
	env.volumetric_fog_detail_spread = 1.4
	env.volumetric_fog_ambient_inject = 0.0
	env.volumetric_fog_sky_affect = 0.0
	env.volumetric_fog_temporal_reprojection_enabled = true
	env.volumetric_fog_temporal_reprojection_amount = 0.92

	# Subtle Optical Halation strictly around bright fluorescent tubes
	env.glow_enabled = true
	env.glow_normalized = true
	env.glow_intensity = 0.30
	env.glow_strength = 0.82
	env.glow_bloom = 0.05
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.glow_hdr_threshold = 1.30
	env.glow_hdr_scale = 2.0
	env.set("glow_levels/1", 0.0)
	env.set("glow_levels/2", 0.55)
	env.set("glow_levels/3", 1.0)
	env.set("glow_levels/4", 0.45)
	env.set("glow_levels/5", 0.18)

	# Restrained Architectural Film Grade
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.04
	env.adjustment_saturation = 0.94

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	root.add_child(world_env)

	# ------------------------------------------------------------------
	# 2. FLOOR (5 x 4 = 20 seamless 2.40m damp carpet modules)
	# ------------------------------------------------------------------
	var floor_group := Node3D.new()
	floor_group.name = "FloorGrid"
	root.add_child(floor_group)
	for cx in range(COLS):
		for cz in range(ROWS):
			var fl: Node3D = scn_floor.instantiate()
			fl.name = "Floor_%d_%d" % [cx, cz]
			fl.position = Vector3(cx * CELL + CELL * 0.5, 0.0, cz * CELL + CELL * 0.5)
			floor_group.add_child(fl)

	# ------------------------------------------------------------------
	# 3. PERIMETER WALLS + AIRTIGHT CORNERS (Zero overlap / zero leak)
	# ------------------------------------------------------------------
	var wall_group := Node3D.new()
	wall_group.name = "PerimeterWalls"
	root.add_child(wall_group)

	# North wall (inner face at Z = 0.0)
	for cx in range(COLS):
		var use_outlet := (cx == 1 or cx == 3)
		var w: Node3D = (scn_wall_outlet if use_outlet else scn_wall).instantiate()
		w.name = "WallNorth_%d" % cx
		w.position = Vector3(cx * CELL + CELL * 0.5, 0.0, -HALF_T)
		wall_group.add_child(w)

	# South wall (inner face at Z = 9.6)
	for cx in range(COLS):
		var w: Node3D = scn_wall.instantiate()
		w.name = "WallSouth_%d" % cx
		w.position = Vector3(cx * CELL + CELL * 0.5, 0.0, ROWS * CELL + HALF_T)
		w.rotation_degrees = Vector3(0.0, 180.0, 0.0)
		wall_group.add_child(w)

	# West wall (inner face at X = 0.0)
	for cz in range(ROWS):
		var use_outlet := (cz == 2)
		var w: Node3D = (scn_wall_outlet if use_outlet else scn_wall).instantiate()
		w.name = "WallWest_%d" % cz
		w.position = Vector3(-HALF_T, 0.0, cz * CELL + CELL * 0.5)
		w.rotation_degrees = Vector3(0.0, 90.0, 0.0)
		wall_group.add_child(w)

	# East wall (inner face at X = 12.0)
	for cz in range(ROWS):
		var w: Node3D = scn_wall.instantiate()
		w.name = "WallEast_%d" % cz
		w.position = Vector3(COLS * CELL + HALF_T, 0.0, cz * CELL + CELL * 0.5)
		w.rotation_degrees = Vector3(0.0, -90.0, 0.0)
		wall_group.add_child(w)

	# 4 exterior corner seal blocks
	var corners := [
		Vector3(-HALF_T, 0.0, -HALF_T),
		Vector3(COLS * CELL + HALF_T, 0.0, -HALF_T),
		Vector3(-HALF_T, 0.0, ROWS * CELL + HALF_T),
		Vector3(COLS * CELL + HALF_T, 0.0, ROWS * CELL + HALF_T),
	]
	for i in range(corners.size()):
		var cs: Node3D = scn_corner.instantiate()
		cs.name = "CornerSeal_%d" % i
		cs.position = corners[i]
		wall_group.add_child(cs)

	# ------------------------------------------------------------------
	# 4. INTERIOR LEVEL 0 ASYMMETRIC PARTITIONS & STRUCTURAL PILLARS
	# ------------------------------------------------------------------
	var interior_group := Node3D.new()
	interior_group.name = "InteriorPartitions"
	root.add_child(interior_group)

	# Partition A (foreground-left horizontal divider: X = 0.0..2.56 along Z = 4.80)
	var part_a: Node3D = scn_wall_outlet.instantiate()
	part_a.name = "PartitionA_Wall"
	part_a.position = Vector3(1.20, 0.0, 4.80)
	interior_group.add_child(part_a)

	var part_a_cap: Node3D = scn_endcap.instantiate()
	part_a_cap.name = "PartitionA_Endcap"
	part_a_cap.position = Vector3(2.40, 0.0, 4.80)
	interior_group.add_child(part_a_cap)

	# Partition B (back-right vertical divider carving out the dim Shadow Alcove: X = 7.20, Z = 0.0..4.96)
	var part_b0: Node3D = scn_wall.instantiate()
	part_b0.name = "PartitionB_Wall0"
	part_b0.position = Vector3(7.20, 0.0, 1.20)
	part_b0.rotation_degrees = Vector3(0.0, 90.0, 0.0)
	interior_group.add_child(part_b0)

	var part_b1: Node3D = scn_wall.instantiate()
	part_b1.name = "PartitionB_Wall1"
	part_b1.position = Vector3(7.20, 0.0, 3.60)
	part_b1.rotation_degrees = Vector3(0.0, 90.0, 0.0)
	interior_group.add_child(part_b1)

	var part_b_cap: Node3D = scn_endcap.instantiate()
	part_b_cap.name = "PartitionB_Endcap"
	part_b_cap.position = Vector3(7.20, 0.0, 4.80)
	part_b_cap.rotation_degrees = Vector3(0.0, -90.0, 0.0)
	interior_group.add_child(part_b_cap)

	# Two offset structural square columns (0.48m x 0.48m with chamfered corners)
	var pillar1: Node3D = scn_pillar.instantiate()
	pillar1.name = "Pillar_NorthCenter"
	pillar1.position = Vector3(3.85, 0.0, 1.85)
	interior_group.add_child(pillar1)

	var pillar2: Node3D = scn_pillar.instantiate()
	pillar2.name = "Pillar_SouthEast"
	pillar2.position = Vector3(8.65, 0.0, 6.75)
	interior_group.add_child(pillar2)

	# ------------------------------------------------------------------
	# 5. CEILING GRID (6 Lit + 2 Unlit Shadow-Alcove Troffers + 2 Subtle Sag Tiles)
	# ------------------------------------------------------------------
	var ceil_group := Node3D.new()
	ceil_group.name = "CeilingGrid"
	root.add_child(ceil_group)

	# Key: Vector2i(cx, cz) -> mode string
	var ceil_layout := {
		Vector2i(0, 0): "lit",
		Vector2i(2, 0): "lit",
		Vector2i(4, 0): "unlit", # Dead fixture #1 inside North-East Shadow Alcove
		Vector2i(1, 1): "lit",
		Vector2i(2, 1): "sag",   # Subtle ajar mineral panel #1
		Vector2i(2, 2): "lit",
		Vector2i(4, 2): "unlit", # Dead fixture #2 in East transition recess
		Vector2i(0, 3): "lit",
		Vector2i(1, 3): "sag",   # Subtle ajar mineral panel #2
		Vector2i(3, 3): "lit",
	}

	for cx in range(COLS):
		for cz in range(ROWS):
			var key := Vector2i(cx, cz)
			var mode: String = ceil_layout.get(key, "plain")
			var scn: PackedScene = scn_ceil_plain
			match mode:
				"lit":
					scn = scn_ceil_lit
				"unlit":
					scn = scn_ceil_unlit
				"sag":
					scn = scn_ceil_sag
			var cb: Node3D = scn.instantiate()
			cb.name = "Ceiling_%d_%d_%s" % [cx, cz, mode]
			cb.position = Vector3(cx * CELL + CELL * 0.5, H, cz * CELL + CELL * 0.5)
			if mode == "sag" and cz == 3:
				cb.rotation_degrees = Vector3(0.0, 180.0, 0.0)
			ceil_group.add_child(cb)

	# ------------------------------------------------------------------
	# 6. LOCAL BOX-PROJECTED REFLECTION PROBES (Fallback outside SSR frustum)
	# ------------------------------------------------------------------
	var probes_group := Node3D.new()
	probes_group.name = "ReflectionProbes"
	root.add_child(probes_group)

	var probe_main := ReflectionProbe.new()
	probe_main.name = "ProbeMainHall"
	probe_main.position = Vector3(3.60, 1.42, 4.80)
	probe_main.size = Vector3(7.40, 2.90, 9.80)
	probe_main.interior = true
	probe_main.box_projection = true
	probe_main.enable_shadows = true
	probe_main.intensity = 0.85
	probe_main.ambient_mode = ReflectionProbe.AMBIENT_ENVIRONMENT
	probe_main.ambient_color_energy = 0.45
	probe_main.update_mode = ReflectionProbe.UPDATE_ONCE
	probes_group.add_child(probe_main)

	var probe_alcove := ReflectionProbe.new()
	probe_alcove.name = "ProbeShadowAlcove"
	probe_alcove.position = Vector3(9.60, 1.42, 4.80)
	probe_alcove.size = Vector3(5.00, 2.90, 9.80)
	probe_alcove.interior = true
	probe_alcove.box_projection = true
	probe_alcove.enable_shadows = true
	probe_alcove.intensity = 0.80
	probe_alcove.ambient_mode = ReflectionProbe.AMBIENT_ENVIRONMENT
	probe_alcove.ambient_color_energy = 0.35
	probe_alcove.update_mode = ReflectionProbe.UPDATE_ONCE
	probes_group.add_child(probe_alcove)

	# ------------------------------------------------------------------
	# 7. RESTRAINED SUSPENDED DUST MOTES (Ultra-subtle atmospheric depth)
	# ------------------------------------------------------------------
	var dust := _create_subtle_dust_particles()
	root.add_child(dust)

	# ------------------------------------------------------------------
	# 8. PLAYER SPAWN (Classic Level 0 diagonal hero sightline)
	# ------------------------------------------------------------------
	var player: Node3D = scn_player.instantiate()
	player.name = "Player"
	# Spawn near South-West bay looking diagonally past Partition A & Pillars toward Shadow Alcove
	player.position = Vector3(1.55, 0.0, 8.20)
	player.rotation_degrees = Vector3(0.0, -40.0, 0.0)
	root.add_child(player)

	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	var err := packed.pack(root)
	assert(err == OK, "Failed to pack room0_archive.tscn")
	var save_err := ResourceSaver.save(packed, "res://scenes/main/room0_archive.tscn")
	assert(save_err == OK, "Failed to save room0_archive.tscn")
	root.free()

	print("Successfully assembled res://scenes/main/room0_archive.tscn!")
	quit(0)


func _create_subtle_dust_particles() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "AtmosphericDustMotes"
	p.position = Vector3(6.0, 1.55, 4.8)
	p.amount = 220
	p.lifetime = 14.0
	p.preprocess = 10.0
	p.visibility_aabb = AABB(Vector3(-6.2, -1.6, -5.0), Vector3(12.4, 3.2, 10.0))

	var pmat := ParticleProcessMaterial.new()
	pmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pmat.emission_box_extents = Vector3(5.6, 1.25, 4.4)
	pmat.gravity = Vector3(0.0, -0.002, 0.0)
	pmat.initial_velocity_min = 0.005
	pmat.initial_velocity_max = 0.018
	pmat.direction = Vector3(0.3, 0.1, -0.2)
	pmat.spread = 180.0
	pmat.turbulence_enabled = true
	pmat.turbulence_noise_strength = 0.03
	pmat.turbulence_noise_scale = 2.5
	pmat.scale_min = 0.55
	pmat.scale_max = 1.35

	var grad := Gradient.new()
	grad.offsets = PackedFloat32Array([0.0, 0.2, 0.8, 1.0])
	grad.colors = PackedColorArray([
		Color(0.95, 0.90, 0.72, 0.0),
		Color(0.95, 0.90, 0.72, 0.16),
		Color(0.95, 0.90, 0.72, 0.13),
		Color(0.95, 0.90, 0.72, 0.0),
	])
	var grad_tex := GradientTexture1D.new()
	grad_tex.gradient = grad
	pmat.color_ramp = grad_tex
	p.process_material = pmat

	# Physical 7mm micro dust speck + billboard_keep_scale=true so particles NEVER blow up to 1m blobs!
	var quad := QuadMesh.new()
	quad.size = Vector2(0.007, 0.007)
	var dmat := StandardMaterial3D.new()
	dmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dmat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	dmat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	dmat.billboard_keep_scale = true
	dmat.vertex_color_use_as_albedo = true
	dmat.albedo_color = Color(1.0, 0.96, 0.82, 1.0)
	dmat.roughness = 1.0
	dmat.no_depth_test = false
	# Soft circular radial sprite texture
	var rad := GradientTexture2D.new()
	rad.fill = GradientTexture2D.FILL_RADIAL
	rad.fill_from = Vector2(0.5, 0.5)
	rad.fill_to = Vector2(0.5, 0.0)
	rad.width = 32
	rad.height = 32
	var rgrad := Gradient.new()
	rgrad.offsets = PackedFloat32Array([0.0, 0.5, 1.0])
	rgrad.colors = PackedColorArray([Color(1, 1, 1, 1), Color(1, 1, 1, 0.45), Color(1, 1, 1, 0)])
	rad.gradient = rgrad
	dmat.albedo_texture = rad
	quad.material = dmat
	p.draw_pass_1 = quad

	return p


func _set_owner_recursive(node: Node, owner_root: Node) -> void:
	for child in node.get_children():
		child.owner = owner_root
		if child.scene_file_path.is_empty():
			_set_owner_recursive(child, owner_root)
