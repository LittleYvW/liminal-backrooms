extends Node3D

## Infinite 3D Multi-Floor Streaming Backrooms Level 0 ("Threshold") Generator.
##
## Features:
## - OGLevel0.jpg sightline through the entrance and the bay immediately north of it
## - 3D multi-story chunk streaming (CELL=2.40m, CHUNK=6x6=14.40m, FLOOR_H=3.60m)
## - Macro spatial grammar: ~55% OG segmented retail bays, ~30% offset corridors, ~15% cramped chambers,
##   plus sparse 2-story carpeted commercial switchback stairwells (parity-guaranteed zero collisions)
## - Bounded unobstructed sightlines (~16-32m max) for zero pop-in & maximum real-time shadow quality
## - 4-pattern OG mono-yellow wallpaper mixing + OG bumper-rail / pale-baseboard / dropped-divider kit
## - Restrained far-distance out-of-sight Peripheral Shift (silent interior chunk rearrangement)
## - Axis-aligned commercial troffer rows with subtle aging variance + ~4% realistic ballast micro-flicker
## - Ultra-rare "Flickering Exit Wall" visual anomaly (Level 1 exit cue)
## - Extensible ZoneType hook reserved for future structural variations (Arches/Pillars/Holes/etc.)

const CELL := 2.40
const HALF_WALL := 0.16 # Half the thickness of a wall, also the depth of an endcap.
const H := 2.80
const FLOOR_H := 3.60
const CHUNK_CELLS := 6
const CHUNK_SIZE := CELL * CHUNK_CELLS # 14.40m
const OG_START := Vector3(8.65, 0.0, 13.86)
const OG_BACK_BAY := Vector3i(0, 0, -1)
const OG_TROFFER := preload("res://scenes/modules/mod_troffer_og_lit.tscn")

# Streaming radii: full 7x7 on active floor (50m radius), 3x3 (43m) preloaded ring on adjacent floors fy +/- 1
const ACTIVE_RADIUS_SAME_FLOOR := 3
const ACTIVE_RADIUS_ADJ_FLOOR := 1
const MAX_CHUNKS_PER_FRAME := 2

enum ZoneType { NORMAL_BASE }
enum Archetype { BAY, CORRIDOR, CHAMBER }
enum WallStyle { NONE, BUMPER, CORRIDOR, DROPPED, CLEAN }
enum WallPattern { ARROW, DOTS, STRIPES, PLAIN, FLICKER }

@export var world_seed: int = 19980512
@export var peripheral_shift_enabled: bool = true
@export var player_path: NodePath = NodePath("../Player")
@export var reflection_probe_path: NodePath = NodePath("../DynamicReflectionProbe")
@export var dust_motes_path: NodePath = NodePath("../AtmosphericDustMotes")

# Prefab library
var _scn_floor: PackedScene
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
var _scn_corner_bumper: PackedScene
var _scn_corner_corridor: PackedScene
var _scn_corner_dropped: PackedScene
var _scn_pillar_og: PackedScene
var _scn_ceil_plain: PackedScene
var _scn_ceil_lit: PackedScene
var _scn_ceil_aged: PackedScene
var _scn_ceil_unlit: PackedScene
var _scn_ceil_sag: PackedScene
var _scn_ceil_vent: PackedScene
var _scn_stairwell: PackedScene

# Authoritative wallpaper materials (4 OG patterns x [direct-to-carpet, with-baseboard] + rare flicker)
var _wp_mats_direct: Array[Material] = []
var _wp_mats_base: Array[Material] = []
var _mat_flicker: Material

# Runtime chunk state
var _chunks_root: Node3D
var _loaded_chunks: Dictionary = {}      # Vector3i -> Node3D
var _chunk_lights: Dictionary = {}       # Vector3i -> {"floor": Array[Light3D], "stair": Array[Light3D]}
var _chunk_epochs: Dictionary = {}       # Vector3i -> int (incremented on Peripheral Shift)
var _chunk_last_shift: Dictionary = {}   # Vector3i -> float (timestamp)
var _visited_chunks: Dictionary = {}     # Vector3i -> bool
var _pending_build: Array[Vector3i] = []
var _pending_set: Dictionary = {}

# Active ballast micro-flicker registry
var _flicker_entries: Array[Dictionary] = []

var _player: Node3D
var _camera: Camera3D
var _probe: ReflectionProbe
var _dust: GPUParticles3D
var _last_player_chunk := Vector3i(999999, 999999, 999999)
var _last_light_cull_pos := Vector3(1e9, 1e9, 1e9)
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

	# Synchronously build immediate core around OGLevel0 spawn so Frame 1 is 100% seamless
	for dy in range(-1, 2):
		var r := 2 if dy == 0 else 1
		for dx in range(-r, r + 1):
			for dz in range(-r, r + 1):
				var cc := Vector3i(start_chunk.x + dx, start_chunk.y + dy, start_chunk.z + dz)
				_build_chunk_now(cc)

	_queue_streaming_updates(start_chunk)
	_sync_player_atmosphere(start_chunk, true)
	_update_all_chunk_lights(start_chunk)


