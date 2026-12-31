extends Node3D

## Infinite 3D Multi-Floor Streaming Backrooms Level 0 ("Threshold") Generator.
##
## Features:
## - OGLevel0.jpg sightline through the entrance and the bay immediately north of it
## - 3D multi-story chunk streaming (CELL=2.40m, CHUNK=6x6=14.40m, FLOOR_H=3.60m)
## - Runtime chunk static batching (WorkerThreadPool async build -> 3 merged ArrayMeshes,
##   1 merged StaticBody3D, and 1 ArrayOccluder3D per chunk) from authoritative .glb assets
## - 2D grid visibility (DDA raycast + open-edge BFS) + floor/stairwell-aware light culling
## - Macro spatial grammar: ~55% OG segmented retail bays, ~30% offset corridors, ~15% cramped chambers,
##   plus sparse 2-story carpeted commercial switchback stairwells (parity-guaranteed zero collisions)
## - Bounded unobstructed sightlines (~16-28m max) for zero pop-in & maximum real-time shadow quality
## - 4-pattern OG mono-yellow wallpaper mixing + OG bumper-rail / pale-baseboard / dropped-divider kit
## - Restrained far-distance out-of-sight Peripheral Shift (silent interior chunk rearrangement)
## - Axis-aligned commercial troffer rows with subtle aging variance + ~4% realistic ballast micro-flicker
## - Ultra-rare "Flickering Exit Wall" visual anomaly (Level 1 exit cue)
## - Extensible ZoneType hook reserved for future structural variations (Arches/Pillars/Holes/etc.)

const Level0ChunkBatcher := preload("res://scripts/level0_chunk_batcher.gd")

const CELL := 2.40
const HALF_WALL := 0.16 # Half the thickness of a wall, also the depth of an endcap.
const WALL_T := 0.32
const H := 2.80
const H_DROP := 2.56
const FLOOR_H := 3.60
const PILLAR_W := 0.48
const CHUNK_CELLS := 6
const CHUNK_SIZE := CELL * CHUNK_CELLS # 14.40m
const OG_START := Vector3(8.697, 0.0, 13.529)
const OG_BACK_BAY := Vector3i(0, 0, -1)
# Endpoints on the wall centerlines, shared by the meshes and occluders.
const OG_LEFT_SPLAY := 0.35
const OG_RIGHT_SPLAY := -0.42
const OG_LEFT_JAMB := Vector2(6.978 - OG_LEFT_SPLAY * HALF_WALL, 10.136)
const OG_LEFT_START := OG_LEFT_JAMB - Vector2(2.0 * CELL + WALL_T, 0.0)
const OG_RIGHT_JAMB := Vector2(8.690 - OG_RIGHT_SPLAY * HALF_WALL, 10.226)
const OG_RETURN := Vector2(3.31, 2.94)
# Leave a full tile of clearance below the third troffer.
const OG_JOINT := Vector2(OG_RETURN.x + HALF_WALL, -0.60)
const OG_RETURN_FOOT := Vector2(OG_RETURN.x, OG_JOINT.y + HALF_WALL)
const OG_DIVIDER_END := Vector2(6.88, OG_JOINT.y)
const OG_TROFFER_LIT := preload("res://scenes/modules/mod_troffer_og_lit.tscn")
const OG_TROFFER_AGED := preload("res://scenes/modules/mod_troffer_og_aged.tscn")

# Streaming radii: full 7x7 on active floor (50m radius), 3x3 (43m) preloaded ring on adjacent floors fy +/- 1
const ACTIVE_RADIUS_SAME_FLOOR := 3
const ACTIVE_RADIUS_ADJ_FLOOR := 1
const MAX_CHUNKS_PER_FRAME := 1
const MAX_ASYNC_BUILDS := 4

# 2D visibility light culling parameters
const LIGHT_RAY_COUNT := 84
const LIGHT_RAY_MAX_DIST := 36.0
const LIGHT_AREA_REACH_CELLS := 3
const LIGHT_BOUNCE_REACH_CELLS := 2
const LIGHT_AREA_MAX_DIST := 36.0
const LIGHT_BOUNCE_MAX_DIST := 19.5
const LIGHT_FRUSTUM_MARGIN := 3.5

enum ZoneType { NORMAL_BASE }
enum Archetype { BAY, CORRIDOR, CHAMBER }
enum WallStyle { NONE, BUMPER, CORRIDOR, DROPPED, CLEAN }
enum WallPattern { ARROW, DOTS, STRIPES, PLAIN, FLICKER }

@export var world_seed: int = 19980512
@export var peripheral_shift_enabled: bool = true
@export var player_path: NodePath = NodePath("../Player")
@export var reflection_probe_path: NodePath = NodePath("../DynamicReflectionProbe")
@export var dust_motes_path: NodePath = NodePath("../AtmosphericDustMotes")

# Prefab library (retained for OG hero cut-to-length walls & OG custom ceiling bays)
var _scn_wall_bumper: PackedScene
var _scn_wall_bumper_outlet: PackedScene
var _scn_wall_corridor: PackedScene
var _scn_wall_corridor_outlet: PackedScene
var _scn_wall_dropped: PackedScene
var _scn_wall_clean: PackedScene
var _scn_wall_clean_outlet: PackedScene
var _scn_endcap_bumper: PackedScene
var _scn_endcap_corridor: PackedScene
var _scn_endcap_dropped: PackedScene
var _scn_ceil_plain: PackedScene
var _scn_ceil_lit: PackedScene
var _og_entrance_profile: Texture2D
var _og_row_profile: Texture2D

# Authoritative wallpaper materials (4 OG patterns x [direct-to-carpet, with-baseboard] + rare flicker)
var _wp_mats_direct: Array[Material] = []
var _wp_mats_base: Array[Material] = []
var _mat_flicker: Material

# Shared reusable collision shapes (minimizes Jolt shape duplication across chunks)
var _shape_cache: Dictionary = {} # Vector3 -> BoxShape3D
var _stair_ramp_lower: ConvexPolygonShape3D
var _stair_ramp_upper: ConvexPolygonShape3D

# Thread-safe static mesh & occluder batcher
var _batcher: Level0ChunkBatcher

# Runtime chunk state
var _chunks_root: Node3D
var _loaded_chunks: Dictionary = {}        # Vector3i -> Node3D
var _chunk_lights: Dictionary = {}         # Vector3i -> {"floor": Array[Light3D], "stair": Array[Light3D]}
var _chunk_troffers: Dictionary = {}       # Vector3i -> Array[Dictionary] (per-troffer cell coords & area/bounce pair)
var _chunk_wall_blocks: Dictionary = {}    # Vector3i -> {"h": PackedByteArray, "v": PackedByteArray}
var _chunk_epochs: Dictionary = {}         # Vector3i -> int (incremented on Peripheral Shift)
var _chunk_last_shift: Dictionary = {}     # Vector3i -> float (timestamp)
var _visited_chunks: Dictionary = {}       # Vector3i -> bool
var _pending_build: Array[Vector3i] = []
var _pending_set: Dictionary = {}
var _async_jobs: Dictionary = {}           # Vector3i -> Dictionary { "task_id": int, "job": Dictionary }

# Active ballast micro-flicker registry
var _flicker_entries: Array[Dictionary] = []

var _player: Node3D
var _camera: Camera3D
var _probe: ReflectionProbe
var _dust: GPUParticles3D
var _last_player_chunk := Vector3i(999999, 999999, 999999)
var _last_light_cull_pos := Vector3(1e9, 1e9, 1e9)
var _last_light_cull_fwd := Vector2(0.0, 0.0)
var _last_light_cull_fov := 0.0
var _lights_dirty := true
var _shift_timer: float = 0.0
var _elapsed: float = 0.0


func _ready() -> void:
	_load_assets()

	_chunks_root = Node3D.new()
	_chunks_root.name = "StreamedChunks"
	add_child(_chunks_root)

	_player = get_node_or_null(player_path) as Node3D
	if _player:
		_camera = _player.find_child("Camera3D", true, false) as Camera3D
	_probe = get_node_or_null(reflection_probe_path) as ReflectionProbe
	_dust = get_node_or_null(dust_motes_path) as GPUParticles3D

	var start_chunk := _get_player_chunk()
	_last_player_chunk = start_chunk
	_visited_chunks[start_chunk] = true

	# Parallel-build immediate core around OGLevel0 spawn on WorkerThreadPool so Frame 1 is instant & seamless
	var core_chunks: Array[Vector3i] = []
	for dy in range(-1, 2):
		var r := 2 if dy == 0 else 1
		for dx in range(-r, r + 1):
			for dz in range(-r, r + 1):
				core_chunks.append(Vector3i(start_chunk.x + dx, start_chunk.y + dy, start_chunk.z + dz))

	var core_jobs: Array[Dictionary] = []
	var core_tasks: Array[int] = []
	for cc in core_chunks:
		var epoch: int = int(_chunk_epochs.get(cc, 0))
		var job := {"cc": cc, "epoch": epoch, "recipe": {}, "geom": {}}
		core_jobs.append(job)
		core_tasks.append(WorkerThreadPool.add_task(_worker_build_chunk.bind(job)))

	for i in range(core_tasks.size()):
		WorkerThreadPool.wait_for_task_completion(core_tasks[i])
		var job: Dictionary = core_jobs[i]
		_commit_chunk_from_job(job["cc"] as Vector3i, job["recipe"] as Dictionary, job["geom"] as Dictionary)

	_queue_streaming_updates(start_chunk)
	_sync_player_atmosphere(start_chunk, true)
	_update_all_chunk_lights(start_chunk)


func _exit_tree() -> void:
	for cc in _async_jobs.keys():
		var entry: Dictionary = _async_jobs[cc]
		var tid: int = int(entry["task_id"])
		WorkerThreadPool.wait_for_task_completion(tid)
	_async_jobs.clear()


func has_pending_async_chunks() -> bool:
	return not _async_jobs.is_empty() or not _pending_build.is_empty()


func _load_assets() -> void:
	_batcher = Level0ChunkBatcher.new()
	_batcher.load_library()

	_scn_wall_bumper = load("res://scenes/modules/mod_wall_og_bumper_240.tscn")
	_scn_wall_bumper_outlet = load("res://scenes/modules/mod_wall_og_bumper_240_outlet.tscn")
	_scn_wall_corridor = load("res://scenes/modules/mod_wall_og_corridor_240.tscn")
	_scn_wall_corridor_outlet = load("res://scenes/modules/mod_wall_og_corridor_240_outlet.tscn")
	_scn_wall_dropped = load("res://scenes/modules/mod_wall_og_dropped_240.tscn")
	_scn_wall_clean = load("res://scenes/modules/mod_wall_og_clean_240.tscn")
	_scn_wall_clean_outlet = load("res://scenes/modules/mod_wall_og_clean_240_outlet.tscn")
	_scn_endcap_bumper = load("res://scenes/modules/mod_wall_og_endcap.tscn")
	_scn_endcap_corridor = load("res://scenes/modules/mod_wall_og_corridor_endcap.tscn")
	_scn_endcap_dropped = load("res://scenes/modules/mod_wall_og_dropped_endcap.tscn")
	_scn_ceil_plain = load("res://scenes/modules/mod_ceiling_plain_240.tscn")
	_scn_ceil_lit = load("res://scenes/modules/mod_ceiling_og_lit_240.tscn")
	_og_entrance_profile = _og_light_profile(true)
	_og_row_profile = _og_light_profile(false)

	_wp_mats_direct = [
		load("res://materials/mat_wallpaper_arrow.tres"),
		load("res://materials/mat_wallpaper_dots.tres"),
		load("res://materials/mat_wallpaper_stripes.tres"),
		load("res://materials/mat_wallpaper_plain.tres"),
	]
	_wp_mats_base = [
		load("res://materials/mat_wallpaper_arrow_base.tres"),
		load("res://materials/mat_wallpaper_dots_base.tres"),
		load("res://materials/mat_wallpaper_stripes_base.tres"),
		load("res://materials/mat_wallpaper_plain_base.tres"),
	]
	_mat_flicker = load("res://materials/mat_wallpaper_flicker.tres")

	_stair_ramp_lower = ConvexPolygonShape3D.new()
	_stair_ramp_lower.points = PackedVector3Array([
		Vector3(-2.24, 0.0, 1.48), Vector3(-0.16, 0.0, 1.48),
		Vector3(-2.24, 0.0, -1.00), Vector3(-0.16, 0.0, -1.00),
		Vector3(-2.24, 1.80, -0.92), Vector3(-0.16, 1.80, -0.92),
		Vector3(-2.24, 1.80, -1.00), Vector3(-0.16, 1.80, -1.00),
	])
	_stair_ramp_upper = ConvexPolygonShape3D.new()
	_stair_ramp_upper.points = PackedVector3Array([
		Vector3(0.16, 1.80, -1.08), Vector3(2.24, 1.80, -1.08),
		Vector3(0.16, 1.80, 1.40), Vector3(2.24, 1.80, 1.40),
		Vector3(0.16, 3.60, 1.32), Vector3(2.24, 3.60, 1.32),
		Vector3(0.16, 3.60, 1.40), Vector3(2.24, 3.60, 1.40),
	])


func _get_box_shape(size: Vector3) -> BoxShape3D:
	var key := Vector3(snappedf(size.x, 0.001), snappedf(size.y, 0.001), snappedf(size.z, 0.001))
	if _shape_cache.has(key):
		return _shape_cache[key] as BoxShape3D
	var box := BoxShape3D.new()
	box.size = key
	_shape_cache[key] = box
	return box


