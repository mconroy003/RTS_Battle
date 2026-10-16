class_name AiPlayer
extends RefCounted
## A basic computer opponent for one player seat. It trains at every country it owns,
## defends countries being captured, pushes its front line outward (it only attacks
## countries bordering land its team already holds, picking valuable, close, lightly
## defended ones), and ferries troops by sloop to countries it can't walk to, like islands.
## It only issues the same commands a human player can.

const EXPEDITION_MIN_COUNTRIES := 3  # don't start sailing until we have a foothold
const EXPEDITION_WAIT := 25.0  # seconds to wait for a full boat before sailing anyway

var sim: Simulation
var player: int
var _think_timer := 2.0
var _wave_timer := 20.0
var _rng := RandomNumberGenerator.new()
var _reachable := {}  # "zone:country we start from" -> bool, cached land reachability
var _boat_waiting := 0.0


func _init(p_sim: Simulation, p_player: int) -> void:
	sim = p_sim
	player = p_player
	_rng.seed = 7 + p_player
	# Stagger players so they don't all think (and plan routes) on the same tick.
	_think_timer = 2.0 + 0.13 * p_player


func think(dt: float) -> Array[Dictionary]:
	var cmds: Array[Dictionary] = []
	_think_timer -= dt
	if _think_timer > 0.0:
		return cmds
	_think_timer = 1.0
	var mine := sim.units_of(player)
	_train(cmds)
	_defend(mine, cmds)
	_naval(mine, cmds)

	_wave_timer -= 1.0
	if _wave_timer <= 0.0:
		_wave_timer = 4.0
		var wave := _wave_units(mine)
		var target := _pick_target(wave)
		if target != null:
			# Only send units that can actually walk there (not ones stranded on an island).
			var marchers := wave.filter(func(u: SimUnit) -> bool: return _can_walk_to(target, u.pos))
			if marchers.size() >= 5:
				cmds.append({"type": "amove", "player": player, "units": marchers.map(func(u: SimUnit) -> int: return u.id), "to": target.pos})
				_wave_timer = 16.0
	return cmds


## Keep every owned country busy, front countries first; save up for the hero when needed.
func _train(cmds: Array[Dictionary]) -> void:
	var owned := sim.zones_of(player)
	var center := sim.map_size / 2.0
	owned.sort_custom(func(a: SimZone, b: SimZone) -> bool: return a.pos.distance_to(center) < b.pos.distance_to(center))
	var budget: float = sim.gold[player]
	var want_hero := not sim.has_unit_type(player, "hero")
	var hero_cost: int = UnitTypes.get_stats("hero").cost
	for z in owned:
		if z.queue.size() >= 2:
			continue
		var type := ""
		if want_hero and budget >= hero_cost:
			type = "hero"
			want_hero = false
		elif want_hero and sim.time > 90.0 and budget < hero_cost + 60:
			return  # saving up for the hero
		else:
			var r := _rng.randf()
			type = "infantry" if r < 0.36 else ("ranged" if r < 0.64 else ("heavy" if r < 0.86 else "healer"))
		var cost: int = UnitTypes.get_stats(type).cost
		if budget >= cost and sim.can_train(player, type, z):
			budget -= cost
			cmds.append({"type": "train", "player": player, "unit_type": type, "zone": z.id})


func _defend(mine: Array[SimUnit], cmds: Array[Dictionary]) -> void:
	for z in sim.zones_of(player):
		if z.capture_alliance != Simulation.NEUTRAL and z.progress > 0.0:
			var defenders := []
			for u in mine:
				if _is_idle(u) and u.pos.distance_to(z.pos) < 35.0:
					defenders.append(u.id)
			if not defenders.is_empty():
				cmds.append({"type": "amove", "player": player, "units": defenders, "to": z.pos})


