extends SceneTree

## Check the real opening scene without depending on a GPU or a reference JPEG.
## godot --headless --path . --fixed-fps 60 --script res://tests/level0_opening.gd

const Level0World := preload("res://scripts/level0_world.gd")
const FRAME := Vector2(640, 480)
var _failed := false


func _initialize() -> void:
	_run.call_deferred()


func _check(ok: bool, message: String) -> void:
	if not ok:
		push_error(message)
		_failed = true


func _check_crop(camera: Camera3D, world: Level0World) -> void:
	var size := camera.get_viewport().get_visible_rect().size
	var points := {"EndcapModel": [], "OutletModel": [], "PrismaticDiffuser": []}
	for cc in [Vector3i.ZERO, Level0World.OG_BACK_BAY]:
		var chunk: Node3D = world._loaded_chunks[cc]
		for kind in points:
			for model: Node3D in chunk.find_children(kind, "Node3D", true, false):
				var positions := [model.global_position]
				if kind == "EndcapModel":
					var half := Level0World.HALF_WALL
					positions = [model.to_global(Vector3(half, 0, half)), model.to_global(Vector3(half, 0, -half))]
				for pos in positions:
					var centered := camera.unproject_position(pos) - size * 0.5
					points[kind].append(FRAME * 0.5 + centered * FRAME.y / size.y)

	# Pixel coordinates in OGLevel0.jpg, measured from the top left.
	var targets := {
		"EndcapModel": [Vector2(96, 394), Vector2(379, 424), Vector2(322, 206)],
		"OutletModel": [Vector2(480, 373)],
		"PrismaticDiffuser": [Vector2(240, 37), Vector2(287, 69), Vector2(313, 87), Vector2(328, 97)],
	}
	for kind in targets:
		for target: Vector2 in targets[kind]:
			var error := INF
			for point: Vector2 in points[kind]:
				error = minf(error, point.distance_to(target))
			_check(error <= 3.0, "%s %s at %s off by %.2f px" % [size, kind, target, error])


func _check_jamb(space: PhysicsDirectSpaceState3D, jamb: Vector2, splay: float, direction: Vector3) -> void:
	# Sample both sides of the centreline. A box would pass a centre-only ray.
	for dz: float in [-0.12, 0.0, 0.12]:
		var start := Vector3(7.8, 1.0, jamb.y + dz)
		var hit := space.intersect_ray(PhysicsRayQueryParameters3D.create(start, start + direction * 1.5))
		var expected_x := jamb.x + dz * splay
		_check(not hit.is_empty() and absf(hit.position.x - expected_x) < 0.01,
				"Jamb collision at %s, expected x = %.3f" % [start, expected_x])


func _run() -> void:
	# The headless main window can be only 64x64. Force both aspect ratios.
	var viewport := SubViewport.new()
	viewport.size = Vector2i(640, 480)
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	root.add_child(viewport)
	var scene := preload("res://scenes/main/level0_infinite.tscn").instantiate()
	var player: CharacterBody3D = scene.get_node("Player")
	var camera: Camera3D = player.get_node("CameraPivot/Camera3D")
	var world: Level0World = scene.get_node("Level0World")
	player.process_mode = Node.PROCESS_MODE_DISABLED
	viewport.add_child(scene)
	player.process_mode = Node.PROCESS_MODE_INHERIT
	player.set_process_unhandled_input(false)
	var pose := camera.global_transform
	var initial_fov := camera.fov
	_check_crop(camera, world)
	viewport.size = Vector2i(1920, 1080)
	for i in 30:
		await physics_frame
		_check(pose.is_equal_approx(camera.global_transform) and camera.fov == initial_fov, "Opening drift")
	_check_crop(camera, world)

	var space := player.get_world_3d().direct_space_state
	_check_jamb(space, Level0World.OG_LEFT_JAMB, Level0World.OG_LEFT_SPLAY, Vector3.LEFT)
	_check_jamb(space, Level0World.OG_RIGHT_JAMB, Level0World.OG_RIGHT_SPLAY, Vector3.RIGHT)

	# A tap advances the lens only as far as the player actually moved.
	Input.action_press("move_forward")
	await physics_frame
	Input.action_release("move_forward")
	for i in 100:
		await physics_frame
	_check(camera.fov > initial_fov and camera.fov < initial_fov + 0.1, "Tap triggered an automatic zoom")

	# At half the opening distance, the lens should also be halfway open.
	player.position = Level0World.OG_START + Vector3.FORWARD * 1.2
	player.velocity = Vector3.ZERO
	for i in 60:
		await physics_frame
	var halfway := (initial_fov + 66.0) * 0.5
	_check(absf(camera.fov - halfway) < 0.01, "Unexpected lens at 1.2 m")
	player.position = Level0World.OG_START
	await physics_frame
	_check(absf(camera.fov - halfway) < 0.01, "Retracing a step narrowed the lens")

	var previous := camera.fov
	Input.action_press("move_forward")
	for i in 130:
		await physics_frame
		_check(camera.fov >= previous and camera.fov - previous < 0.5, "Discontinuous zoom")
		previous = camera.fov
		var target := camera.get_parent_node_3d().to_global(Vector3.FORWARD * 5.0)
		var center := camera.unproject_position(target)
		_check(center.distance_to(Vector2(viewport.size) * 0.5) < 0.01, "Aim drift")
	Input.action_release("move_forward")
	player.position = Level0World.OG_START
	player.velocity = Vector3.ZERO
	await physics_frame
	_check(camera.projection == Camera3D.PROJECTION_PERSPECTIVE and is_equal_approx(camera.fov, 66.0)
			and camera.basis.is_equal_approx(Basis.IDENTITY), "Walking lens did not stay centered at 66 degrees")
	if not _failed:
		print("PASS: OG landmarks at 4:3 and 16:9, idle pose, jamb collision and distance-based lens")
	quit(1 if _failed else 0)