func _load_assets() -> void:
	_scn_floor = load("res://scenes/modules/mod_floor_240.tscn")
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
	_scn_corner_bumper = load("res://scenes/modules/mod_wall_og_corner_16.tscn")
	_scn_corner_corridor = load("res://scenes/modules/mod_wall_og_corridor_corner_16.tscn")
	_scn_corner_dropped = load("res://scenes/modules/mod_wall_og_dropped_corner_16.tscn")
	_scn_pillar_og = load("res://scenes/modules/mod_pillar_og_48.tscn")
	_scn_ceil_plain = load("res://scenes/modules/mod_ceiling_plain_240.tscn")
	_scn_ceil_lit = load("res://scenes/modules/mod_ceiling_og_lit_240.tscn")
	_scn_ceil_aged = load("res://scenes/modules/mod_ceiling_og_aged_240.tscn")
	_scn_ceil_unlit = load("res://scenes/modules/mod_ceiling_unlit_240.tscn")
	_scn_ceil_sag = load("res://scenes/modules/mod_ceiling_sag_240.tscn")
	_scn_ceil_vent = load("res://scenes/modules/mod_ceiling_og_vent_240.tscn")
	_scn_stairwell = load("res://scenes/modules/mod_stairwell_480.tscn")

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

	if chunk_changed or _player.global_position.distance_squared_to(_last_light_cull_pos) > 2.25:
		_update_all_chunk_lights(cur_chunk)

	# Keep dust motes gently centered on player's active floor volume
	if _dust:
		var floor_y := float(cur_chunk.y) * FLOOR_H
		_dust.global_position = Vector3(_player.global_position.x, floor_y + 1.50, _player.global_position.z)

	# Budgeted incremental chunk generation (zero frame-time hitches while walking)
	var built := 0
	while built < MAX_CHUNKS_PER_FRAME and not _pending_build.is_empty():
		var cc: Vector3i = _pending_build.pop_front()
		_pending_set.erase(cc)
		if _is_chunk_in_window(cc, cur_chunk):
			_build_chunk_now(cc)
			built += 1

	# Restrained out-of-sight far-distance Peripheral Shift
	if peripheral_shift_enabled:
		_shift_timer += delta
		if _shift_timer >= 3.8:
			_shift_timer = 0.0
			_try_peripheral_shift(cur_chunk)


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
		if immediate or _probe.global_position.distance_to(target) > 6.0:
			_probe.global_position = target
			_probe.update_mode = ReflectionProbe.UPDATE_ONCE


func _unload_chunk(cc: Vector3i) -> void:
	if not _loaded_chunks.has(cc):
		return
	var node: Node3D = _loaded_chunks[cc]
	_loaded_chunks.erase(cc)
	_chunk_lights.erase(cc)
	# Prune any registered flicker fixtures belonging to this chunk
	for i in range(_flicker_entries.size() - 1, -1, -1):
		if _flicker_entries[i]["chunk"] == cc:
			_flicker_entries.remove_at(i)
	if is_instance_valid(node):
		node.queue_free()


# ==============================================================================
# FLOOR-AWARE & STAIRWELL-AWARE LIGHT CULLING (ZERO SHADOW ATLAS OVERFLOW!)
# ==============================================================================
# Sealed multi-story slabs separate floors by 3.60m, well inside each troffer's
# 10.8m light sphere. Disabling lights on hidden adjacent floors (except active
# nearby stairwell shafts/vestibules) keeps frustum shadow casters far below the
# 148-slot shadow atlas limit -> 100% view-invariant shadows & zero light bleed!

func _collect_lights_recursive(node: Node, out_arr: Array[Light3D], skip_node: Node) -> void:
	if node == skip_node:
		return
	if node is Light3D:
		out_arr.append(node as Light3D)
	for ch in node.get_children():
		_collect_lights_recursive(ch, out_arr, skip_node)


func _register_and_cull_chunk_lights(cc: Vector3i, chunk_node: Node3D) -> void:
	var floor_lights: Array[Light3D] = []
	var stair_lights: Array[Light3D] = []
	var stair_node := chunk_node.get_node_or_null("Stairwell")
	_collect_lights_recursive(chunk_node, floor_lights, stair_node)
	if stair_node != null:
		_collect_lights_recursive(stair_node, stair_lights, null)
	_chunk_lights[cc] = {"floor": floor_lights, "stair": stair_lights}

	var p_pos := _player.global_position if _player != null else OG_START
	var pfy := _get_player_chunk().y
	_apply_chunk_light_cull(cc, p_pos, pfy)


func _apply_chunk_light_cull(cc: Vector3i, player_pos: Vector3, player_fy: int) -> void:
	if not _chunk_lights.has(cc):
		return
	var entry: Dictionary = _chunk_lights[cc]
	var c_xz := Vector2((float(cc.x) + 0.5) * CHUNK_SIZE, (float(cc.z) + 0.5) * CHUNK_SIZE)
	var dist_xz := c_xz.distance_to(Vector2(player_pos.x, player_pos.z))

	# 1. Floor ceiling troffers: active on player's floor within fade window (<=42m covers 36m fade + half-chunk);
	#    on fy +/- 1 ONLY for the immediate stairwell landing chunk when player is near/climbing that stairwell!
	var floor_on := false
	if cc.y == player_fy:
		floor_on = (dist_xz <= 42.0)
	elif cc.y == player_fy + 1:
		floor_on = (_has_stair_from_below(cc.x, cc.y, cc.z) and dist_xz <= 16.0)
	elif cc.y == player_fy - 1:
		floor_on = (_has_stair_up(cc.x, cc.y, cc.z) and dist_xz <= 16.0)

	var fl_arr: Array = entry["floor"]
	for l in fl_arr:
		var lt := l as Light3D
		if is_instance_valid(lt) and lt.visible != floor_on:
			lt.visible = floor_on

	# 2. Stairwell shaft lights (owned by lower floor chunk cc.y, spanning cc.y -> cc.y + 1):
	#    active whenever player is on either connected floor within 24m horizontally!
	var st_arr: Array = entry["stair"]
	if not st_arr.is_empty():
		var stair_on := ((cc.y == player_fy or cc.y == player_fy - 1) and dist_xz <= 24.0)
		for l in st_arr:
			var lt := l as Light3D
			if is_instance_valid(lt) and lt.visible != stair_on:
				lt.visible = stair_on


