class_name Simulation
extends RefCounted
## Authoritative game state and rules. No nodes and no rendering.
## The host runs step(); clients keep a mirror updated from snapshots (apply_snapshot)
## and never run the rules themselves. Every player action enters through
## apply_command(), which checks the sender owns what it's commanding.
##
## "Player" = one seat with its own gold and army. "Alliance" = the side a player is on;
## allies don't fight each other and capture together. Land units walk on land, boats sail
## on the sea; both use grid pathfinding built from the MapDef.

signal unit_spawned(unit: SimUnit)
signal unit_died(unit: SimUnit)
signal zone_captured(zone: SimZone, player: int)
signal zone_under_attack(zone: SimZone, attacker: int)
signal bounty_earned(player: int, amount: int, at: Vector2)
signal game_over(winning_alliance: int)

const TICK := 1.0 / 30.0
const NEUTRAL := -1
const NO_WINNER := -99
## Seconds to capture an outer country with one unit; each tier above adds a quarter.
const CAPTURE_TIME := 8.0
const AGGRO_RANGE := 9.0
const LEASH_RANGE := 15.0
const POP_CAP := 50
const QUEUE_MAX := 5
const START_GOLD := 200.0
const BASE_INCOME := 2.0
## Share of a unit's cost paid to whoever kills it.
const KILL_BOUNTY := 0.3
const SHOT_SPEED := 38.0
const FORMATION_SPACING := 2.3
const BOAT_SPACING := 5.0
## How close a unit must get to its boat to climb aboard.
const BOARD_RANGE := 3.5
const REPATH_INTERVAL := 1.0
const BUCKET := 6.0
const START_ARMY := ["heavy", "heavy", "infantry", "infantry", "infantry", "infantry", "hero", "ranged", "ranged", "ranged"]

var map: MapDef
var map_size := Vector2(240, 150)
var units: Array[SimUnit] = []
var zones: Array[SimZone] = []
var players: Array[int] = []
var alliance := {}  # player slot -> alliance id
var gold := {}  # player slot -> float
## In-flight arrows and cannonballs: {"id", "from", "target", "src", "dmg", "t", "dur", "last", "cannon"}
var shots: Array[Dictionary] = []
var time := 0.0
var winner := NO_WINNER
var rng := RandomNumberGenerator.new()

var _next_id := 1
var _by_id := {}
var _victory_timer := 0.0
var _mirror := false
var _got_snapshot := false
var _nav_land: AStarGrid2D
var _nav_sea: AStarGrid2D
var _buckets := {}


# ---------------------------------------------------------------- setup

## roster: [{"slot": int, "alliance": int}] in seat order. Clients pass spawn_units = false:
## they mirror the host from snapshots and never run the rules.
func setup(p_map: MapDef, roster: Array, spawn_units := true) -> void:
	rng.seed = 20261015
	map = p_map
	map_size = p_map.size
	_mirror = not spawn_units
	for i in map.zones.size():
		var d: Dictionary = map.zones[i]
		var z := SimZone.new()
		z.id = i
		z.name = d.name
		z.pos = d.pos
		z.radius = d.radius
		z.value = d.value
		z.tier = d.tier
		z.has_port = d.port
		z.port_pos = d.port_pos
		zones.append(z)
	for z in zones:
		z.rally = _default_rally(z)
		z.sea_rally = z.port_pos
	for seat in roster.size():
		var slot: int = roster[seat].slot
		players.append(slot)
		alliance[slot] = roster[seat].alliance
		gold[slot] = START_GOLD
		zones[map.starts[seat]].owner = slot
	if _mirror:
		return
	_build_nav()
	for seat in roster.size():
		var home := zones[map.starts[seat]]
		var spots := _formation_slots(START_ARMY.size(), home.rally, _toward_center(home.pos), FORMATION_SPACING, false)
		for i in START_ARMY.size():
			_add_unit(home.owner, START_ARMY[i], spots[i])
	for g in map.guards:
		var z := zones[g[0]]
		var types: Array = g[1]
		var spots := _formation_slots(types.size(), z.pos, Vector2.RIGHT, FORMATION_SPACING, false)
		for i in types.size():
			_add_unit(NEUTRAL, types[i], spots[i])


