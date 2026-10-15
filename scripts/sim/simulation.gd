class_name Simulation
extends RefCounted
## Authoritative game state and rules. No nodes and no rendering, so the host can run it
## and (later) stream its state to clients. Every player action enters through
## apply_command(), which checks the sender owns what it's commanding.

signal unit_spawned(unit: SimUnit)
signal unit_died(unit: SimUnit)
signal zone_captured(zone: SimZone, team: int)
signal zone_under_attack(zone: SimZone, attacker: int)
signal game_over(winner: int)

const MAP_SIZE := Vector2(100, 60)
const TICK := 1.0 / 30.0
const NO_TEAM := -1
const CAPTURE_TIME := 6.0
const AGGRO_RANGE := 9.0
const LEASH_RANGE := 15.0
const POP_CAP := 50
const QUEUE_MAX := 5
const BASE_INCOME := 2.0
const ZONE_INCOME := 1.5
const SHOT_SPEED := 38.0
const FORMATION_SPACING := 2.3

const ZONE_DEFS := [
	{"name": "Westhold", "pos": Vector2(13, 30), "radius": 7.0, "owner": 0},
	{"name": "North Ford", "pos": Vector2(50, 14), "radius": 7.0, "owner": -1},
	{"name": "South Mill", "pos": Vector2(50, 46), "radius": 7.0, "owner": 1},
	{"name": "Easthold", "pos": Vector2(87, 30), "radius": 7.0, "owner": 1},
]
## Dirt roads between zones: [from zone, to zone, curve control point].
const PATHS := [
	[0, 1, Vector2(28, 14)], [0, 2, Vector2(28, 46)], [1, 3, Vector2(72, 14)],
	[2, 3, Vector2(72, 46)], [1, 2, Vector2(55, 30)],
]

var units: Array[SimUnit] = []
var zones: Array[SimZone] = []
var teams: Array[int] = [0, 1]
var gold := {}
## In-flight arrows: {"id", "from", "target", "src", "dmg", "t", "dur", "last"}
var shots: Array[Dictionary] = []
var time := 0.0
var winner := NO_TEAM
var rng := RandomNumberGenerator.new()

var _next_id := 1
var _by_id := {}
var _victory_timer := 0.0


# ---------------------------------------------------------------- setup

func setup_skirmish() -> void:
	rng.seed = 20261015
	for i in ZONE_DEFS.size():
		var d: Dictionary = ZONE_DEFS[i]
		var z := SimZone.new()
		z.id = i
		z.name = d.name
		z.pos = d.pos
		z.radius = d.radius
		z.owner_team = d.owner
		z.rally = _default_rally(z)
		zones.append(z)
	gold = {0: 200.0, 1: 150.0}
	_place(0, "infantry", [Vector2(20, 26), Vector2(20, 28.5), Vector2(20, 31), Vector2(20, 33.5)])
	_place(0, "ranged", [Vector2(16.5, 27), Vector2(16.5, 30), Vector2(16.5, 33)])
	_place(0, "heavy", [Vector2(23, 28), Vector2(23, 32)])
	_place(0, "hero", [Vector2(18.5, 30)])
	_place(1, "infantry", [Vector2(83, 27), Vector2(83, 30), Vector2(83, 33), Vector2(48, 44), Vector2(50, 48)])
	_place(1, "ranged", [Vector2(87, 26), Vector2(87, 34), Vector2(52, 45)])
	_place(1, "heavy", [Vector2(84, 24)])


func _place(team: int, type: String, positions: Array) -> void:
	for p: Vector2 in positions:
		_add_unit(team, type, p)


# ---------------------------------------------------------------- queries

func get_unit(id: int) -> SimUnit:
	var u: SimUnit = _by_id.get(id)
	return u if u != null and u.is_alive() else null


func get_zone(id: int) -> SimZone:
	return zones[id] if id >= 0 and id < zones.size() else null


func units_of(team: int) -> Array[SimUnit]:
	var out: Array[SimUnit] = []
	for u in units:
		if u.team == team:
			out.append(u)
	return out


func zones_of(team: int) -> Array[SimZone]:
	var out: Array[SimZone] = []
	for z in zones:
		if z.owner_team == team:
			out.append(z)
	return out


## The owned zone closest to the middle of the map.
func front_zone(team: int) -> SimZone:
	var best: SimZone = null
	var center := MAP_SIZE / 2.0
	for z in zones_of(team):
		if best == null or z.pos.distance_to(center) < best.pos.distance_to(center):
			best = z
	return best