func _update_all_chunk_lights(player_chunk: Vector3i) -> void:
	var p_pos := _player.global_position if _player != null else OG_START
	_last_light_cull_pos = p_pos
	var pfy := player_chunk.y
	for key in _chunk_lights.keys():
		_apply_chunk_light_cull(key as Vector3i, p_pos, pfy)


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
## Returns Array[bool] of length 6 where true = SOLID wall, false = OPEN doorway/passage.
## Deterministic from edge coords only -> adjacent chunks ALWAYS match even after Peripheral Shift!
func _get_border_h_solid(cx: int, fy: int, cz: int) -> Array[bool]:
	# The low divider occupies columns 1 and 2. Both passages use even-border lanes.
	if fy == 0 and cx == 0 and cz == 0:
		return [false, true, true, false, true, true]

	var solid: Array[bool] = [true, true, true, true, true, true]
	# Strictly disjoint portal columns by parity of cz:
	#   even cz -> subsets of {0, 1, 3}
	#   odd  cz -> subsets of {2, 4, 5}
	# Because {0,1,3} and {2,4,5} are disjoint, straight sightlines can NEVER pierce 2+ chunk borders!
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
	# Strictly disjoint portal rows by parity of cx:
	#   even cx -> subsets of {0, 1, 3}
	#   odd  cx -> subsets of {2, 4, 5}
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
# CHUNK BUILDER (OG Hero Spawn + Procedural 55% Bay / 30% Corridor / 15% Chamber)
# ==============================================================================

func _build_chunk_now(cc: Vector3i) -> void:
	if _loaded_chunks.has(cc):
		_unload_chunk(cc)

	var chunk_node := Node3D.new()
	chunk_node.name = "Chunk_%d_%d_%d" % [cc.x, cc.y, cc.z]
	chunk_node.position = Vector3(float(cc.x) * CHUNK_SIZE, float(cc.y) * FLOOR_H, float(cc.z) * CHUNK_SIZE)
	_chunks_root.add_child(chunk_node)
	_loaded_chunks[cc] = chunk_node

	if cc == Vector3i.ZERO or cc == OG_BACK_BAY:
		_populate_og_spawn_chunk(chunk_node, cc)
	else:
		_populate_procedural_chunk(chunk_node, cc)

	_register_and_cull_chunk_lights(cc, chunk_node)


func _make_edge_grid(w: int, h: int, fill_val: int) -> Array:
	var grid: Array = []
	for x in range(w):
		var col: Array[int] = []
		col.resize(h)
		col.fill(fill_val)
		grid.append(col)
	return grid


func _populate_og_spawn_chunk(root: Node3D, cc: Vector3i) -> void:
	# OGLevel0.jpg (https://backrooms-wiki.wikidot.com/level-0). The camera sees
	# through the opening at z=10.44, past the divider at z=0 to the wall at z=-7.2.
	var h_style := _make_edge_grid(CHUNK_CELLS, CHUNK_CELLS + 1, WallStyle.NONE)
	var h_pat := _make_edge_grid(CHUNK_CELLS, CHUNK_CELLS + 1, WallPattern.PLAIN)
	var h_out := _make_edge_grid(CHUNK_CELLS, CHUNK_CELLS + 1, 0)
	var v_style := _make_edge_grid(CHUNK_CELLS + 1, CHUNK_CELLS, WallStyle.NONE)
	var v_pat := _make_edge_grid(CHUNK_CELLS + 1, CHUNK_CELLS, WallPattern.PLAIN)
	var v_out := _make_edge_grid(CHUNK_CELLS + 1, CHUNK_CELLS, 0)

	# As in procedural chunks, only the north and west edges belong to us.
	var north := _get_border_h_solid(cc.x, cc.y, cc.z)
	var west := _get_border_v_solid(cc.x, cc.y, cc.z)
	for i in range(CHUNK_CELLS):
		if north[i]:
			h_style[i][0] = WallStyle.CORRIDOR
		if west[i]:
			v_style[0][i] = WallStyle.CORRIDOR

	var ceil_modes := {}
	var fitted_bays: Dictionary[Vector2i, Node3D] = {}
	if cc == Vector3i.ZERO:
		# Two free-standing partitions. Leave room to walk around either outside end.
		_og_wall(root, Vector2(1.82, 10.46), Vector2(6.94, 10.46), WallStyle.BUMPER, WallPattern.DOTS)
		_og_wall(root, Vector2(8.66, 10.44), Vector2(12.58, 10.44), WallStyle.CLEAN, WallPattern.ARROW, true, true, 0.55)

		# Replace the two solid bays with a full-height return and a low retail
		# divider. The shared passage remains on the right, in column 3.
		h_style[1][0] = WallStyle.NONE
		h_style[2][0] = WallStyle.NONE
		const RETURN_X := 3.55
		const JOINT := Vector2(RETURN_X + HALF_WALL, 0)
		_og_wall(root, Vector2(2.24, 0), JOINT, WallStyle.CORRIDOR, WallPattern.PLAIN, true, false)
		_og_wall(root, Vector2(RETURN_X, HALF_WALL), Vector2(RETURN_X, 3.30), WallStyle.CORRIDOR, WallPattern.PLAIN, false)
		_og_wall(root, JOINT, Vector2(3 * CELL, 0), WallStyle.DROPPED, WallPattern.STRIPES, false)
		for z in [1, 2]:
			v_style[5][z] = WallStyle.BUMPER
			v_pat[5][z] = WallPattern.ARROW

		# Row at x=6.60 m. The off-axis light behind the opening picks up both jambs.
		fitted_bays[Vector2i(2, 2)] = _og_ceiling(21.0, ^"Tile_1_1")
		fitted_bays[Vector2i(2, 1)] = _og_ceiling(10.5, ^"Tile_2_1")
		fitted_bays[Vector2i(2, 0)] = _og_ceiling(2.5, ^"Tile_2_1")
		fitted_bays[Vector2i(3, 5)] = _og_ceiling(18.0)
		ceil_modes[Vector2i(3, 2)] = "vent"
		ceil_modes[Vector2i(0, 3)] = "aged"
		ceil_modes[Vector2i(4, 1)] = "lit"
	else:
		# The back wall has a passage at each end. Keep the sightline through
		# the right-hand gap clear of random pillars, outlets and stairwells.
		for x in range(1, 5):
			h_style[x][3] = WallStyle.CORRIDOR
		v_style[2][1] = WallStyle.BUMPER
		v_pat[2][1] = WallPattern.DOTS
		# The fourth diffuser clears the divider. Two recessed fixtures light
		# the back wall from outside the opening's sightline.
		fitted_bays[Vector2i(2, 4)] = _og_ceiling(13.0, ^"Tile_0_1")
		fitted_bays[Vector2i(2, 3)] = _og_ceiling(14.0)
		fitted_bays[Vector2i(4, 4)] = _og_ceiling(20.0)
		ceil_modes[Vector2i(1, 1)] = "lit"
		ceil_modes[Vector2i(4, 1)] = "aged"
		ceil_modes[Vector2i(0, 4)] = "lit"
		ceil_modes[Vector2i(5, 4)] = "lit"

	_instantiate_chunk_geometry(root, cc, h_style, h_pat, h_out, v_style, v_pat, v_out,
			{}, ceil_modes, {}, false, fitted_bays)


