class_name UnitView
extends Node3D
## Draws one SimUnit and animates its rig: walking, attacking, drawing a bow, healing,
## flashing white when hit, and falling over when it dies. Positions are interpolated
## between simulation ticks (host) or between received network samples (clients).

const SWING_TIME := 0.22  # matches Simulation's attack swing timer
const AIM_HOLD := 1.4  # archers keep the bow raised this long after a shot

var unit_id: int
var type: String
var naval := false
var body := Node3D.new()
var rig := {}
var sel_ring: MeshInstance3D
var _meshes: Array[MeshInstance3D] = []
var _flash_mat: StandardMaterial3D
var _base_scale := 1.0
var _prev := Vector2.ZERO
var _cur := Vector2.ZERO
var _phase := 0.0
var _last_flash := 0.0
var _last_swing := 0.0
var _aim := 0.0
var _dying := -1.0
var _last_t := 0.0
## Clients: recent positions from the host with receive times, [[t, Vector2], ...].
var _samples: Array = []


func setup(u: SimUnit) -> void:
	unit_id = u.id
	type = u.type
	naval = u.naval
	name = "Unit%d" % u.id
	add_child(body)
	if Settings.unit_models == "kaykit":
		rig = UnitModels.build_asset(body, u.type, u.owner)
	if rig.is_empty():
		rig = UnitModels.build(body, u.type, u.owner)
	for n in body.find_children("*", "MeshInstance3D", true, false):
		_meshes.append(n)
	_flash_mat = Palette.flat(Color.WHITE, 0.0)
	_base_scale = 1.0 if naval or rig.kind == "asset" else u.radius / 0.9 * (0.9 if u.type == "heavy" else 1.0)
	body.scale = Vector3.ONE * _base_scale
	body.rotation.y = PI / 2.0 - u.facing
	var ring_y := WorldBuilder.WATER_Y + 0.1 if naval else 0.08
	sel_ring = Palette.part(self, Palette.ring(u.radius + 0.25, u.radius + 0.45), Palette.flat(Palette.SELECT, 0.9), Vector3(0, ring_y, 0), Vector3.ZERO, false)
	sel_ring.scale = Vector3(1, 0.3, 1)
	sel_ring.visible = false
	# Team colour circle under every unit, so sides are easy to tell apart (as in WC3).
	var team_disc := Palette.part(self, Palette.cylinder(u.radius + 0.15, u.radius + 0.15, 0.02, 16), Palette.flat(Palette.player_color(u.owner), 0.42), Vector3(0, ring_y - 0.03, 0), Vector3.ZERO, false)
	team_disc.scale = Vector3.ONE * (1.25 if naval else 1.0)
	if u.type == "hero":
		var aura := Palette.part(self, Palette.ring(UnitTypes.HERO_AURA_RADIUS - 0.12, UnitTypes.HERO_AURA_RADIUS, 64), Palette.flat(Palette.GOLD, 0.18), Vector3(0, 0.06, 0), Vector3.ZERO, false)
		aura.scale = Vector3(1, 0.2, 1)
	_prev = u.pos
	_cur = u.pos
	_phase = u.id * 1.7
	position = Vector3(u.pos.x, 0, u.pos.y)
	set_process(false)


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


## Hidden by fog of war.
var fogged := false


func render(u: SimUnit, alpha: float, t: float, selected: bool) -> void:
	render_at(_prev.lerp(_cur, alpha), u, t, selected)


func render_at(p: Vector2, u: SimUnit, t: float, selected: bool) -> void:
	visible = u.is_deployed() and not fogged
	var dt := clampf(t - _last_t, 0.0, 0.1)
	_last_t = t
	if not visible:
		return
	var y := 0.0
	if naval:
		y = WorldBuilder.WATER_Y - 0.15 + sin(t * 1.6 + _phase) * 0.08
		body.rotation.z = sin(t * 1.3 + _phase) * 0.04
	position = Vector3(p.x, y, p.y)
	body.rotation.y = lerp_angle(body.rotation.y, PI / 2.0 - u.facing, 0.15 if naval else 0.35)
	if rig.kind == "asset":
		_animate_asset(u)
	elif not naval:
		_animate(u, t, dt)
	_feedback(u)
	sel_ring.visible = selected


