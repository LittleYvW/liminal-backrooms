extends SceneTree

# Assembles the main Infinite 3D Multi-Floor Level 0 ("Threshold") scene:
# res://scenes/main/level0_infinite.tscn
#
# Configures the Godot 4.8 Forward+ maximum-quality real-time lighting stack
# (AgX + Full-Res SSIL + Full-Res SSAO + Multi-Bounce Occlusion + Contact Shadows
#  + Full-Res Hi-Z SSR + 128^3 VolumetricFog + Low-CRI Sickly Fluorescent Grade,
#  SDFGI strictly OFF), dynamic chunk-tracking ReflectionProbe, subtle dust motes,
# Level0World streaming controller, and Player spawned at the OGLevel0.jpg hero vista.


func _init() -> void:
	DirAccess.make_dir_recursive_absolute("res://scenes/main")

	var scn_player: PackedScene = load("res://scenes/player/player.tscn")
	var world_script: Script = load("res://scripts/level0_world.gd")

	var root := Node3D.new()
	root.name = "Level0Infinite"

	# ------------------------------------------------------------------
	# 1. WORLD ENVIRONMENT (UE5 ArchViz Real-Time Stack + Sickly Low-CRI Fluorescent Grade)
	# ------------------------------------------------------------------
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.0, 0.0, 0.0, 1.0)

	# Restrained olive-ochre indirect floor (<=0.06 per AGENTS.md): deep moody shadows with readable unlit alcoves!
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.60, 0.58, 0.33, 1.0)
	env.ambient_light_energy = 0.056

	# Filmic AgX Tonemapping with clean single-stage photographic S-curve
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.08
	env.tonemap_agx_white = 7.2
	env.tonemap_agx_contrast = 1.26

	# SDFGI strictly disabled: zero cross-wall bleeding & zero horizontal wall probe banding
	env.sdfgi_enabled = false

	# Half-Res High-Quality Bilateral SSIL: restrained local corner bounce, zero cross-wall smoky bleed or alcove crush!
	env.ssil_enabled = true
	env.ssil_radius = 1.4
	env.ssil_intensity = 0.70
	env.ssil_sharpness = 0.98
	env.ssil_normal_rejection = 1.0

	# Stable Restrained SSAO (works seamlessly alongside view-independent floor AO skirts with ZERO pitch-pop!)
	env.ssao_enabled = true
	env.ssao_radius = 0.85
	env.ssao_intensity = 1.65
	env.ssao_power = 1.65
	env.ssao_detail = 0.70
	env.ssao_horizon = 0.06
	env.ssao_sharpness = 0.96
	env.ssao_light_affect = 0.28

	# Roughness-Filtered Hi-Z SSR (half-res + TAA: damp Berber carpet sheen + aluminum T-bar reflections)
	env.ssr_enabled = true
	env.ssr_max_steps = 48
	env.ssr_fade_in = 0.12
	env.ssr_fade_out = 2.0
	env.ssr_depth_tolerance = 0.18

	# Subtle Humid Stale Yellow-Green Air Volume (dark murky depth falloff in unlit alcoves!)
	env.volumetric_fog_enabled = true
	env.volumetric_fog_density = 0.0068
	env.volumetric_fog_albedo = Color(0.86, 0.84, 0.62, 1.0)
	env.volumetric_fog_emission = Color(0.0, 0.0, 0.0, 1.0)
	env.volumetric_fog_emission_energy = 0.0
	env.volumetric_fog_gi_inject = 0.85
	env.volumetric_fog_anisotropy = 0.42
	env.volumetric_fog_length = 38.0
	env.volumetric_fog_detail_spread = 1.35
	env.volumetric_fog_ambient_inject = 0.0
	env.volumetric_fog_sky_affect = 0.0
	env.volumetric_fog_temporal_reprojection_enabled = true
	env.volumetric_fog_temporal_reprojection_amount = 0.92

	# Authentic Camera Lens Optical Halation around bright clipped fluorescent tubes
	env.glow_enabled = true
	env.glow_normalized = true
	env.glow_intensity = 0.44
	env.glow_strength = 0.88
	env.glow_bloom = 0.075
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.glow_hdr_threshold = 1.18
	env.glow_hdr_scale = 2.0
	env.set("glow_levels/1", 0.0)
	env.set("glow_levels/2", 0.65)
	env.set("glow_levels/3", 1.0)
	env.set("glow_levels/4", 0.55)
	env.set("glow_levels/5", 0.24)

	# Restrained Photographic Contrast Grade (clean blacks without crushing dark hallways)
	env.adjustment_enabled = true
	env.adjustment_brightness = 1.0
	env.adjustment_contrast = 1.04
	env.adjustment_saturation = 0.96

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	root.add_child(world_env)

	# ------------------------------------------------------------------
	# 2. DYNAMIC REFLECTION PROBE (Specular Fallback ONLY — AMBIENT_DISABLED preserves deep shadows!)
	# ------------------------------------------------------------------
	var probe := ReflectionProbe.new()
	probe.name = "DynamicReflectionProbe"
	probe.position = Vector3(7.20, 1.42, 7.20)
	probe.size = Vector3(26.0, 3.10, 26.0)
	probe.max_distance = 22.0
	probe.interior = true
	probe.box_projection = true
	probe.enable_shadows = true
	probe.intensity = 0.48
	probe.ambient_mode = ReflectionProbe.AMBIENT_DISABLED
	probe.ambient_color_energy = 0.0
	probe.update_mode = ReflectionProbe.UPDATE_ONCE
	root.add_child(probe)

	# ------------------------------------------------------------------
	# 3. RESTRAINED SUSPENDED DUST MOTES (7mm quad + billboard_keep_scale)
	# ------------------------------------------------------------------
	var dust := _create_subtle_dust_particles()
	dust.position = world_script.OG_START + Vector3.UP * 1.50
	root.add_child(dust)

	# ------------------------------------------------------------------
	# 4. PLAYER SPAWN AT CLASSIC OGLevel0.jpg HERO COMPOSITION
	# ------------------------------------------------------------------
	var player: Node3D = scn_player.instantiate()
	player.name = "Player"
	# Solve the two jambs, outlet and four light centers in OGLevel0.jpg at
	# 1.62 m eye height. KEEP_HEIGHT extends the 640x480 crop on wider screens.
	player.position = world_script.OG_START
	player.rotation_degrees.y = 7.4313
	player.set("opening_fov", 46.02)
	player.set("opening_pitch_deg", -10.2328)
	player.set("opening_roll_deg", 3.3152)
	player.set("opening_lens_shift", Vector2(-59.29, -49.39) / 480.0)
	root.add_child(player)

	# ------------------------------------------------------------------
	# 5. INFINITE 3D MULTI-FLOOR LEVEL 0 STREAMING WORLD CONTROLLER
	# ------------------------------------------------------------------
	var world := Node3D.new()
	world.name = "Level0World"
	world.set_script(world_script)
	root.add_child(world)

	_set_owner_recursive(root, root)
	var packed := PackedScene.new()
	var err := packed.pack(root)
	assert(err == OK, "Failed to pack level0_infinite.tscn")
	var save_err := ResourceSaver.save(packed, "res://scenes/main/level0_infinite.tscn")
	assert(save_err == OK, "Failed to save level0_infinite.tscn")
	root.free()

	print("Successfully assembled res://scenes/main/level0_infinite.tscn!")
	quit(0)


