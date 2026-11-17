class_name Simulation
extends RefCounted
## Authoritative game state and rules. No nodes and no rendering.
## The host runs step(); clients keep a mirror updated from snapshots (SnapshotCodec)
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
signal player_eliminated(player: int)
signal game_over(winning_alliance: int)
signal turn_started(turn: int)
signal plundered(player: int, amount: int, zone: SimZone)
signal tribute_sent(from: int, to: int, amount: int)
signal research_done(player: int, kind: String, level: int)

const TICK := 1.0 / 30.0
const NEUTRAL := -1
const NO_WINNER := -99
## Seconds to capture an outer country with one unit; each tier above adds a quarter.
const CAPTURE_TIME := 8.0
const AGGRO_RANGE := 9.0
const LEASH_RANGE := 15.0
const POP_CAP := 50
## Supply: your army limit grows with the countries you hold (like food from cities in
## WC3 Risk), up to POP_CAP. Units you already have are never taken away.
const SUPPLY_BASE := 20
const SUPPLY_PER_COUNTRY := 4
const QUEUE_MAX := 5
const START_GOLD := 200.0
const BASE_INCOME := 2.0
## Share of a unit's cost paid to whoever kills it.
const KILL_BOUNTY := 0.3
## Anti-snowball rules:
## a player's home country takes this many times longer to capture while they still hold it,
const HOMELAND_CAPTURE_MULT := 2.0
## each country the capturer already owns makes further captures this much slower (capped),
const EMPIRE_CAPTURE_SLOWDOWN := 0.06
const EMPIRE_SLOWDOWN_CAP := 0.6
## units fighting inside their own side's territory hit this much harder,
const HOME_GROUND_MULT := 1.15
## and players below the average country count get this much gold/s per country behind.
const CATCH_UP_INCOME := 1.0
const CATCH_UP_CAP := 4.0
const SHOT_SPEED := 38.0
const FORMATION_SPACING := 2.3
const BOAT_SPACING := 5.0
## How close a unit must get to its boat to climb aboard.
const BOARD_RANGE := 3.5
const REPATH_INTERVAL := 1.0
## Give up chasing a target we can't get closer to after this long, and ignore it for a while.
const CHASE_GIVE_UP := 4.0
const IGNORE_FOR := 15.0
## Give up walking to a boat after this long.
const BOARD_GIVE_UP := 40.0
## Troops standing at the shore nearest their boat can board it from this far (rowing out).
const DOCK_REACH := 14.0
## A player with no countries has this long to retake one before they're out of the game.
const HOMELESS_GRACE := 60.0
## Seconds without real movement before a unit re-plans, and how many re-plans before it gives up.
const BLOCKED_CHECK := 1.5
const MAX_REPATHS := 3
## Idle units only walk back to their post when pushed or lured further than this.
const GUARD_SLACK := 5.0
const BUCKET := 6.0
## Countries shoot at enemies near their capital. Capitals hit harder; Fortifications research
## adds damage and range.
const TOWER_RANGE := 7.5
const TOWER_DMG := 12.0
const TOWER_COOLDOWN := 1.5
const CAPITAL_TOWER_MULT := 1.5
## Player-wide research, bought at any country. One project at a time.
const RESEARCH := {
	"weapons": {"name": "Weapons", "costs": [120, 200, 300], "time": 24.0, "desc": "+10% damage per level"},
	"armor": {"name": "Armor", "costs": [120, 200, 300], "time": 24.0, "desc": "-10% damage taken per level"},
	"forts": {"name": "Fortifications", "costs": [90, 160, 240], "time": 20.0, "desc": "Country towers +50% damage and +1 range per level"},
}
const RESEARCH_ORDER := ["weapons", "armor", "forts"]
const RESEARCH_MAX := 3
const WEAPONS_PER_LEVEL := 0.10
const ARMOR_PER_LEVEL := 0.10
## Lobby options and their defaults. victory: share of all countries an alliance must hold.
## fog: players only see enemies near their own units and countries (a view-side rule;
## the simulation itself always knows everything).
const DEFAULT_OPTIONS := {"turn_time": 45.0, "victory": 0.75, "towers": true, "start_gold": 200.0, "fog": false}
## Gold for taking a country from another player (not from neutrals), per tier; capitals double.
const PLUNDER_PER_TIER := 30
const TRIBUTE_STEP := 100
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
var _catch_up_cache := {}
## Players currently without a country: player -> time they lost their last one.
var homeless_since := {}
var options := DEFAULT_OPTIONS.duplicate()
var turn := 0
## {player: {"weapons": level, "armor": level, "forts": level}} and
## {player: {"kind": String, "t": seconds done}} for the project in progress.
var research := {}
var researching := {}
var eliminated := {}
var _catch_up_timer := 0.0