func _animate(u: SimUnit, t: float, dt: float) -> void:
	var walk := sin(t * 9.0 + _phase) if u.moving else 0.0
	var hips: Node3D = rig.hips
	var l_arm: Node3D = rig.l_arm
	var r_arm: Node3D = rig.r_arm
	hips.position.y = UnitModels.HIP_Y + absf(walk) * 0.05 + (0.0 if u.moving else sin(t * 2.0 + _phase) * 0.01)
	rig.l_leg.rotation.x = walk * 0.6
	rig.r_leg.rotation.x = -walk * 0.6
	l_arm.rotation = Vector3(-walk * 0.4, 0, 0)
	r_arm.rotation = Vector3(walk * 0.4 - 0.25, 0, 0)
	# Attack swing: 1 at the moment of the strike, easing back to 0.
	var a := clampf(u.swing / SWING_TIME, 0.0, 1.0)
	match rig.kind:
		"melee":
			if a > 0.0:
				r_arm.rotation.x = lerpf(-0.2, -2.6, a * a)
				l_arm.rotation.x = -0.7  # shield up
		"twohand":
			var lift := lerpf(-0.6, -2.9, a * a) if a > 0.0 else (-0.5 + walk * 0.2)
			r_arm.rotation = Vector3(lift, 0, -0.25)
			l_arm.rotation = Vector3(lift, 0, 0.25)
		"bow":
			if u.swing > 0.0:
				_aim = AIM_HOLD
			_aim = maxf(0.0, _aim - dt)
			if _aim > 0.0:
				l_arm.rotation = Vector3(-1.5, 0, 0)
				r_arm.rotation = Vector3(-1.35 + a * 0.5, 0, 0.35)
		"staff":
			var raise := a if a > 0.0 else 0.0
			r_arm.rotation.x = lerpf(-0.35 + walk * 0.2, -2.3, raise)
			if rig.glow != null:
				(rig.glow as Node3D).scale = Vector3.ONE * (1.0 + raise * 0.8 + sin(t * 4.0 + _phase) * 0.08)
	rig.head.rotation.y = sin(t * 0.7 + _phase) * 0.15 if not u.moving else 0.0


## Imported characters: pick idle / move, and play the attack clip when a swing starts.
func _animate_asset(u: SimUnit) -> void:
	var anim: AnimationPlayer = rig.anim
	var def: Dictionary = rig.def
	if u.swing > _last_swing + 0.05:
		anim.play(def.attack, 0.08)
		anim.queue(def.move if u.moving else def.idle)
		return
	if anim.current_animation == def.attack and anim.is_playing():
		return
	var want: String = def.move if u.moving else def.idle
	if anim.current_animation != want:
		anim.play(want, 0.15)


## Hit flash, sparks, cannon smoke: triggered when the unit's hit / swing timers restart.
func _feedback(u: SimUnit) -> void:
	var here := Vector2(global_position.x, global_position.z)
	if u.flash > _last_flash + 0.05:
		Effects.hit(get_parent(), global_position + Vector3(0, 1.2 * _base_scale if not naval else 0.6, 0), naval)
		Audio.play("hit_wood" if naval else ("hit_heavy" if type in ["heavy", "hero"] else "hit"), here)
	_last_flash = u.flash
	var overlay: Material = _flash_mat if u.flash > 0.0 else null
	_flash_mat.albedo_color.a = clampf(u.flash / 0.15, 0.0, 1.0) * 0.75
	for m in _meshes:
		m.material_overlay = overlay
	if u.swing > _last_swing + 0.05:
		match type:
			"galleon":
				Effects.smoke(get_parent(), global_position + Vector3(0, 0.8, 0))
				Audio.play("cannon", here)
			"ranged":
				Audio.play("bow", here)
			"heavy":
				Audio.play("chop", here)
			"infantry", "hero":
				Audio.play("swing", here)
	_last_swing = u.swing


## Point above the unit, used for health bars and cargo counts.
func head_position() -> Vector3:
	return global_position + Vector3(0, 5.0 if naval else 2.6 * _base_scale + 0.4, 0)


## Play the death animation, then remove this view.
func die() -> void:
	sel_ring.visible = false
	for m in _meshes:
		m.material_overlay = null
	_dying = 0.0
	set_process(true)
	if rig.get("kind") == "asset":
		(rig.anim as AnimationPlayer).play("Death_A", 0.1)
	Audio.play("hit_wood" if naval else "death", Vector2(global_position.x, global_position.z))
	if naval:
		Effects.splash(get_parent(), global_position, 2.0)
	else:
		Effects.dust(get_parent(), global_position + Vector3(0, 0.3, 0))


func _process(delta: float) -> void:
	if _dying < 0.0:
		return
	_dying += delta
	if naval:
		body.rotation.x = minf(0.5, _dying * 0.3)
		position.y -= delta * 1.2
	elif rig.get("kind") == "asset":
		if _dying > 1.6:
			position.y -= delta * 0.8
	else:
		var fall := minf(1.0, _dying / 0.45)
		body.rotation.x = -PI / 2.0 * fall * fall
		body.position.y = 0.25 * fall
		if _dying > 1.5:
			position.y -= delta * 0.8  # sink into the ground
	if _dying > 2.6:
		queue_free()