func _process(delta: float) -> void:
	_elapsed += delta
	_update_flicker_fixtures(delta)

	if _player == null:
		return

	var cur_chunk := _get_player_chunk()
	var chunk_changed := (cur_chunk != _last_player_chunk)
	if chunk_changed:
		_last_player_chunk = cur_chunk
		_visited_chunks[cur_chunk] = true
		_queue_streaming_updates(cur_chunk)
		_sync_player_atmosphere(cur_chunk, false)
		_lights_dirty = true

	# Keep dust motes gently centered on player's active floor volume
	if _dust:
		var floor_y := float(cur_chunk.y) * FLOOR_H
		_dust.global_position = Vector3(_player.global_position.x, floor_y + 1.50, _player.global_position.z)

	# Process completed async chunk builds (commit at most MAX_CHUNKS_PER_FRAME=1 on main thread -> <1ms!)
	var committed := 0
	var finished_keys: Array[Vector3i] = []
	for key in _async_jobs.keys():
		var cc: Vector3i = key
		var entry: Dictionary = _async_jobs[cc]
		var tid: int = int(entry["task_id"])
		if WorkerThreadPool.is_task_completed(tid):
			finished_keys.append(cc)

	for cc in finished_keys:
		if not _is_chunk_in_window(cc, cur_chunk):
			var drop_entry: Dictionary = _async_jobs[cc]
			WorkerThreadPool.wait_for_task_completion(int(drop_entry["task_id"]))
			_async_jobs.erase(cc)
			_pending_set.erase(cc)
			_pending_build.erase(cc)
			continue
		if committed >= MAX_CHUNKS_PER_FRAME:
			break
		var entry: Dictionary = _async_jobs[cc]
		WorkerThreadPool.wait_for_task_completion(int(entry["task_id"]))
		_async_jobs.erase(cc)
		_pending_set.erase(cc)
		_pending_build.erase(cc)
		var job: Dictionary = entry["job"]
		_commit_chunk_from_job(cc, job["recipe"] as Dictionary, job["geom"] as Dictionary)
		committed += 1
		_lights_dirty = true

	# Dispatch new background chunk builds onto WorkerThreadPool
	var scan_idx := 0
	while _async_jobs.size() < MAX_ASYNC_BUILDS and scan_idx < _pending_build.size():
		var cc: Vector3i = _pending_build[scan_idx]
		if _async_jobs.has(cc):
			scan_idx += 1
			continue
		if not _is_chunk_in_window(cc, cur_chunk):
			_pending_build.remove_at(scan_idx)
			_pending_set.erase(cc)
			continue
		var epoch: int = int(_chunk_epochs.get(cc, 0))
		var job := {"cc": cc, "epoch": epoch, "recipe": {}, "geom": {}}
		var tid := WorkerThreadPool.add_task(_worker_build_chunk.bind(job))
		_async_jobs[cc] = {"task_id": tid, "job": job}
		scan_idx += 1

	# Update 2D grid-visibility & floor/stairwell-aware light culling on movement, yaw change, or new chunk
	var cam_fwd := _get_camera_forward_xz()
	var moved_far := _player.global_position.distance_squared_to(_last_light_cull_pos) > 0.36
	var turned := cam_fwd.dot(_last_light_cull_fwd) < 0.9945
	var zoomed := _camera != null and absf(_camera.fov - _last_light_cull_fov) > 3.0
	if _lights_dirty or chunk_changed or moved_far or turned or zoomed:
		_lights_dirty = false
		_update_all_chunk_lights(cur_chunk)

	# Restrained out-of-sight far-distance Peripheral Shift
	if peripheral_shift_enabled:
		_shift_timer += delta
		if _shift_timer >= 3.8:
			_shift_timer = 0.0
			_try_peripheral_shift(cur_chunk)


func _get_camera_forward_xz() -> Vector2:
	var fwd := Vector3.FORWARD
	if _camera != null:
		fwd = -_camera.global_transform.basis.z
		if _camera.projection == Camera3D.PROJECTION_FRUSTUM:
			var offset := _camera.frustum_offset
			fwd = _camera.global_basis * Vector3(offset.x, offset.y, -_camera.near).normalized()
		var f2 := Vector2(fwd.x, fwd.z)
		if f2.length_squared() > 0.01:
			return f2.normalized()
		# Fallback if looking nearly straight up/down
		var alt := _camera.global_transform.basis.y if fwd.y < 0.0 else -_camera.global_transform.basis.y
		var a2 := Vector2(alt.x, alt.z)
		if a2.length_squared() > 0.01:
			return a2.normalized()
	if _player != null:
		fwd = -_player.global_transform.basis.z
		var p2 := Vector2(fwd.x, fwd.z)
		if p2.length_squared() > 0.01:
			return p2.normalized()
	return Vector2(0.0, -1.0)


func _get_player_chunk() -> Vector3i:
	if _player == null:
		return Vector3i.ZERO
	var p := _player.global_position
	var cx := int(floor(p.x / CHUNK_SIZE))
	var cz := int(floor(p.z / CHUNK_SIZE))
	# Switch floor index smoothly halfway up the stairwell (~1.80m mid-landing)
	var fy := int(floor((p.y + 0.90) / FLOOR_H))
	return Vector3i(cx, fy, cz)


func _is_chunk_in_window(cc: Vector3i, center: Vector3i) -> bool:
	var dy: int = absi(cc.y - center.y)
	if dy > 1:
		return false
	var r := ACTIVE_RADIUS_SAME_FLOOR if dy == 0 else ACTIVE_RADIUS_ADJ_FLOOR
	return absi(cc.x - center.x) <= r and absi(cc.z - center.z) <= r


func _queue_streaming_updates(center: Vector3i) -> void:
	# Unload chunks outside the active 3D window
	var to_remove: Array[Vector3i] = []
	for key in _loaded_chunks.keys():
		var cc: Vector3i = key
		if not _is_chunk_in_window(cc, center):
			to_remove.append(cc)
	for cc in to_remove:
		_unload_chunk(cc)

	# Queue missing chunks inside window sorted nearest-first
	var candidates: Array[Vector3i] = []
	for dy in range(-1, 2):
		var r := ACTIVE_RADIUS_SAME_FLOOR if dy == 0 else ACTIVE_RADIUS_ADJ_FLOOR
		for dx in range(-r, r + 1):
			for dz in range(-r, r + 1):
				var cc := Vector3i(center.x + dx, center.y + dy, center.z + dz)
				if not _loaded_chunks.has(cc) and not _pending_set.has(cc):
					candidates.append(cc)

	candidates.sort_custom(func(a: Vector3i, b: Vector3i) -> bool:
		var da := Vector3(a - center).length_squared()
		var db := Vector3(b - center).length_squared()
		return da < db
	)
	for cc in candidates:
		_pending_build.append(cc)
		_pending_set[cc] = true


func _sync_player_atmosphere(center: Vector3i, immediate: bool) -> void:
	if _probe:
		var target := Vector3(
			(float(center.x) + 0.5) * CHUNK_SIZE,
			float(center.y) * FLOOR_H + 1.42,
			(float(center.z) + 0.5) * CHUNK_SIZE
		)
		if immediate or _probe.global_position.distance_to(target) > 16.0:
			_probe.global_position = target
			_probe.update_mode = ReflectionProbe.UPDATE_ONCE


func _unload_chunk(cc: Vector3i) -> void:
	if not _loaded_chunks.has(cc):
		return
	var node: Node3D = _loaded_chunks[cc]
	_loaded_chunks.erase(cc)
	_chunk_lights.erase(cc)
	_chunk_troffers.erase(cc)
	_chunk_wall_blocks.erase(cc)
	# Prune any registered flicker fixtures belonging to this chunk
	for i in range(_flicker_entries.size() - 1, -1, -1):
		if _flicker_entries[i]["chunk"] == cc:
			_flicker_entries.remove_at(i)
	if is_instance_valid(node):
		node.queue_free()


# ==============================================================================
# 2D GRID-VISIBILITY (DDA + OPEN-EDGE BFS) & FLOOR/STAIRWELL LIGHT CULLING
# ==============================================================================
# Only activates lights that can physically illuminate cells within (or adjacent
# across open doorways to) the camera's unobstructed 2D sightlines, plus a 360-deg
# immediate neighborhood bubble and stairwell shafts. Keeps active shadow casters
# far below the 88-slot (8x2048) atlas limit while eliminating ~80% of occluded-room GPU cost!

func _is_edge_blocked(gx: int, gz: int, fy: int, is_north: bool) -> bool:
	var cx: int = floori(float(gx) / float(CHUNK_CELLS))
	var cz: int = floori(float(gz) / float(CHUNK_CELLS))
	var cc := Vector3i(cx, fy, cz)
	if not _chunk_wall_blocks.has(cc):
		return false
	var blocks: Dictionary = _chunk_wall_blocks[cc]
	var lx: int = posmod(gx, CHUNK_CELLS)
	var lz: int = posmod(gz, CHUNK_CELLS)
	var arr: PackedByteArray = blocks["h"] if is_north else blocks["v"]
	return arr[lx + lz * CHUNK_CELLS] != 0


func _can_step_grid(gx: int, gz: int, fy: int, dx: int, dz: int) -> bool:
	if dz == -1:
		return not _is_edge_blocked(gx, gz, fy, true)
	elif dz == 1:
		return not _is_edge_blocked(gx, gz + 1, fy, true)
	elif dx == -1:
		return not _is_edge_blocked(gx, gz, fy, false)
	else:
		return not _is_edge_blocked(gx + 1, gz, fy, false)


func _compute_light_reach_map(player_pos: Vector3, player_fy: int, cam_fwd_xz: Vector2) -> Dictionary:
	var vis_cells: Dictionary = {} # Vector2i -> bool
	var pgx := floori(player_pos.x / CELL)
	var pgz := floori(player_pos.z / CELL)
	var start_cell := Vector2i(pgx, pgz)
	vis_cells[start_cell] = true

	# 1. Immediate 360-deg open-edge safety bubble (2 cells ~5m) for reflections & fast 180 turns
	var near_q: Array[Vector2i] = [start_cell]
	var near_dist: Dictionary = {start_cell: 0}
	var nh := 0
	while nh < near_q.size():
		var c: Vector2i = near_q[nh]
		nh += 1
		var cd: int = int(near_dist[c])
		if cd >= 2:
			continue
		for step_dir in [Vector2i(0, -1), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(1, 0)]:
			if _can_step_grid(c.x, c.y, player_fy, step_dir.x, step_dir.y):
				var nb: Vector2i = c + step_dir
				if not near_dist.has(nb):
					near_dist[nb] = cd + 1
					vis_cells[nb] = true
					near_q.append(nb)

	# 2. 2D DDA grid ray fan dynamically matched to camera horizontal FOV (+24 deg turn headroom)
	var base_angle := atan2(cam_fwd_xz.y, cam_fwd_xz.x)
	var half_deg := 72.0
	if _camera != null:
		var vp_rect := get_viewport().get_visible_rect().size
		var aspect := maxf(vp_rect.x / maxf(vp_rect.y, 1.0), 1.0)
		var half_h_deg := rad_to_deg(atan(tan(deg_to_rad(_camera.fov * 0.5)) * aspect))
		half_deg = clampf(half_h_deg + 24.0, 48.0, 82.0)
	var half_rad := deg_to_rad(half_deg)
	var ox := player_pos.x / CELL
	var oz := player_pos.z / CELL
	var max_cells_f := LIGHT_RAY_MAX_DIST / CELL

	for ri in range(LIGHT_RAY_COUNT):
		var frac := (float(ri) / float(LIGHT_RAY_COUNT - 1)) * 2.0 - 1.0
		var ang := base_angle + frac * half_rad
		var rdx := cos(ang)
		var rdz := sin(ang)
		var step_x := 1 if rdx >= 0.0 else -1
		var step_z := 1 if rdz >= 0.0 else -1
		var inv_x := absf(1.0 / rdx) if absf(rdx) > 1e-6 else 1e9
		var inv_z := absf(1.0 / rdz) if absf(rdz) > 1e-6 else 1e9

		var gx := pgx
		var gz := pgz
		var t_max_x := ((float(gx + 1) - ox) if step_x > 0 else (ox - float(gx))) * inv_x
		var t_max_z := ((float(gz + 1) - oz) if step_z > 0 else (oz - float(gz))) * inv_z
		var dist_cells := 0.0

		while dist_cells <= max_cells_f:
			if t_max_x < t_max_z:
				if not _can_step_grid(gx, gz, player_fy, step_x, 0):
					break
				dist_cells = t_max_x
				t_max_x += inv_x
				gx += step_x
			else:
				if not _can_step_grid(gx, gz, player_fy, 0, step_z):
					break
				dist_cells = t_max_z
				t_max_z += inv_z
				gz += step_z
			vis_cells[Vector2i(gx, gz)] = true

	# 3. Multi-source open-edge BFS outward from visible cells up to LIGHT_AREA_REACH_CELLS (4 cells ~10m)
	var reach_dist: Dictionary = {} # Vector2i -> int (0 = directly visible, 1..4 = hops through doorways)
	var bfs_q: Array[Vector2i] = []
	for cell_key in vis_cells.keys():
		var c: Vector2i = cell_key
		reach_dist[c] = 0
		bfs_q.append(c)

	var head := 0
	while head < bfs_q.size():
		var c: Vector2i = bfs_q[head]
		head += 1
		var cd: int = int(reach_dist[c])
		if cd >= LIGHT_AREA_REACH_CELLS:
			continue
		var nd := cd + 1
		for step_dir in [Vector2i(0, -1), Vector2i(0, 1), Vector2i(-1, 0), Vector2i(1, 0)]:
			if _can_step_grid(c.x, c.y, player_fy, step_dir.x, step_dir.y):
				var nb: Vector2i = c + step_dir
				if not reach_dist.has(nb):
					reach_dist[nb] = nd
					bfs_q.append(nb)

	return reach_dist


func _has_nearby_stairwell_on_floor(cx: int, fy: int, cz: int, check_below: bool) -> bool:
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			if check_below:
				if _has_stair_from_below(cx + dx, fy, cz + dz):
					return true
			else:
				if _has_stair_up(cx + dx, fy, cz + dz):
					return true
	return false


func _sphere_near_frustum(planes: Array[Plane], center: Vector3, radius: float) -> bool:
	for pl in planes:
		if pl.distance_to(center) > radius:
			return false
	return true


