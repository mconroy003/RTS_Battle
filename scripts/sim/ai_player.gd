class_name AiPlayer
extends RefCounted
## A basic computer opponent for one player seat. It trains a mixed army at its front
## country, defends countries being captured, and sends attack waves at the most
## worthwhile country its alliance doesn't hold: valuable, close, and not too heavily
## defended for the wave it has. It only travels by land for now (no boats).
## It only issues the same commands a human player can.

var sim: Simulation
var player: int
var _think_timer := 2.0
var _wave_timer := 20.0
var _rng := RandomNumberGenerator.new()
var _reachable := {}  # zone id -> bool, cached land reachability from our home


func _init(p_sim: Simulation, p_player: int) -> void:
	sim = p_sim
	player = p_player
	_rng.seed = 7 + p_player


func think(dt: float) -> Array[Dictionary]:
	var cmds: Array[Dictionary] = []
	_think_timer -= dt
	if _think_timer > 0.0:
		return cmds
	_think_timer = 1.0
	var mine := sim.units_of(player)

	var front := sim.front_zone(player)
	if front != null and front.queue.size() < 2:
		var type := "infantry"
		if not sim.has_unit_type(player, "hero") and sim.gold[player] >= UnitTypes.get_stats("hero").cost + 40:
			type = "hero"
		else:
			var r := _rng.randf()
			type = "infantry" if r < 0.45 else ("ranged" if r < 0.8 else "heavy")
		if sim.can_train(player, type, front):
			cmds.append({"type": "train", "player": player, "unit_type": type, "zone": front.id})

	for z in sim.zones_of(player):
		if z.capture_alliance != Simulation.NEUTRAL and z.progress > 0.0:
			var defenders := []
			for u in mine:
				if _is_idle(u) and u.pos.distance_to(z.pos) < 35.0:
					defenders.append(u.id)
			if not defenders.is_empty():
				cmds.append({"type": "amove", "player": player, "units": defenders, "to": z.pos})

	_wave_timer -= 1.0
	if _wave_timer <= 0.0:
		_wave_timer = 4.0
		var wave := _wave_units(mine)
		var target := _pick_target(wave)
		if target != null:
			cmds.append({"type": "amove", "player": player, "units": wave.map(func(u: SimUnit) -> int: return u.id), "to": target.pos})
			_wave_timer = 16.0
	return cmds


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
	for z in sim.zones:
		if z.owner != Simulation.NEUTRAL and sim.alliance_of(z.owner) == mine:
			continue
		if not _can_walk_to(z, center):
			continue
		var defenders := 0
		for u in sim.units:
			if u.pos.distance_to(z.pos) < z.radius + 8.0 and sim.are_enemies(player, u.owner) and not u.naval:
				defenders += 1
		if defenders * 1.3 + 2 > wave.size():
			continue  # too strong for us right now
		var score := z.value * 10.0 - center.distance_to(z.pos) * 0.15 - defenders * 2.0
		if score > best_score:
			best_score = score
			best = z
	return best


func _can_walk_to(z: SimZone, from: Vector2) -> bool:
	if not _reachable.has(z.id):
		_reachable[z.id] = sim.land_route_exists(from, z.pos)
	return _reachable[z.id]