# ---------------------------------------------------------------- setup

## roster: [{"slot": int, "alliance": int}] in seat order. Clients pass spawn_units = false:
## they mirror the host from snapshots and never run the rules.
func setup(p_map: MapDef, roster: Array, spawn_units := true, p_options := {}) -> void:
	rng.seed = 20261015
	options = DEFAULT_OPTIONS.duplicate()
	options.merge(p_options, true)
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
		z.region = d.get("region", -1)
		zones.append(z)
	for z in zones:
		z.rally = _default_rally(z)
		z.sea_rally = z.port_pos
	for seat in roster.size():
		var slot: int = roster[seat].slot
		players.append(slot)
		alliance[slot] = roster[seat].alliance
		gold[slot] = float(options.start_gold)
		research[slot] = {"weapons": 0, "armor": 0, "forts": 0}
		zones[map.starts[seat]].owner = slot
		zones[map.starts[seat]].home_of = slot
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
	for r in map.regions.size():
		if region_owner(r) == player:
			total += map.regions[r].bonus
	return total + catch_up_bonus(player)


## The player holding every country in region `r`, or NEUTRAL.
func region_owner(r: int) -> int:
	var owner := NEUTRAL
	for id in map.regions[r].zones:
		var o := zones[id].owner
		if o == NEUTRAL or (owner != NEUTRAL and o != owner):
			return NEUTRAL
		owner = o
	return owner


## How many of region `r`'s countries `player` holds.
func region_count(r: int, player: int) -> int:
	var n := 0
	for id in map.regions[r].zones:
		if zones[id].owner == player:
			n += 1
	return n


func turn_time() -> float:
	return float(options.turn_time)


## Seconds until the next turn (when region support arrives).
func turn_left() -> float:
	return turn_time() - fmod(time, turn_time())


## Countries an alliance must hold to win.
func victory_target() -> int:
	return clampi(ceili(float(options.victory) * zones.size() - 0.001), 1, zones.size())


func research_level(player: int, kind: String) -> int:
	return research.get(player, {}).get(kind, 0)


func research_cost(player: int, kind: String) -> int:
	var lvl := research_level(player, kind)
	return RESEARCH[kind].costs[lvl] if lvl < RESEARCH_MAX else 0


func can_research(player: int, kind: String) -> bool:
	return RESEARCH.has(kind) and players.has(player) and not researching.has(player) \
		and research_level(player, kind) < RESEARCH_MAX and gold.get(player, 0.0) >= research_cost(player, kind) \
		and not zones_of(player).is_empty()


## Extra gold/s for players holding fewer countries than the average player still in the game.
## Cached once per simulated second on the host.
func catch_up_bonus(player: int) -> float:
	if _catch_up_cache.has(player):
		return _catch_up_cache[player]
	return _compute_catch_up(player)


func _compute_catch_up(player: int) -> float:
	var owned := {}
	for z in zones:
		if z.owner != NEUTRAL:
			owned[z.owner] = owned.get(z.owner, 0) + 1
	var alive := 0
	var total := 0
	for p in players:
		if owned.has(p) or _has_units(p):
			alive += 1
			total += owned.get(p, 0)
	if alive == 0 or not (owned.has(player) or _has_units(player)):
		return 0.0
	var behind: float = float(total) / alive - owned.get(player, 0)
	return clampf(behind * CATCH_UP_INCOME, 0.0, CATCH_UP_CAP)