## Two-player game (seats 0 and 1 on opposite teams), used by tests and tools.
func setup_duel() -> void:
	setup(MapDef.for_players(2), [{"slot": 0, "alliance": 0}, {"slot": 1, "alliance": 1}])


func _build_nav() -> void:
	_nav_land = _make_grid(true)
	_nav_sea = _make_grid(false)


## Pathfinding grid. Boats keep one cell clear of the coast so they don't scrape along it.
func _make_grid(for_land: bool) -> AStarGrid2D:
	var a := AStarGrid2D.new()
	a.region = Rect2i(0, 0, map.cols, map.rows)
	a.cell_size = Vector2.ONE * MapDef.CELL
	a.offset = Vector2.ONE * MapDef.CELL * 0.5
	a.diagonal_mode = AStarGrid2D.DIAGONAL_MODE_ONLY_IF_NO_OBSTACLES
	a.default_compute_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	a.default_estimate_heuristic = AStarGrid2D.HEURISTIC_OCTILE
	a.update()
	for y in map.rows:
		for x in map.cols:
			var is_land := map.land[y * map.cols + x] == 1
			var solid := not is_land if for_land else (is_land or _touches_land(x, y))
			if solid:
				a.set_point_solid(Vector2i(x, y))
	return a


func _touches_land(x: int, y: int) -> bool:
	for dy in range(-1, 2):
		for dx in range(-1, 2):
			var cx := x + dx
			var cy := y + dy
			if cx >= 0 and cy >= 0 and cx < map.cols and cy < map.rows and map.land[cy * map.cols + cx] == 1:
				return true
	return false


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


## The owned country closest to the middle of the map.
func front_zone(player: int) -> SimZone:
	var best: SimZone = null
	var center := map_size / 2.0
	for z in zones_of(player):
		if best == null or z.pos.distance_to(center) < best.pos.distance_to(center):
			best = z
	return best


func income(player: int) -> float:
	var total := BASE_INCOME
	for z in zones_of(player):
		total += z.value
	return total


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
	if s.naval and not zone.has_port:
		return false
	if gold.get(player, 0.0) < s.cost or zone.queue.size() >= QUEUE_MAX or army_size(player) >= POP_CAP:
		return false
	if s.unique and has_unit_type(player, type):
		return false
	return true


func can_attack(attacker: SimUnit, target: SimUnit) -> bool:
	return target.is_deployed() and are_enemies(attacker.owner, target.owner) \
		and UnitTypes.can_attack(attacker.stats, target.stats)


## Whether a point is somewhere this kind of unit can be.
func navigable(p: Vector2, naval: bool) -> bool:
	if not map.in_bounds(p):
		return false
	if not naval:
		return map.is_land(p)
	return _nav_sea != null and not _nav_sea.is_point_solid(map.cell_of(p)) if not _mirror else map.is_sea(p)


## Closest point a land unit (or boat) can stand on.
func nearest_navigable(p: Vector2, naval: bool) -> Vector2:
	if navigable(p, naval):
		return p
	var start := map.cell_of(p)
	for r in range(1, 80):
		var best := Vector2.INF
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var q := map.cell_center(start + Vector2i(dx, dy))
				if navigable(q, naval) and (best == Vector2.INF or q.distance_to(p) < best.distance_to(p)):
					best = q
		if best != Vector2.INF:
			return best
	return p


## True if a land unit could walk from a to b.
func land_route_exists(a: Vector2, b: Vector2) -> bool:
	var from := map.cell_of(nearest_navigable(a, false))
	var to := map.cell_of(nearest_navigable(b, false))
	return not _nav_land.get_id_path(from, to).is_empty()


# ---------------------------------------------------------------- commands

