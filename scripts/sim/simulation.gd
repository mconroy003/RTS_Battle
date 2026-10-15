class_name Simulation
extends RefCounted
## Authoritative game state and rules. No nodes and no rendering.
## The host runs step(); clients keep a mirror updated from snapshots (apply_snapshot)
## and never run the rules themselves. Every player action enters through
## apply_command(), which checks the sender owns what it's commanding.
##
## "Player" = one seat with its own gold and army. "Alliance" = the side a player is on;
## allies don't fight each other and capture together.

signal unit_spawned(unit: SimUnit)
signal unit_died(unit: SimUnit)
signal zone_captured(zone: SimZone, player: int)
signal zone_under_attack(zone: SimZone, attacker: int)
signal game_over(winning_alliance: int)

const TICK := 1.0 / 30.0
const NEUTRAL := -1
const NO_WINNER := -99
const CAPTURE_TIME := 6.0
const AGGRO_RANGE := 9.0
const LEASH_RANGE := 15.0
const POP_CAP := 50
const QUEUE_MAX := 5
const START_GOLD := 200.0
const BASE_INCOME := 2.0
const ZONE_INCOME := 1.5
const SHOT_SPEED := 38.0
const FORMATION_SPACING := 2.3
const START_ARMY := ["heavy", "heavy", "infantry", "infantry", "infantry", "infantry", "hero", "ranged", "ranged", "ranged"]

var map: MapDef
var map_size := Vector2(100, 60)
var units: Array[SimUnit] = []
var zones: Array[SimZone] = []
var players: Array[int] = []
var alliance := {}  # player slot -> alliance id
var gold := {}  # player slot -> float
## In-flight arrows: {"id", "from", "target", "src", "dmg", "t", "dur", "last"}
var shots: Array[Dictionary] = []
var time := 0.0
var winner := NO_WINNER
var rng := RandomNumberGenerator.new()

var _next_id := 1
var _by_id := {}
var _victory_timer := 0.0
var _got_snapshot := false


# ---------------------------------------------------------------- setup

## roster: [{"slot": int, "alliance": int}] in seat order. Clients pass spawn_units = false
## and get everything else from snapshots.
func setup(p_map: MapDef, roster: Array, spawn_units := true) -> void:
	rng.seed = 20261015
	map = p_map
	map_size = p_map.size
	for i in map.zones.size():
		var d: Dictionary = map.zones[i]
		var z := SimZone.new()
		z.id = i
		z.name = d.name
		z.pos = d.pos
		z.radius = d.radius
		zones.append(z)
	for seat in roster.size():
		var slot: int = roster[seat].slot
		players.append(slot)
		alliance[slot] = roster[seat].alliance
		gold[slot] = START_GOLD
		var home := zones[map.starts[seat]]
		home.owner = slot
		if spawn_units:
			var fwd := (map_size / 2.0 - home.pos).normalized()
			var spots := _formation_slots(START_ARMY.size(), home.pos + fwd * 8.0, fwd)
			for i in START_ARMY.size():
				_add_unit(slot, START_ARMY[i], spots[i])
	for z in zones:
		z.rally = _default_rally(z)
	if spawn_units:
		for g in map.guards:
			var z := zones[g[0]]
			var types: Array = g[1]
			var spots := _formation_slots(types.size(), z.pos, Vector2.RIGHT)
			for i in types.size():
				_add_unit(NEUTRAL, types[i], spots[i])


## Two-player game against seat 1, used by tests and the screenshot tool.
func setup_duel() -> void:
	setup(MapDef.for_players(2), [{"slot": 0, "alliance": 0}, {"slot": 1, "alliance": 1}])


# ---------------------------------------------------------------- queries

func get_unit(id: int) -> SimUnit:
	var u: SimUnit = _by_id.get(id)
	return u if u != null and u.is_alive() else null


func get_zone(id: int) -> SimZone:
	return zones[id] if id >= 0 and id < zones.size() else null


func alliance_of(player: int) -> int:
	return alliance.get(player, NEUTRAL)


func are_enemies(a: int, b: int) -> bool:
	if a == NEUTRAL or b == NEUTRAL:
		return a != b
	return alliance_of(a) != alliance_of(b)


func units_of(player: int) -> Array[SimUnit]:
	var out: Array[SimUnit] = []
	for u in units:
		if u.owner == player:
			out.append(u)
	return out