# Replace one full 60x120 tile for the transverse row. The original grid,
# plenum, light pair, shadows, distance fades and chunk culling stay intact.
func _og_ceiling(energy: float, slot := NodePath()) -> Node3D:
	var bay: Node3D
	if slot.is_empty():
		bay = _scn_ceil_lit.instantiate()
	else:
		bay = _scn_ceil_plain.instantiate()
		bay.rotation_degrees.y = 90.0
		var tile := bay.get_node(slot) as Node3D
		var fixture := OG_TROFFER.instantiate() as Node3D
		fixture.name = "Troffer"
		fixture.position = Vector3(tile.position.x, 0.002, tile.position.z)
		tile.free()
		bay.add_child(fixture)

	# Match the cooler light on the photographed walls locally, without
	# changing ambient light, exposure or the random fixtures elsewhere.
	var area := bay.get_node("Troffer/FluorescentAreaLight") as AreaLight3D
	var bounce := bay.get_node("Troffer/FluorescentBounceLight") as OmniLight3D
	area.light_energy = energy
	area.light_color = Color(0.90, 0.995, 0.94)
	area.light_volumetric_fog_energy = 0.18
	bounce.light_energy = 0.95 if slot.is_empty() else minf(0.68, energy * 0.09)
	var diffuser := _find_first_mesh_instance(bay.get_node("Troffer/PrismaticDiffuser"))
	diffuser.set_instance_shader_parameter("inst_flicker", 0.64)
	return bay


# The photographed partitions stop between structural grid lines. Use the kit's
# chamfered caps at exposed ends and trim only the length of the last panel.
func _og_wall(root: Node3D, start: Vector2, finish: Vector2, style: int, pat: int,
		cap_start := true, cap_end := true, outlet_offset := -1.0) -> void:
	var run := Node3D.new()
	run.position = Vector3(start.x, 0, start.y)
	run.rotation.y = -(finish - start).angle()
	root.add_child(run)

	var length := start.distance_to(finish)
	var cursor := 0.0
	if cap_start:
		var first := _spawn_endcap(style, pat)
		first.position.x = HALF_WALL
		first.rotation.y = PI
		run.add_child(first)
		cursor = HALF_WALL
	if cap_end:
		length -= HALF_WALL
		var last := _spawn_endcap(style, pat)
		last.position.x = length
		run.add_child(last)

	while length - cursor > 0.001:
		var width := minf(CELL, length - cursor)
		var outlet := outlet_offset >= cursor and outlet_offset < cursor + width
		var panel := _spawn_wall_segment(style, pat, outlet)
		panel.position.x = cursor + width * 0.5
		if outlet:
			panel.get_node("OutletModel").position.x = outlet_offset - panel.position.x
		_fit_wall_panel(panel, width)
		run.add_child(panel)
		cursor += width

	# Keep the print continuous over cut panels and their separate end caps.
	var paper_width := 1.2
	if pat == WallPattern.ARROW:
		paper_width = 0.80
	elif pat == WallPattern.STRIPES:
		paper_width = 2.1
	for model in run.find_children("*Model", "Node3D", true, false):
		if model.name == &"WallModel" or model.name == &"EndcapModel":
			var surface := _find_first_mesh_instance(model)
			surface.set_instance_shader_parameter("paper_width_m", paper_width)
			if pat == WallPattern.ARROW or pat == WallPattern.STRIPES:
				surface.set_instance_shader_parameter("print_contrast", 1.9)