func _update_all_chunk_lights(player_chunk: Vector3i) -> void:
	var p_pos := _player.global_position if _player != null else OG_START
	var cam_fwd := _get_camera_forward_xz()
	_last_light_cull_pos = p_pos
	_last_light_cull_fwd = cam_fwd
	_last_light_cull_fov = _camera.fov if _camera else 0.0
	var pfy := player_chunk.y
	var p_xz := Vector2(p_pos.x, p_pos.z)

	var reach_map := _compute_light_reach_map(p_pos, pfy, cam_fwd)
	var frustum_planes: Array[Plane] = _camera.get_frustum() if _camera != null else ([] as Array[Plane])
	var use_frustum := (frustum_planes.size() == 6)

	# 1. Hide adjacent floors (fy +/- 1) completely unless near a connecting stairwell (physics stays active!)
	for key in _loaded_chunks.keys():
		var cc: Vector3i = key
		var node: Node3D = _loaded_chunks[cc]
		if not is_instance_valid(node):
			continue
		var want_vis := true
		if cc.y != pfy:
			var c_xz := Vector2((float(cc.x) + 0.5) * CHUNK_SIZE, (float(cc.z) + 0.5) * CHUNK_SIZE)
			var dist_xz := c_xz.distance_to(p_xz)
			if cc.y == pfy + 1:
				want_vis = (dist_xz <= 26.0 and _has_nearby_stairwell_on_floor(cc.x, cc.y, cc.z, true))
			elif cc.y == pfy - 1:
				want_vis = (dist_xz <= 26.0 and _has_nearby_stairwell_on_floor(cc.x, cc.y, cc.z, false))
			else:
				want_vis = false
		if node.visible != want_vis:
			node.visible = want_vis

	# 2. Per-troffer & stairwell light culling
	for key in _chunk_lights.keys():
		var cc: Vector3i = key
		var entry: Dictionary = _chunk_lights[cc]
		var c_xz := Vector2((float(cc.x) + 0.5) * CHUNK_SIZE, (float(cc.z) + 0.5) * CHUNK_SIZE)
		var dist_chunk_xz := c_xz.distance_to(p_xz)

		if cc.y == pfy:
			var troffers: Array = _chunk_troffers.get(cc, [])
			var chunk_in_range := (dist_chunk_xz <= 44.0)
			for t_raw in troffers:
				var tr: Dictionary = t_raw
				var main_lt: Light3D = tr["main"]
				var bounce_lt: OmniLight3D = tr["bounce"]
				var main_on := false
				var bounce_on := false
				if chunk_in_range:
					var cell_key := Vector2i(int(tr["gx"]), int(tr["gz"]))
					if reach_map.has(cell_key):
						var hop: int = int(reach_map[cell_key])
						var lpos: Vector3 = tr["pos"]
						var d_xz := Vector2(lpos.x, lpos.z).distance_to(p_xz)
						if hop <= LIGHT_AREA_REACH_CELLS and d_xz <= LIGHT_AREA_MAX_DIST:
							var in_f_main := (not use_frustum) or d_xz <= 7.5 or _sphere_near_frustum(frustum_planes, lpos, 9.2 + LIGHT_FRUSTUM_MARGIN)
							main_on = in_f_main
						if hop <= LIGHT_BOUNCE_REACH_CELLS and d_xz <= LIGHT_BOUNCE_MAX_DIST:
							var in_f_bounce := (not use_frustum) or d_xz <= 6.0 or _sphere_near_frustum(frustum_planes, lpos, 6.4 + LIGHT_FRUSTUM_MARGIN)
							bounce_on = in_f_bounce
				if is_instance_valid(main_lt) and main_lt.visible != main_on:
					main_lt.visible = main_on
				if is_instance_valid(bounce_lt) and bounce_lt.visible != bounce_on:
					bounce_lt.visible = bounce_on
		else:
			var adj_on := false
			if cc.y == pfy + 1:
				adj_on = (_has_stair_from_below(cc.x, cc.y, cc.z) and dist_chunk_xz <= 16.0)
			elif cc.y == pfy - 1:
				adj_on = (_has_stair_up(cc.x, cc.y, cc.z) and dist_chunk_xz <= 16.0)
			var fl_arr: Array = entry["floor"]
			for l in fl_arr:
				var lt := l as Light3D
				if is_instance_valid(lt) and lt.visible != adj_on:
					lt.visible = adj_on

		# Stairwell shaft lights (owned by lower floor chunk cc.y, spanning cc.y -> cc.y + 1)
		var st_arr: Array = entry["stair"]
		if not st_arr.is_empty():
			var stair_on := ((cc.y == pfy or cc.y == pfy - 1) and dist_chunk_xz <= 24.0)
			for l in st_arr:
				var lt := l as Light3D
				if is_instance_valid(lt) and lt.visible != stair_on:
					lt.visible = stair_on


# ==============================================================================
# RESTRAINED OUT-OF-SIGHT FAR-DISTANCE PERIPHERAL SHIFT
# ==============================================================================

func _try_peripheral_shift(player_chunk: Vector3i) -> void:
	if _camera == null:
		return
	var cam_pos := _camera.global_position
	var cam_fwd := -_camera.global_transform.basis.z
	cam_fwd.y = 0.0
	if cam_fwd.length_squared() < 0.001:
		return
	cam_fwd = cam_fwd.normalized()

	var eligible: Array[Vector3i] = []
	for key in _visited_chunks.keys():
		var cc: Vector3i = key
		if not _loaded_chunks.has(cc):
			continue
		if cc.y != player_chunk.y:
			continue
		# Keep both halves of the photographed room intact on return visits.
		if cc == Vector3i.ZERO or cc == OG_BACK_BAY:
			continue
		# Never shift current chunk or immediate 8 neighbors (minimum >= 2 chunks away)
		var cheb := maxi(absi(cc.x - player_chunk.x), absi(cc.z - player_chunk.z))
		if cheb < 2:
			continue
		# Never shift stairwell chunks so vertical shaft continuity stays intact
		if _has_stair_up(cc.x, cc.y, cc.z) or _has_stair_from_below(cc.x, cc.y, cc.z):
			continue
		# Per-chunk cooldown (45s) so shifting feels uncanny and rare
		var last_t: float = _chunk_last_shift.get(cc, -999.0)
		if _elapsed - last_t < 45.0:
			continue
		# Strictly behind the player's viewing direction (zero chance of visible popping!)
		var c_world := Vector3((float(cc.x) + 0.5) * CHUNK_SIZE, cam_pos.y, (float(cc.z) + 0.5) * CHUNK_SIZE)
		var dir := (c_world - cam_pos)
		dir.y = 0.0
		if dir.length() < 20.0:
			continue
		if cam_fwd.dot(dir.normalized()) > -0.20:
			continue
		eligible.append(cc)

	if eligible.is_empty():
		return

	# Low restrained probability (~18% per check) on at most 1 out-of-sight visited chunk
	var roll := _hash_f(world_seed, int(_elapsed * 10.0), player_chunk.x, player_chunk.z, 777)
	if roll > 0.18:
		return

	var pick_idx := int(_hash_int(world_seed, eligible.size(), int(_elapsed * 10.0), 991, 13) % eligible.size())
	var target_cc: Vector3i = eligible[pick_idx]
	_chunk_epochs[target_cc] = int(_chunk_epochs.get(target_cc, 0)) + 1
	_chunk_last_shift[target_cc] = _elapsed

	# Silently replace interior chunk geometry (shared border portals guarantee seamless stitching!)
	_unload_chunk(target_cc)
	if not _pending_set.has(target_cc):
		_pending_build.append(target_cc)
		_pending_set[target_cc] = true


# ==============================================================================
# DETERMINISTIC HASHING, ZONE HOOK, STAIRWELL PARITY & SHARED BORDER PORTALS
# ==============================================================================

func _hash_int(s: int, a: int, b: int, c: int, d: int = 0) -> int:
	var h: int = (s * 6364136223846793005 + 1442695040888963407)
	h = (h ^ (a * 2246822519)) * 2654435761
	h = (h ^ (b * 3266489917)) * 2246822519
	h = (h ^ (c * 668265263)) * 3266489917
	h = (h ^ (d * 374761393))
	h = h ^ (h >> 16)
	h = h * 2246822519
	h = h ^ (h >> 13)
	return h & 0x7FFFFFFF


func _hash_f(s: int, a: int, b: int, c: int, d: int = 0) -> float:
	return float(_hash_int(s, a, b, c, d) % 100000) / 100000.0


## Extensibility hook for future Level 0 Structural Variations (Arches/Pillars/Holes/Blackout/Red Rooms)
func _get_chunk_zone(_cx: int, _fy: int, _cz: int) -> int:
	return ZoneType.NORMAL_BASE


func _has_stair_up(cx: int, fy: int, cz: int) -> bool:
	# Protect OG spawn chunk (0, 0, 0) and directly beneath it (0, -1, 0)
	if cx == 0 and cz == 0 and (fy == 0 or fy == -1):
		return false
	# Checkerboard + floor-parity rule guarantees O(1) zero horizontal & vertical stairwell collisions!
	if posmod(cx, 2) != 0 or posmod(cz, 2) != 0:
		return false
	var target_parity := 0 if posmod(fy, 2) == 0 else 2
	if posmod(cx + cz, 4) != target_parity:
		return false
	return _hash_f(world_seed, cx, fy, cz, 5051) < 0.42


func _has_stair_from_below(cx: int, fy: int, cz: int) -> bool:
	return _has_stair_up(cx, fy - 1, cz)


## Shared North border openings of chunk (cx, fy, cz) — also South border of (cx, fy, cz - 1).
func _get_border_h_solid(cx: int, fy: int, cz: int) -> Array[bool]:
	if fy == 0 and cx == 0 and cz == 0:
		return [false, true, true, false, true, true]

	var solid: Array[bool] = [true, true, true, true, true, true]
	if posmod(cz, 2) == 0:
		solid[0] = false
		solid[3] = false
		if _hash_f(world_seed, cx, fy, cz, 103) < 0.42:
			solid[1] = false
	else:
		solid[2] = false
		solid[5] = false
		if _hash_f(world_seed, cx, fy, cz, 103) < 0.42:
			solid[4] = false
	return solid


## Shared West border openings of chunk (cx, fy, cz) — also East border of (cx - 1, fy, cz).
func _get_border_v_solid(cx: int, fy: int, cz: int) -> Array[bool]:
	var solid: Array[bool] = [true, true, true, true, true, true]
	if posmod(cx, 2) == 0:
		solid[0] = false
		solid[3] = false
		if _hash_f(world_seed, cx, fy, cz, 203) < 0.42:
			solid[1] = false
	else:
		solid[2] = false
		solid[5] = false
		if _hash_f(world_seed, cx, fy, cz, 203) < 0.42:
			solid[4] = false
	return solid


# ==============================================================================
# THREAD-SAFE WORKER CHUNK RECIPE & BATCHED GEOMETRY BUILDER
# ==============================================================================

func _worker_build_chunk(job: Dictionary) -> void:
	var cc: Vector3i = job["cc"]
	var epoch: int = int(job["epoch"])
	var recipe := _prepare_chunk_recipe(cc, epoch)
	var geom := _batcher.build_chunk_geometry_data(recipe["mesh_ops"] as Array, recipe["occ_quads"] as Array)
	job["recipe"] = recipe
	job["geom"] = geom


func _make_edge_grid(w: int, h: int, fill_val: int) -> Array:
	var grid: Array = []
	for _x in range(w):
		var col: Array[int] = []
		col.resize(h)
		col.fill(fill_val)
		grid.append(col)
	return grid


func _get_wallpaper_mat(pat: int, has_baseboard: bool) -> Material:
	if pat == WallPattern.FLICKER:
		return _mat_flicker
	var idx := clampi(pat, 0, 3)
	return _wp_mats_base[idx] if has_baseboard else _wp_mats_direct[idx]