## Commands are plain dictionaries so they can go over the network unchanged.
## The host overwrites "player" with the sender's real seat before applying.
##   {"type": "move"/"amove", "player", "units": [ids], "to": Vector2}
##   {"type": "attack", "player", "units": [ids], "target": id}
##   {"type": "board", "player", "units": [land unit ids], "boat": id}
##   {"type": "unload", "player", "units": [boat ids], "to": Vector2 on land}
##   {"type": "train", "player", "unit_type", "zone": id}
##   {"type": "rally", "player", "zone": id, "to": Vector2}
func apply_command(cmd: Dictionary) -> void:
	var player: int = cmd.get("player", NEUTRAL)
	if not players.has(player) or _mirror:
		return
	var to: Variant = cmd.get("to")
	match cmd.get("type", ""):
		"move", "amove":
			if to is Vector2:
				var group := _owned_units(player, cmd.get("units", []))
				_formation(group.filter(func(u: SimUnit) -> bool: return not u.naval), to, cmd.type)
				_formation(group.filter(func(u: SimUnit) -> bool: return u.naval), to, cmd.type)
		"attack":
			var target := get_unit(int(cmd.get("target", 0)))
			if target == null:
				return
			for u in _owned_units(player, cmd.get("units", [])):
				if can_attack(u, target):
					u.order = {"kind": "attack", "target": target.id}
					u.target_id = target.id
					u.path = PackedVector2Array()
		"board":
			var boat := get_unit(int(cmd.get("boat", 0)))
			if boat == null or boat.owner != player or not boat.naval:
				return
			for u in _owned_units(player, cmd.get("units", [])):
				if not u.naval:
					u.order = {"kind": "board", "boat": boat.id}
					u.target_id = 0
					u.repath_timer = 0.0
		"unload":
			if not (to is Vector2):
				return
			var landing := nearest_navigable(to, false)
			var boats := _owned_units(player, cmd.get("units", [])).filter(func(u: SimUnit) -> bool: return u.naval and not u.cargo.is_empty())
			for i in boats.size():
				var b: SimUnit = boats[i]
				var dock := nearest_navigable(landing + Vector2(i * 1.5, 0), true)
				b.order = {"kind": "unload", "to": landing, "at": dock}
				b.target_id = 0
				_path_to(b, dock)
		"train":
			var z := get_zone(int(cmd.get("zone", -1)))
			var type := str(cmd.get("unit_type", ""))
			if can_train(player, type, z):
				gold[player] -= UnitTypes.get_stats(type).cost
				z.queue.append({"type": type, "t": 0.0})
		"rally":
			var z := get_zone(int(cmd.get("zone", -1)))
			if z != null and z.owner == player and to is Vector2:
				if z.has_port and map.is_sea(to):
					z.sea_rally = nearest_navigable(to, true)
				else:
					z.rally = nearest_navigable(to, false)


func _owned_units(player: int, ids: Variant) -> Array[SimUnit]:
	var out: Array[SimUnit] = []
	if not (ids is Array):
		return out
	for id in ids:
		var u := get_unit(int(id))
		if u != null and u.owner == player and u.is_deployed():
			out.append(u)
	return out


# ---------------------------------------------------------------- tick

func step(dt: float) -> void:
	if winner != NO_WINNER or _mirror:
		return
	time += dt
	for p in players:
		gold[p] += income(p) * dt
	_update_production(dt)
	_rebuild_buckets()
	for u in units:
		if u.is_deployed():
			_update_unit(u, dt)
	for u in units:
		if not u.is_deployed():
			var boat := get_unit(u.carrier)
			if boat != null:
				u.pos = boat.pos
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
	u.repath_timer -= dt
	u.flash = maxf(0.0, u.flash - dt)
	u.swing = maxf(0.0, u.swing - dt)
	u.moving = false
	var kind: String = u.order.kind

	if kind == "board":
		_update_boarding(u, dt)
		return
	if kind == "unload":
		if _follow_path(u, dt):
			_disembark(u)
		return
	if kind == "attack":
		var ordered := get_unit(u.order.target)
		if ordered == null or not can_attack(u, ordered):
			_go_idle(u)
			kind = "idle"
		else:
			u.target_id = ordered.id

	var target := get_unit(u.target_id)
	if target != null and not can_attack(u, target):
		target = null
	if target == null:
		u.target_id = 0
		if s.dmg > 0.0 and (kind == "idle" or kind == "amove"):
			target = _nearest_enemy(u, maxf(AGGRO_RANGE, s.range + 2.0))
			if target != null:
				u.target_id = target.id
				u.repath_timer = 0.0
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
			_chase(u, target.pos, dt)
	elif kind == "move" or kind == "amove":
		if _follow_path(u, dt):
			_go_idle(u)
	elif u.pos.distance_to(u.guard) > 1.8:
		_chase(u, u.guard, dt)


