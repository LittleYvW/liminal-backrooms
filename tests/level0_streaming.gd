extends SceneTree

## GPU regression for angle-dependent black frames after long-distance streaming.
## godot --path . --resolution 640x360 --script res://tests/level0_streaming.gd

const Level0World := preload("res://scripts/level0_world.gd")
const CHUNKS := 96
const FRAMES_PER_CHUNK := Level0World.CHUNK_CELLS * 2


class ErrorMonitor extends Logger:
	var failed := false

	func _log_error(_function: String, _file: String, _line: int, _code: String,
			_rationale: String, _editor_notify: bool, error_type: int,
			_script_backtraces: Array[ScriptBacktrace]) -> void:
		if error_type != ERROR_TYPE_WARNING:
			failed = true


func _initialize() -> void:
	_run.call_deferred()


func _run() -> void:
	if RenderingServer.get_rendering_device() == null or RenderingServer.get_current_rendering_driver_name() != "d3d12":
		printerr("The Level 0 descriptor heap test requires Windows D3D12 and a real viewport.")
		quit(2)
		return

	var monitor := ErrorMonitor.new()
	OS.add_logger(monitor)
	var scene := preload("res://scenes/main/level0_infinite.tscn").instantiate()
	var player := scene.get_node("Player") as CharacterBody3D
	var camera := player.get_node("CameraPivot/Camera3D") as Camera3D
	var world := scene.get_node("Level0World") as Level0World
	# Move the camera on a repeatable path without physics, mouse capture or random room shifts.
	player.set_script(null)
	player.rotation = Vector3.ZERO
	world.peripheral_shift_enabled = false
	root.add_child(scene)
	while not world._pending_build.is_empty():
		await RenderingServer.frame_post_draw

	# The outer column is clear of pillars and stairs. Sample a quarter cell
	# either side of each cell center so the camera never lands inside a wall.
	var step := Level0World.CELL * 0.5
	var start := Vector3(step, 0.0, Level0World.CHUNK_SIZE - step * 0.5)
	for i in range(1, CHUNKS * FRAMES_PER_CHUNK + 1):
		# Sweep the view during streaming, including frames that update the reflection probe.
		var chunks := float(i) / FRAMES_PER_CHUNK
		player.position = start + Vector3.FORWARD * (i * step)
		var pitch := 14.0 * sin(chunks * 3.525) - 4.0
		camera.rotation_degrees = Vector3(pitch, fmod(chunks * 270.0, 360.0), 0.0)
		await RenderingServer.frame_post_draw
		var frame := root.get_texture().get_image()
		if monitor.failed or frame == null or frame.is_empty() or _is_black(frame):
			printerr("Render failure at frame %d, position %s, rotation %s" % [
				i, player.position, camera.rotation_degrees])
			OS.remove_logger(monitor)
			quit(1)
			return
	OS.remove_logger(monitor)
	print("Level 0 D3D12 streaming passed (%d frames)." % (CHUNKS * FRAMES_PER_CHUNK))
	quit()


func _is_black(frame: Image) -> bool:
	# Dark alcoves still have nonzero color. Ignore the viewport's alpha channel.
	frame.convert(Image.FORMAT_RGB8)
	var rgb := frame.get_data()
	return rgb.count(0) == rgb.size()