func _populate_procedural_chunk(root: Node3D, cc: Vector3i) -> void:
	var epoch: int = int(_chunk_epochs.get(cc, 0))
	var s := _hash_int(world_seed, cc.x, cc.y, cc.z, epoch * 31 + 17)
	var _zone := _get_chunk_zone(cc.x, cc.y, cc.z) # Reserved hook for future structural variations

	var stair_up := _has_stair_up(cc.x, cc.y, cc.z)
	var stair_below := _has_stair_from_below(cc.x, cc.y, cc.z)
	var has_stair := stair_up or stair_below

	var h_style := _make_edge_grid(CHUNK_CELLS, CHUNK_CELLS + 1, WallStyle.NONE)
	var h_pat := _make_edge_grid(CHUNK_CELLS, CHUNK_CELLS + 1, WallPattern.ARROW)
	var h_out := _make_edge_grid(CHUNK_CELLS, CHUNK_CELLS + 1, 0)
	var v_style := _make_edge_grid(CHUNK_CELLS + 1, CHUNK_CELLS, WallStyle.NONE)
	var v_pat := _make_edge_grid(CHUNK_CELLS + 1, CHUNK_CELLS, WallPattern.ARROW)
	var v_out := _make_edge_grid(CHUNK_CELLS + 1, CHUNK_CELLS, 0)

	# 1. Macro archetype roll: 55% OG Retail Bay, 30% Offset Corridors, 15% Cramped Chambers
	var arch_roll := _hash_f(s, 1, 2, 3)
	var arch := Archetype.BAY
	if has_stair:
		arch = Archetype.BAY
	elif arch_roll >= 0.85:
		arch = Archetype.CHAMBER
	elif arch_roll >= 0.55:
		arch = Archetype.CORRIDOR

	# Coherent regional wallpaper palette (2 dominant wallpapers per chunk so walls contrast like OGLevel0!)
	var wp_primary := _pick_og_wallpaper(_hash_f(s, 10, 11, 12))
	var wp_secondary := _pick_og_wallpaper(_hash_f(s, 13, 14, 15))
	var wp_divider := _pick_og_wallpaper(_hash_f(s, 16, 17, 18))

	# 2. Populate deterministic shared border walls (NEVER altered by Peripheral Shift)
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

	# 3. Reserve 2x2 stairwell shaft (cells 2..3, 2..3) and collect mandatory connectivity anchor cells
	var skip_cells := {}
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
		# Guarantee unobstructed walkable vestibule immediately outside stairwell doorway!
		if stair_up:
			anchors.append(Vector2i(2, 4))
			var sw := _scn_stairwell.instantiate() as Node3D
			sw.name = "Stairwell"
			sw.position = Vector3(3.0 * CELL, 0.0, 3.0 * CELL)
			_apply_wallpaper_override(sw, wp_primary, true)
			root.add_child(sw)
		if stair_below:
			anchors.append(Vector2i(3, 4))

	# 4. Generate interior walls per archetype (with BFS guarantee that ALL portals stay connected!)
	if has_stair:
		# Around a stairwell, keep a spacious lobby with 1-2 short staggered sightline baffles on perimeter
		_try_place_wall_run(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, true, 0, 2, 2, WallStyle.BUMPER, wp_divider, s + 41)
		_try_place_wall_run(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, true, 4, 2, 2, WallStyle.DROPPED, wp_secondary, s + 42)
	elif arch == Archetype.BAY:
		# OG Retail Open Bay: staggered free-standing baffles + slightly dropped dividers breaking long sightlines!
		var b_count := 2 + (_hash_int(s, 50, 51, 52) % 3)
		for bi in range(b_count):
			var horiz := ((bi + (_hash_int(s, bi, 53, 54) % 2)) % 2 == 0)
			var use_dropped := (_hash_f(s, bi, 55, 56) < 0.38)
			var st := WallStyle.DROPPED if use_dropped else WallStyle.BUMPER
			var pat := wp_divider if (bi % 2 == 0) else wp_secondary
			if horiz:
				var lz := 1 + (_hash_int(s, bi, 57, 58) % 4) # 1..4
				var lx := 1 + (_hash_int(s, bi, 59, 60) % 3) # 1..3
				var ln := 2 + (_hash_int(s, bi, 61, 62) % 2) # 2..3 cells (4.8m - 7.2m baffle)
				_try_place_wall_run(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, true, lx, lz, mini(ln, CHUNK_CELLS - 1 - lx), st, pat, s + bi * 19)
			else:
				var lx := 1 + (_hash_int(s, bi, 63, 64) % 4)
				var lz := 1 + (_hash_int(s, bi, 65, 66) % 3)
				var ln := 2 + (_hash_int(s, bi, 67, 68) % 2)
				_try_place_wall_run(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, false, lx, lz, mini(ln, CHUNK_CELLS - 1 - lz), st, pat, s + bi * 23)
		# Guarantee a central sightline-breaking divider across middle of open bay
		var mid_horiz := (_hash_int(s, 70, 71, 72) % 2 == 0)
		var mid_st := WallStyle.DROPPED if _hash_f(s, 73, 74, 75) < 0.45 else WallStyle.BUMPER
		if mid_horiz:
			_try_place_wall_run(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, true, 2, 3, 2, mid_st, wp_divider, s + 91)
		else:
			_try_place_wall_run(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, false, 3, 2, 2, mid_st, wp_divider, s + 92)

	elif arch == Archetype.CORRIDOR:
		# Offset hallways (1-2 cells wide) with jogs and recessed alcoves (never dead-straight >28m!)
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
		# Add 2 perpendicular jog baffles inside corridors to break straight sightlines
		for j in range(2):
			var jx := 1 + (_hash_int(s, j, 86, 87) % 4)
			var jz := 1 + (_hash_int(s, j, 88, 89) % 4)
			_try_place_single_wall(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, not major_h, jx, jz, WallStyle.BUMPER, wp_divider, s + 140 + j)

	else:
		# Archetype.CHAMBER: Cramped interconnected rooms & occasional dead-end alcoves
		for gx in [2, 4]:
			for lz in range(CHUNK_CELLS):
				if _hash_f(s, gx, lz, 95) < 0.72:
					_try_place_single_wall(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, false, gx, lz, WallStyle.CORRIDOR if _hash_f(s, gx, lz, 96) < 0.5 else WallStyle.BUMPER, wp_primary if gx == 2 else wp_secondary, s + gx * 13 + lz)
		for gz in [2, 4]:
			for lx in range(CHUNK_CELLS):
				if _hash_f(s, lx, gz, 97) < 0.72:
					_try_place_single_wall(h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, anchors, true, lx, gz, WallStyle.BUMPER, wp_divider if gz == 2 else wp_secondary, s + lx * 17 + gz)

	# 5. Ultra-rare "Flickering Exit Wall" anomaly (~1.8% of non-spawn chunks: 1 full-height interior wall!)
	if _hash_f(s, 901, 902, 903) < 0.018:
		_mark_one_flickering_wall(h_style, h_pat, v_style, v_pat, s)

	# 6. Sparse isolated OG structural columns (1-2 in retail bays; strictly distinct from Pillar Variation!)
	if arch == Archetype.BAY and not has_stair and _hash_f(s, 110, 111, 112) < 0.52:
		var p_cnt := 1 + (_hash_int(s, 113, 114, 115) % 2)
		for pi in range(p_cnt):
			var px := 1 + (_hash_int(s, pi, 116, 117) % 4)
			var pz := 1 + (_hash_int(s, pi, 118, 119) % 4)
			# Ensure pillar sits inside open floor away from immediate wall overlap
			if h_style[px][pz] == WallStyle.NONE and h_style[px][pz + 1] == WallStyle.NONE and v_style[px][pz] == WallStyle.NONE and v_style[px + 1][pz] == WallStyle.NONE:
				var pil := _scn_pillar_og.instantiate() as Node3D
				pil.position = Vector3((float(px) + 0.5) * CELL, 0.0, (float(pz) + 0.5) * CELL)
				_apply_wallpaper_override(pil, wp_primary, false)
				root.add_child(pil)

	# 7. Axis-aligned commercial linear troffer rows (~20% active density: rich light pools & readable moody shadow alcoves!)
	var ceil_modes := {}
	var ceil_rots := {}
	var light_axis_x := (_hash_int(s, 210, 211, 212) % 2 == 0)
	var row_offset := _hash_int(s, 213, 214, 215) % 2
	var tube_rot := 90.0 if light_axis_x else 0.0

	for lx in range(CHUNK_CELLS):
		for lz in range(CHUNK_CELLS):
			var cell_key := Vector2i(lx, lz)
			if skip_cells.has(cell_key):
				continue
			# Balanced commercial grid cadence (~4.8m between rows, 2-3 lit fixtures per row)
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
				ceil_rots[cell_key] = tube_rot
			else:
				var dr := _hash_f(s, lx, lz, 402)
				if dr < 0.085:
					ceil_modes[cell_key] = "vent"
					ceil_rots[cell_key] = float((_hash_int(s, lx, lz, 403) % 4) * 90)
				elif dr < 0.14:
					ceil_modes[cell_key] = "sag"
					ceil_rots[cell_key] = float((_hash_int(s, lx, lz, 404) % 4) * 90)

	# Ensure stairwell lobby entries (both lower & upper floors) always have an overhead troffer framing the doorway!
	if stair_up:
		ceil_modes[Vector2i(2, 4)] = "lit"
		ceil_rots[Vector2i(2, 4)] = 90.0
	if stair_below:
		ceil_modes[Vector2i(3, 4)] = "lit"
		ceil_rots[Vector2i(3, 4)] = 90.0

	_instantiate_chunk_geometry(root, cc, h_style, h_pat, h_out, v_style, v_pat, v_out, skip_cells, ceil_modes, ceil_rots, true)