## Walk straight at a moving point, re-pathing now and then so coasts don't trap us.
func _chase(u: SimUnit, to: Vector2, dt: float) -> void:
	if u.repath_timer <= 0.0 or u.path.is_empty():
		u.repath_timer = REPATH_INTERVAL
		_path_to(u, to)
	_follow_path(u, dt)


## Advance along u.path. Returns true once the end is reached (or progress stalls near it).
func _follow_path(u: SimUnit, dt: float) -> bool:
	while u.path_i < u.path.size() - 1 and u.pos.distance_to(u.path[u.path_i]) < 0.8:
		u.path_i += 1
	if u.path_i >= u.path.size():
		return true
	var goal := u.path[u.path.size() - 1]
	var d := u.pos.distance_to(goal)
	u.stuck_time = u.stuck_time + dt if (d > u.last_dist - 0.002 and d < 4.0) else 0.0
	u.last_dist = d
	if d < 0.5 or u.stuck_time > 0.5:
		return true
	_step_toward(u, u.path[u.path_i], dt)
	return false


func _path_to(u: SimUnit, to: Vector2) -> void:
	var nav := _nav_sea if u.naval else _nav_land
	var from_c := map.cell_of(nearest_navigable(u.pos, u.naval))
	var goal := nearest_navigable(to, u.naval)
	var raw := nav.get_point_path(from_c, map.cell_of(goal), true)
	if raw.is_empty():
		u.path = PackedVector2Array([goal])
	else:
		raw[raw.size() - 1] = goal
		u.path = _smooth(raw, u.naval)
	u.path_i = 0
	u.stuck_time = 0.0
	u.last_dist = INF


## Drop waypoints that can be skipped with a straight, unobstructed walk.
func _smooth(path: PackedVector2Array, naval: bool) -> PackedVector2Array:
	if path.size() <= 2:
		return path
	var out := PackedVector2Array([path[0]])
	var i := 0
	while i < path.size() - 1:
		var j := mini(path.size() - 1, i + 40)
		while j > i + 1 and not _clear_line(path[i], path[j], naval):
			j -= 1
		out.append(path[j])
		i = j
	return out


func _clear_line(a: Vector2, b: Vector2, naval: bool) -> bool:
	var steps := int(a.distance_to(b) / 0.5) + 1
	for k in steps + 1:
		if not navigable(a.lerp(b, float(k) / steps), naval):
			return false
	return true


func _step_toward(u: SimUnit, to: Vector2, dt: float) -> void:
	var delta := to - u.pos
	var d := delta.length()
	if d < 0.001:
		return
	var step := delta / d * minf(d, u.stats.speed * dt)
	u.facing = delta.angle()
	for candidate in [u.pos + step, u.pos + Vector2(step.x, 0), u.pos + Vector2(0, step.y)]:
		if navigable(candidate, u.naval):
			u.pos = candidate
			u.moving = true
			return


func _go_idle(u: SimUnit) -> void:
	u.order = {"kind": "idle"}
	u.guard = u.pos
	u.path = PackedVector2Array()
	u.stuck_time = 0.0
	u.last_dist = INF


# ---------------------------------------------------------------- boats

func _update_boarding(u: SimUnit, dt: float) -> void:
	var boat := get_unit(u.order.boat)
	if boat == null or not boat.is_deployed() or boat.cargo.size() >= boat.stats.capacity:
		_go_idle(u)
		return
	if u.pos.distance_to(boat.pos) <= boat.radius + u.radius + BOARD_RANGE:
		boat.cargo.append(u.id)
		u.carrier = boat.id
		u.pos = boat.pos
		u.order = {"kind": "idle"}
		u.path = PackedVector2Array()
		u.target_id = 0
		return
	if u.repath_timer <= 0.0:
		u.repath_timer = REPATH_INTERVAL
		_path_to(u, nearest_navigable(boat.pos, false))
	_follow_path(u, dt)


func _disembark(boat: SimUnit) -> void:
	var landing: Vector2 = boat.order.to
	var shore := nearest_navigable(boat.pos, false)
	var passengers: Array[SimUnit] = []
	for id in boat.cargo:
		var p := get_unit(id)
		if p != null:
			p.carrier = 0
			p.pos = nearest_navigable(shore + Vector2(rng.randf_range(-1.5, 1.5), rng.randf_range(-1.5, 1.5)), false)
			passengers.append(p)
	boat.cargo.clear()
	_go_idle(boat)
	_formation(passengers, landing, "amove")


