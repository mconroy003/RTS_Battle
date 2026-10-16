class_name UnitView
extends Node3D
## Draws one SimUnit. Positions are interpolated between simulation ticks so movement
## looks smooth at any frame rate (and between network snapshots on clients).
## Boats float on the water; units riding in a boat are hidden.

var unit_id: int
var type: String
var naval := false
var body := Node3D.new()
var weapon := Node3D.new()
var sel_ring: MeshInstance3D
var _base_scale := 1.0
var _prev := Vector2.ZERO
var _cur := Vector2.ZERO
var _phase := 0.0
## Clients: recent positions from the host with receive times, [[t, Vector2], ...].
var _samples: Array = []


func setup(u: SimUnit) -> void:
	unit_id = u.id
	type = u.type
	naval = u.naval
	name = "Unit%d" % u.id
	add_child(body)
	UnitModels.build(body, weapon, u.type, u.owner)
	body.add_child(weapon)
	_base_scale = 1.0 if naval else u.radius / 0.9 * (0.85 if u.type == "heavy" else 1.0)
	body.scale = Vector3.ONE * _base_scale
	body.rotation.y = PI / 2.0 - u.facing
	var ring_y := WorldBuilder.WATER_Y + 0.1 if naval else 0.08
	sel_ring = Palette.part(self, Palette.ring(u.radius + 0.25, u.radius + 0.45), Palette.flat(Palette.SELECT, 0.9), Vector3(0, ring_y, 0), Vector3.ZERO, false)
	sel_ring.scale = Vector3(1, 0.3, 1)
	sel_ring.visible = false
	if u.type == "hero":
		var aura := Palette.part(self, Palette.ring(UnitTypes.HERO_AURA_RADIUS - 0.12, UnitTypes.HERO_AURA_RADIUS, 64), Palette.flat(Palette.GOLD, 0.18), Vector3(0, 0.06, 0), Vector3.ZERO, false)
		aura.scale = Vector3(1, 0.2, 1)
	_prev = u.pos
	_cur = u.pos
	_phase = u.id * 1.7
	position = Vector3(u.pos.x, 0, u.pos.y)


func begin_tick() -> void:
	_prev = _cur


func end_tick(u: SimUnit) -> void:
	_cur = u.pos


func push_sample(t: float, p: Vector2) -> void:
	_samples.append([t, p])
	if _samples.size() > 8:
		_samples.pop_front()


## Position at time `t`, interpolated between received samples (holds the last one).
func buffered_pos(t: float) -> Vector2:
	if _samples.is_empty():
		return _cur
	if t <= _samples[0][0]:
		return _samples[0][1]
	for i in range(_samples.size() - 1):
		var a: Array = _samples[i]
		var b: Array = _samples[i + 1]
		if t <= b[0]:
			return (a[1] as Vector2).lerp(b[1], (t - a[0]) / maxf(0.001, b[0] - a[0]))
	return _samples[_samples.size() - 1][1]


func render(u: SimUnit, alpha: float, t: float, selected: bool) -> void:
	render_at(_prev.lerp(_cur, alpha), u, t, selected)


func render_at(p: Vector2, u: SimUnit, t: float, selected: bool) -> void:
	visible = u.is_deployed()
	if not visible:
		return
	var y := 0.0
	if naval:
		y = WorldBuilder.WATER_Y - 0.15 + sin(t * 1.6 + _phase) * 0.08
		body.rotation.z = sin(t * 1.3 + _phase) * 0.04
	elif u.moving:
		y = absf(sin(t * 11.0 + _phase)) * 0.14
	position = Vector3(p.x, y, p.y)
	body.rotation.y = lerp_angle(body.rotation.y, PI / 2.0 - u.facing, 0.15 if naval else 0.35)
	if u.type == "ranged":
		weapon.position.z = 0.3 - u.swing * 0.6
	elif not naval:
		var sway := sin(t * 11.0 + _phase) * 0.15 if u.moving else 0.0
		weapon.rotation.x = -u.swing * 5.0 + sway
	body.scale = Vector3.ONE * _base_scale * (1.0 + u.flash * (0.3 if naval else 0.8))
	sel_ring.visible = selected


## Point above the unit, used for health bars and cargo counts.
func head_position() -> Vector3:
	return global_position + Vector3(0, 5.0 if naval else 2.6 * _base_scale + 0.4, 0)