func _pick_og_wallpaper(r: float) -> int:
	if r < 0.38:
		return WallPattern.ARROW
	elif r < 0.62:
		return WallPattern.DOTS
	elif r < 0.82:
		return WallPattern.STRIPES
	return WallPattern.PLAIN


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
		# Never collide with stairwell footprint or its doorway cells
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
		# North (cur.y > 0)
		if cur.y > 0 and h_style[cur.x][cur.y] == WallStyle.NONE:
			var n := Vector2i(cur.x, cur.y - 1)
			var idx := n.y * CHUNK_CELLS + n.x
			if not visited[idx] and not skip_cells.has(n):
				visited[idx] = true
				queue.append(n)
		# South (cur.y < CHUNK_CELLS - 1)
		if cur.y < CHUNK_CELLS - 1 and h_style[cur.x][cur.y + 1] == WallStyle.NONE:
			var s_c := Vector2i(cur.x, cur.y + 1)
			var idx := s_c.y * CHUNK_CELLS + s_c.x
			if not visited[idx] and not skip_cells.has(s_c):
				visited[idx] = true
				queue.append(s_c)
		# West (cur.x > 0)
		if cur.x > 0 and v_style[cur.x][cur.y] == WallStyle.NONE:
			var w := Vector2i(cur.x - 1, cur.y)
			var idx := w.y * CHUNK_CELLS + w.x
			if not visited[idx] and not skip_cells.has(w):
				visited[idx] = true
				queue.append(w)
		# East (cur.x < CHUNK_CELLS - 1)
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
# INSTANTIATE FLOORS, CEILINGS, WALLS, ENDCAPS & EXACT 16cm L-CORNERS
# ==============================================================================