# ---------------------------------------------------------------- combat

func _nearest_enemy(u: SimUnit, max_range: float) -> SimUnit:
	var best: SimUnit = null
	var best_d := max_range
	for e: SimUnit in _nearby(u.pos, max_range + 3.0):
		if not e.is_alive() or not can_attack(u, e):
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
	if u.stats.range >= UnitTypes.RANGED_MIN:
		shots.append({
			"id": _new_id(), "from": u.pos, "target": t.id, "src": u.id, "dmg": dmg, "t": 0.0,
			"dur": maxf(0.15, u.pos.distance_to(t.pos) / SHOT_SPEED), "last": t.pos, "cannon": u.naval,
		})
	else:
		_damage(t, dmg, u)


func _hero_near(u: SimUnit) -> bool:
	for h in units:
		if h.type == "hero" and h.owner == u.owner and h.is_deployed() and h.pos.distance_to(u.pos) < UnitTypes.HERO_AURA_RADIUS:
			return true
	return false


func _damage(t: SimUnit, dmg: float, src: SimUnit) -> void:
	t.hp -= dmg
	t.flash = 0.15
	if src != null:
		t.last_hit_by = src.owner
	# Fight back unless explicitly told to move.
	if src != null and src.is_alive() and t.order.kind in ["idle", "amove"] and t.target_id == 0 and can_attack(t, src):
		t.target_id = src.id


func _update_shots(dt: float) -> void:
	for i in range(shots.size() - 1, -1, -1):
		var s := shots[i]
		s.t += dt
		var tgt := get_unit(s.target)
		if tgt != null:
			s.last = tgt.pos
		if s.t >= s.dur:
			if tgt != null and tgt.is_deployed():
				_damage(tgt, s.dmg, get_unit(s.src))
			shots.remove_at(i)


func _remove_dead() -> void:
	# A sinking boat takes its passengers down with it.
	for u in units:
		if not u.is_alive() and u.naval:
			for id in u.cargo:
				var p: SimUnit = _by_id.get(id)
				if p != null:
					p.hp = 0.0
					p.last_hit_by = u.last_hit_by
	for i in range(units.size() - 1, -1, -1):
		var u := units[i]
		if u.is_alive():
			continue
		units.remove_at(i)
		_by_id.erase(u.id)
		if u.carrier != 0:
			var boat: SimUnit = _by_id.get(u.carrier)
			if boat != null:
				boat.cargo.erase(u.id)
		_pay_bounty(u)
		unit_died.emit(u)


func _pay_bounty(u: SimUnit) -> void:
	var killer := u.last_hit_by
	if killer < 0 or not players.has(killer) or not are_enemies(killer, u.owner):
		return
	var amount := roundi(UnitTypes.get_stats(u.type).cost * KILL_BOUNTY)
	if not _mirror:
		gold[killer] += amount
	bounty_earned.emit(killer, amount, u.pos)


# ---------------------------------------------------------------- crowding

func _rebuild_buckets() -> void:
	_buckets.clear()
	for u in units:
		if u.is_deployed():
			var k := _bucket_key(u.pos)
			if not _buckets.has(k):
				_buckets[k] = []
			_buckets[k].append(u)


func _bucket_key(p: Vector2) -> int:
	return int(p.x / BUCKET) + int(p.y / BUCKET) * 1000


func _nearby(p: Vector2, r: float) -> Array:
	var out := []
	var x0 := int((p.x - r) / BUCKET)
	var x1 := int((p.x + r) / BUCKET)
	var y0 := int((p.y - r) / BUCKET)
	var y1 := int((p.y + r) / BUCKET)
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var k := x + y * 1000
			if _buckets.has(k):
				out.append_array(_buckets[k])
	return out