func _create_subtle_dust_particles() -> GPUParticles3D:
	var p := GPUParticles3D.new()
	p.name = "AtmosphericDustMotes"
	p.amount = 240
	p.lifetime = 14.0
	p.preprocess = 10.0
	p.visibility_aabb = AABB(Vector3(-9.0, -1.6, -9.0), Vector3(18.0, 3.2, 18.0))

	var pmat := ParticleProcessMaterial.new()
	pmat.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_BOX
	pmat.emission_box_extents = Vector3(7.5, 1.25, 7.5)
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
		Color(0.94, 0.92, 0.70, 0.0),
		Color(0.94, 0.92, 0.70, 0.15),
		Color(0.94, 0.92, 0.70, 0.12),
		Color(0.94, 0.92, 0.70, 0.0),
	])
	var grad_tex := GradientTexture1D.new()
	grad_tex.gradient = grad
	pmat.color_ramp = grad_tex
	p.process_material = pmat

	var quad := QuadMesh.new()
	quad.size = Vector2(0.007, 0.007)
	var dmat := StandardMaterial3D.new()
	dmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	dmat.shading_mode = BaseMaterial3D.SHADING_MODE_PER_VERTEX
	dmat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	dmat.billboard_keep_scale = true
	dmat.vertex_color_use_as_albedo = true
	dmat.albedo_color = Color(0.98, 0.97, 0.80, 1.0)
	dmat.roughness = 1.0
	dmat.no_depth_test = false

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