func _has_units(player: int) -> bool:
	for u in units:
		if u.owner == player:
			return true
	return false


## Supply used: units plus those in training. Transports (sloops) are free.
func army_size(player: int) -> int:
	var n := 0
	for u in units:
		if u.owner == player:
			n += u.stats.get("supply", 1)
	for z in zones_of(player):
		for item in z.queue:
			n += UnitTypes.get_stats(item.type).get("supply", 1)
	return n


## Most units (trained or training) this player may have right now.
func supply_cap(player: int) -> int:
	return mini(POP_CAP, SUPPLY_BASE + SUPPLY_PER_COUNTRY * zones_of(player).size())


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
	if gold.get(player, 0.0) < s.cost or zone.queue.size() >= QUEUE_MAX:
		return false
	if s.get("supply", 1) > 0 and army_size(player) >= supply_cap(player):
		return false
	if s.unique and has_unit_type(player, type):
		return false
	if type == "hero" and zone.home_of == NEUTRAL:
		return false  # heroes are trained at capitals only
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
##   {"type": "stop", "player", "units": [ids]}
##   {"type": "train", "player", "unit_type", "zone": id}
##   {"type": "rally", "player", "zone": id, "to": Vector2}
##   {"type": "research", "player", "research": "weapons"/"armor"/"forts"}
##   {"type": "tribute", "player", "to": ally slot, "amount": gold}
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
					u.chase_best = INF
					u.chase_timer = 0.0
					u.ignore.erase(target.id)
		"board":
			var boat := get_unit(int(cmd.get("boat", 0)))
			if boat == null or boat.owner != player or not boat.naval:
				return
			for u in _owned_units(player, cmd.get("units", [])):
				if not u.naval:
					u.order = {"kind": "board", "boat": boat.id, "since": time}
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
		"stop":
			for u in _owned_units(player, cmd.get("units", [])):
				_go_idle(u)
				u.target_id = 0
		"train":
			var z := get_zone(int(cmd.get("zone", -1)))
			var type := str(cmd.get("unit_type", ""))
			if can_train(player, type, z):
				gold[player] -= UnitTypes.get_stats(type).cost
				z.queue.append({"type": type, "t": 0.0})
		"tribute":
			var ally := int(cmd.get("to", NEUTRAL))
			var amount := mini(int(cmd.get("amount", 0)), int(gold.get(player, 0.0)))
			if amount > 0 and ally != player and players.has(ally) and not are_enemies(player, ally) and not eliminated.has(ally):
				gold[player] -= amount
				gold[ally] += amount
				tribute_sent.emit(player, ally, amount)
		"research":
			var kind := str(cmd.get("research", ""))
			if can_research(player, kind):
				gold[player] -= research_cost(player, kind)
				researching[player] = {"kind": kind, "t": 0.0}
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
	_catch_up_timer -= dt
	if _catch_up_timer <= 0.0:
		_catch_up_timer = 1.0
		_catch_up_cache.clear()
		for p in players:
			_catch_up_cache[p] = _compute_catch_up(p)
	for p in players:
		gold[p] += income(p) * dt
	var now_turn := int(time / turn_time())
	if now_turn > turn:
		turn = now_turn
		_new_turn()
	_update_research(dt)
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
	_update_towers(dt)
	_update_shots(dt)
	_remove_dead()
	_update_zones(dt)
	_victory_timer -= dt
	if _victory_timer <= 0.0:
		_victory_timer = 0.5
		_check_victory()


## Each turn, every complete region sends its owner a free unit (Risk's "spawn support").
func _new_turn() -> void:
	for r in map.regions.size():
		var owner := region_owner(r)
		if owner == NEUTRAL:
			continue
		var region: Dictionary = map.regions[r]
		var seat := zones[region.zones[0]]
		for id in region.zones:
			var z := zones[id]
			if z.home_of == owner or (seat.home_of != owner and z.tier > seat.tier):
				seat = z
		var count := 2 if region.zones.size() >= 5 else 1
		for i in count:
			if army_size(owner) < supply_cap(owner):
				_spawn_at(seat, region.support)
	turn_started.emit(turn)


