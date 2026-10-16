class_name Portraits
extends Node
## Renders a small portrait of each unit type (in a given team colour) once, using a hidden
## viewport with its own camera and light, and hands out the resulting textures for the HUD.

const SIZE := Vector2i(128, 128)
const SETTLE_FRAMES := 4  # let the idle pose apply before freezing the image

var _cache := {}  # "type|team" -> Texture2D


func get_portrait(type: String, team: int) -> Texture2D:
	var key := "%s|%d" % [type, team]
	if _cache.has(key):
		return _cache[key]
	var vp := SubViewport.new()
	vp.size = SIZE
	vp.transparent_bg = true
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(vp)
	var stage := Node3D.new()
	vp.add_child(stage)
	var body := Node3D.new()
	stage.add_child(body)
	var rig := UnitModels.build_asset(body, type, team) if Settings.unit_models == "kaykit" else {}
	if rig.is_empty():
		rig = UnitModels.build(body, type, team)
	var naval: bool = UnitTypes.get_stats(type).naval
	body.rotation.y = 0.5
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-40, 30, 0)
	light.light_energy = 1.3
	stage.add_child(light)
	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_CLEAR_COLOR
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.85, 0.85, 0.9)
	env.environment.ambient_light_energy = 0.7
	stage.add_child(env)
	var cam := Camera3D.new()
	cam.fov = 30
	stage.add_child(cam)
	if naval:
		body.rotation.y = 0.9
		cam.position = Vector3(0, 3.2, 7.0)
		cam.look_at_from_position(cam.position, Vector3(0, 1.3, 0))
	else:
		cam.position = Vector3(0, 1.7, 3.2)
		cam.look_at_from_position(cam.position, Vector3(0, 1.15, 0))
	cam.current = true
	var tex := vp.get_texture()
	_cache[key] = tex
	_freeze_later(vp)
	return tex


func _freeze_later(vp: SubViewport) -> void:
	for i in SETTLE_FRAMES:
		await get_tree().process_frame
	if is_instance_valid(vp):
		vp.render_target_update_mode = SubViewport.UPDATE_DISABLED