func income(team: int) -> float:
	return BASE_INCOME + ZONE_INCOME * zones_of(team).size()


func queued_count(team: int) -> int:
	var n := 0
	for z in zones_of(team):
		n += z.queue.size()
	return n


func army_size(team: int) -> int:
	return units_of(team).size() + queued_count(team)


func has_unit_type(team: int, type: String) -> bool:
	for u in units:
		if u.team == team and u.type == type:
			return true
	for z in zones_of(team):
		for item in z.queue:
			if item.type == type:
				return true
	return false


func can_train(team: int, type: String, zone: SimZone) -> bool:
	if zone == null or zone.owner_team != team or not UnitTypes.DATA.has(type):
		return false
	var s := UnitTypes.get_stats(type)
	if gold.get(team, 0.0) < s.cost or zone.queue.size() >= QUEUE_MAX or army_size(team) >= POP_CAP:
		return false
	if s.unique and has_unit_type(team, type):
		return false
	return true


# ---------------------------------------------------------------- commands

## Commands are plain dictionaries so they can be sent over the network unchanged:
##   {"type": "move"/"amove", "team", "units": [ids], "to": Vector2}
##   {"type": "attack", "team", "units": [ids], "target": id}
##   {"type": "train", "team", "unit_type", "zone": id}
##   {"type": "rally", "team", "zone": id, "to": Vector2}
func apply_command(cmd: Dictionary) -> void:
	var team: int = cmd.get("team", NO_TEAM)
	match cmd.get("type", ""):
		"move", "amove":
			_formation(_owned_units(team, cmd.get("units", [])), _clamp_map(cmd.to), cmd.type)
		"attack":
			var target := get_unit(cmd.get("target", 0))
			if target == null or target.team == team:
				return
			for u in _owned_units(team, cmd.get("units", [])):
				u.order = {"kind": "attack", "target": target.id}
				u.target_id = target.id
		"train":
			var z := get_zone(cmd.get("zone", -1))
			if can_train(team, cmd.get("unit_type", ""), z):
				gold[team] -= UnitTypes.get_stats(cmd.unit_type).cost
				z.queue.append({"type": cmd.unit_type, "t": 0.0})
		"rally":
			var z := get_zone(cmd.get("zone", -1))
			if z != null and z.owner_team == team:
				z.rally = _clamp_map(cmd.to)


func _owned_units(team: int, ids: Array) -> Array[SimUnit]:
	var out: Array[SimUnit] = []
	for id in ids:
		var u := get_unit(id)
		if u != null and u.team == team:
			out.append(u)
	return out


# ---------------------------------------------------------------- tick

func step(dt: float) -> void:
	if winner != NO_TEAM:
		return
	time += dt
	for t in teams:
		gold[t] += income(t) * dt
	_update_production(dt)
	for u in units:
		_update_unit(u, dt)
	_separate()
	_update_shots(dt)
	_remove_dead()
	_update_zones(dt)
	_victory_timer -= dt
	if _victory_timer <= 0.0:
		_victory_timer = 0.5
		_check_victory()


func _update_production(dt: float) -> void:
	for z in zones:
		if z.owner_team == NO_TEAM or z.queue.is_empty():
			continue
		var item: Dictionary = z.queue[0]
		item.t += dt
		if item.t >= UnitTypes.get_stats(item.type).time:
			z.queue.pop_front()
			_spawn_at(z, item.type)


func _update_unit(u: SimUnit, dt: float) -> void:
	var s := u.stats
	u.cooldown -= dt
	u.flash = maxf(0.0, u.flash - dt)
	u.swing = maxf(0.0, u.swing - dt)
	u.moving = false
	var kind: String = u.order.kind

	if kind == "attack":
		var ordered := get_unit(u.order.target)
		if ordered == null:
			_go_idle(u)
			kind = "idle"
		else:
			u.target_id = ordered.id

	var target := get_unit(u.target_id)
	if target == null:
		u.target_id = 0
		if kind == "idle" or kind == "amove":
			target = _nearest_enemy(u, maxf(AGGRO_RANGE, s.range + 2.0))
			if target != null:
				u.target_id = target.id
	# Idle units don't chase forever; they return to their post.
	if target != null and kind == "idle" and u.guard.distance_to(target.pos) > LEASH_RANGE:
		target = null
		u.target_id = 0

	if target != null and kind != "move":
		var gap := u.pos.distance_to(target.pos) - u.radius - target.radius
		if gap <= s.range:
			u.facing = (target.pos - u.pos).angle()
			if u.cooldown <= 0.0:
				_attack(u, target)
		else:
			_move_toward(u, target.pos, dt)
	elif kind == "move" or kind == "amove":
		var to: Vector2 = u.order.to
		var d := u.pos.distance_to(to)
		# Counts as arrived if it stops making progress near the target (crowded spot).
		u.stuck_time = u.stuck_time + dt if (d > u.last_dist - 0.002 and d < 4.0) else 0.0
		u.last_dist = d
		if d < 0.5 or u.stuck_time > 0.5:
			_go_idle(u)
		else:
			_move_toward(u, to, dt)
	elif u.pos.distance_to(u.guard) > 1.8:
		_move_toward(u, u.guard, dt)