func _instantiate_chunk_geometry(
	root: Node3D, cc: Vector3i,
	h_style: Array, h_pat: Array, h_out: Array,
	v_style: Array, v_pat: Array, v_out: Array,
	skip_cells: Dictionary, ceil_modes: Dictionary, ceil_rots: Dictionary,
	allow_flicker_roll: bool, fitted_bays: Dictionary = {}
) -> void:
	# 1. Floors & Ceilings (6x6 grid minus any 2x2 stairwell cutout)
	for lx in range(CHUNK_CELLS):
		for lz in range(CHUNK_CELLS):
			var key := Vector2i(lx, lz)
			if skip_cells.has(key):
				continue
			var cx_pos := (float(lx) + 0.5) * CELL
			var cz_pos := (float(lz) + 0.5) * CELL

			var fl := _scn_floor.instantiate() as Node3D
			fl.position = Vector3(cx_pos, 0.0, cz_pos)
			root.add_child(fl)

			var mode: String = ceil_modes.get(key, "plain")
			var scn_c: PackedScene = _scn_ceil_plain
			match mode:
				"lit":
					scn_c = _scn_ceil_lit
				"aged":
					scn_c = _scn_ceil_aged
				"unlit":
					scn_c = _scn_ceil_unlit
				"sag":
					scn_c = _scn_ceil_sag
				"vent":
					scn_c = _scn_ceil_vent
			var cb := fitted_bays.get(key) as Node3D
			if cb == null:
				cb = scn_c.instantiate()
				cb.rotation_degrees.y = float(ceil_rots.get(key, 0.0))
			cb.position = Vector3(cx_pos, H, cz_pos)
			root.add_child(cb)

			if mode == "lit" or mode == "aged":
				_configure_troffer_variation(cb, cc, lx, lz, mode == "aged", allow_flicker_roll)

	# The stairwell shell fills the corners of its footprint on BOTH floors,
	# even when the stairwell instance belongs to the chunk below.
	var occupied: Dictionary[Vector2i, bool] = {}
	for cell: Vector2i in skip_cells:
		for offset in [Vector2i.ZERO, Vector2i.RIGHT, Vector2i.DOWN, Vector2i.ONE]:
			occupied[cell + offset] = true

	# At an east/south doorway the neighbor owns the jamb or L-corner.
	# Its border mask is available even when that chunk isn't loaded yet.
	# The four chunk corners are resolved separately by the vertex pass.
	for i in range(1, CHUNK_CELLS):
		if (v_style[CHUNK_CELLS][i - 1] == WallStyle.NONE) != (v_style[CHUNK_CELLS][i] == WallStyle.NONE):
			occupied[Vector2i(CHUNK_CELLS, i)] = true
		if (h_style[i - 1][CHUNK_CELLS] == WallStyle.NONE) != (h_style[i][CHUNK_CELLS] == WallStyle.NONE):
			occupied[Vector2i(i, CHUNK_CELLS)] = true

	# 2-3. Grid walls. Only the north and west borders belong to this chunk.
	for lx in range(CHUNK_CELLS):
		for lz in range(CHUNK_CELLS):
			var start := Vector2i(lx, lz)
			if h_style[lx][lz] != WallStyle.NONE:
				var panel := _spawn_wall_segment(h_style[lx][lz], h_pat[lx][lz], h_out[lx][lz] == 1)
				_place_grid_wall(root, panel, start, Vector2i.RIGHT, occupied)
			if v_style[lx][lz] != WallStyle.NONE:
				var panel := _spawn_wall_segment(v_style[lx][lz], v_pat[lx][lz], v_out[lx][lz] == 1)
				_place_grid_wall(root, panel, start, Vector2i.DOWN, occupied)

	# 4. Vertices (vx in 0..CHUNK_CELLS-1, vz in 0..CHUNK_CELLS-1): exact Endcaps & 16cm L-Corners!
	# Query neighbor border arrays for vx=0 or vz=0 so vertices on chunk borders are 100% consistent.
	var prev_north_h: Array[bool] = _get_border_h_solid(cc.x - 1, cc.y, cc.z)
	var prev_west_v: Array[bool] = _get_border_v_solid(cc.x, cc.y, cc.z - 1)

	for vx in range(CHUNK_CELLS):
		for vz in range(CHUNK_CELLS):
			if occupied.has(Vector2i(vx, vz)):
				continue
			# Incident edges around vertex (vx, vz):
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
				# Crisp chamfered doorway jamb / free wall endcap!
				if has_w:
					var ec := _spawn_endcap(st_w, pat_w)
					ec.position = vpos
					ec.rotation_degrees = Vector3(0.0, 0.0, 0.0)    # +X
					root.add_child(ec)
				elif has_e:
					var ec := _spawn_endcap(st_e, pat_e)
					ec.position = vpos
					ec.rotation_degrees = Vector3(0.0, 180.0, 0.0)  # -X
					root.add_child(ec)
				elif has_n:
					var ec := _spawn_endcap(st_n, pat_n)
					ec.position = vpos
					ec.rotation_degrees = Vector3(0.0, -90.0, 0.0)  # +Z
					root.add_child(ec)
				elif has_s:
					var ec := _spawn_endcap(st_s, pat_s)
					ec.position = vpos
					ec.rotation_degrees = Vector3(0.0, 90.0, 0.0)   # -Z
					root.add_child(ec)

			elif deg == 2:
				# L-Corner (two perpendicular walls): place exact 16cm x 16cm outside quadrant corner!
				# Zero overlap, zero Z-fighting, 5mm chamfered outside corner, airtight plenum seal!
				if has_e and has_s:
					var c16 := _spawn_corner16(_merge_corner_style(st_e, st_s), pat_e)
					c16.position = vpos
					c16.rotation_degrees = Vector3(0.0, 180.0, 0.0) # fills (-X, -Z)
					root.add_child(c16)
				elif has_w and has_s:
					var c16 := _spawn_corner16(_merge_corner_style(st_w, st_s), pat_w)
					c16.position = vpos
					c16.rotation_degrees = Vector3(0.0, 90.0, 0.0)  # fills (+X, -Z)
					root.add_child(c16)
				elif has_e and has_n:
					var c16 := _spawn_corner16(_merge_corner_style(st_e, st_n), pat_e)
					c16.position = vpos
					c16.rotation_degrees = Vector3(0.0, -90.0, 0.0) # fills (-X, +Z)
					root.add_child(c16)
				elif has_w and has_n:
					var c16 := _spawn_corner16(_merge_corner_style(st_w, st_n), pat_w)
					c16.position = vpos
					c16.rotation_degrees = Vector3(0.0, 0.0, 0.0)   # fills (+X, +Z)
					root.add_child(c16)


func _place_grid_wall(root: Node3D, panel: Node3D, start: Vector2i, direction: Vector2i,
		occupied: Dictionary[Vector2i, bool]) -> void:
	# Trim only the occupied end so the other end stays on its original joint.
	var inset_a := HALF_WALL if occupied.has(start) else 0.0
	var inset_b := HALF_WALL if occupied.has(start + direction) else 0.0
	var width := CELL - inset_a - inset_b
	var center := Vector2(start) * CELL + Vector2(direction) * (inset_a + width * 0.5)
	panel.position = Vector3(center.x, 0.0, center.y)
	if direction == Vector2i.DOWN:
		panel.rotation.y = PI * 0.5
	_fit_wall_panel(panel, width)
	root.add_child(panel)