func _update_research(dt: float) -> void:
	for p in researching.keys():
		var r: Dictionary = researching[p]
		r.t += dt
		if r.t >= RESEARCH[r.kind].time:
			researching.erase(p)
			research[p][r.kind] += 1
			research_done.emit(p, r.kind, research[p][r.kind])


func tower_range(z: SimZone) -> float:
	return TOWER_RANGE + research_level(z.owner, "forts")


func tower_damage(z: SimZone) -> float:
	var dmg := TOWER_DMG * (1.0 + 0.25 * (z.tier - 1)) * (1.0 + 0.5 * research_level(z.owner, "forts"))
	if z.home_of != NEUTRAL and z.home_of == z.owner:
		dmg *= CAPITAL_TOWER_MULT
	return dmg


## Owned countries shoot the nearest enemy near their capital.
func _update_towers(dt: float) -> void:
	if not options.towers:
		return
	for z in zones:
		if z.owner == NEUTRAL:
			continue
		z.tower_cd -= dt
		if z.tower_cd > 0.0:
			continue
		var reach := tower_range(z)
		var best: SimUnit = null
		var best_d := reach
		for e: SimUnit in _nearby(z.pos, reach + 3.0):
			if not e.is_deployed() or not are_enemies(z.owner, e.owner):
				continue
			var d := e.pos.distance_to(z.pos) - e.radius
			if d < best_d:
				best_d = d
				best = e
		if best == null:
			continue
		z.tower_cd = TOWER_COOLDOWN
		var from := z.pos + Vector2(0, -0.5)
		shots.append({
			"id": _new_id(), "from": from, "target": best.id, "src": 0, "owner": z.owner,
			"dmg": tower_damage(z), "t": 0.0, "dur": maxf(0.15, from.distance_to(best.pos) / SHOT_SPEED),
			"last": best.pos, "kind": "arrow",
		})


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
			if u.pos.distance_to(u.order.at) < 8.0:
				_disembark(u)
			else:
				_go_idle(u)  # couldn't reach the landing spot; keep the troops aboard
		return
	# A healer that has reached the end of an attack-move stops there, instead of
	# tending the wounded around it forever without ever finishing the order.
	if s.get("heal", 0.0) > 0.0 and kind == "amove" and u.pos.distance_to(u.order.to) < 6.0:
		_go_idle(u)
		kind = "idle"
	if s.get("heal", 0.0) > 0.0 and kind != "move" and _update_healer(u, dt):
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
				u.chase_best = INF
				u.chase_timer = 0.0
	# Idle units don't chase forever; they return to their post.
	if target != null and kind == "idle" and u.guard.distance_to(target.pos) > LEASH_RANGE:
		target = null
		u.target_id = 0

	if target != null and kind != "move":
		var gap := u.pos.distance_to(target.pos) - u.radius - target.radius
		if gap <= s.range:
			u.facing = (target.pos - u.pos).angle()
			u.chase_best = gap
			u.chase_timer = 0.0
			if u.cooldown <= 0.0:
				_attack(u, target)
		else:
			# Can't close the distance (across water, around a coast)? Drop it for a while.
			u.chase_timer += dt
			if gap < u.chase_best - 0.5:
				u.chase_best = gap
				u.chase_timer = 0.0
			elif u.chase_timer > CHASE_GIVE_UP:
				u.ignore[target.id] = time + IGNORE_FOR
				u.target_id = 0
				u.chase_best = INF
				u.chase_timer = 0.0
				if kind == "attack":
					_go_idle(u)
				elif kind == "idle":
					u.path = PackedVector2Array()
				return
			_chase(u, target.pos, dt)
	elif kind == "move" or kind == "amove":
		if _follow_path(u, dt):
			_go_idle(u)
	elif u.pos.distance_to(u.guard) > GUARD_SLACK:
		_chase(u, u.guard, dt)