func _prepare_chunk_recipe(cc: Vector3i, epoch: int) -> Dictionary:
	var mesh_ops: Array = []
	var occ_quads: Array = []
	var colliders: Array = []    # [center: Vector3, size: Vector3, rot_idx: int]
	var troffers: Array = []     # [pos: Vector3, rot_idx: int, mode: String, lx: int, lz: int, allow_flicker: bool, is_stair: bool]
	var is_og_hero := (cc == Vector3i.ZERO or cc == OG_BACK_BAY)

	var h_style := _make_edge_grid(CHUNK_CELLS, CHUNK_CELLS + 1, WallStyle.NONE)
	var h_pat := _make_edge_grid(CHUNK_CELLS, CHUNK_CELLS + 1, WallPattern.PLAIN)
	var h_out := _make_edge_grid(CHUNK_CELLS, CHUNK_CELLS + 1, 0)
	var v_style := _make_edge_grid(CHUNK_CELLS + 1, CHUNK_CELLS, WallStyle.NONE)
	var v_pat := _make_edge_grid(CHUNK_CELLS + 1, CHUNK_CELLS, WallPattern.PLAIN)
	var v_out := _make_edge_grid(CHUNK_CELLS + 1, CHUNK_CELLS, 0)

	var skip_cells: Dictionary = {}
	var ceil_modes: Dictionary = {}
	var ceil_rots: Dictionary = {}
	var fitted_keys: Dictionary = {}
	var stair_up := false
	var stair_below := false
	var wp_primary: int = WallPattern.PLAIN
	var allow_flicker_roll := false

	if is_og_hero:
		# Align drop-ceiling bays with the 90-deg transverse OG troffer row so
		# T-bar grid seams stay continuous across bay boundaries.
		for lx in range(CHUNK_CELLS):
			for lz in range(CHUNK_CELLS):
				ceil_rots[Vector2i(lx, lz)] = 90.0

		var north := _get_border_h_solid(cc.x, cc.y, cc.z)
		var west := _get_border_v_solid(cc.x, cc.y, cc.z)
		for i in range(CHUNK_CELLS):
			if north[i]:
				h_style[i][0] = WallStyle.CORRIDOR
			if west[i]:
				v_style[0][i] = WallStyle.CORRIDOR

		if cc == Vector3i.ZERO:
			h_style[1][0] = WallStyle.NONE
			h_style[2][0] = WallStyle.NONE
			for z in [1, 2]:
				v_style[5][z] = WallStyle.BUMPER
				v_pat[5][z] = WallPattern.ARROW
			for fk in [Vector2i(2, 2), Vector2i(2, 1), Vector2i(2, 0), Vector2i(4, 0),
					Vector2i(2, 5), Vector2i(4, 5), Vector2i(4, 3)]:
				fitted_keys[fk] = true
			ceil_modes[Vector2i(3, 2)] = "vent"
			ceil_rots[Vector2i(3, 2)] = 270.0
			ceil_modes[Vector2i(0, 3)] = "aged"
			# Conservative occluder quads inside OG spawn full-height foreground & return walls
			_add_line_occluder(occ_quads, OG_LEFT_START, OG_LEFT_JAMB, H)
			_add_line_occluder(occ_quads, OG_RIGHT_JAMB, Vector2(12.58, OG_RIGHT_JAMB.y), H)
			_add_line_occluder(occ_quads, Vector2(2.24, OG_JOINT.y), OG_JOINT, H)
			_add_line_occluder(occ_quads, OG_RETURN_FOOT, OG_RETURN, H)
		else:
			for x in range(1, 5):
				h_style[x][3] = WallStyle.CORRIDOR
			v_style[2][1] = WallStyle.BUMPER
			v_pat[2][1] = WallPattern.DOTS
			for fk in [Vector2i(2, 4), Vector2i(2, 3), Vector2i(4, 4)]:
				fitted_keys[fk] = true
			ceil_modes[Vector2i(1, 1)] = "lit"
			ceil_modes[Vector2i(4, 1)] = "aged"
			ceil_modes[Vector2i(0, 4)] = "lit"
			ceil_modes[Vector2i(5, 4)] = "lit"
	else:
		allow_flicker_roll = true
		var s := _hash_int(world_seed, cc.x, cc.y, cc.z, epoch * 31 + 17)
		var _zone := _get_chunk_zone(cc.x, cc.y, cc.z)

		stair_up = _has_stair_up(cc.x, cc.y, cc.z)
		stair_below = _has_stair_from_below(cc.x, cc.y, cc.z)
		var has_stair := stair_up or stair_below

		for lx in range(CHUNK_CELLS):
			for lz in range(CHUNK_CELLS + 1):
				h_pat[lx][lz] = WallPattern.ARROW
		for lx in range(CHUNK_CELLS + 1):
			for lz in range(CHUNK_CELLS):
				v_pat[lx][lz] = WallPattern.ARROW

		var arch_roll := _hash_f(s, 1, 2, 3)
		var arch := Archetype.BAY
		if has_stair:
			arch = Archetype.BAY
		elif arch_roll >= 0.85:
			arch = Archetype.CHAMBER
		elif arch_roll >= 0.55:
			arch = Archetype.CORRIDOR

		wp_primary = _pick_og_wallpaper(_hash_f(s, 10, 11, 12))
		var wp_secondary := _pick_og_wallpaper(_hash_f(s, 13, 14, 15))
		var wp_divider := _pick_og_wallpaper(_hash_f(s, 16, 17, 18))

		var north_s := _get_border_h_solid(cc.x, cc.y, cc.z)
		var south_s := _get_border_h_solid(cc.x, cc.y, cc.z + 1)
		var west_s := _get_border_v_solid(cc.x, cc.y, cc.z)
		var east_s := _get_border_v_solid(cc.x + 1, cc.y, cc.z)

		var border_style := WallStyle.CORRIDOR if (arch == Archetype.CORRIDOR or _hash_f(s, 20, 21, 22) < 0.55) else WallStyle.BUMPER
		for i in range(CHUNK_CELLS):
			if north_s[i]:
				h_style[i][0] = border_style
				h_pat[i][0] = wp_primary
				if _hash_f(s, i, 0, 301) < 0.08:
					h_out[i][0] = 1
			if south_s[i]:
				h_style[i][CHUNK_CELLS] = border_style
				h_pat[i][CHUNK_CELLS] = wp_primary
			if west_s[i]:
				v_style[0][i] = border_style
				v_pat[0][i] = wp_primary
				if _hash_f(s, 0, i, 302) < 0.08:
					v_out[0][i] = 1
			if east_s[i]:
				v_style[CHUNK_CELLS][i] = border_style
				v_pat[CHUNK_CELLS][i] = wp_primary

		var anchors: Array[Vector2i] = []
		for i in range(CHUNK_CELLS):
			if not north_s[i]:
				anchors.append(Vector2i(i, 0))
			if not south_s[i]:
				anchors.append(Vector2i(i, CHUNK_CELLS - 1))
			if not west_s[i]:
				anchors.append(Vector2i(0, i))
			if not east_s[i]:
				anchors.append(Vector2i(CHUNK_CELLS - 1, i))

		if has_stair:
			for sx in range(2, 4):
				for sz in range(2, 4):
					skip_cells[Vector2i(sx, sz)] = true
			if stair_up:
				anchors.append(Vector2i(2, 4))
				_emit_stairwell_ops(mesh_ops, occ_quads, colliders, troffers, wp_primary)
			if stair_below:
				anchors.append(Vector2i(3, 4))

		if has_stair:
			_try_place_wall_run(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, true, 0, 2, 2, WallStyle.BUMPER, wp_divider, s + 41)
			_try_place_wall_run(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, true, 4, 2, 2, WallStyle.DROPPED, wp_secondary, s + 42)
		elif arch == Archetype.BAY:
			var b_count := 2 + (_hash_int(s, 50, 51, 52) % 3)
			for bi in range(b_count):
				var horiz := ((bi + (_hash_int(s, bi, 53, 54) % 2)) % 2 == 0)
				var use_dropped := (_hash_f(s, bi, 55, 56) < 0.38)
				var st := WallStyle.DROPPED if use_dropped else WallStyle.BUMPER
				var pat := wp_divider if (bi % 2 == 0) else wp_secondary
				if horiz:
					var lz := 1 + (_hash_int(s, bi, 57, 58) % 4)
					var lx := 1 + (_hash_int(s, bi, 59, 60) % 3)
					var ln := 2 + (_hash_int(s, bi, 61, 62) % 2)
					_try_place_wall_run(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, true, lx, lz, mini(ln, CHUNK_CELLS - 1 - lx), st, pat, s + bi * 19)
				else:
					var lx := 1 + (_hash_int(s, bi, 63, 64) % 4)
					var lz := 1 + (_hash_int(s, bi, 65, 66) % 3)
					var ln := 2 + (_hash_int(s, bi, 67, 68) % 2)
					_try_place_wall_run(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, false, lx, lz, mini(ln, CHUNK_CELLS - 1 - lz), st, pat, s + bi * 23)
			var mid_horiz := (_hash_int(s, 70, 71, 72) % 2 == 0)
			var mid_st := WallStyle.DROPPED if _hash_f(s, 73, 74, 75) < 0.45 else WallStyle.BUMPER
			if mid_horiz:
				_try_place_wall_run(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, true, 2, 3, 2, mid_st, wp_divider, s + 91)
			else:
				_try_place_wall_run(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, false, 3, 2, 2, mid_st, wp_divider, s + 92)
		elif arch == Archetype.CORRIDOR:
			var major_h := (_hash_int(s, 80, 81, 82) % 2 == 0)
			for k in range(2):
				var pos := 2 if k == 0 else 4
				var gap := 1 + (_hash_int(s, k, 83, 84) % 4)
				for seg in range(CHUNK_CELLS):
					if seg == gap or seg == gap - 1:
						continue
					if major_h:
						_try_place_single_wall(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, true, seg, pos, WallStyle.CORRIDOR, wp_primary if k == 0 else wp_secondary, s + seg * 7 + k * 31)
					else:
						_try_place_single_wall(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, false, pos, seg, WallStyle.CORRIDOR, wp_primary if k == 0 else wp_secondary, s + seg * 7 + k * 31)
			for j in range(2):
				var jx := 1 + (_hash_int(s, j, 86, 87) % 4)
				var jz := 1 + (_hash_int(s, j, 88, 89) % 4)
				_try_place_single_wall(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, not major_h, jx, jz, WallStyle.BUMPER, wp_divider, s + 140 + j)
		else:
			for gx in [2, 4]:
				for lz in range(CHUNK_CELLS):
					if _hash_f(s, gx, lz, 95) < 0.72:
						_try_place_single_wall(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, false, gx, lz, WallStyle.CORRIDOR if _hash_f(s, gx, lz, 96) < 0.5 else WallStyle.BUMPER, wp_primary if gx == 2 else wp_secondary, s + gx * 13 + lz)
			for gz in [2, 4]:
				for lx in range(CHUNK_CELLS):
					if _hash_f(s, lx, gz, 97) < 0.72:
						_try_place_single_wall(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, true, lx, gz, WallStyle.BUMPER, wp_divider if gz == 2 else wp_secondary, s + lx * 17 + gz)

		if _hash_f(s, 901, 902, 903) < 0.018:
			_mark_one_flickering_wall(h_style, h_pat, v_style, v_pat, s)

		# Sparse isolated OG structural columns
		if arch == Archetype.BAY and not has_stair and _hash_f(s, 110, 111, 112) < 0.52:
			var p_cnt := 1 + (_hash_int(s, 113, 114, 115) % 2)
			for pi in range(p_cnt):
				var px := 1 + (_hash_int(s, pi, 116, 117) % 4)
				var pz := 1 + (_hash_int(s, pi, 118, 119) % 4)
				if h_style[px][pz] == WallStyle.NONE and h_style[px][pz + 1] == WallStyle.NONE and v_style[px][pz] == WallStyle.NONE and v_style[px + 1][pz] == WallStyle.NONE:
					var pil_pos := Vector3((float(px) + 0.5) * CELL, 0.0, (float(pz) + 0.5) * CELL)
					var p_mat := _get_wallpaper_mat(wp_primary, false)
					mesh_ops.append(["pillar_og_48", Level0ChunkBatcher.BUCKET_SHADOW_ARCH, pil_pos, 0, Vector3.ONE, Transform3D.IDENTITY, p_mat])
					mesh_ops.append(["floor_ao_pillar_48", Level0ChunkBatcher.BUCKET_FLOOR_AO, pil_pos, 0, Vector3.ONE, Transform3D.IDENTITY, null])
					colliders.append([Vector3(pil_pos.x, H * 0.5, pil_pos.z), Vector3(PILLAR_W, H, PILLAR_W), 0])

		# Whole-floor seamless 60x120 T-bar grid aligned with the OG hero room (90/270 deg only)
		var light_axis_x := (_hash_int(s, 210, 211, 212) % 2 == 0)
		var row_offset := _hash_int(s, 213, 214, 215) % 2
		const GRID_ROT_A := 90.0
		const GRID_ROT_B := 270.0

		for lx in range(CHUNK_CELLS):
			for lz in range(CHUNK_CELLS):
				var cell_key := Vector2i(lx, lz)
				if skip_cells.has(cell_key):
					continue
				ceil_rots[cell_key] = GRID_ROT_A
				var is_light_slot := false
				if light_axis_x:
					is_light_slot = ((lz == 1 + row_offset * 3) and (lx % 2 == 1)) or ((lz == 4 - row_offset * 3) and (lx == 0 or lx == 3))
				else:
					is_light_slot = ((lx == 1 + row_offset * 3) and (lz % 2 == 1)) or ((lx == 4 - row_offset * 3) and (lz == 0 or lz == 3))

				if is_light_slot:
					var lr := _hash_f(s, lx, lz, 401)
					if lr < 0.12:
						ceil_modes[cell_key] = "unlit"
					elif lr < 0.24:
						ceil_modes[cell_key] = "aged"
					else:
						ceil_modes[cell_key] = "lit"
					ceil_rots[cell_key] = GRID_ROT_A
				else:
					var dr := _hash_f(s, lx, lz, 402)
					if dr < 0.045:
						ceil_modes[cell_key] = "vent"
						ceil_rots[cell_key] = GRID_ROT_A if (_hash_int(s, lx, lz, 403) % 2 == 0) else GRID_ROT_B
					elif dr < 0.070:
						ceil_modes[cell_key] = "sag"
						ceil_rots[cell_key] = GRID_ROT_A if (_hash_int(s, lx, lz, 404) % 2 == 0) else GRID_ROT_B

		if stair_up:
			ceil_modes[Vector2i(2, 4)] = "lit"
			ceil_rots[Vector2i(2, 4)] = GRID_ROT_A
		if stair_below:
			ceil_modes[Vector2i(3, 4)] = "lit"
			ceil_rots[Vector2i(3, 4)] = GRID_ROT_A

	# Emit batched floors, ceilings, merged floor/ceiling colliders & slab occluders
	_emit_chunk_floors_and_ceilings(
		mesh_ops, occ_quads, colliders, troffers,
		skip_cells, ceil_modes, ceil_rots, fitted_keys, allow_flicker_roll
	)

	# Emit batched walls, endcaps, 16cm L-corners, wall colliders & wall occluders
	_emit_chunk_walls_and_vertices(
		cc, mesh_ops, occ_quads, colliders,
		h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells
	)

	# Build compact 6x6 full-height wall blocking mask for 2D visibility light culling
	var h_blk := PackedByteArray()
	h_blk.resize(CHUNK_CELLS * CHUNK_CELLS)
	var v_blk := PackedByteArray()
	v_blk.resize(CHUNK_CELLS * CHUNK_CELLS)
	for lx in range(CHUNK_CELLS):
		for lz in range(CHUNK_CELLS):
			var idx := lx + lz * CHUNK_CELLS
			var hs: int = h_style[lx][lz]
			var vs: int = v_style[lx][lz]
			# Only full-height walls block light; DROPPED (2.56m) allows light spillover over top!
			h_blk[idx] = 1 if (hs != WallStyle.NONE and hs != WallStyle.DROPPED) else 0
			v_blk[idx] = 1 if (vs != WallStyle.NONE and vs != WallStyle.DROPPED) else 0

	# Mark opaque outer stairwell shaft walls as light blockers (leaving doorway edge open!)
	if stair_up or stair_below:
		h_blk[2 + 2 * CHUNK_CELLS] = 1
		h_blk[3 + 2 * CHUNK_CELLS] = 1
		v_blk[2 + 2 * CHUNK_CELLS] = 1
		v_blk[2 + 3 * CHUNK_CELLS] = 1
		v_blk[4 + 2 * CHUNK_CELLS] = 1
		v_blk[4 + 3 * CHUNK_CELLS] = 1
		if stair_up:
			h_blk[3 + 4 * CHUNK_CELLS] = 1 # Lower south-east half is closed
		if stair_below:
			h_blk[2 + 4 * CHUNK_CELLS] = 1 # Upper south-west half is closed

	return {
		"mesh_ops": mesh_ops,
		"occ_quads": occ_quads,
		"colliders": colliders,
		"troffers": troffers,
		"stair_up": stair_up,
		"is_og_hero": is_og_hero,
		"wall_blocks": {"h": h_blk, "v": v_blk},
	}


