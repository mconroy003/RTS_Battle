class_name UnitView
extends Node3D
## Draws one SimUnit. Positions are interpolated between simulation ticks so movement
## looks smooth at any frame rate (and later, between network snapshots).

var unit_id: int
var type: String
var body := Node3D.new()
var weapon := Node3D.new()
var sel_ring: MeshInstance3D
var _base_scale := 1.0
var _prev := Vector2.ZERO
var _cur := Vector2.ZERO
var _phase := 0.0


func setup(u: SimUnit) -> void:
	unit_id = u.id
	type = u.type
	name = "Unit%d" % u.id
	add_child(body)
	UnitModels.build(body, weapon, u.type, u.owner)
	body.add_child(weapon)
	_base_scale = u.radius / 0.9 * (0.85 if u.type == "heavy" else 1.0)
	body.scale = Vector3.ONE * _base_scale
	body.rotation.y = PI / 2.0 - u.facing
	sel_ring = Palette.part(self, Palette.ring(u.radius + 0.25, u.radius + 0.45), Palette.flat(Palette.SELECT, 0.9), Vector3(0, 0.08, 0), Vector3.ZERO, false)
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


func render(u: SimUnit, alpha: float, t: float, selected: bool) -> void:
	var p := _prev.lerp(_cur, alpha)
	var bob := absf(sin(t * 11.0 + _phase)) * 0.14 if u.moving else 0.0
	position = Vector3(p.x, bob, p.y)
	body.rotation.y = lerp_angle(body.rotation.y, PI / 2.0 - u.facing, 0.35)
	if u.type == "ranged":
		weapon.position.z = 0.3 - u.swing * 0.6
	else:
		var sway := sin(t * 11.0 + _phase) * 0.15 if u.moving else 0.0
		weapon.rotation.x = -u.swing * 5.0 + sway
	body.scale = Vector3.ONE * _base_scale * (1.0 + u.flash * 0.8)
	sel_ring.visible = selected


## Point above the unit's head, used for health bars.
func head_position() -> Vector3:
	return global_position + Vector3(0, 2.6 * _base_scale + 0.4, 0)