## Walk straight at a moving point, re-pathing now and then so coasts don't trap us.
func _chase(u: SimUnit, to: Vector2, dt: float) -> void:
	if u.repath_timer <= 0.0 or u.path.is_empty():
		u.repath_timer = REPATH_INTERVAL
		_path_to(u, to)
	_follow_path(u, dt)


## Advance along u.path. Returns true once the end is reached (or progress stalls near it).
func _follow_path(u: SimUnit, dt: float) -> bool:
	# Move on to the next waypoint when close, but not before the way there is clear
	# (cutting a coastal corner early would walk us into the sea and stall).
	while u.path_i < u.path.size() - 1 and u.pos.distance_to(u.path[u.path_i]) < 0.8 			and (u.pos.distance_to(u.path[u.path_i]) < 0.2 or _clear_line(u.pos, u.path[u.path_i + 1], u.naval)):
		u.path_i += 1
	if u.path_i >= u.path.size():
		return true
	var goal := u.path[u.path.size() - 1]
	var d := u.pos.distance_to(goal)
	u.stuck_time = u.stuck_time + dt if (d > u.last_dist - 0.002 and d < 4.0) else 0.0
	u.last_dist = d
	if d < 0.5 or u.stuck_time > 0.5:
		return true
	# Blocked (pushed off the route onto a coastline, or jammed in a crowd): re-plan from
	# here; after a few failed tries, give up and hold position.
	u.progress_timer += dt
	if u.progress_timer >= BLOCKED_CHECK:
		var left: float = _route_left(u)
		# The first check after a (re)plan only records where we are: a fresh route always
		# looks like progress, which used to reset the retry count and loop forever.
		var first := is_inf(u.progress_left)
		var stalled: bool = not first and left > u.progress_left - 0.75
		u.progress_timer = 0.0
		u.progress_left = left
		if stalled:
			u.repaths += 1
			if u.repaths > MAX_REPATHS or d < 6.0:
				return true
			_path_to(u, goal)
		elif not first:
			u.repaths = 0
	_step_toward(u, u.path[u.path_i], dt)
	return false


func _path_to(u: SimUnit, to: Vector2) -> void:
	_set_path(u, _plan(u.pos, to, u.naval))


## A smoothed route from `from` to `to` for land units or boats.
func _plan(from: Vector2, to: Vector2, naval: bool) -> PackedVector2Array:
	var nav := _nav_sea if naval else _nav_land
	var from_c := map.cell_of(nearest_navigable(from, naval))
	var goal := nearest_navigable(to, naval)
	var raw := nav.get_point_path(from_c, map.cell_of(goal), true)
	if raw.is_empty():
		return PackedVector2Array([goal])
	raw[raw.size() - 1] = goal
	return _smooth(raw, naval)


func _set_path(u: SimUnit, path: PackedVector2Array) -> void:
	u.path = path
	u.path_i = 0
	u.stuck_time = 0.0
	u.last_dist = INF
	u.progress_timer = 0.0
	u.progress_left = INF


## Distance still to walk along the current path.
func _route_left(u: SimUnit) -> float:
	if u.path_i >= u.path.size():
		return 0.0
	var total := u.pos.distance_to(u.path[u.path_i])
	for k in range(u.path_i, u.path.size() - 1):
		total += u.path[k].distance_to(u.path[k + 1])
	return total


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