func _add_line_occluder(occ_quads: Array, start: Vector2, finish: Vector2, height: float) -> void:
	var delta := finish - start
	var length := delta.length()
	if length <= 0.10:
		return
	var dir := delta / length
	var a := start + dir * 0.03
	var b := finish - dir * 0.03
	occ_quads.append([
		Vector3(a.x, 0.02, a.y),
		Vector3(b.x, 0.02, b.y),
		Vector3(b.x, height - 0.02, b.y),
		Vector3(a.x, height - 0.02, a.y),
		true,
	])


func _add_horiz_slab_occluder(occ_quads: Array, x0: float, z0: float, x1: float, z1: float, y: float) -> void:
	occ_quads.append([
		Vector3(x0, y, z0),
		Vector3(x1, y, z0),
		Vector3(x1, y, z1),
		Vector3(x0, y, z1),
		true,
	])


func _emit_chunk_floors_and_ceilings(
	mesh_ops: Array, occ_quads: Array, colliders: Array, troffers: Array,
	skip_cells: Dictionary, ceil_modes: Dictionary, ceil_rots: Dictionary,
	fitted_keys: Dictionary, allow_flicker_roll: bool
) -> void:
	# 1. Floor & ceiling meshes
	for lx in range(CHUNK_CELLS):
		for lz in range(CHUNK_CELLS):
			var key := Vector2i(lx, lz)
			if skip_cells.has(key):
				continue
			var cx_pos := (float(lx) + 0.5) * CELL
			var cz_pos := (float(lz) + 0.5) * CELL

			mesh_ops.append(["floor_240", Level0ChunkBatcher.BUCKET_SHADOW_ARCH, Vector3(cx_pos, 0.0, cz_pos), 0, Vector3.ONE, Transform3D.IDENTITY, null])

			if fitted_keys.has(key):
				continue

			var mode: String = ceil_modes.get(key, "plain")
			var rot_deg: float = float(ceil_rots.get(key, 0.0))
			var rot_idx := posmod(int(round(rot_deg / 90.0)), 4)
			_emit_ceiling_bay_ops(mesh_ops, troffers, Vector3(cx_pos, H, cz_pos), rot_idx, mode, lx, lz, allow_flicker_roll, false)

	# 2. Merged floor & ceiling colliders + horizontal inter-floor slab occluders
	if skip_cells.is_empty():
		var full := CHUNK_SIZE
		var half := full * 0.5
		colliders.append([Vector3(half, -0.16, half), Vector3(full, 0.32, full), 0])
		colliders.append([Vector3(half, H + 0.16, half), Vector3(full, 0.32, full), 0])
		_add_horiz_slab_occluder(occ_quads, 0.02, 0.02, full - 0.02, full - 0.02, -0.06)
		_add_horiz_slab_occluder(occ_quads, 0.02, 0.02, full - 0.02, full - 0.02, H + 0.28)
	else:
		# Exact 4-rect partition around 2x2 stairwell cutout (cells 2..3, 2..3)
		var rects := [
			[0.0, 0.0, 2.0 * CELL, CHUNK_SIZE],              # West strip
			[4.0 * CELL, 0.0, CHUNK_SIZE, CHUNK_SIZE],       # East strip
			[2.0 * CELL, 0.0, 4.0 * CELL, 2.0 * CELL],       # North center
			[2.0 * CELL, 4.0 * CELL, 4.0 * CELL, CHUNK_SIZE], # South center
		]
		for r in rects:
			var x0: float = r[0]
			var z0: float = r[1]
			var x1: float = r[2]
			var z1: float = r[3]
			var sx := x1 - x0
			var sz := z1 - z0
			var mx := (x0 + x1) * 0.5
			var mz := (z0 + z1) * 0.5
			colliders.append([Vector3(mx, -0.16, mz), Vector3(sx, 0.32, sz), 0])
			colliders.append([Vector3(mx, H + 0.16, mz), Vector3(sx, 0.32, sz), 0])
			_add_horiz_slab_occluder(occ_quads, x0 + 0.02, z0 + 0.02, x1 - 0.02, z1 - 0.02, -0.06)
			_add_horiz_slab_occluder(occ_quads, x0 + 0.02, z0 + 0.02, x1 - 0.02, z1 - 0.02, H + 0.28)


func _emit_ceiling_bay_ops(
	mesh_ops: Array, troffers: Array,
	bay_pos: Vector3, rot_idx: int, mode: String,
	lx: int, lz: int, allow_flicker_roll: bool, is_stair: bool
) -> void:
	var has_troffer := (mode == "lit" or mode == "aged" or mode == "unlit")
	var tbar_key := "ceiling_tbar_240"
	if has_troffer:
		tbar_key = "ceiling_tbar_centered_240"
	elif mode == "vent":
		tbar_key = "ceiling_tbar_vent_240"

	mesh_ops.append([tbar_key, Level0ChunkBatcher.BUCKET_NO_SHADOW, bay_pos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, null])
	mesh_ops.append(["ceiling_plenum_240", Level0ChunkBatcher.BUCKET_SHADOW_ARCH, bay_pos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, null])

	var bay_basis := Basis(Vector3.UP, float(rot_idx) * (PI * 0.5))
	var x_centers := [-0.90, -0.30, 0.30, 0.90]
	var z_centers := [-0.60, 0.60]

	for ix in range(4):
		var xc: float = x_centers[ix]
		if has_troffer and ix == 1:
			var tr_pos := bay_pos + bay_basis * Vector3(xc, 0.0035, 0.0)
			if mode == "unlit":
				mesh_ops.append(["troffer_housing", Level0ChunkBatcher.BUCKET_NO_SHADOW, tr_pos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, null])
				var diff_pos := bay_pos + bay_basis * Vector3(xc, 0.0150, 0.0)
				mesh_ops.append(["troffer_diffuser_unlit", Level0ChunkBatcher.BUCKET_NO_SHADOW, diff_pos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, null])
			else:
				troffers.append([tr_pos, rot_idx, mode, lx, lz, allow_flicker_roll, is_stair])

			for z_half_idx in range(2):
				var zh := -0.90 if z_half_idx == 0 else 0.90
				var th_pos := bay_pos + bay_basis * Vector3(xc, 0.0038, zh)
				mesh_ops.append(["ceiling_tile_60x60", Level0ChunkBatcher.BUCKET_NO_SHADOW, th_pos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, null])
		elif mode == "vent" and ix == 2:
			var ts_pos := bay_pos + bay_basis * Vector3(xc, 0.0038, 0.60)
			var vt_pos := bay_pos + bay_basis * Vector3(xc, 0.0038, -0.90)
			var tm_pos := bay_pos + bay_basis * Vector3(xc, 0.0038, -0.30)
			mesh_ops.append(["ceiling_tile_60x120", Level0ChunkBatcher.BUCKET_NO_SHADOW, ts_pos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, null])
			mesh_ops.append(["ceiling_hvac_60x60", Level0ChunkBatcher.BUCKET_NO_SHADOW, vt_pos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, null])
			mesh_ops.append(["ceiling_tile_60x60", Level0ChunkBatcher.BUCKET_NO_SHADOW, tm_pos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, null])
		else:
			for iz in range(2):
				var zc: float = z_centers[iz]
				if mode == "sag" and ix == 2 and iz == 1:
					var sag_local := Transform3D(
						Basis.from_euler(Vector3(deg_to_rad(1.1), deg_to_rad(0.4), deg_to_rad(-1.7))),
						Vector3(xc + 0.008, 0.016, zc - 0.010)
					)
					var full_xf := Transform3D(bay_basis, bay_pos) * sag_local
					mesh_ops.append(["ceiling_tile_60x120", Level0ChunkBatcher.BUCKET_NO_SHADOW, Vector3.ZERO, -1, Vector3.ONE, full_xf, null])
				else:
					var t_pos := bay_pos + bay_basis * Vector3(xc, 0.0038, zc)
					mesh_ops.append(["ceiling_tile_60x120", Level0ChunkBatcher.BUCKET_NO_SHADOW, t_pos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, null])


func _emit_stairwell_ops(
	mesh_ops: Array, occ_quads: Array, colliders: Array, troffers: Array, wp_primary: int
) -> void:
	var sw_pos := Vector3(3.0 * CELL, 0.0, 3.0 * CELL)
	var sw_mat := _get_wallpaper_mat(wp_primary, true)
	mesh_ops.append(["stairwell_480", Level0ChunkBatcher.BUCKET_SHADOW_ARCH, sw_pos, 0, Vector3.ONE, Transform3D.IDENTITY, sw_mat])

	# Upper shaft 4 ceiling bays at y = FLOOR_H + H = 6.40m (aligned to unified 90/270 deg grid)
	var top_y := FLOOR_H + H
	_emit_ceiling_bay_ops(mesh_ops, troffers, sw_pos + Vector3(-1.20, top_y, 1.20), 1, "lit", 2, 3, false, true)
	_emit_ceiling_bay_ops(mesh_ops, troffers, sw_pos + Vector3(-1.20, top_y, -1.20), 1, "plain", 2, 2, false, true)
	_emit_ceiling_bay_ops(mesh_ops, troffers, sw_pos + Vector3(1.20, top_y, -1.20), 3, "lit", 3, 2, false, true)
	_emit_ceiling_bay_ops(mesh_ops, troffers, sw_pos + Vector3(1.20, top_y, 1.20), 1, "plain", 3, 3, false, true)

	# Stairwell outer box & landing colliders (exact match to build_modular_kit.gd)
	colliders.append([sw_pos + Vector3(0.0, top_y * 0.5, -2.40), Vector3(5.12, top_y, 0.32), 0])
	colliders.append([sw_pos + Vector3(-2.40, top_y * 0.5, 0.0), Vector3(0.32, top_y, 5.12), 0])
	colliders.append([sw_pos + Vector3(2.40, top_y * 0.5, 0.0), Vector3(0.32, top_y, 5.12), 0])
	colliders.append([sw_pos + Vector3(1.04, FLOOR_H * 0.5, 2.40), Vector3(2.40, FLOOR_H, 0.32), 0])
	colliders.append([sw_pos + Vector3(-1.04, H + (top_y - H) * 0.5, 2.40), Vector3(2.40, top_y - H, 0.32), 0])
	colliders.append([sw_pos + Vector3(0.0, 2.35, 0.62), Vector3(0.32, 4.70, 3.24), 0])
	colliders.append([sw_pos + Vector3(-1.20, -0.16, 1.98), Vector3(2.08, 0.32, 1.16), 0])
	colliders.append([sw_pos + Vector3(0.0, 0.90, -1.62), Vector3(4.48, 1.80, 1.24), 0])
	colliders.append([sw_pos + Vector3(1.20, FLOOR_H * 0.5, 1.98), Vector3(2.08, FLOOR_H, 1.16), 0])
	colliders.append([sw_pos + Vector3(0.0, top_y + 0.16, 0.0), Vector3(4.80, 0.32, 4.80), 0])

	# Conservative stairwell enclosure occluders (3 full outer walls + closed south halves + top/bottom slabs)
	var sx := sw_pos.x
	var sz := sw_pos.z
	_add_line_occluder(occ_quads, Vector2(sx - 2.40, sz - 2.40), Vector2(sx + 2.40, sz - 2.40), top_y)
	_add_line_occluder(occ_quads, Vector2(sx - 2.40, sz - 2.40), Vector2(sx - 2.40, sz + 2.40), top_y)
	_add_line_occluder(occ_quads, Vector2(sx + 2.40, sz - 2.40), Vector2(sx + 2.40, sz + 2.40), top_y)
	_add_line_occluder(occ_quads, Vector2(sx, sz + 2.40), Vector2(sx + 2.40, sz + 2.40), FLOOR_H)
	_add_horiz_slab_occluder(occ_quads, sx - 2.38, sz - 2.38, sx + 2.38, sz + 2.38, -0.06)
	_add_horiz_slab_occluder(occ_quads, sx - 2.38, sz - 2.38, sx + 2.38, sz + 2.38, top_y + 0.28)


func _emit_chunk_walls_and_vertices(
	cc: Vector3i, mesh_ops: Array, occ_quads: Array, colliders: Array,
	h_style: Array, h_pat: Array, h_out: Array,
	v_style: Array, v_pat: Array, v_out: Array,
	skip_cells: Dictionary
) -> void:
	var occupied: Dictionary = {}
	for cell_raw in skip_cells.keys():
		var cell: Vector2i = cell_raw
		for offset in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
			occupied[cell + offset] = true

	for i in range(1, CHUNK_CELLS):
		if (v_style[CHUNK_CELLS][i - 1] == WallStyle.NONE) != (v_style[CHUNK_CELLS][i] == WallStyle.NONE):
			occupied[Vector2i(CHUNK_CELLS, i)] = true
		if (h_style[i - 1][CHUNK_CELLS] == WallStyle.NONE) != (h_style[i][CHUNK_CELLS] == WallStyle.NONE):
			occupied[Vector2i(i, CHUNK_CELLS)] = true

	# Grid walls (north and west borders + interior)
	for lx in range(CHUNK_CELLS):
		for lz in range(CHUNK_CELLS):
			var start := Vector2i(lx, lz)
			if h_style[lx][lz] != WallStyle.NONE:
				_emit_grid_wall(mesh_ops, occ_quads, colliders, h_style[lx][lz], h_pat[lx][lz], h_out[lx][lz] == 1, start, Vector2i.RIGHT, occupied)
			if v_style[lx][lz] != WallStyle.NONE:
				_emit_grid_wall(mesh_ops, occ_quads, colliders, v_style[lx][lz], v_pat[lx][lz], v_out[lx][lz] == 1, start, Vector2i.DOWN, occupied)

	# Vertices: exact Endcaps & 16cm L-Corners
	var prev_north_h: Array[bool] = _get_border_h_solid(cc.x - 1, cc.y, cc.z)
	var prev_west_v: Array[bool] = _get_border_v_solid(cc.x, cc.y, cc.z - 1)

	for vx in range(CHUNK_CELLS):
		for vz in range(CHUNK_CELLS):
			if occupied.has(Vector2i(vx, vz)):
				continue
			var st_e: int = h_style[vx][vz]
			var pat_e: int = h_pat[vx][vz]
			var st_s: int = v_style[vx][vz]
			var pat_s: int = v_pat[vx][vz]

			var st_w: int = WallStyle.NONE
			var pat_w: int = WallPattern.PLAIN
			if vx > 0:
				st_w = h_style[vx - 1][vz]
				pat_w = h_pat[vx - 1][vz]
			elif vz == 0 and prev_north_h[CHUNK_CELLS - 1]:
				st_w = WallStyle.CORRIDOR

			var st_n: int = WallStyle.NONE
			var pat_n: int = WallPattern.PLAIN
			if vz > 0:
				st_n = v_style[vx][vz - 1]
				pat_n = v_pat[vx][vz - 1]
			elif vx == 0 and prev_west_v[CHUNK_CELLS - 1]:
				st_n = WallStyle.CORRIDOR

			var has_e := (st_e != WallStyle.NONE)
			var has_w := (st_w != WallStyle.NONE)
			var has_s := (st_s != WallStyle.NONE)
			var has_n := (st_n != WallStyle.NONE)
			var deg := int(has_e) + int(has_w) + int(has_s) + int(has_n)

			var vpos := Vector3(float(vx) * CELL, 0.0, float(vz) * CELL)

			if deg == 1:
				if has_w:
					_emit_endcap(mesh_ops, colliders, st_w, pat_w, vpos, 0)
				elif has_e:
					_emit_endcap(mesh_ops, colliders, st_e, pat_e, vpos, 2)
				elif has_n:
					_emit_endcap(mesh_ops, colliders, st_n, pat_n, vpos, 3)
				elif has_s:
					_emit_endcap(mesh_ops, colliders, st_s, pat_s, vpos, 1)
			elif deg == 2:
				if has_e and has_s:
					_emit_corner16(mesh_ops, colliders, _merge_corner_style(st_e, st_s), pat_e, vpos, 2)
				elif has_w and has_s:
					_emit_corner16(mesh_ops, colliders, _merge_corner_style(st_w, st_s), pat_w, vpos, 1)
				elif has_e and has_n:
					_emit_corner16(mesh_ops, colliders, _merge_corner_style(st_e, st_n), pat_e, vpos, 3)
				elif has_w and has_n:
					_emit_corner16(mesh_ops, colliders, _merge_corner_style(st_w, st_n), pat_w, vpos, 0)