## Push overlapping units apart (land units with land units, boats with boats).
func _separate() -> void:
	_rebuild_buckets()
	for a in units:
		if not a.is_deployed():
			continue
		for b: SimUnit in _nearby(a.pos, 3.0):
			if b.id <= a.id or b.naval != a.naval:
				continue
			var min_d: float = a.radius + b.radius
			var delta: Vector2 = b.pos - a.pos
			var d2 := delta.length_squared()
			if d2 >= min_d * min_d:
				continue
			var d := sqrt(d2)
			var normal := delta / d if d > 0.0001 else Vector2.RIGHT
			var overlap := (min_d - d) * 0.5
			# Bigger units get pushed around less; nobody gets pushed off their terrain.
			var ma := a.radius * a.radius
			var mb: float = b.radius * b.radius
			var na: Vector2 = a.pos - normal * overlap * mb / (ma + mb)
			var nb: Vector2 = b.pos + normal * overlap * ma / (ma + mb)
			if navigable(na, a.naval):
				a.pos = na
			if navigable(nb, b.naval):
				b.pos = nb


# ---------------------------------------------------------------- territory

## Capture works by border: land units anywhere inside a country count toward it.
func _update_zones(dt: float) -> void:
	var by_zone := {}  # zone id -> [counts by alliance, counts by player]
	for u in units:
		if u.naval or not u.is_deployed():
			continue
		var c := map.country_at(u.pos)
		if c < 0:
			continue
		if not by_zone.has(c):
			by_zone[c] = [{}, {}]
		var al := alliance_of(u.owner) if u.owner != NEUTRAL else NEUTRAL
		by_zone[c][0][al] = by_zone[c][0].get(al, 0) + 1
		by_zone[c][1][u.owner] = by_zone[c][1].get(u.owner, 0) + 1
	for z in zones:
		var tallies: Array = by_zone.get(z.id, [{}, {}])
		var counts: Dictionary = tallies[0]
		var per_player: Dictionary = tallies[1]
		var capture_time := capture_time_of(z)
		var owner_al := alliance_of(z.owner) if z.owner != NEUTRAL else NEUTRAL
		if counts.size() == 1:
			var al: int = counts.keys()[0]
			if al != NEUTRAL and al != owner_al:
				if z.capture_alliance != NEUTRAL and z.capture_alliance != al:
					# Another side had progress here: drain it first.
					z.progress -= dt / capture_time * 1.5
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
					z.progress += dt / capture_time * minf(2.0, 1.0 + 0.15 * (n - 1))
					if z.progress >= 1.0:
						_capture(z, lead)
				continue
		# Empty, or only defenders present: progress decays. Contested: frozen.
		if counts.is_empty() or (counts.size() == 1 and (counts.has(owner_al) or counts.has(NEUTRAL))):
			z.progress = maxf(0.0, z.progress - dt / capture_time * 0.75)
			if z.progress == 0.0:
				z.capture_alliance = NEUTRAL
				z.capturer = NEUTRAL


func capture_time_of(z: SimZone) -> float:
	return CAPTURE_TIME * (1.0 + 0.25 * (z.tier - 1))


## Units of each side inside a country's borders: {alliance (or NEUTRAL): count}.
func presence_in(zone: SimZone) -> Dictionary:
	var counts := {}
	for u in units:
		if not u.naval and u.is_deployed() and map.country_at(u.pos) == zone.id:
			var al := alliance_of(u.owner) if u.owner != NEUTRAL else NEUTRAL
			counts[al] = counts.get(al, 0) + 1
	return counts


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
	z.sea_rally = z.port_pos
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
	u.facing = _toward_center(p).angle()
	u.cooldown = rng.randf() * 0.5
	units.append(u)
	_by_id[u.id] = u
	unit_spawned.emit(u)
	return u


func _spawn_at(z: SimZone, type: String) -> void:
	var jitter := Vector2(rng.randf_range(-1, 1), rng.randf_range(-1, 1))
	var u: SimUnit
	if UnitTypes.get_stats(type).naval:
		u = _add_unit(z.owner, type, z.port_pos)
		_path_to(u, z.sea_rally + jitter * 2.0)
	else:
		u = _add_unit(z.owner, type, nearest_navigable(z.pos + _toward_center(z.pos) * 1.5 + jitter, false))
		_path_to(u, z.rally + jitter * 1.5)
	u.order = {"kind": "move", "to": u.path[u.path.size() - 1]}
	u.guard = u.order.to


func _toward_center(p: Vector2) -> Vector2:
	var dir := map_size / 2.0 - p
	return dir.normalized() if dir.length() > 0.1 else Vector2.RIGHT