## Healers: heal the most-wounded ally in range, or walk toward one nearby.
## Returns true if busy healing (so the normal order logic waits).
func _update_healer(u: SimUnit, dt: float) -> bool:
	var reach: float = u.stats.heal_range
	var patient: SimUnit = null
	var worst := 0.0
	for a: SimUnit in _nearby(u.pos, reach + 6.0):
		if a == u or a.naval or not a.is_deployed() or are_enemies(a.owner, u.owner):
			continue
		var missing: float = a.stats.hp - a.hp
		if missing > 1.0 and missing > worst and a.pos.distance_to(u.pos) <= reach + 6.0:
			worst = missing
			patient = a
	if patient == null:
		return false
	if u.pos.distance_to(patient.pos) <= reach:
		u.facing = (patient.pos - u.pos).angle()
		if u.cooldown <= 0.0:
			u.cooldown = u.stats.cooldown
			u.swing = 0.22
			shots.append({
				"id": _new_id(), "from": u.pos, "target": patient.id, "src": u.id, "dmg": u.stats.heal, "t": 0.0,
				"dur": maxf(0.15, u.pos.distance_to(patient.pos) / 25.0), "last": patient.pos, "kind": "heal",
			})
		return true
	if u.order.kind == "idle" and u.guard.distance_to(patient.pos) < LEASH_RANGE:
		_chase(u, patient.pos, dt)
		return true
	return false


func _go_idle(u: SimUnit) -> void:
	u.order = {"kind": "idle"}
	u.guard = u.pos
	u.path = PackedVector2Array()
	u.stuck_time = 0.0
	u.last_dist = INF


# ---------------------------------------------------------------- boats

func _update_boarding(u: SimUnit, dt: float) -> void:
	var boat := get_unit(u.order.boat)
	if boat == null or not boat.is_deployed() or boat.cargo.size() >= boat.stats.capacity \
			or time - u.order.get("since", time) > BOARD_GIVE_UP:
		_go_idle(u)
		return
	var shore := nearest_navigable(boat.pos, false)
	var at_dock := u.pos.distance_to(shore) < 2.0 and u.pos.distance_to(boat.pos) < DOCK_REACH
	if at_dock or u.pos.distance_to(boat.pos) <= boat.radius + u.radius + BOARD_RANGE:
		boat.cargo.append(u.id)
		u.carrier = boat.id
		u.pos = boat.pos
		u.order = {"kind": "idle"}
		u.path = PackedVector2Array()
		u.target_id = 0
		return
	if u.repath_timer <= 0.0:
		u.repath_timer = REPATH_INTERVAL
		_path_to(u, shore)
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
		if not e.is_alive() or not can_attack(u, e) or u.ignore.get(e.id, 0.0) > time:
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
	if not u.naval and _on_home_ground(u):
		dmg *= HOME_GROUND_MULT
	dmg *= 1.0 + WEAPONS_PER_LEVEL * research_level(u.owner, "weapons")
	u.cooldown = u.stats.cooldown
	u.swing = 0.22
	if u.stats.range >= UnitTypes.RANGED_MIN:
		shots.append({
			"id": _new_id(), "from": u.pos, "target": t.id, "src": u.id, "dmg": dmg, "t": 0.0,
			"dur": maxf(0.15, u.pos.distance_to(t.pos) / SHOT_SPEED), "last": t.pos, "kind": "cannon" if u.naval else "arrow",
		})
	else:
		_damage(t, dmg, u)


func _on_home_ground(u: SimUnit) -> bool:
	if u.owner == NEUTRAL:
		return true  # garrisons defend their own country
	var c := map.country_at(u.pos)
	return c >= 0 and zones[c].owner != NEUTRAL and not are_enemies(zones[c].owner, u.owner)


func _hero_near(u: SimUnit) -> bool:
	for h in units:
		if h.type == "hero" and h.owner == u.owner and h.is_deployed() and h.pos.distance_to(u.pos) < UnitTypes.HERO_AURA_RADIUS:
			return true
	return false