func zones_of(player: int) -> Array[SimZone]:
	var out: Array[SimZone] = []
	for z in zones:
		if z.owner == player:
			out.append(z)
	return out


## The owned zone closest to the middle of the map.
func front_zone(player: int) -> SimZone:
	var best: SimZone = null
	var center := map_size / 2.0
	for z in zones_of(player):
		if best == null or z.pos.distance_to(center) < best.pos.distance_to(center):
			best = z
	return best


func income(player: int) -> float:
	return BASE_INCOME + ZONE_INCOME * zones_of(player).size()


func army_size(player: int) -> int:
	var n := units_of(player).size()
	for z in zones_of(player):
		n += z.queue.size()
	return n


func has_unit_type(player: int, type: String) -> bool:
	for u in units:
		if u.owner == player and u.type == type:
			return true
	for z in zones_of(player):
		for item in z.queue:
			if item.type == type:
				return true
	return false


func can_train(player: int, type: String, zone: SimZone) -> bool:
	if zone == null or zone.owner != player or player == NEUTRAL or not UnitTypes.DATA.has(type):
		return false
	var s := UnitTypes.get_stats(type)
	if gold.get(player, 0.0) < s.cost or zone.queue.size() >= QUEUE_MAX or army_size(player) >= POP_CAP:
		return false
	if s.unique and has_unit_type(player, type):
		return false
	return true


# ---------------------------------------------------------------- commands

## Commands are plain dictionaries so they can go over the network unchanged.
## The host overwrites "player" with the sender's real seat before applying.
##   {"type": "move"/"amove", "player", "units": [ids], "to": Vector2}
##   {"type": "attack", "player", "units": [ids], "target": id}
##   {"type": "train", "player", "unit_type", "zone": id}
##   {"type": "rally", "player", "zone": id, "to": Vector2}
func apply_command(cmd: Dictionary) -> void:
	var player: int = cmd.get("player", NEUTRAL)
	if not players.has(player):
		return
	match cmd.get("type", ""):
		"move", "amove":
			if cmd.get("to") is Vector2:
				_formation(_owned_units(player, cmd.get("units", [])), _clamp_map(cmd.to), cmd.type)
		"attack":
			var target := get_unit(cmd.get("target", 0))
			if target == null or not are_enemies(player, target.owner):
				return
			for u in _owned_units(player, cmd.get("units", [])):
				u.order = {"kind": "attack", "target": target.id}
				u.target_id = target.id
		"train":
			var z := get_zone(cmd.get("zone", -1))
			var type: String = str(cmd.get("unit_type", ""))
			if can_train(player, type, z):
				gold[player] -= UnitTypes.get_stats(type).cost
				z.queue.append({"type": type, "t": 0.0})
		"rally":
			var z := get_zone(cmd.get("zone", -1))
			if z != null and z.owner == player and cmd.get("to") is Vector2:
				z.rally = _clamp_map(cmd.to)


func _owned_units(player: int, ids: Variant) -> Array[SimUnit]:
	var out: Array[SimUnit] = []
	if not (ids is Array):
		return out
	for id in ids:
		var u := get_unit(int(id))
		if u != null and u.owner == player:
			out.append(u)
	return out


# ---------------------------------------------------------------- tick

