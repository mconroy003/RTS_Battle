class_name ZoneView
extends Node3D
## Draws a country: owner tint over all its land, the stone spawner base and flag at the
## capital, and a capture-progress ring. While a country is being captured its land fills
## with the attacker's colour as the bar fills.

const RING_INNER := 2.8
const RING_OUTER := 3.5

var zone_id: int
var _flag_mat: StandardMaterial3D
var _flag_pivot := Node3D.new()
var _progress_mesh := ImmediateMesh.new()
var _progress_mat: StandardMaterial3D
var _select_hex: MeshInstance3D
var _last_progress := -1.0
var _tint_mat: StandardMaterial3D


func setup(z: SimZone, tint_mesh: Mesh) -> void:
	zone_id = z.id
	name = "Zone%d" % z.id
	position = Vector3(z.pos.x, 0, z.pos.y)
	_tint_mat = Palette.flat(Palette.NEUTRAL, 0.0)
	var tint := MeshInstance3D.new()
	tint.mesh = tint_mesh
	tint.material_override = _tint_mat
	tint.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	tint.top_level = true
	add_child(tint)
	tint.global_position = Vector3.ZERO
	Palette.part(self, Palette.cylinder(1.6, 2.0, 0.5, 6), Palette.mat(Color("8d877a")), Vector3(0, 0.25, 0))
	Palette.part(self, Palette.cylinder(0.07, 0.07, 4.2, 6), Palette.mat(UnitModels.WOOD), Vector3(0, 2.1, 0))
	_flag_mat = StandardMaterial3D.new()
	_flag_mat.albedo_color = Palette.NEUTRAL
	_flag_pivot.position = Vector3(0, 3.6, 0)
	add_child(_flag_pivot)
	Palette.part(_flag_pivot, Palette.box(1.8, 1.1, 0.05), _flag_mat, Vector3(0.95, 0, 0))
	_progress_mat = Palette.flat(Color.WHITE, 0.95)
	var prog := MeshInstance3D.new()
	prog.mesh = _progress_mesh
	prog.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	prog.position.y = 0.55
	add_child(prog)
	_select_hex = Palette.part(self, Palette.ring(2.3, 2.65, 6), Palette.flat(Palette.GOLD, 0.95), Vector3(0, 0.55, 0), Vector3(0, PI / 6.0, 0), false)
	_select_hex.scale = Vector3(1, 0.3, 1)
	_select_hex.visible = false


func render(z: SimZone, t: float, is_training_base: bool, focused: bool) -> void:
	var color := Palette.player_color(z.owner) if z.owner >= 0 else Palette.NEUTRAL
	_flag_mat.albedo_color = color
	var alpha := 0.11 if z.owner >= 0 else 0.0
	if z.progress > 0.0 and z.capturer >= 0:
		# Land fills with the attacker's colour as the capture bar fills, with a slow pulse.
		color = color.lerp(Palette.player_color(z.capturer), z.progress)
		alpha = lerpf(0.15, 0.6, z.progress) + 0.08 * sin(t * 5.0)
	_tint_mat.albedo_color = Color(color, alpha)
	_flag_pivot.rotation.y = sin(t * 2.5 + zone_id) * 0.25
	_select_hex.visible = is_training_base
	_select_hex.material_override.albedo_color = Color(Palette.GOLD, 0.95 if focused else 0.45)
	if absf(z.progress - _last_progress) > 0.004:
		_last_progress = z.progress
		if z.capturer >= 0:
			_progress_mat.albedo_color = Palette.player_color(z.capturer, "light")
		_draw_progress(z.progress)


func _draw_progress(fraction: float) -> void:
	_progress_mesh.clear_surfaces()
	if fraction <= 0.0:
		return
	var steps := maxi(2, int(48 * fraction))
	_progress_mesh.surface_begin(Mesh.PRIMITIVE_TRIANGLES, _progress_mat)
	for i in steps:
		# Clockwise from the top (north, which is -Z).
		var a0 := -PI / 2.0 + TAU * fraction * i / steps
		var a1 := -PI / 2.0 + TAU * fraction * (i + 1) / steps
		var p0 := Vector3(cos(a0), 0, sin(a0))
		var p1 := Vector3(cos(a1), 0, sin(a1))
		for v in [p0 * RING_INNER, p0 * RING_OUTER, p1 * RING_OUTER, p0 * RING_INNER, p1 * RING_OUTER, p1 * RING_INNER]:
			_progress_mesh.surface_add_vertex(v)
	_progress_mesh.surface_end()
