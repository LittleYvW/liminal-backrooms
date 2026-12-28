extends CharacterBody3D

## Ultra-minimalist photorealistic first-person walkthrough controller.
## Controls: WASD move, Mouse look, Shift brisk walk, ESC release mouse / Click capture.

@export var walk_speed: float = 1.25
@export var fast_speed: float = 2.25
@export var accel: float = 7.5
@export var decel: float = 9.0
@export var mouse_sensitivity: float = 0.0018
@export var look_smoothing: float = 22.0

@export_group("Organic Camera Motion")
@export var eye_height: float = 1.62
@export var bob_freq: float = 2.05
@export var bob_amp_y: float = 0.016
@export var bob_amp_x: float = 0.009
@export var breath_freq: float = 0.24
@export var breath_amp: float = 0.0022
@export var strafe_roll_deg: float = 0.45

@export_group("Opening Photograph")
@export var opening_fov: float = 0.0
@export var opening_pitch_deg: float = 0.0
@export var opening_roll_deg: float = 0.0

@onready var camera_pivot: Node3D = $CameraPivot
@onready var camera: Camera3D = $CameraPivot/Camera3D

var _target_yaw: float = 0.0
var _target_pitch: float = 0.0
var _current_yaw: float = 0.0
var _current_pitch: float = 0.0
var _bob_phase: float = 0.0
var _breath_time: float = 0.0
var _current_roll: float = 0.0
var _walk_fov: float
var _opening_yaw: float
var _opening_origin: Vector3
var _opening_weight := 0.0


func _ready() -> void:
	if opening_fov > 0.0:
		_walk_fov = camera.fov
		_opening_origin = global_position
		_opening_yaw = rotation.y
		_opening_weight = 1.0
		camera_pivot.rotation_degrees.x = opening_pitch_deg
		camera.rotation_degrees.z = opening_roll_deg
		camera.fov = opening_fov
	_target_yaw = rotation.y
	_current_yaw = rotation.y
	_target_pitch = camera_pivot.rotation.x
	_current_pitch = camera_pivot.rotation.x
	floor_snap_length = 0.28
	floor_constant_speed = true
	floor_stop_on_slope = true
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseMotion and Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		var mm := event as InputEventMouseMotion
		_target_yaw -= mm.relative.x * mouse_sensitivity
		_target_pitch = clampf(_target_pitch - mm.relative.y * mouse_sensitivity, deg_to_rad(-82.0), deg_to_rad(82.0))
	elif event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT:
		if Input.mouse_mode != Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _physics_process(delta: float) -> void:
	# Smooth camera damping eliminates harsh step jitter while staying responsive
	var look_t := 1.0 - exp(-look_smoothing * delta)
	_current_yaw = lerpf(_current_yaw, _target_yaw, look_t)
	_current_pitch = lerpf(_current_pitch, _target_pitch, look_t)
	rotation.y = _current_yaw

	# Gravity
	if not is_on_floor():
		velocity.y -= 9.8 * delta

	# Horizontal planar movement (calm stroll by default, hold Shift for brisk walk)
	var input_vec := Input.get_vector("move_left", "move_right", "move_forward", "move_back")
	var wish_dir := (transform.basis * Vector3(input_vec.x, 0.0, input_vec.y)).normalized()
	var target_speed := fast_speed if Input.is_action_pressed("walk_fast") else walk_speed
	var target_vel := wish_dir * target_speed

	var rate := accel if wish_dir.length_squared() > 0.001 else decel
	var blend := 1.0 - exp(-rate * delta)
	velocity.x = lerpf(velocity.x, target_vel.x, blend)
	velocity.z = lerpf(velocity.z, target_vel.z, blend)

	move_and_slide()

	# Keep the initial shot stable while idle. Ease out once, in proportion to
	# actual travel or look input, without steering the player's aim.
	if _opening_weight > 0.0:
		var travel := global_position.distance_to(_opening_origin) / 2.4
		var look := Vector2(_current_yaw - _opening_yaw, _current_pitch - deg_to_rad(opening_pitch_deg))
		var progress := maxf(travel, look.length() / deg_to_rad(40.0))
		var target_weight := 1.0 - smoothstep(0.0, 1.0, progress)
		_opening_weight = move_toward(_opening_weight, minf(_opening_weight, target_weight), delta * 1.5)
		camera.fov = lerpf(_walk_fov, opening_fov, _opening_weight)
		camera.rotation_degrees.z = opening_roll_deg * _opening_weight

	# Organic breathing + stride-synced subtle figure-8 headbob + gentle strafe roll
	_breath_time += delta
	var horiz_speed := Vector2(velocity.x, velocity.z).length()
	var move_ratio := clampf(horiz_speed / fast_speed, 0.0, 1.0)
	if horiz_speed > 0.08:
		_bob_phase += delta * bob_freq * lerpf(0.65, 1.0, move_ratio) * TAU

	var breath_y := sin(_breath_time * breath_freq * TAU) * breath_amp
	var breath_pitch := cos(_breath_time * breath_freq * TAU) * deg_to_rad(0.08)

	var bob_y := sin(_bob_phase * 2.0) * bob_amp_y * move_ratio
	var bob_x := cos(_bob_phase) * bob_amp_x * move_ratio

	var target_pos := Vector3(bob_x, eye_height + breath_y + bob_y, 0.0)
	camera_pivot.position = camera_pivot.position.lerp(target_pos, 1.0 - exp(-12.0 * delta))

	var target_roll := -input_vec.x * deg_to_rad(strafe_roll_deg) * move_ratio
	_current_roll = lerpf(_current_roll, target_roll, 1.0 - exp(-8.0 * delta))
	camera_pivot.rotation = Vector3(_current_pitch + breath_pitch, 0.0, _current_roll)