func step(dt: float) -> void:
	if winner != NO_WINNER:
		return
	time += dt
	for p in players:
		gold[p] += income(p) * dt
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
		if z.owner == NEUTRAL or z.queue.is_empty():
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
		if not e.is_alive() or not are_enemies(u.owner, e.owner):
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
		if h.type == "hero" and h.owner == u.owner and h.pos.distance_to(u.pos) < UnitTypes.HERO_AURA_RADIUS:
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
		# Count units inside by alliance; remember the strongest player of each alliance.
		var counts := {}
		var per_player := {}
		for u in units:
			if u.pos.distance_to(z.pos) <= z.radius:
				var al := alliance_of(u.owner) if u.owner != NEUTRAL else NEUTRAL
				counts[al] = counts.get(al, 0) + 1
				per_player[u.owner] = per_player.get(u.owner, 0) + 1
		var owner_al := alliance_of(z.owner) if z.owner != NEUTRAL else NEUTRAL
		if counts.size() == 1:
			var al: int = counts.keys()[0]
			if al != NEUTRAL and al != owner_al:
				if z.capture_alliance != NEUTRAL and z.capture_alliance != al:
					# Another side had progress here: drain it first.
					z.progress -= dt / CAPTURE_TIME * 1.5
					if z.progress <= 0.0:
						z.progress = 0.0
						z.capture_alliance = NEUTRAL
				else:
					var lead := _strongest_player(per_player, al)
					if z.progress == 0.0 and z.owner != NEUTRAL:
						zone_under_attack.emit(z, lead)
					z.capture_alliance = al
					z.capturer = lead
					var n: int = counts[al]
					z.progress += dt / CAPTURE_TIME * minf(2.0, 1.0 + 0.15 * (n - 1))
					if z.progress >= 1.0:
						_capture(z, lead)
				continue
		# Empty, or only defenders present: progress decays. Contested: frozen.
		if counts.is_empty() or (counts.size() == 1 and counts.has(owner_al)) or (counts.size() == 1 and counts.has(NEUTRAL)):
			z.progress = maxf(0.0, z.progress - dt / CAPTURE_TIME * 0.75)
			if z.progress == 0.0:
				z.capture_alliance = NEUTRAL
				z.capturer = NEUTRAL


func _strongest_player(per_player: Dictionary, al: int) -> int:
	var best := NEUTRAL
	for p in per_player:
		if p != NEUTRAL and alliance_of(p) == al and (best == NEUTRAL or per_player[p] > per_player[best]):
			best = p
	return best


func _capture(z: SimZone, player: int) -> void:
	if z.owner != NEUTRAL:
		var refund := 0.0
		for item in z.queue:
			refund += UnitTypes.get_stats(item.type).cost
		gold[z.owner] += refund
	z.queue.clear()
	z.owner = player
	z.progress = 0.0
	z.capture_alliance = NEUTRAL
	z.capturer = NEUTRAL
	z.rally = _default_rally(z)
	zone_captured.emit(z, player)


func _check_victory() -> void:
	var alive := {}
	var holdings := {}
	for z in zones:
		if z.owner != NEUTRAL:
			var al := alliance_of(z.owner)
			holdings[al] = holdings.get(al, 0) + 1
			alive[al] = true
	for u in units:
		if u.owner != NEUTRAL:
			alive[alliance_of(u.owner)] = true
	for al in holdings:
		if holdings[al] == zones.size():
			_end(al)
			return
	if alive.size() == 1:
		_end(alive.keys()[0])


func _end(winning_alliance: int) -> void:
	winner = winning_alliance
	game_over.emit(winning_alliance)


# ---------------------------------------------------------------- spawning & formations

func _add_unit(owner: int, type: String, p: Vector2, id := 0) -> SimUnit:
	var u := SimUnit.new(id if id > 0 else _new_id(), owner, type, p)
	u.facing = (map_size / 2.0 - p).angle()
	u.cooldown = rng.randf() * 0.5
	units.append(u)
	_by_id[u.id] = u
	unit_spawned.emit(u)
	return u


func _spawn_at(z: SimZone, type: String) -> void:
	var dir := (map_size / 2.0 - z.pos).normalized()
	var jitter := Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1))
	var u := _add_unit(z.owner, type, z.pos + dir * 1.5 + jitter)
	var to := _clamp_map(z.rally + jitter * 1.5)
	u.order = {"kind": "move", "to": to}
	u.guard = to


func _default_rally(z: SimZone) -> Vector2:
	var dir := (map_size / 2.0 - z.pos).normalized()
	if dir == Vector2.ZERO:
		dir = Vector2.RIGHT
	return z.pos + dir * (z.radius + 2.0)