func _go_idle(u: SimUnit) -> void:
	u.order = {"kind": "idle"}
	u.guard = u.pos
	u.stuck_time = 0.0
	u.last_dist = INF


func _move_toward(u: SimUnit, to: Vector2, dt: float) -> void:
	var delta := to - u.pos
	var d := delta.length()
	if d < 0.001:
		return
	u.pos += delta / d * minf(d, u.stats.speed * dt)
	u.facing = delta.angle()
	u.moving = true


func _nearest_enemy(u: SimUnit, max_range: float) -> SimUnit:
	var best: SimUnit = null
	var best_d := max_range
	for e in units:
		if e.team == u.team or not e.is_alive():
			continue
		var d := u.pos.distance_to(e.pos) - e.radius
		if d < best_d:
			best_d = d
			best = e
	return best


func _attack(u: SimUnit, t: SimUnit) -> void:
	var dmg: float = u.stats.dmg
	if u.stats.strong_vs == t.type:
		dmg *= UnitTypes.COUNTER_MULT
	if u.type != "hero" and _hero_near(u):
		dmg *= UnitTypes.HERO_AURA_MULT
	u.cooldown = u.stats.cooldown
	u.swing = 0.22
	if u.type == "ranged":
		shots.append({
			"id": _new_id(), "from": u.pos, "target": t.id, "src": u.id, "dmg": dmg, "t": 0.0,
			"dur": maxf(0.15, u.pos.distance_to(t.pos) / SHOT_SPEED), "last": t.pos,
		})
	else:
		_damage(t, dmg, u)


func _hero_near(u: SimUnit) -> bool:
	for h in units:
		if h.type == "hero" and h.team == u.team and h.pos.distance_to(u.pos) < UnitTypes.HERO_AURA_RADIUS:
			return true
	return false


func _damage(t: SimUnit, dmg: float, src: SimUnit) -> void:
	t.hp -= dmg
	t.flash = 0.15
	# Fight back unless explicitly told to move.
	if src != null and src.is_alive() and t.order.kind != "move" and t.target_id == 0:
		t.target_id = src.id


func _update_shots(dt: float) -> void:
	for i in range(shots.size() - 1, -1, -1):
		var s := shots[i]
		s.t += dt
		var tgt := get_unit(s.target)
		if tgt != null:
			s.last = tgt.pos
		if s.t >= s.dur:
			if tgt != null:
				_damage(tgt, s.dmg, get_unit(s.src))
			shots.remove_at(i)


func _separate() -> void:
	var n := units.size()
	for i in n:
		var a := units[i]
		for j in range(i + 1, n):
			var b := units[j]
			var min_d := a.radius + b.radius
			var delta := b.pos - a.pos
			var d2 := delta.length_squared()
			if d2 >= min_d * min_d:
				continue
			var d := sqrt(d2)
			var normal := delta / d if d > 0.0001 else Vector2.RIGHT
			var overlap := (min_d - d) * 0.5
			# Bigger units get pushed around less.
			var ma := a.radius * a.radius
			var mb := b.radius * b.radius
			a.pos -= normal * overlap * mb / (ma + mb)
			b.pos += normal * overlap * ma / (ma + mb)
	for u in units:
		u.pos = _clamp_map(u.pos, 0.6)


func _remove_dead() -> void:
	for i in range(units.size() - 1, -1, -1):
		var u := units[i]
		if u.is_alive():
			continue
		units.remove_at(i)
		_by_id.erase(u.id)
		unit_died.emit(u)


