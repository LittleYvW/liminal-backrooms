extends SceneTree

## Repeatable GPU/CPU performance & visual A/B benchmark for Backrooms Level 0.
##
## Usage:
##   godot --path . --resolution 1920x1080 --disable-vsync --script res://tests/level0_perf.gd
##   godot --path . --resolution 2560x1600 --disable-vsync --script res://tests/level0_perf.gd
##   godot --path . --resolution 1920x1080 --disable-vsync --script res://tests/level0_perf.gd -- --screenshots C:/path/to/dir

const Level0World := preload("res://scripts/level0_world.gd")


class ErrorMonitor extends Logger:
	var errors: Array[String] = []

	func _log_error(function: String, file: String, line: int, code: String,
			rationale: String, _editor_notify: bool, error_type: int,
			_script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != ERROR_TYPE_WARNING:
			errors.append("%s:%d %s: %s (%s)" % [file, line, function, rationale, code])


func _initialize() -> void:
	_run.call_deferred()


func _parse_screenshot_dir() -> String:
	var args := OS.get_cmdline_user_args()
	for i in range(args.size() - 1):
		if args[i] == "--screenshots":
			return args[i + 1]
	return ""


func _percentile(sorted_vals: Array[float], p: float) -> float:
	if sorted_vals.is_empty():
		return 0.0
	var idx := clampi(int(ceil(p * float(sorted_vals.size()))) - 1, 0, sorted_vals.size() - 1)
	return sorted_vals[idx]


func _wait_frames(n: int) -> void:
	for _i in range(n):
		await RenderingServer.frame_post_draw


func _save_shot(dir_path: String, filename: String) -> void:
	if dir_path.is_empty():
		return
	DirAccess.make_dir_recursive_absolute(dir_path)
	var img := root.get_texture().get_image()
	if img != null and not img.is_empty():
		img.save_png(dir_path.path_join(filename))


func _find_first_stairwell_chunk(world: Level0World) -> Vector3i:
	for r in range(1, 12):
		for dx in range(-r, r + 1):
			for dz in range(-r, r + 1):
				if absi(dx) != r and absi(dz) != r:
					continue
				if world._has_stair_up(dx, 0, dz):
					return Vector3i(dx, 0, dz)
	return Vector3i(2, 0, 2)


func _count_stats(root_node: Node) -> Dictionary:
	var nodes := 0
	var meshes := 0
	var bodies := 0
	var occluders := 0
	var stack: Array[Node] = [root_node]
	while not stack.is_empty():
		var cur: Node = stack.pop_back()
		nodes += 1
		if cur is MeshInstance3D:
			meshes += 1
		elif cur is StaticBody3D:
			bodies += 1
		elif cur is OccluderInstance3D:
			occluders += 1
		for ch in cur.get_children():
			stack.append(ch)
	return {
		"nodes": nodes,
		"meshes": meshes,
		"bodies": bodies,
		"occluders": occluders,
	}


func _count_lights(world: Level0World) -> Dictionary:
	var total := 0
	var vis := 0
	var vis_main := 0
	var vis_omni := 0
	var vis_shadow := 0
	for cc in world._chunk_lights:
		var entry: Dictionary = world._chunk_lights[cc]
		for k in ["floor", "stair"]:
			for lt in entry[k]:
				if is_instance_valid(lt):
					total += 1
					if lt.visible:
						vis += 1
						if lt.name == "FluorescentMainLight" or lt is AreaLight3D or lt is SpotLight3D:
							vis_main += 1
						elif lt is OmniLight3D:
							vis_omni += 1
						if lt.shadow_enabled:
							vis_shadow += 1
	return {
		"total": total,
		"visible": vis,
		"main": vis_main,
		"omni": vis_omni,
		"shadow": vis_shadow,
	}


func _wait_streaming_idle(world: Level0World) -> int:
	var frames := 0
	while not world._pending_build.is_empty() or (world.has_method("has_pending_async_chunks") and world.call("has_pending_async_chunks")):
		await RenderingServer.frame_post_draw
		frames += 1
		if frames > 600:
			break
	return frames


func _run() -> void:
	var monitor := ErrorMonitor.new()
	OS.add_logger(monitor)

	var shot_dir := _parse_screenshot_dir()
	var vp_size := root.size

	var t0 := Time.get_ticks_usec()
	var scene := preload("res://scenes/main/level0_infinite.tscn").instantiate()
	var player := scene.get_node("Player") as CharacterBody3D
	var pivot := player.get_node("CameraPivot") as Node3D
	var camera := pivot.get_node("Camera3D") as Camera3D
	var world := scene.get_node("Level0World") as Level0World
	if world == null:
		printerr("Failed to load Level0World script.")
		OS.remove_logger(monitor)
		quit(1)
		return

	# Capture opening photograph properties before detaching interactive controller
	var open_fov: float = float(player.get("opening_fov"))
	var open_pitch: float = float(player.get("opening_pitch_deg"))
	var open_roll: float = float(player.get("opening_roll_deg"))
	var walk_fov := camera.fov
	player.set_script(null)
	world.peripheral_shift_enabled = false
	root.add_child(scene)
	var init_ms := (Time.get_ticks_usec() - t0) / 1000.0

	if open_fov > 0.0:
		camera.fov = open_fov
		pivot.rotation_degrees.x = open_pitch
		camera.rotation_degrees.z = open_roll

	var vp_rid := root.get_viewport_rid()
	RenderingServer.viewport_set_measure_render_time(vp_rid, true)

	var t_stream0 := Time.get_ticks_usec()
	var stream_frames := await _wait_streaming_idle(world)
	var stream_ms := (Time.get_ticks_usec() - t_stream0) / 1000.0

	# Settle temporal passes (TAA + VolumetricFog + ReflectionProbe)
	await _wait_frames(30)
	_save_shot(shot_dir, "01_og_spawn.png")

	# Measure 60 steady frames at OG Spawn
	var wall_samples: Array[float] = []
	var gpu_sum := 0.0
	var cpu_sum := 0.0
	var last_us := Time.get_ticks_usec()
	for _i in range(60):
		await RenderingServer.frame_post_draw
		var now_us := Time.get_ticks_usec()
		wall_samples.append((now_us - last_us) / 1000.0)
		last_us = now_us
		gpu_sum += RenderingServer.viewport_get_measured_render_time_gpu(vp_rid)
		cpu_sum += RenderingServer.viewport_get_measured_render_time_cpu(vp_rid)

	wall_samples.sort()
	var avg_wall := 0.0
	for v in wall_samples:
		avg_wall += v
	avg_wall /= float(wall_samples.size())
	var p95_wall := _percentile(wall_samples, 0.95)
	var p99_wall := _percentile(wall_samples, 0.99)
	var steady_dc := int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))
	var steady_obj := int(Performance.get_monitor(Performance.RENDER_TOTAL_OBJECTS_IN_FRAME))
	var steady_prim := int(Performance.get_monitor(Performance.RENDER_TOTAL_PRIMITIVES_IN_FRAME))
	var stats := _count_stats(world._chunks_root)
	var lights := _count_lights(world)

	# Capture optional A/B visual inspection shots before walking benchmark
	if not shot_dir.is_empty():
		# 02: Low-pitch -45 deg wall-base contact shadow & damp carpet check
		camera.fov = walk_fov
		camera.rotation_degrees = Vector3.ZERO
		player.position = Level0World.OG_START + Vector3(-0.35, 0.0, -1.6)
		player.rotation_degrees = Vector3(0.0, 22.0, 0.0)
		pivot.rotation_degrees = Vector3(-45.0, 0.0, 0.0)
		await _wait_frames(24)
		_save_shot(shot_dir, "02_low_pitch_wall_base.png")

		# 03: Procedural maze vista deeper north
		player.position = Vector3(1.2, 0.0, -24.0)
		player.rotation_degrees = Vector3(0.0, -18.0, 0.0)
		pivot.rotation_degrees = Vector3(-4.0, 0.0, 0.0)
		await _wait_streaming_idle(world)
		await _wait_frames(30)
		_save_shot(shot_dir, "03_procedural_vista.png")

		# 04: Stairwell vestibule & treads
		var sw_cc := _find_first_stairwell_chunk(world)
		var sw_origin := Vector3(float(sw_cc.x) * Level0World.CHUNK_SIZE, 0.0, float(sw_cc.z) * Level0World.CHUNK_SIZE)
		player.position = sw_origin + Vector3(2.5 * Level0World.CELL, 0.0, 4.55 * Level0World.CELL)
		player.rotation_degrees = Vector3(0.0, 0.0, 0.0)
		pivot.rotation_degrees = Vector3(-8.0, 0.0, 0.0)
		await _wait_streaming_idle(world)
		await _wait_frames(30)
		_save_shot(shot_dir, "04_stairwell.png")

	# Streaming walk benchmark (120 frames across ~10 chunks along open West border column)
	camera.fov = walk_fov
	camera.rotation_degrees = Vector3.ZERO
	player.rotation_degrees = Vector3.ZERO
	pivot.rotation_degrees = Vector3(-4.0, 0.0, 0.0)
	var step := Level0World.CELL * 0.5
	var start := Vector3(step, 0.0, Level0World.CHUNK_SIZE - step * 0.5)
	player.position = start
	await _wait_streaming_idle(world)
	await _wait_frames(15)

	var walk_wall: Array[float] = []
	var walk_gpu_sum := 0.0
	var walk_cpu_sum := 0.0
	var walk_gpu_max := 0.0
	var walk_cpu_max := 0.0
	var walk_dc_sum := 0
	var walk_frames := 120
	last_us = Time.get_ticks_usec()
	for i in range(1, walk_frames + 1):
		player.position = start + Vector3.FORWARD * (float(i) * step)
		var yaw := fmod(float(i) * 12.0, 360.0)
		var pitch := 10.0 * sin(float(i) * 0.18) - 4.0
		player.rotation_degrees = Vector3(0.0, yaw, 0.0)
		pivot.rotation_degrees = Vector3(pitch, 0.0, 0.0)
		await RenderingServer.frame_post_draw
		var now_us := Time.get_ticks_usec()
		walk_wall.append((now_us - last_us) / 1000.0)
		last_us = now_us
		var gms := RenderingServer.viewport_get_measured_render_time_gpu(vp_rid)
		var cms := RenderingServer.viewport_get_measured_render_time_cpu(vp_rid)
		walk_gpu_sum += gms
		walk_cpu_sum += cms
		walk_gpu_max = maxf(walk_gpu_max, gms)
		walk_cpu_max = maxf(walk_cpu_max, cms)
		walk_dc_sum += int(Performance.get_monitor(Performance.RENDER_TOTAL_DRAW_CALLS_IN_FRAME))

	walk_wall.sort()
	var walk_avg_wall := 0.0
	for v in walk_wall:
		walk_avg_wall += v
	walk_avg_wall /= float(walk_wall.size())
	var walk_p95 := _percentile(walk_wall, 0.95)
	var walk_p99 := _percentile(walk_wall, 0.99)
	var walk_max := walk_wall[walk_wall.size() - 1]
	var walk_lights := _count_lights(world)

	var vram_mb := Performance.get_monitor(Performance.RENDER_VIDEO_MEM_USED) / (1024.0 * 1024.0)
	var tex_mb := Performance.get_monitor(Performance.RENDER_TEXTURE_MEM_USED) / (1024.0 * 1024.0)
	var buf_mb := Performance.get_monitor(Performance.RENDER_BUFFER_MEM_USED) / (1024.0 * 1024.0)

	print("=== LEVEL 0 PERF BENCHMARK (%dx%d | %s) ===" % [
		vp_size.x, vp_size.y, RenderingServer.get_current_rendering_driver_name()
	])
	print("Init core: %.1f ms | Stream rest (%d frames): %.1f ms" % [init_ms, stream_frames, stream_ms])
	print("Scene: chunks=%d | nodes=%d | meshes=%d | bodies=%d | occluders=%d" % [
		world._loaded_chunks.size(), stats["nodes"], stats["meshes"], stats["bodies"], stats["occluders"]
	])
	print("Steady Lights: total=%d | visible=%d (Main=%d, Omni=%d, Shadow=%d)" % [
		lights["total"], lights["visible"], lights["main"], lights["omni"], lights["shadow"]
	])
	print("Steady (60f):  %.1f FPS | wall avg=%.2f p95=%.2f p99=%.2f ms | GPU=%.2f ms | CPU=%.2f ms" % [
		1000.0 / maxf(avg_wall, 0.001), avg_wall, p95_wall, p99_wall, gpu_sum / 60.0, cpu_sum / 60.0
	])
	print("Steady Render: DC=%d | OBJ=%d | PRIM=%d" % [steady_dc, steady_obj, steady_prim])
	print("Walk (120f):   %.1f FPS | wall avg=%.2f p95=%.2f p99=%.2f max=%.2f ms | GPU avg=%.2f max=%.2f | CPU avg=%.2f max=%.2f" % [
		1000.0 / maxf(walk_avg_wall, 0.001), walk_avg_wall, walk_p95, walk_p99, walk_max,
		walk_gpu_sum / walk_frames, walk_gpu_max, walk_cpu_sum / walk_frames, walk_cpu_max
	])
	print("Walk Render:   DC avg=%d | Walk-end Lights vis=%d (Shadow=%d)" % [
		int(walk_dc_sum / walk_frames), walk_lights["visible"], walk_lights["shadow"]
	])
	print("VRAM: total=%.1f MB | texture=%.1f MB | buffer=%.1f MB" % [vram_mb, tex_mb, buf_mb])

	OS.remove_logger(monitor)
	if not monitor.errors.is_empty():
		printerr("Engine errors detected (%d):" % monitor.errors.size())
		for err in monitor.errors:
			printerr("  ", err)
		quit(1)
		return
	quit(0)