func _emit_grid_wall(
	mesh_ops: Array, occ_quads: Array, colliders: Array,
	style: int, pat: int, with_outlet: bool,
	start: Vector2i, direction: Vector2i, occupied: Dictionary
) -> void:
	var inset_a := HALF_WALL if occupied.has(start) else 0.0
	var inset_b := HALF_WALL if occupied.has(start + direction) else 0.0
	var width := CELL - inset_a - inset_b
	var center_2d := Vector2(start) * CELL + Vector2(direction) * (inset_a + width * 0.5)
	var pos := Vector3(center_2d.x, 0.0, center_2d.y)
	var is_vert := (direction == Vector2i.DOWN)
	var rot_idx := 1 if is_vert else 0
	var scl := Vector3(width / CELL, 1.0, 1.0) if width < CELL - 0.001 else Vector3.ONE

	var model_key := "wall_og_bumper_240"
	var has_base := false
	var wall_h := H
	match style:
		WallStyle.CORRIDOR:
			model_key = "wall_og_corridor_240"
			has_base = true
		WallStyle.DROPPED:
			model_key = "wall_og_dropped_240"
			wall_h = H_DROP
		WallStyle.CLEAN:
			model_key = "wall_og_clean_240"

	var wp_mat := _get_wallpaper_mat(pat, has_base)
	mesh_ops.append([model_key, Level0ChunkBatcher.BUCKET_SHADOW_ARCH, pos, rot_idx, scl, Transform3D.IDENTITY, wp_mat])
	mesh_ops.append(["floor_ao_wall_240", Level0ChunkBatcher.BUCKET_FLOOR_AO, pos, rot_idx, scl, Transform3D.IDENTITY, null])

	if with_outlet and style != WallStyle.DROPPED:
		var basis := Basis(Vector3.UP, float(rot_idx) * (PI * 0.5))
		var out_pos := pos + basis * Vector3(0.45, 0.36, HALF_WALL)
		mesh_ops.append(["wall_outlet", Level0ChunkBatcher.BUCKET_NO_SHADOW, out_pos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, null])

	var col_size := Vector3(WALL_T, wall_h, width) if is_vert else Vector3(width, wall_h, WALL_T)
	colliders.append([Vector3(pos.x, wall_h * 0.5, pos.z), col_size, 0])

	# Full-height walls only (never DROPPED 2.56m dividers!) feed Software Occlusion Culling
	if style != WallStyle.DROPPED:
		var a := Vector2(start) * CELL + Vector2(direction) * inset_a
		var b := Vector2(start) * CELL + Vector2(direction) * (CELL - inset_b)
		_add_line_occluder(occ_quads, a, b, H)


func _emit_endcap(mesh_ops: Array, colliders: Array, style: int, pat: int, vpos: Vector3, rot_idx: int) -> void:
	var model_key := "wall_og_endcap"
	var has_base := false
	var wall_h := H
	match style:
		WallStyle.CORRIDOR:
			model_key = "wall_og_corridor_endcap"
			has_base = true
		WallStyle.DROPPED:
			model_key = "wall_og_dropped_endcap"
			wall_h = H_DROP
	var wp_mat := _get_wallpaper_mat(pat, has_base)
	mesh_ops.append([model_key, Level0ChunkBatcher.BUCKET_SHADOW_ARCH, vpos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, wp_mat])
	mesh_ops.append(["floor_ao_endcap", Level0ChunkBatcher.BUCKET_FLOOR_AO, vpos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, null])

	var basis := Basis(Vector3.UP, float(rot_idx) * (PI * 0.5))
	var col_center := vpos + basis * Vector3(HALF_WALL * 0.5, wall_h * 0.5, 0.0)
	var col_size := Vector3(WALL_T, wall_h, HALF_WALL) if (rot_idx % 2 == 1) else Vector3(HALF_WALL, wall_h, WALL_T)
	colliders.append([col_center, col_size, 0])


func _emit_corner16(mesh_ops: Array, colliders: Array, style: int, pat: int, vpos: Vector3, rot_idx: int) -> void:
	var model_key := "wall_og_corner_16"
	var has_base := false
	var wall_h := H
	match style:
		WallStyle.CORRIDOR:
			model_key = "wall_og_corridor_corner_16"
			has_base = true
		WallStyle.DROPPED:
			model_key = "wall_og_dropped_corner_16"
			wall_h = H_DROP
	var wp_mat := _get_wallpaper_mat(pat, has_base)
	mesh_ops.append([model_key, Level0ChunkBatcher.BUCKET_SHADOW_ARCH, vpos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, wp_mat])
	mesh_ops.append(["floor_ao_corner_16", Level0ChunkBatcher.BUCKET_FLOOR_AO, vpos, rot_idx, Vector3.ONE, Transform3D.IDENTITY, null])

	var basis := Basis(Vector3.UP, float(rot_idx) * (PI * 0.5))
	var col_center := vpos + basis * Vector3(HALF_WALL * 0.5, wall_h * 0.5, HALF_WALL * 0.5)
	colliders.append([col_center, Vector3(HALF_WALL, wall_h, HALF_WALL), 0])


# ==============================================================================
# MAIN-THREAD LIGHTWEIGHT CHUNK COMMIT (< 1.0 ms per chunk)
# ==============================================================================

func _commit_chunk_from_job(cc: Vector3i, recipe: Dictionary, geom: Dictionary) -> void:
	if _loaded_chunks.has(cc):
		_unload_chunk(cc)

	var chunk_node := Node3D.new()
	chunk_node.name = "Chunk_%d_%d_%d" % [cc.x, cc.y, cc.z]
	var chunk_origin := Vector3(float(cc.x) * CHUNK_SIZE, float(cc.y) * FLOOR_H, float(cc.z) * CHUNK_SIZE)
	chunk_node.position = chunk_origin
	_chunks_root.add_child(chunk_node)
	_loaded_chunks[cc] = chunk_node
	_chunk_wall_blocks[cc] = recipe["wall_blocks"]

	# 1. Commit batched visual meshes + 1-surface ChunkShadowProxy
	var buckets: Array = geom["buckets"]
	var m_arch := Level0ChunkBatcher.commit_bucket_mesh(
		buckets[Level0ChunkBatcher.BUCKET_SHADOW_ARCH],
		"ArchVisualMesh",
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		GeometryInstance3D.GI_MODE_STATIC
	)
	if m_arch != null:
		if cc == Vector3i.ZERO or cc == OG_BACK_BAY:
			# The damp patch crosses the seam in front of the divider.
			var patch := OG_DIVIDER_END + Vector2(0.0, 1.24)
			m_arch.set_instance_shader_parameter("damp_patch", Vector3(patch.x, patch.y, 3.9))
		chunk_node.add_child(m_arch)

	var m_shadow := Level0ChunkBatcher.commit_shadow_proxy(geom["shadow_proxy"] as Array)
	if m_shadow != null:
		chunk_node.add_child(m_shadow)

	var m_detail := Level0ChunkBatcher.commit_bucket_mesh(
		buckets[Level0ChunkBatcher.BUCKET_NO_SHADOW],
		"DetailNoShadowMesh",
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		GeometryInstance3D.GI_MODE_STATIC
	)
	if m_detail != null:
		chunk_node.add_child(m_detail)

	var m_ao := Level0ChunkBatcher.commit_bucket_mesh(
		buckets[Level0ChunkBatcher.BUCKET_FLOOR_AO],
		"FloorContactAOMesh",
		GeometryInstance3D.SHADOW_CASTING_SETTING_OFF,
		GeometryInstance3D.GI_MODE_DISABLED
	)
	if m_ao != null:
		chunk_node.add_child(m_ao)

	# 2. Commit chunk Software Occluder
	var occ := Level0ChunkBatcher.commit_occluder(
		geom["occ_verts"] as PackedVector3Array,
		geom["occ_indices"] as PackedInt32Array
	)
	if occ != null:
		chunk_node.add_child(occ)

	# 3. Commit 1 merged StaticBody3D with shared collision shapes
	var body := StaticBody3D.new()
	body.name = "ChunkCollider"
	var col_list: Array = recipe["colliders"]
	for c_def in col_list:
		var cs := CollisionShape3D.new()
		cs.position = c_def[0] as Vector3
		cs.shape = _get_box_shape(c_def[1] as Vector3)
		body.add_child(cs)
	if bool(recipe["stair_up"]):
		var sw_pos := Vector3(3.0 * CELL, 0.0, 3.0 * CELL)
		var cs_lo := CollisionShape3D.new()
		cs_lo.position = sw_pos
		cs_lo.shape = _stair_ramp_lower
		body.add_child(cs_lo)
		var cs_hi := CollisionShape3D.new()
		cs_hi.position = sw_pos
		cs_hi.shape = _stair_ramp_upper
		body.add_child(cs_hi)
	chunk_node.add_child(body)

	# 4. Instantiate lightweight dynamic troffer fixtures & stairwell fill light
	var floor_lights: Array[Light3D] = []
	var stair_lights: Array[Light3D] = []
	var troffer_entries: Array = []

	var troffer_list: Array = recipe["troffers"]
	for td in troffer_list:
		var tr_pos: Vector3 = td[0]
		var rot_idx: int = int(td[1])
		var mode: String = td[2]
		var lx: int = int(td[3])
		var lz: int = int(td[4])
		var allow_fl: bool = bool(td[5])
		var is_stair: bool = bool(td[6])

		var tr_scn: PackedScene = OG_TROFFER_AGED if mode == "aged" else OG_TROFFER_LIT
		var tr_node := tr_scn.instantiate() as Node3D
		tr_node.position = tr_pos
		tr_node.rotation.y = float(rot_idx) * (PI * 0.5)
		chunk_node.add_child(tr_node)

		if not is_stair:
			_configure_troffer_variation(tr_node, cc, lx, lz, mode == "aged", allow_fl)

		var main_lt := _get_troffer_main_light(tr_node)
		var bounce := tr_node.get_node_or_null("FluorescentBounceLight") as OmniLight3D
		if is_stair:
			if main_lt:
				stair_lights.append(main_lt)
			if bounce:
				stair_lights.append(bounce)
		else:
			if main_lt:
				floor_lights.append(main_lt)
			if bounce:
				floor_lights.append(bounce)
			troffer_entries.append({
				"gx": cc.x * CHUNK_CELLS + lx,
				"gz": cc.z * CHUNK_CELLS + lz,
				"pos": chunk_origin + tr_pos,
				"main": main_lt,
				"bounce": bounce,
			})

	if bool(recipe["stair_up"]):
		var mid_fill := _create_stair_mid_fill()
		mid_fill.position = Vector3(3.0 * CELL, 0.0, 3.0 * CELL) + Vector3(-0.90, 2.55, 0.25)
		chunk_node.add_child(mid_fill)
		stair_lights.append(mid_fill)

	# 5. OGLevel0.jpg hero spawn custom cut-to-length walls & fitted transverse ceiling bays
	if bool(recipe["is_og_hero"]):
		_populate_og_hero_overrides(chunk_node, cc, chunk_origin, floor_lights, troffer_entries)

	_chunk_lights[cc] = {"floor": floor_lights, "stair": stair_lights}
	_chunk_troffers[cc] = troffer_entries

	# Immediately start off-floor lights culled so hidden floors never flash for 1 frame
	var pfy := _get_player_chunk().y
	if cc.y != pfy:
		chunk_node.visible = false
		for lt in floor_lights:
			lt.visible = false
		for lt in stair_lights:
			lt.visible = false


func _create_stair_mid_fill() -> OmniLight3D:
	var mid_fill := OmniLight3D.new()
	mid_fill.name = "StairMidLandingFill"
	mid_fill.omni_range = 6.4
	mid_fill.omni_attenuation = 1.80
	mid_fill.omni_shadow_mode = OmniLight3D.SHADOW_CUBE
	mid_fill.light_size = 0.0
	mid_fill.light_color = Color(0.972, 0.968, 0.730, 1.0)
	mid_fill.light_energy = 0.72
	mid_fill.light_indirect_energy = 1.25
	mid_fill.light_specular = 0.12
	mid_fill.light_volumetric_fog_energy = 0.0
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
	return mid_fill