func _default_rally(z: SimZone) -> Vector2:
	return map.nearest(z.pos + _toward_center(z.pos) * (z.radius + 2.0), true)


## Grid positions for n units centred on `at`, with row 0 furthest toward `fwd`.
func _formation_slots(n: int, at: Vector2, fwd: Vector2, spacing: float, naval: bool) -> Array[Vector2]:
	var side := Vector2(-fwd.y, fwd.x)
	var cols := ceili(sqrt(n * 1.6))
	var rows := ceili(float(n) / cols)
	var out: Array[Vector2] = []
	for i in n:
		var row := i / cols
		var col := i % cols
		var in_row := mini(cols, n - row * cols)
		var offset := (col - (in_row - 1) / 2.0) * spacing
		var ahead := ((rows - 1) / 2.0 - row) * spacing
		var p := at + side * offset + fwd * ahead
		out.append(nearest_navigable(p, naval) if _nav_land != null else p)
	return out


## Lines the group up facing its destination (heavies in front, archers at the back)
## and gives each unit its own path there.
func _formation(group: Array, to: Vector2, kind: String) -> void:
	var n := group.size()
	if n == 0:
		return
	var naval: bool = group[0].naval
	var goal := nearest_navigable(to, naval)
	var center := Vector2.ZERO
	for u in group:
		center += u.pos
	center /= n
	var fwd := goal - center
	fwd = fwd.normalized() if fwd.length() > 0.5 else Vector2.RIGHT
	var rank := {"heavy": 0, "infantry": 1, "hero": 2, "ranged": 3, "galleon": 0, "sloop": 1}
	var sorted := group.duplicate()
	sorted.sort_custom(func(a: SimUnit, b: SimUnit) -> bool: return rank[a.type] < rank[b.type])
	var spots := _formation_slots(n, goal, fwd, BOAT_SPACING if naval else FORMATION_SPACING, naval)
	for i in n:
		var u: SimUnit = sorted[i]
		u.order = {"kind": kind, "to": spots[i]}
		u.guard = spots[i]
		u.target_id = 0
		_path_to(u, spots[i])


func _new_id() -> int:
	_next_id += 1
	return _next_id - 1


# ---------------------------------------------------------------- network snapshots

const UNIT_STRIDE := 12
const SHOT_STRIDE := 8


## Everything a client needs to draw the game, packed compactly.
func encode_snapshot() -> Dictionary:
	var u := PackedFloat32Array()
	u.resize(units.size() * UNIT_STRIDE)
	var i := 0
	for x in units:
		for v in [x.id, x.owner, UnitTypes.ORDER.find(x.type), x.pos.x, x.pos.y, x.hp, x.facing,
				float(x.moving), x.swing, x.flash, x.carrier, x.last_hit_by]:
			u[i] = v
			i += 1
	var s := PackedFloat32Array()
	for x in shots:
		s.append_array([x.id, x.from.x, x.from.y, x.last.x, x.last.y, x.t, x.dur, float(x.cannon)])
	var z := []
	for x in zones:
		var q := []
		for item in x.queue:
			q.append([UnitTypes.ORDER.find(item.type), item.t])
		z.append([x.owner, x.capturer, x.capture_alliance, x.progress, x.rally, q, x.sea_rally])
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
		x.carrier = int(u[i + 10])
		x.last_hit_by = int(u[i + 11])
	for x in units:
		x.cargo.clear()
	for x in units:
		if not seen.has(x.id):
			x.hp = 0.0
		elif x.carrier != 0 and _by_id.has(x.carrier):
			_by_id[x.carrier].cargo.append(x.id)
	_remove_dead()

	shots.clear()
	var s: PackedFloat32Array = snap.shots
	for i in range(0, s.size(), SHOT_STRIDE):
		shots.append({"id": int(s[i]), "from": Vector2(s[i + 1], s[i + 2]), "last": Vector2(s[i + 3], s[i + 4]), "t": s[i + 5], "dur": s[i + 6], "cannon": s[i + 7] > 0.5})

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
		z.sea_rally = d[6]
		z.queue.clear()
		for item in d[5]:
			z.queue.append({"type": UnitTypes.ORDER[int(item[0])], "t": item[1]})

	var w: int = snap.winner
	if w != winner:
		winner = w
		if w != NO_WINNER:
			game_over.emit(w)
	_got_snapshot = true
