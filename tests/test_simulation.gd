extends SceneTree
## Headless rules tests. Run with:
##   Godot_console.exe --headless --path . -s res://tests/test_simulation.gd

var _failures := 0


func _init() -> void:
	_test_capture()
	_test_training_and_rally()
	_test_rejects_other_teams_commands()
	_test_counter_bonus()
	_test_full_match_runs()
	print("\n%s (%d failure%s)" % ["PASS" if _failures == 0 else "FAIL", _failures, "" if _failures == 1 else "s"])
	quit(1 if _failures > 0 else 0)


func _check(ok: bool, label: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + label)
	if not ok:
		_failures += 1


func _run(sim: Simulation, seconds: float) -> void:
	for i in int(seconds / Simulation.TICK):
		sim.step(Simulation.TICK)


func _ids(sim: Simulation, team: int) -> Array:
	return sim.units_of(team).map(func(u: SimUnit) -> int: return u.id)


func _test_capture() -> void:
	print("capture")
	var sim := Simulation.new()
	sim.setup_skirmish()
	var north := sim.zones[1]
	sim.apply_command({"type": "move", "team": 0, "units": _ids(sim, 0), "to": north.pos})
	_run(sim, 6.0)
	_check(north.owner_team == Simulation.NO_TEAM and north.progress > 0.0, "capture is in progress, not instant")
	_run(sim, 8.0)
	_check(north.owner_team == 0, "blue owns North Ford after holding it")
	_check(is_equal_approx(sim.income(0), Simulation.BASE_INCOME + 2 * Simulation.ZONE_INCOME), "income grows with territory")


func _test_training_and_rally() -> void:
	print("training")
	var sim := Simulation.new()
	sim.setup_skirmish()
	var home := sim.zones[0]
	var before := sim.units_of(0).size()
	var gold_before: float = sim.gold[0]
	sim.apply_command({"type": "rally", "team": 0, "zone": 0, "to": Vector2(25, 40)})
	sim.apply_command({"type": "train", "team": 0, "unit_type": "infantry", "zone": 0})
	_check(home.queue.size() == 1, "train queues at the chosen base")
	_check(sim.gold[0] < gold_before, "training costs gold")
	sim.apply_command({"type": "train", "team": 0, "unit_type": "infantry", "zone": 1})
	_check(sim.zones[1].queue.is_empty(), "can't train at a base you don't own")
	sim.apply_command({"type": "train", "team": 0, "unit_type": "hero", "zone": 0})
	_check(home.queue.size() == 1, "second hero is refused")
	_run(sim, 4.2)
	_check(sim.units_of(0).size() == before + 1, "unit spawns after its training time")
	_run(sim, 4.0)
	var newest: SimUnit = sim.units_of(0).back()
	_check(newest.pos.distance_to(Vector2(25, 40)) < 3.0, "new unit walks to the rally point")


func _test_rejects_other_teams_commands() -> void:
	print("command validation")
	var sim := Simulation.new()
	sim.setup_skirmish()
	var u: SimUnit = sim.units_of(0)[0]
	var start := u.pos
	sim.apply_command({"type": "move", "team": 1, "units": [u.id], "to": Vector2(90, 50)})
	_run(sim, 1.0)
	_check(u.pos.distance_to(start) < 1.0, "red can't move blue's units")
	sim.apply_command({"type": "rally", "team": 1, "zone": 0, "to": Vector2(1, 1)})
	_check(sim.zones[0].rally != Vector2(1, 1), "red can't set blue's rally point")


func _test_counter_bonus() -> void:
	print("combat")
	var sim := Simulation.new()
	sim.setup_skirmish()
	var heavy: SimUnit = sim.units_of(0).filter(func(x: SimUnit) -> bool: return x.type == "heavy")[0]
	var inf: SimUnit = sim.units_of(1).filter(func(x: SimUnit) -> bool: return x.type == "infantry")[0]
	heavy.pos = Vector2(60, 30)  # out of the hero's aura
	var hp := inf.hp
	sim._attack(heavy, inf)
	_check(is_equal_approx(hp - inf.hp, heavy.stats.dmg * UnitTypes.COUNTER_MULT), "heavy deals bonus damage to infantry")


func _test_full_match_runs() -> void:
	print("AI match")
	var sim := Simulation.new()
	sim.setup_skirmish()
	var blue_ai := AiPlayer.new(sim, 0)
	var red_ai := AiPlayer.new(sim, 1)
	var deaths := [0]
	sim.unit_died.connect(func(_u: SimUnit) -> void: deaths[0] += 1)
	for i in int(240.0 / Simulation.TICK):
		for c in blue_ai.think(Simulation.TICK):
			sim.apply_command(c)
		for c in red_ai.think(Simulation.TICK):
			sim.apply_command(c)
		sim.step(Simulation.TICK)
		if sim.winner != Simulation.NO_TEAM:
			break
	print("    after %.0fs: winner=%d deaths=%d armies=%d/%d zones=%s" % [sim.time, sim.winner, deaths[0], sim.units_of(0).size(), sim.units_of(1).size(), sim.zones.map(func(z: SimZone) -> int: return z.owner_team)])
	_check(deaths[0] > 0, "armies actually fight")
	_check(sim.army_size(0) <= Simulation.POP_CAP and sim.army_size(1) <= Simulation.POP_CAP, "army cap holds")