## Grid positions for n units centred on `at`, with row 0 furthest toward `fwd`.
func _formation_slots(n: int, at: Vector2, fwd: Vector2) -> Array[Vector2]:
	var side := Vector2(-fwd.y, fwd.x)
	var cols := ceili(sqrt(n * 1.6))
	var rows := ceili(float(n) / cols)
	var out: Array[Vector2] = []
	for i in n:
		var row := i / cols
		var col := i % cols
		var in_row := mini(cols, n - row * cols)
		var offset := (col - (in_row - 1) / 2.0) * FORMATION_SPACING
		var ahead := ((rows - 1) / 2.0 - row) * FORMATION_SPACING
		out.append(_clamp_map(at + side * offset + fwd * ahead))
	return out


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
	var rank := {"heavy": 0, "infantry": 1, "hero": 2, "ranged": 3}
	var sorted := group.duplicate()
	sorted.sort_custom(func(a: SimUnit, b: SimUnit) -> bool: return rank[a.type] < rank[b.type])
	var spots := _formation_slots(n, to, fwd)
	for i in n:
		var u: SimUnit = sorted[i]
		u.order = {"kind": kind, "to": spots[i]}
		u.guard = spots[i]
		u.target_id = 0
		u.stuck_time = 0.0
		u.last_dist = INF


func _clamp_map(p: Vector2, margin := 1.0) -> Vector2:
	return Vector2(clampf(p.x, margin, map_size.x - margin), clampf(p.y, margin, map_size.y - margin))


func _new_id() -> int:
	_next_id += 1
	return _next_id - 1


# ---------------------------------------------------------------- network snapshots

const UNIT_STRIDE := 10
const SHOT_STRIDE := 7


## Everything a client needs to draw the game, packed compactly.
func encode_snapshot() -> Dictionary:
	var u := PackedFloat32Array()
	u.resize(units.size() * UNIT_STRIDE)
	var i := 0
	for x in units:
		var vals := [x.id, x.owner, UnitTypes.ORDER.find(x.type), x.pos.x, x.pos.y, x.hp, x.facing, float(x.moving), x.swing, x.flash]
		for v in vals:
			u[i] = v
			i += 1
	var s := PackedFloat32Array()
	for x in shots:
		s.append_array([x.id, x.from.x, x.from.y, x.last.x, x.last.y, x.t, x.dur])
	var z := []
	for x in zones:
		var q := []
		for item in x.queue:
			q.append([UnitTypes.ORDER.find(item.type), item.t])
		z.append([x.owner, x.capturer, x.capture_alliance, x.progress, x.rally, q])
	return {"time": time, "units": u, "shots": s, "zones": z, "gold": gold, "winner": winner}


## Client side: make this mirror match the host's snapshot, emitting the same signals
## the host's simulation would have, so views and UI work identically.
func apply_snapshot(snap: Dictionary) -> void:
	time = snap.time
	gold = snap.gold
	var seen := {}
	var u: PackedFloat32Array = snap.units
	for i in range(0, u.size(), UNIT_STRIDE):
		var id := int(u[i])
		seen[id] = true
		var x: SimUnit = _by_id.get(id)
		if x == null:
			x = _add_unit(int(u[i + 1]), UnitTypes.ORDER[int(u[i + 2])], Vector2(u[i + 3], u[i + 4]), id)
		x.pos = Vector2(u[i + 3], u[i + 4])
		x.hp = u[i + 5]
		x.facing = u[i + 6]
		x.moving = u[i + 7] > 0.5
		x.swing = u[i + 8]
		x.flash = u[i + 9]
	for x in units.duplicate():
		if not seen.has(x.id):
			x.hp = 0.0
	_remove_dead()

	shots.clear()
	var s: PackedFloat32Array = snap.shots
	for i in range(0, s.size(), SHOT_STRIDE):
		shots.append({"id": int(s[i]), "from": Vector2(s[i + 1], s[i + 2]), "last": Vector2(s[i + 3], s[i + 4]), "t": s[i + 5], "dur": s[i + 6]})

	for i in zones.size():
		var z := zones[i]
		var d: Array = snap.zones[i]
		var new_owner: int = d[0]
		var new_progress: float = d[3]
		if _got_snapshot and new_owner != z.owner:
			zone_captured.emit(z, new_owner)
		elif _got_snapshot and z.progress == 0.0 and new_progress > 0.0 and z.owner != NEUTRAL:
			zone_under_attack.emit(z, d[1])
		z.owner = new_owner
		z.capturer = d[1]
		z.capture_alliance = d[2]
		z.progress = new_progress
		z.rally = d[4]
		z.queue.clear()
		for item in d[5]:
			z.queue.append({"type": UnitTypes.ORDER[int(item[0])], "t": item[1]})

	var w: int = snap.winner
	if w != winner:
		winner = w
		if w != NO_WINNER:
			game_over.emit(w)
	_got_snapshot = true
