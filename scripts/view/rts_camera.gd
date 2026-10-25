class_name RtsCamera
extends Camera3D
## Angled RTS camera. Touch panning and pinch zoom go through pan_screen / zoom_at;
## on a PC, arrow keys, middle-mouse drag and the scroll wheel also work.
## Edge-scroll size and pan speed come from Settings.

const PITCH_DEG := 66.0
const MIN_DISTANCE := 25.0
const MAX_DISTANCE := 150.0  # default zoom-out limit; see max_distance
const PAN_SPEED := 0.9  # map units per second, per unit of camera distance

var focus := Vector2(30, 30)
var distance := 60.0
var map_size := Vector2(100, 60)
## How far the camera may zoom out. Bigger maps (and the map editor) raise this.
var max_distance := MAX_DISTANCE
var _shake := 0.0


func _ready() -> void:
	Settings.load_settings()
	fov = 40.0
	far = 1500.0
	apply()


## Brief camera shake for big impacts (cannonballs, a hero falling).
func shake(amount: float) -> void:
	_shake = minf(1.0, maxf(_shake, amount))


func _process(delta: float) -> void:
	if _shake > 0.0:
		_shake = maxf(0.0, _shake - delta * 2.5)
		h_offset = randf_range(-1.0, 1.0) * _shake * 0.35
		v_offset = randf_range(-1.0, 1.0) * _shake * 0.35
	var dir := Vector2(
		float(Input.is_key_pressed(KEY_RIGHT)) - float(Input.is_key_pressed(KEY_LEFT)),
		float(Input.is_key_pressed(KEY_DOWN)) - float(Input.is_key_pressed(KEY_UP)))
	var edge := Settings.edge_pan_pixels
	# No edge-scrolling while the mouse is over a panel, button or menu.
	var over_ui := get_viewport().gui_get_hovered_control() != null
	if edge > 0 and not over_ui and DisplayServer.window_is_focused() and not Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE):
		var m := get_viewport().get_mouse_position()
		var size := get_viewport().get_visible_rect().size
		if Rect2(Vector2.ZERO, size).has_point(m):
			if m.x < edge: dir.x -= 1
			elif m.x > size.x - edge: dir.x += 1
			if m.y < edge: dir.y -= 1
			elif m.y > size.y - edge: dir.y += 1
	if dir != Vector2.ZERO:
		focus += dir.normalized() * distance * PAN_SPEED * Settings.pan_speed * delta
		apply()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		if event.button_index == MOUSE_BUTTON_WHEEL_UP:
			zoom_at(event.position, 0.88)
		elif event.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			zoom_at(event.position, 1.0 / 0.88)
	elif event is InputEventMouseMotion and Input.is_mouse_button_pressed(MOUSE_BUTTON_MIDDLE):
		var before = screen_to_ground(event.position - event.relative)
		var after = screen_to_ground(event.position)
		if before != null and after != null:
			focus += before - after
			apply()


func look_at_point(p: Vector2, dist := distance) -> void:
	focus = p
	distance = dist
	apply()


func apply() -> void:
	focus = Vector2(clampf(focus.x, 0, map_size.x), clampf(focus.y, 0, map_size.y))
	distance = clampf(distance, MIN_DISTANCE, max_distance)
	var pitch := deg_to_rad(PITCH_DEG)
	position = Vector3(focus.x, distance * sin(pitch), focus.y + distance * cos(pitch))
	if is_inside_tree():
		look_at(Vector3(focus.x, 0, focus.y), Vector3.UP)


## Where a screen point hits the ground (y = 0), or null if it points at the sky.
func screen_to_ground(screen: Vector2) -> Variant:
	var origin := project_ray_origin(screen)
	var dir := project_ray_normal(screen)
	if dir.y >= -0.0001:
		return null
	var hit := origin + dir * (-origin.y / dir.y)
	return Vector2(hit.x, hit.z)


## Drag the map so the ground under screen point `from` ends up under `to` (finger panning).
func pan_screen(from: Vector2, to: Vector2) -> void:
	var before = screen_to_ground(from)
	var after = screen_to_ground(to)
	if before != null and after != null:
		focus += before - after
		apply()


## Zoom by `factor` (below 1 zooms in) keeping the ground under `screen` in place.
func zoom_at(screen: Vector2, factor: float) -> void:
	var before = screen_to_ground(screen)
	distance *= factor
	apply()
	var after = screen_to_ground(screen)
	if before != null and after != null:
		focus += before - after
		apply()