func _damage(t: SimUnit, dmg: float, src: SimUnit, owner := NEUTRAL) -> void:
	t.hp -= dmg * (1.0 - ARMOR_PER_LEVEL * research_level(t.owner, "armor"))
	if src == null and owner != NEUTRAL:
		t.last_hit_by = owner  # tower kills pay bounty too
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
				if s.kind == "heal":
					tgt.hp = minf(tgt.stats.hp, tgt.hp + s.dmg)
				else:
					_damage(tgt, s.dmg, get_unit(s.src), s.get("owner", NEUTRAL))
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
		# One side present captures; a side outnumbering everyone else 3:1 also captures,
		# at half speed (so a lone straggler in a corner can't hold a country forever).
		var al := NEUTRAL
		var pace := 1.0
		if counts.size() == 1:
			al = counts.keys()[0]
		elif counts.size() > 1:
			var top: int = counts.keys()[0]
			var total := 0
			for k in counts:
				total += counts[k]
				if counts[k] > counts[top]:
					top = k
			if counts[top] >= 3 * (total - counts[top]):
				al = top
				pace = 0.5
		if al != NEUTRAL:
			if al != owner_al:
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
					z.progress += dt / capture_time_of(z, lead) * minf(2.0, 1.0 + 0.15 * (n - 1)) * pace
					if z.progress >= 1.0:
						_capture(z, lead)
				continue
		# Empty, or only defenders present: progress decays. Contested: frozen.
		if counts.is_empty() or (counts.size() == 1 and (counts.has(owner_al) or counts.has(NEUTRAL))):
			z.progress = maxf(0.0, z.progress - dt / capture_time * 0.75)
			if z.progress == 0.0:
				z.capture_alliance = NEUTRAL
				z.capturer = NEUTRAL


## Seconds for one unit to capture `z`. Bigger prizes, homelands and big empires take longer.
func capture_time_of(z: SimZone, capturer := NEUTRAL) -> float:
	var t := CAPTURE_TIME * (1.0 + 0.25 * (z.tier - 1))
	if z.home_of != NEUTRAL and z.owner == z.home_of:
		t *= HOMELAND_CAPTURE_MULT
	if capturer != NEUTRAL:
		t *= 1.0 + minf(EMPIRE_SLOWDOWN_CAP, EMPIRE_CAPTURE_SLOWDOWN * zones_of(capturer).size())
	return t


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
		# Sacking an enemy's country pays; a capital pays double.
		var loot := PLUNDER_PER_TIER * z.tier * (2 if z.home_of == z.owner else 1)
		gold[player] += loot
		plundered.emit(player, loot, z)
	z.queue.clear()
	z.owner = player
	z.progress = 0.0
	z.capture_alliance = NEUTRAL
	z.capturer = NEUTRAL
	z.rally = _default_rally(z)
	z.sea_rally = z.port_pos
	zone_captured.emit(z, player)


func _check_victory() -> void:
	# No countries for too long: you're out (your remaining units are disbanded).
	for p in players:
		if eliminated.has(p) or not zones_of(p).is_empty():
			homeless_since.erase(p)
			continue
		if not homeless_since.has(p):
			homeless_since[p] = time
		elif time - homeless_since[p] > HOMELESS_GRACE:
			eliminated[p] = true
			homeless_since.erase(p)
			for u in units_of(p):
				u.hp = 0.0
				u.last_hit_by = -1
			_remove_dead()
			player_eliminated.emit(p)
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
		if holdings[al] >= victory_target():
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
	var rank := {"heavy": 0, "infantry": 1, "hero": 2, "ranged": 3, "healer": 4, "galleon": 0, "sloop": 1}
	var sorted := group.duplicate()
	sorted.sort_custom(func(a: SimUnit, b: SimUnit) -> bool: return rank[a.type] < rank[b.type])
	var spots := _formation_slots(n, goal, fwd, BOAT_SPACING if naval else FORMATION_SPACING, naval)
	# Plan one route for the group and share it, instead of one search per unit
	# (big armies would otherwise cause a hitch). Stragglers get their own route.
	var shared := _plan(center, goal, naval) if n >= 3 else PackedVector2Array()
	for i in n:
		var u: SimUnit = sorted[i]
		u.order = {"kind": kind, "to": spots[i]}
		u.guard = spots[i]
		u.target_id = 0
		u.repaths = 0
		if shared.size() >= 2 and u.pos.distance_to(center) < 12.0 and _clear_line(u.pos, shared[1], naval):
			var p := shared.duplicate()
			p[0] = u.pos
			p[p.size() - 1] = spots[i]
			_set_path(u, p)
		else:
			_path_to(u, spots[i])


func _new_id() -> int:
	_next_id += 1
	return _next_id - 1