func _update_zones(dt: float) -> void:
	for z in zones:
		var counts := {}
		for u in units:
			if u.pos.distance_to(z.pos) <= z.radius:
				counts[u.team] = counts.get(u.team, 0) + 1
		if counts.size() == 1:
			var solo: int = counts.keys()[0]
			if solo != z.owner_team:
				if z.capture_team != NO_TEAM and z.capture_team != solo:
					# Someone else had progress here: drain it first.
					z.progress -= dt / CAPTURE_TIME * 1.5
					if z.progress <= 0.0:
						z.progress = 0.0
						z.capture_team = solo
				else:
					if z.progress == 0.0 and z.owner_team != NO_TEAM:
						zone_under_attack.emit(z, solo)
					z.capture_team = solo
					var n: int = counts[solo]
					z.progress += dt / CAPTURE_TIME * minf(2.0, 1.0 + 0.15 * (n - 1))
					if z.progress >= 1.0:
						_capture(z, solo)
				continue
		# Empty, or only the owner present: capture progress decays. Contested: frozen.
		if counts.is_empty() or (counts.size() == 1 and counts.has(z.owner_team)):
			z.progress = maxf(0.0, z.progress - dt / CAPTURE_TIME * 0.75)
			if z.progress == 0.0:
				z.capture_team = NO_TEAM


func _capture(z: SimZone, team: int) -> void:
	if z.owner_team != NO_TEAM:
		var refund := 0.0
		for item in z.queue:
			refund += UnitTypes.get_stats(item.type).cost
		gold[z.owner_team] += refund
	z.queue.clear()
	z.owner_team = team
	z.progress = 0.0
	z.capture_team = NO_TEAM
	z.rally = _default_rally(z)
	zone_captured.emit(z, team)


func _check_victory() -> void:
	var alive: Array[int] = []
	for t in teams:
		if zones_of(t).size() == zones.size():
			_end(t)
			return
		if not zones_of(t).is_empty() or not units_of(t).is_empty():
			alive.append(t)
	if alive.size() == 1:
		_end(alive[0])


func _end(team: int) -> void:
	winner = team
	game_over.emit(team)


# ---------------------------------------------------------------- spawning & formations

func _add_unit(team: int, type: String, p: Vector2) -> SimUnit:
	var u := SimUnit.new(_new_id(), team, type, p)
	u.facing = (MAP_SIZE / 2.0 - p).angle()
	u.cooldown = rng.randf() * 0.5
	units.append(u)
	_by_id[u.id] = u
	unit_spawned.emit(u)
	return u


func _spawn_at(z: SimZone, type: String) -> void:
	var dir := (MAP_SIZE / 2.0 - z.pos).normalized()
	var jitter := Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1))
	var u := _add_unit(z.owner_team, type, z.pos + dir * 1.5 + jitter)
	var to := _clamp_map(z.rally + jitter * 1.5)
	u.order = {"kind": "move", "to": to}
	u.guard = to


func _default_rally(z: SimZone) -> Vector2:
	var dir := (MAP_SIZE / 2.0 - z.pos).normalized()
	return z.pos + dir * (z.radius + 2.0)


## Lines the group up facing its destination: heavies in front, archers at the back.
func _formation(group: Array[SimUnit], to: Vector2, kind: String) -> void:
	var n := group.size()
	if n == 0:
		return
	var center := Vector2.ZERO
	for u in group:
		center += u.pos
	center /= n
	var fwd := to - center
	fwd = fwd.normalized() if fwd.length() > 0.5 else Vector2.RIGHT
	var side := Vector2(-fwd.y, fwd.x)
	var cols := ceili(sqrt(n * 1.6))
	var rows := ceili(float(n) / cols)
	var rank := {"heavy": 0, "infantry": 1, "hero": 2, "ranged": 3}
	var sorted := group.duplicate()
	sorted.sort_custom(func(a: SimUnit, b: SimUnit) -> bool: return rank[a.type] < rank[b.type])
	for i in n:
		var u: SimUnit = sorted[i]
		var row := i / cols
		var col := i % cols
		var in_row := mini(cols, n - row * cols)
		var offset := (col - (in_row - 1) / 2.0) * FORMATION_SPACING
		var ahead := ((rows - 1) / 2.0 - row) * FORMATION_SPACING
		var slot := _clamp_map(to + side * offset + fwd * ahead)
		u.order = {"kind": kind, "to": slot}
		u.guard = slot
		u.target_id = 0
		u.stuck_time = 0.0
		u.last_dist = INF


func _clamp_map(p: Vector2, margin := 1.0) -> Vector2:
	return Vector2(clampf(p.x, margin, MAP_SIZE.x - margin), clampf(p.y, margin, MAP_SIZE.y - margin))


func _new_id() -> int:
	_next_id += 1
	return _next_id - 1