func _fit_wall_panel(panel: Node3D, width: float) -> void:
	if width >= CELL - 0.001:
		return
	panel.get_node("WallModel").scale.x = width / CELL
	panel.get_node("FloorContactAO").scale.x = width / CELL
	# Jolt bodies stay unscaled. The PackedScene's shared shape must remain 2.4 m.
	var collider := panel.get_node("WallCollider/CollisionShape3D") as CollisionShape3D
	var box := collider.shape.duplicate() as BoxShape3D
	box.size.x = width
	collider.shape = box


func _merge_corner_style(st_a: int, st_b: int) -> int:
	if st_a == WallStyle.DROPPED and st_b == WallStyle.DROPPED:
		return WallStyle.DROPPED
	if st_a == WallStyle.CORRIDOR or st_b == WallStyle.CORRIDOR:
		return WallStyle.CORRIDOR
	return WallStyle.BUMPER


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


func _spawn_corner16(style: int, pat: int) -> Node3D:
	var scn: PackedScene
	var has_base := false
	match style:
		WallStyle.CORRIDOR:
			scn = _scn_corner_corridor
			has_base = true
		WallStyle.DROPPED:
			scn = _scn_corner_dropped
			has_base = false
		_:
			scn = _scn_corner_bumper
			has_base = false
	var inst := scn.instantiate() as Node3D
	_apply_wallpaper_override(inst, pat, has_base)
	return inst


func _apply_wallpaper_override(node: Node, pat: int, has_baseboard: bool) -> void:
	var target_mat: Material
	if pat == WallPattern.FLICKER:
		target_mat = _mat_flicker
	else:
		var idx := clampi(pat, 0, 3)
		target_mat = _wp_mats_base[idx] if has_baseboard else _wp_mats_direct[idx]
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
# SUBTLE FLUORESCENT AGE VARIANCE & ~4% REALISTIC BALLAST MICRO-FLICKER
# ==============================================================================

func _configure_troffer_variation(ceil_bay: Node3D, cc: Vector3i, lx: int, lz: int, is_aged: bool, allow_flicker: bool) -> void:
	var troffer := ceil_bay.get_node_or_null("Troffer")
	if troffer == null:
		return
	var area := troffer.get_node_or_null("FluorescentAreaLight") as AreaLight3D
	var bounce := troffer.get_node_or_null("FluorescentBounceLight") as OmniLight3D
	var diffuser_root := troffer.get_node_or_null("PrismaticDiffuser")
	var diffuser_mi := _find_first_mesh_instance(diffuser_root)

	# Subtle individual tube aging color/brightness jitter (+/- 5%)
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
	if area:
		area.light_energy *= lum_mult
		area.light_color = Color(
			clampf(area.light_color.r * tint_vec.x, 0.0, 1.0),
			clampf(area.light_color.g * tint_vec.y, 0.0, 1.0),
			clampf(area.light_color.b * tint_vec.z, 0.0, 1.0),
			1.0
		)
	if bounce:
		bounce.light_energy *= lum_mult

	# ~4% realistic cold-cathode ballast micro-flicker (slightly higher on aged fixtures)
	if allow_flicker:
		var f_chance := 0.14 if is_aged else 0.038
		if _hash_f(world_seed, cc.x * 11 + lx, cc.y * 17, cc.z * 11 + lz, 809) < f_chance:
			var init_wait := 3.5 + _hash_f(world_seed, lx, lz, cc.x, 811) * 14.0
			_flicker_entries.append({
				"chunk": cc,
				"diffuser": diffuser_mi,
				"area": area,
				"bounce": bounce,
				"base_area": area.light_energy if area else 0.0,
				"base_bounce": bounce.light_energy if bounce else 0.0,
				"base_lum": lum_mult,
				"timer": 0.0,
				"next_event": init_wait,
				"phase": 0, # 0=steady, 1=dip1, 2=recover_brief, 3=dip2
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
		var area: AreaLight3D = e["area"]
		if not is_instance_valid(area):
			_flicker_entries.remove_at(i)
			continue
		if not area.visible:
			continue

		e["timer"] = float(e["timer"]) + delta
		if float(e["timer"]) < float(e["next_event"]):
			continue

		e["timer"] = 0.0
		var phase: int = int(e["phase"])
		var s: int = int(e["seed"]) + int(_elapsed * 37.0)
		var mult := 1.0

		if phase == 0:
			# Begin brief cold-cathode ballast dip
			e["phase"] = 1
			e["next_event"] = 0.045 + _hash_f(s, 1, 2, 3) * 0.065
			mult = 0.22 + _hash_f(s, 4, 5, 6) * 0.28
		elif phase == 1:
			# Brief partial recovery (55% chance of double-stutter)
			if _hash_f(s, 7, 8, 9) < 0.55:
				e["phase"] = 2
				e["next_event"] = 0.04 + _hash_f(s, 10, 11, 12) * 0.055
				mult = 0.78 + _hash_f(s, 13, 14, 15) * 0.18
			else:
				e["phase"] = 0
				e["next_event"] = 5.0 + _hash_f(s, 16, 17, 18) * 15.0
				mult = 1.0
		elif phase == 2:
			# Second quick stutter dip
			e["phase"] = 3
			e["next_event"] = 0.035 + _hash_f(s, 19, 20, 21) * 0.06
			mult = 0.18 + _hash_f(s, 22, 23, 24) * 0.25
		else:
			# Settle back to steady glow for 6..20 seconds
			e["phase"] = 0
			e["next_event"] = 6.0 + _hash_f(s, 25, 26, 27) * 14.0
			mult = 1.0

		var diffuser: MeshInstance3D = e["diffuser"]
		var bounce: OmniLight3D = e["bounce"]
		area.light_energy = float(e["base_area"]) * mult
		if is_instance_valid(bounce):
			bounce.light_energy = float(e["base_bounce"]) * mult
		if is_instance_valid(diffuser):
			diffuser.set_instance_shader_parameter("inst_flicker", float(e["base_lum"]) * mult)