## Sloop expeditions to countries we can't walk to: build a sloop, fill it, land the troops.
func _naval(mine: Array[SimUnit], cmds: Array[Dictionary]) -> void:
	if sim.zones_of(player).size() < EXPEDITION_MIN_COUNTRIES:
		return
	var target := _sea_target()
	if target == null:
		return
	var boats := mine.filter(func(u: SimUnit) -> bool: return u.type == "sloop")
	if boats.is_empty():
		var port := _nearest_port(target.pos)
		var queued := sim.zones_of(player).any(func(z: SimZone) -> bool: return z.queue.any(func(q: Dictionary) -> bool: return q.type == "sloop"))
		if port != null and not queued and sim.can_train(player, "sloop", port):
			cmds.append({"type": "train", "player": player, "unit_type": "sloop", "zone": port.id})
		return
	var boat: SimUnit = boats[0]
	if boat.order.kind == "unload":
		return
	var capacity: int = boat.stats.capacity
	_boat_waiting = _boat_waiting + 1.0 if not boat.cargo.is_empty() else 0.0
	if boat.cargo.size() >= capacity or (boat.cargo.size() >= 3 and _boat_waiting > EXPEDITION_WAIT):
		cmds.append({"type": "unload", "player": player, "units": [boat.id], "to": target.pos})
		_boat_waiting = 0.0
		return
	var boarding := mine.filter(func(u: SimUnit) -> bool: return u.order.kind == "board").size()
	var need := capacity - boat.cargo.size() - boarding
	if need <= 0:
		return
	var dock := sim.nearest_navigable(boat.pos, false)
	var idle := mine.filter(func(u: SimUnit) -> bool: return _is_idle(u) and u.type != "hero" and u.pos.distance_to(boat.pos) < 70.0 and sim.land_route_exists(u.pos, dock))
	idle.sort_custom(func(a: SimUnit, b: SimUnit) -> bool: return a.pos.distance_to(boat.pos) < b.pos.distance_to(boat.pos))
	var riders := idle.slice(0, need).map(func(u: SimUnit) -> int: return u.id)
	if not riders.is_empty():
		cmds.append({"type": "board", "player": player, "units": riders, "boat": boat.id})


## Closest country our alliance doesn't hold that can only be reached by sea.
func _sea_target() -> SimZone:
	var home := sim.front_zone(player)
	if home == null:
		return null
	var ours := sim.alliance_of(player)
	var best: SimZone = null
	for z in sim.zones:
		if z.owner != Simulation.NEUTRAL and sim.alliance_of(z.owner) == ours:
			continue
		if _can_walk_to(z, home.pos):
			continue
		if best == null or z.pos.distance_to(home.pos) < best.pos.distance_to(home.pos):
			best = z
	return best


func _nearest_port(to: Vector2) -> SimZone:
	var best: SimZone = null
	for z in sim.zones_of(player):
		if z.has_port and (best == null or z.port_pos.distance_to(to) < best.port_pos.distance_to(to)):
			best = z
	return best


func _is_idle(u: SimUnit) -> bool:
	return u.order.kind == "idle" and u.target_id == 0 and not u.naval and u.is_deployed()


## Idle land units, minus two guards left at each owned country.
func _wave_units(mine: Array[SimUnit]) -> Array[SimUnit]:
	var idle: Array[SimUnit] = []
	for u in mine:
		if _is_idle(u):
			idle.append(u)
	var guards := {}
	for z in sim.zones_of(player):
		var near := idle.filter(func(u: SimUnit) -> bool: return not guards.has(u.id))
		near.sort_custom(func(a: SimUnit, b: SimUnit) -> bool: return a.pos.distance_to(z.pos) < b.pos.distance_to(z.pos))
		for u: SimUnit in near.slice(0, 2):
			guards[u.id] = true
	var wave: Array[SimUnit] = []
	for u in idle:
		if not guards.has(u.id):
			wave.append(u)
	return wave


## Best country to attack with this wave, or null if nothing is worth it yet.
func _pick_target(wave: Array[SimUnit]) -> SimZone:
	if wave.size() < 5:
		return null
	var center := Vector2.ZERO
	for u in wave:
		center += u.pos
	center /= wave.size()
	var mine := sim.alliance_of(player)
	var best: SimZone = null
	var best_score := -INF
	var frontier := _frontier()
	for z in sim.zones:
		if not frontier.has(z.id) or not _can_walk_to(z, center):
			continue
		var defenders := 0
		var presence: Dictionary = sim.presence_in(z)
		for al in presence:
			if al == Simulation.NEUTRAL or al != mine:
				defenders += presence[al]
		if defenders * 1.3 + 2 > wave.size():
			continue  # too strong for us right now
		var score := z.value * 10.0 - center.distance_to(z.pos) * 0.15 - defenders * 2.0
		if score > best_score:
			best_score = score
			best = z
	return best


## Countries our team doesn't hold that border a country it does.
func _frontier() -> Dictionary:
	var ours := sim.alliance_of(player)
	var held := {}
	for z in sim.zones:
		if z.owner != Simulation.NEUTRAL and sim.alliance_of(z.owner) == ours:
			held[z.id] = true
	var out := {}
	for id in held:
		for n in sim.map.neighbors[id]:
			if not held.has(n):
				out[n] = true
	return out


func _can_walk_to(z: SimZone, from: Vector2) -> bool:
	var key := "%d:%d" % [z.id, sim.map.country_at(sim.nearest_navigable(from, false))]
	if not _reachable.has(key):
		_reachable[key] = sim.land_route_exists(from, z.pos)
	return _reachable[key]
