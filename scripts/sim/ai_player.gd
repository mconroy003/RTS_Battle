class_name AiPlayer
extends RefCounted
## A basic computer opponent for one player seat. It trains a mixed army at its front
## base, defends bases being captured, and sends attack waves at the nearest territory
## its alliance doesn't hold. It only issues the same commands a human player can.

var sim: Simulation
var player: int
var _think_timer := 2.0
var _wave_timer := 25.0
var _rng := RandomNumberGenerator.new()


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
		var target := _nearest_target(wave)
		if wave.size() >= 5 and target != null:
			cmds.append({"type": "amove", "player": player, "units": wave.map(func(u: SimUnit) -> int: return u.id), "to": target.pos})
			_wave_timer = 16.0
	return cmds


func _is_idle(u: SimUnit) -> bool:
	return u.order.kind == "idle" and u.target_id == 0


## Idle units, minus two guards left at each owned zone.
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


## Nearest territory not held by this player's alliance.
func _nearest_target(group: Array[SimUnit]) -> SimZone:
	if group.is_empty():
		return null
	var center := Vector2.ZERO
	for u in group:
		center += u.pos
	center /= group.size()
	var mine := sim.alliance_of(player)
	var best: SimZone = null
	for z in sim.zones:
		var held_by_us := z.owner != Simulation.NEUTRAL and sim.alliance_of(z.owner) == mine
		if not held_by_us and (best == null or z.pos.distance_to(center) < best.pos.distance_to(center)):
			best = z
	return best