func _populate_og_hero_overrides(
	root: Node3D, cc: Vector3i, chunk_origin: Vector3,
	floor_lights: Array[Light3D], troffer_entries: Array
) -> void:
	var fitted_bays: Dictionary = {}
	if cc == Vector3i.ZERO:
		_og_wall(root, OG_LEFT_START, OG_LEFT_JAMB, WallStyle.BUMPER, WallPattern.DOTS)
		_og_wall(root, OG_RIGHT_JAMB, Vector2(12.58, OG_RIGHT_JAMB.y), WallStyle.CLEAN, WallPattern.ARROW, true, true, 0.553)
		_og_wall(root, Vector2(2.24, OG_JOINT.y), OG_JOINT, WallStyle.CORRIDOR, WallPattern.PLAIN, true, false)
		_og_wall(root, OG_RETURN_FOOT, OG_RETURN, WallStyle.CORRIDOR, WallPattern.PLAIN, false)
		_og_wall(root, OG_JOINT, OG_DIVIDER_END, WallStyle.DROPPED, WallPattern.STRIPES, false)

		fitted_bays[Vector2i(2, 2)] = _og_ceiling(11.2, ^"Tile_1_1", 7.8, 0.78)
		fitted_bays[Vector2i(2, 1)] = _og_ceiling(17.8, ^"Tile_2_1")
		fitted_bays[Vector2i(2, 0)] = _og_ceiling(1.6, ^"Tile_3_1")
		# Bias the source towards the aisle end of the diffuser so the
		# return wall's shadow clears the wet carpet beside the divider.
		var aisle := _og_ceiling(18.2, ^"Tile_2_0", 6.8)
		var aisle_lamp := _get_troffer_main_light(aisle.get_node("Troffer")) as OmniLight3D
		aisle_lamp.position = Vector3(0.16, aisle_lamp.position.y, -0.46)
		aisle_lamp.light_color = Color(0.88, 0.98, 0.97)
		fitted_bays[Vector2i(4, 0)] = aisle
		# The rear left panel throws the dotted jamb's shadow into the room.
		# The beams on either side of the chevron wall meet at its front corner.
		fitted_bays[Vector2i(2, 5)] = _og_doorway_ceiling(^"Tile_1_1", Vector2(-0.16, -0.50), 8.5, 6.4)
		fitted_bays[Vector2i(4, 5)] = _og_doorway_ceiling(^"Tile_2_0", Vector2(0.18, 0.20), 8.4, 5.42)
		fitted_bays[Vector2i(4, 3)] = _og_doorway_ceiling(^"Tile_1_0", Vector2(0.0, -0.49), 13.2, 5.36, true)
	else:
		fitted_bays[Vector2i(2, 4)] = _og_ceiling(9.4, ^"Tile_0_1")
		fitted_bays[Vector2i(2, 3)] = _og_ceiling(9.3)
		fitted_bays[Vector2i(4, 4)] = _og_ceiling(14.3)

	for key_raw in fitted_bays.keys():
		var key: Vector2i = key_raw
		var bay: Node3D = fitted_bays[key]
		var cx_pos := (float(key.x) + 0.5) * CELL
		var cz_pos := (float(key.y) + 0.5) * CELL
		bay.position = Vector3(cx_pos, H, cz_pos)
		_disable_tile_shadows_recursive(bay)
		root.add_child(bay)
		var main_lt := _get_troffer_main_light(bay.get_node_or_null("Troffer"))
		var bounce := bay.get_node_or_null("Troffer/FluorescentBounceLight") as OmniLight3D
		if main_lt:
			floor_lights.append(main_lt)
		if bounce:
			floor_lights.append(bounce)
		troffer_entries.append({
			"gx": cc.x * CHUNK_CELLS + key.x,
			"gz": cc.z * CHUNK_CELLS + key.y,
			"pos": chunk_origin + bay.position,
			"main": main_lt,
			"bounce": bounce,
		})


func _disable_tile_shadows_recursive(node: Node) -> void:
	if node is MeshInstance3D:
		var pn: String = String(node.get_parent().name) if node.get_parent() else ""
		if pn.begins_with("Tile") or pn == "TrofferHousing":
			(node as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for ch in node.get_children():
		_disable_tile_shadows_recursive(ch)


func _og_light_profile(entrance: bool) -> Texture2D:
	# Angular transmission of the diffuser, from straight down (0) through
	# grazing (0.5) to straight up (1). The entrance lens spreads light onto
	# the lower walls. The row uses a broad, smooth upper lobe above wall-top
	# elevation (>0.506) to warm nearby ceiling tiles without horizon aliasing
	# or blasting full-height wall tops.
	var gradient := Gradient.new()
	if entrance:
		gradient.offsets = PackedFloat32Array([0.0, 0.14, 0.21, 0.255, 0.31, 0.38, 0.48, 0.55, 1.0])
		gradient.colors = PackedColorArray([
			Color(1, 0.99, 0.94, 0.36), Color(1, 0.99, 0.95, 0.44), Color(1, 1, 1, 0.70),
			Color(1, 1, 1, 0.90), Color(1, 1, 1, 0.90), Color(1, 0.985, 0.935, 0.47),
			Color(1, 0.97, 0.82, 0.195), Color(1.0, 0.93, 0.81, 0.105), Color(1.0, 0.93, 0.81, 0.105),
		])
	else:
		gradient.offsets = PackedFloat32Array([0.0, 0.15, 0.245, 0.32, 0.40, 0.455, 0.500, 0.503, 0.508, 0.530, 0.62, 0.80, 1.0])
		gradient.colors = PackedColorArray([
			Color(1, 0.985, 0.92, 0.345), Color(1, 0.985, 0.925, 0.395), Color(1, 0.98, 0.915, 0.240),
			Color(1, 0.98, 0.89, 0.1335), Color(1, 0.97, 0.885, 0.205),
			Color(1, 0.97, 0.82, 0.1275), Color(1, 0.94, 0.78, 0.085),
			Color(1.0, 0.92, 0.79, 0.15), Color(1.0, 0.92, 0.78, 0.22),
			Color(1.0, 0.92, 0.78, 0.22), Color(1.0, 0.925, 0.79, 0.18),
			Color(1.0, 0.93, 0.80, 0.15), Color(1.0, 0.93, 0.81, 0.14),
		])

	# Omni projectors consume a panorama. Put the nadir on local +Z so the
	# poles don't leave seams on the carpet. Reuse both maps across reloads.
	const WIDTH := 512
	const HEIGHT := WIDTH / 2
	var profile := Image.create(WIDTH, HEIGHT, false, Image.FORMAT_RGBA8)
	for y in HEIGHT:
		var radius := sin(PI * (y + 0.5) / HEIGHT)
		for x in WIDTH:
			var cosine := -radius * cos(TAU * (x + 0.5) / WIDTH)
			profile.set_pixel(x, y, gradient.sample(acos(clampf(cosine, -1.0, 1.0)) / PI))
	profile.generate_mipmaps()
	return ImageTexture.create_from_image(profile)


func _og_ceiling_bay(slot: NodePath, diffuser_power: float) -> Node3D:
	var bay: Node3D
	if slot.is_empty():
		bay = _scn_ceil_lit.instantiate()
	else:
		bay = _scn_ceil_plain.instantiate()
		bay.rotation_degrees.y = 90.0
		var tile := bay.get_node(slot) as Node3D
		var fixture := OG_TROFFER_LIT.instantiate() as Node3D
		fixture.name = "Troffer"
		fixture.position = Vector3(tile.position.x, 0.0035, tile.position.z)
		tile.free()
		bay.add_child(fixture)

	var diffuser := _find_first_mesh_instance(bay.get_node("Troffer/PrismaticDiffuser"))
	diffuser.set_instance_shader_parameter("inst_flicker", diffuser_power)
	return bay


func _og_doorway_ceiling(slot: NodePath, offset: Vector2, energy: float, reach: float, inside := false) -> Node3D:
	var bay := _og_ceiling_bay(slot, 0.64)
	var lamp := bay.get_node("Troffer/FluorescentMainLight") as OmniLight3D
	# Offsets are across and along the 0.6 x 1.2 m diffuser, in metres.
	lamp.position += Vector3(offset.x, 0.0, offset.y)
	lamp.light_projector = _og_row_profile if inside else _og_entrance_profile
	lamp.rotation.x = PI * 0.5
	lamp.light_energy = energy
	lamp.omni_range = reach
	lamp.light_color = Color(0.967, 0.978, 0.815) if inside else Color(0.91, 1.0, 0.89)
	lamp.light_volumetric_fog_energy = 0.065
	return bay


func _og_ceiling(energy: float, slot := NodePath(), reach := 9.5, diffuser_power := 0.95) -> Node3D:
	var bay := _og_ceiling_bay(slot, 0.64 if slot.is_empty() else diffuser_power)
	var main_lt := _get_troffer_main_light(bay.get_node("Troffer"))
	var bounce := bay.get_node_or_null("Troffer/FluorescentBounceLight") as OmniLight3D
	if main_lt is OmniLight3D:
		# Normalize the profiled beams without adding lights or shadow slots.
		if slot.is_empty():
			main_lt.light_energy = energy * 0.26 + 0.85
			main_lt.light_color = Color(0.937, 0.973, 0.76)
		else:
			var bounce_equiv := minf(0.55, energy * 0.06)
			main_lt.light_projector = _og_row_profile
			main_lt.rotation.x = PI * 0.5
			# Bias the effective source along the 1.2 m diffuser, retaining
			# the mounting height and the centered visible panel.
			main_lt.position.z = 0.22
			main_lt.light_energy = (energy * 0.25 + bounce_equiv) * 2.0
			main_lt.omni_range = reach
			main_lt.omni_attenuation = 0.87
			main_lt.light_color = Color(0.85, 1.0, 0.965)
	elif main_lt is SpotLight3D:
		main_lt.light_energy = energy * 0.46
		main_lt.light_color = Color(0.90, 0.995, 0.94)
	else:
		main_lt.light_energy = energy
		main_lt.light_color = Color(0.90, 0.995, 0.94)
	main_lt.light_volumetric_fog_energy = 0.065 if main_lt.light_projector else 0.18
	if bounce != null:
		bounce.light_energy = 1.18 if slot.is_empty() else minf(0.88, energy * 0.11)
	return bay


func _get_troffer_main_light(troffer: Node) -> Light3D:
	if troffer == null:
		return null
	var lt := troffer.get_node_or_null("FluorescentMainLight") as Light3D
	if lt != null:
		return lt
	return troffer.get_node_or_null("FluorescentAreaLight") as Light3D


func _og_wall(root: Node3D, start: Vector2, finish: Vector2, style: int, pat: int,
		cap_start := true, cap_end := true, outlet_offset := -1.0) -> void:
	var run := Node3D.new()
	run.position = Vector3(start.x, 0, start.y)
	run.rotation.y = -(finish - start).angle()

	# The entrance chevrons are a two-weight print on plain stock.
	var stock := WallPattern.PLAIN if pat == WallPattern.ARROW else pat
	var length := start.distance_to(finish)
	var cursor := 0.0
	if cap_start:
		var first := _spawn_endcap(style, stock)
		first.position.x = HALF_WALL
		first.rotation.y = PI
		run.add_child(first)
		cursor = HALF_WALL
	if cap_end:
		length -= HALF_WALL
		var last := _spawn_endcap(style, stock)
		last.position.x = length
		run.add_child(last)

	while length - cursor > 0.001:
		var width := minf(CELL, length - cursor)
		var outlet := outlet_offset >= cursor and outlet_offset < cursor + width
		var panel := _spawn_wall_segment(style, stock, outlet)
		panel.position.x = cursor + width * 0.5
		if outlet:
			var plate := panel.get_node("OutletModel") as Node3D
			plate.position = Vector3(outlet_offset - panel.position.x, 0.353, HALF_WALL)
			var outlet_mat := preload("res://materials/mat_outlet.tres").duplicate() as StandardMaterial3D
			outlet_mat.albedo_color = Color(0.72, 0.70, 0.54)
			_find_first_mesh_instance(plate).material_override = outlet_mat
		_fit_wall_panel(panel, width)
		run.add_child(panel)
		cursor += width

	# The entrance rolls have different repeat lengths and ink colors. Keep
	# these overrides on the cut runs only, never on the shared kit materials.
	var repeat_m := Vector2(1.2, 1.2)
	var contrast := 1.0
	var tint := Vector3.ONE
	match pat:
		WallPattern.ARROW:
			tint = Vector3(0.985, 1.0, 1.04)
		WallPattern.DOTS:
			repeat_m = Vector2(1.16, 1.62)
			contrast = 0.78
			tint = Vector3(1.33, 1.32, 1.20)
		WallPattern.STRIPES:
			repeat_m.x = 2.16
			contrast = 2.15
			tint = Vector3(1.35, 1.31, 1.30)
		WallPattern.PLAIN:
			tint = Vector3(1.03, 0.95, 0.80)
	for model in run.find_children("*Model", "Node3D", true, false):
		if model.name == &"WallModel" or model.name == &"EndcapModel":
			var surface := _find_first_mesh_instance(model)
			surface.set_instance_shader_parameter("paper_size_m", repeat_m)
			surface.set_instance_shader_parameter("print_contrast", contrast)
			surface.set_instance_shader_parameter("paper_tint", tint)
			surface.set_instance_shader_parameter("chevron_print", pat == WallPattern.ARROW)
			if model.name == &"EndcapModel" and pat == WallPattern.DOTS:
				surface.set_instance_shader_parameter("edge_finish", Vector4(0.90, 0.95, 1.0, 0.38))
	if finish == OG_LEFT_JAMB:
		_splay_entrance_wall(run, start.distance_to(finish), OG_LEFT_SPLAY)
	elif start == OG_RIGHT_JAMB:
		_splay_entrance_wall(run, start.distance_to(finish), OG_RIGHT_SPLAY)
	root.add_child(run)


func _splay_entrance_wall(run: Node3D, length: float, splay: float) -> void:
	# Cut the reveals on a bias without changing the 32 cm wall depth. Apply
	# the same cut to panel joins, cap seals and the carpet contact strips.
	var cut := Basis.IDENTITY
	cut.z.x = splay
	for body in run.find_children("*", "StaticBody3D", true, false):
		body.free()
	for panel: Node3D in run.get_children():
		panel.transform = Transform3D(cut, Vector3.ZERO) * panel.transform
		# The outlet follows the front face but its housing stays square.
		var outlet := panel.get_node_or_null("OutletModel") as Node3D
		if outlet:
			outlet.basis = cut.inverse() * outlet.basis

	# Jolt boxes must stay orthogonal. A single hull follows the two angled ends.
	var corners := PackedVector3Array()
	for x in [0.0, length]:
		for y in [0.0, H]:
			for z in [-HALF_WALL, HALF_WALL]:
				corners.append(cut * Vector3(x, y, z))
	var hull := ConvexPolygonShape3D.new()
	hull.points = corners
	var collision := CollisionShape3D.new()
	collision.shape = hull
	var body := StaticBody3D.new()
	body.add_child(collision)
	run.add_child(body)


func _fit_wall_panel(panel: Node3D, width: float) -> void:
	if width >= CELL - 0.001:
		return
	panel.get_node("WallModel").scale.x = width / CELL
	panel.get_node("FloorContactAO").scale.x = width / CELL
	var collider := panel.get_node("WallCollider/CollisionShape3D") as CollisionShape3D
	var box := collider.shape.duplicate() as BoxShape3D
	box.size.x = width
	collider.shape = box


func _spawn_wall_segment(style: int, pat: int, with_outlet: bool) -> Node3D:
	var scn: PackedScene
	var has_base := false
	match style:
		WallStyle.CORRIDOR:
			scn = _scn_wall_corridor_outlet if with_outlet else _scn_wall_corridor
			has_base = true
		WallStyle.DROPPED:
			scn = _scn_wall_dropped
			has_base = false
		WallStyle.CLEAN:
			scn = _scn_wall_clean_outlet if with_outlet else _scn_wall_clean
			has_base = false
		_:
			scn = _scn_wall_bumper_outlet if with_outlet else _scn_wall_bumper
			has_base = false
	var inst := scn.instantiate() as Node3D
	_apply_wallpaper_override(inst, pat, has_base)
	return inst


func _spawn_endcap(style: int, pat: int) -> Node3D:
	var scn: PackedScene
	var has_base := false
	match style:
		WallStyle.CORRIDOR:
			scn = _scn_endcap_corridor
			has_base = true
		WallStyle.DROPPED:
			scn = _scn_endcap_dropped
			has_base = false
		_:
			scn = _scn_endcap_bumper
			has_base = false
	var inst := scn.instantiate() as Node3D
	_apply_wallpaper_override(inst, pat, has_base)
	return inst


func _apply_wallpaper_override(node: Node, pat: int, has_baseboard: bool) -> void:
	var target_mat := _get_wallpaper_mat(pat, has_baseboard)
	_override_wallpaper_recursive(node, target_mat)


func _override_wallpaper_recursive(node: Node, target_mat: Material) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh:
			for surf_i in range(mi.mesh.get_surface_count()):
				var sm := mi.mesh.surface_get_material(surf_i)
				if sm != null and sm.resource_path.contains("mat_wallpaper"):
					mi.set_surface_override_material(surf_i, target_mat)
	for child in node.get_children():
		_override_wallpaper_recursive(child, target_mat)


# ==============================================================================
# PROCEDURAL MAZE HELPERS (100% DETERMINISTIC & THREAD-SAFE)
# ==============================================================================

func _pick_og_wallpaper(r: float) -> int:
	if r < 0.38:
		return WallPattern.ARROW
	elif r < 0.62:
		return WallPattern.DOTS
	elif r < 0.82:
		return WallPattern.STRIPES
	return WallPattern.PLAIN


func _merge_corner_style(st_a: int, st_b: int) -> int:
	if st_a == WallStyle.DROPPED and st_b == WallStyle.DROPPED:
		return WallStyle.DROPPED
	if st_a == WallStyle.CORRIDOR or st_b == WallStyle.CORRIDOR:
		return WallStyle.CORRIDOR
	return WallStyle.BUMPER


func _mark_one_flickering_wall(h_style: Array, h_pat: Array, v_style: Array, v_pat: Array, s: int) -> void:
	var cands: Array = []
	for lx in range(CHUNK_CELLS):
		for lz in range(1, CHUNK_CELLS):
			if h_style[lx][lz] == WallStyle.BUMPER or h_style[lx][lz] == WallStyle.CORRIDOR:
				cands.append([true, lx, lz])
	for lx in range(1, CHUNK_CELLS):
		for lz in range(CHUNK_CELLS):
			if v_style[lx][lz] == WallStyle.BUMPER or v_style[lx][lz] == WallStyle.CORRIDOR:
				cands.append([false, lx, lz])
	if cands.is_empty():
		return
	var pick: Array = cands[_hash_int(s, 910, 911, 912) % cands.size()]
	if pick[0]:
		h_pat[pick[1]][pick[2]] = WallPattern.FLICKER
	else:
		v_pat[pick[1]][pick[2]] = WallPattern.FLICKER


func _try_place_wall_run(
	h_style: Array, h_pat: Array, h_out: Array,
	v_style: Array, v_pat: Array, v_out: Array,
	skip_cells: Dictionary, anchors: Array[Vector2i],
	horiz: bool, start_x: int, start_z: int, length: int,
	style: int, pat: int, seed_v: int
) -> void:
	for k in range(length):
		var lx := start_x + (k if horiz else 0)
		var lz := start_z + (0 if horiz else k)
		_try_place_single_wall(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, horiz, lx, lz, style, pat, seed_v + k * 11)


func _try_place_single_wall(
	h_style: Array, h_pat: Array, h_out: Array,
	v_style: Array, v_pat: Array, v_out: Array,
	skip_cells: Dictionary, anchors: Array[Vector2i],
	horiz: bool, lx: int, lz: int,
	style: int, pat: int, seed_v: int
) -> void:
	if horiz:
		if lx < 0 or lx >= CHUNK_CELLS or lz <= 0 or lz >= CHUNK_CELLS:
			return
		if skip_cells.has(Vector2i(lx, lz)) or skip_cells.has(Vector2i(lx, lz - 1)):
			return
		if h_style[lx][lz] != WallStyle.NONE:
			return
		h_style[lx][lz] = style
		if not _verify_anchors_connected(h_style, v_style, skip_cells, anchors):
			h_style[lx][lz] = WallStyle.NONE
			return
		h_pat[lx][lz] = pat
		if style != WallStyle.DROPPED and _hash_f(seed_v, lx, lz, 601) < 0.06:
			h_out[lx][lz] = 1
	else:
		if lx <= 0 or lx >= CHUNK_CELLS or lz < 0 or lz >= CHUNK_CELLS:
			return
		if skip_cells.has(Vector2i(lx, lz)) or skip_cells.has(Vector2i(lx - 1, lz)):
			return
		if v_style[lx][lz] != WallStyle.NONE:
			return
		v_style[lx][lz] = style
		if not _verify_anchors_connected(h_style, v_style, skip_cells, anchors):
			v_style[lx][lz] = WallStyle.NONE
			return
		v_pat[lx][lz] = pat
		if style != WallStyle.DROPPED and _hash_f(seed_v, lx, lz, 602) < 0.06:
			v_out[lx][lz] = 1


func _verify_anchors_connected(h_style: Array, v_style: Array, skip_cells: Dictionary, anchors: Array[Vector2i]) -> bool:
	var valid_anchors: Array[Vector2i] = []
	for a in anchors:
		if not skip_cells.has(a):
			valid_anchors.append(a)
	if valid_anchors.size() <= 1:
		return true

	var visited: Array[bool] = []
	visited.resize(CHUNK_CELLS * CHUNK_CELLS)
	visited.fill(false)

	var queue: Array[Vector2i] = [valid_anchors[0]]
	visited[valid_anchors[0].y * CHUNK_CELLS + valid_anchors[0].x] = true

	var head := 0
	while head < queue.size():
		var cur: Vector2i = queue[head]
		head += 1
		if cur.y > 0 and h_style[cur.x][cur.y] == WallStyle.NONE:
			var n := Vector2i(cur.x, cur.y - 1)
			var idx := n.y * CHUNK_CELLS + n.x
			if not visited[idx] and not skip_cells.has(n):
				visited[idx] = true
				queue.append(n)
		if cur.y < CHUNK_CELLS - 1 and h_style[cur.x][cur.y + 1] == WallStyle.NONE:
			var s_c := Vector2i(cur.x, cur.y + 1)
			var idx := s_c.y * CHUNK_CELLS + s_c.x
			if not visited[idx] and not skip_cells.has(s_c):
				visited[idx] = true
				queue.append(s_c)
		if cur.x > 0 and v_style[cur.x][cur.y] == WallStyle.NONE:
			var w := Vector2i(cur.x - 1, cur.y)
			var idx := w.y * CHUNK_CELLS + w.x
			if not visited[idx] and not skip_cells.has(w):
				visited[idx] = true
				queue.append(w)
		if cur.x < CHUNK_CELLS - 1 and v_style[cur.x + 1][cur.y] == WallStyle.NONE:
			var e := Vector2i(cur.x + 1, cur.y)
			var idx := e.y * CHUNK_CELLS + e.x
			if not visited[idx] and not skip_cells.has(e):
				visited[idx] = true
				queue.append(e)

	for a in valid_anchors:
		if not visited[a.y * CHUNK_CELLS + a.x]:
			return false
	return true


# ==============================================================================
# SUBTLE FLUORESCENT AGE VARIANCE & ~4% REALISTIC BALLAST MICRO-FLICKER
# ==============================================================================

func _configure_troffer_variation(troffer: Node, cc: Vector3i, lx: int, lz: int, is_aged: bool, allow_flicker: bool) -> void:
	if troffer == null:
		return
	var main_lt := _get_troffer_main_light(troffer)
	var bounce := troffer.get_node_or_null("FluorescentBounceLight") as OmniLight3D
	var diffuser_root := troffer.get_node_or_null("PrismaticDiffuser")
	var diffuser_mi := _find_first_mesh_instance(diffuser_root)

	# Disable redundant shadow casting on TrofferHousing inside dynamic lit troffers
	var housing := troffer.get_node_or_null("TrofferHousing")
	if housing != null:
		var h_mi := _find_first_mesh_instance(housing)
		if h_mi:
			h_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

	var h_tint := _hash_f(world_seed, cc.x * 7 + lx, cc.y * 13, cc.z * 7 + lz, 801)
	var h_lum := _hash_f(world_seed, cc.x * 7 + lx, cc.y * 13, cc.z * 7 + lz, 802)
	var lum_mult := lerpf(0.92, 1.06, h_lum)
	var tint_vec := Vector3(
		lerpf(0.97, 1.03, h_tint),
		lerpf(0.98, 1.02, 1.0 - absf(h_tint - 0.5) * 2.0),
		lerpf(0.93, 1.05, 1.0 - h_tint)
	)
	if diffuser_mi:
		diffuser_mi.set_instance_shader_parameter("inst_tint_mult", tint_vec)
		diffuser_mi.set_instance_shader_parameter("inst_flicker", lum_mult)
	if main_lt:
		main_lt.light_energy *= lum_mult
		main_lt.light_color = Color(
			clampf(main_lt.light_color.r * tint_vec.x, 0.0, 1.0),
			clampf(main_lt.light_color.g * tint_vec.y, 0.0, 1.0),
			clampf(main_lt.light_color.b * tint_vec.z, 0.0, 1.0),
			1.0
		)
	if bounce:
		bounce.light_energy *= lum_mult

	if allow_flicker:
		var f_chance := 0.14 if is_aged else 0.038
		if _hash_f(world_seed, cc.x * 11 + lx, cc.y * 17, cc.z * 11 + lz, 809) < f_chance:
			var init_wait := 3.5 + _hash_f(world_seed, lx, lz, cc.x, 811) * 14.0
			_flicker_entries.append({
				"chunk": cc,
				"diffuser": diffuser_mi,
				"main": main_lt,
				"bounce": bounce,
				"base_main": main_lt.light_energy if main_lt else 0.0,
				"base_bounce": bounce.light_energy if bounce else 0.0,
				"base_lum": lum_mult,
				"timer": 0.0,
				"next_event": init_wait,
				"phase": 0,
				"seed": _hash_int(world_seed, cc.x + lx, cc.y, cc.z + lz, 821),
			})


func _find_first_mesh_instance(node: Node) -> MeshInstance3D:
	if node == null:
		return null
	if node is MeshInstance3D:
		return node as MeshInstance3D
	for c in node.get_children():
		var found := _find_first_mesh_instance(c)
		if found:
			return found
	return null


func _update_flicker_fixtures(delta: float) -> void:
	for i in range(_flicker_entries.size() - 1, -1, -1):
		var e: Dictionary = _flicker_entries[i]
		var main_lt: Light3D = e["main"]
		if not is_instance_valid(main_lt):
			_flicker_entries.remove_at(i)
			continue
		if not main_lt.visible:
			continue

		e["timer"] = float(e["timer"]) + delta
		if float(e["timer"]) < float(e["next_event"]):
			continue

		e["timer"] = 0.0
		var phase: int = int(e["phase"])
		var s: int = int(e["seed"]) + int(_elapsed * 37.0)
		var mult := 1.0

		if phase == 0:
			e["phase"] = 1
			e["next_event"] = 0.045 + _hash_f(s, 1, 2, 3) * 0.065
			mult = 0.22 + _hash_f(s, 4, 5, 6) * 0.28
		elif phase == 1:
			if _hash_f(s, 7, 8, 9) < 0.55:
				e["phase"] = 2
				e["next_event"] = 0.04 + _hash_f(s, 10, 11, 12) * 0.055
				mult = 0.78 + _hash_f(s, 13, 14, 15) * 0.18
			else:
				e["phase"] = 0
				e["next_event"] = 5.0 + _hash_f(s, 16, 17, 18) * 15.0
				mult = 1.0
		elif phase == 2:
			e["phase"] = 3
			e["next_event"] = 0.035 + _hash_f(s, 19, 20, 21) * 0.06
			mult = 0.18 + _hash_f(s, 22, 23, 24) * 0.25
		else:
			e["phase"] = 0
			e["next_event"] = 6.0 + _hash_f(s, 25, 26, 27) * 14.0
			mult = 1.0

		var diffuser: MeshInstance3D = e["diffuser"]
		var bounce: OmniLight3D = e["bounce"]
		main_lt.light_energy = float(e["base_main"]) * mult
		if is_instance_valid(bounce):
			bounce.light_energy = float(e["base_bounce"]) * mult
		if is_instance_valid(diffuser):
			diffuser.set_instance_shader_parameter("inst_flicker", float(e["base_lum"]) * mult)
