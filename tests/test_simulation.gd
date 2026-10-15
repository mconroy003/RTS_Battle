extends SceneTree
## Headless rules tests. Run with:
##   Godot_console.exe --headless --path . -s res://tests/test_simulation.gd

var _failures := 0


func _init() -> void:
	_test_capture()
	_test_neutral_guards_block_capture()
	_test_training_and_rally()
	_test_rejects_bad_commands()
	_test_counter_bonus()
	_test_alliances()
	_test_snapshot_mirror()
	_test_ring_maps()
	_test_full_match_runs(2)
	_test_full_match_runs(4)
	print("\n%s (%d failure%s)" % ["PASS" if _failures == 0 else "FAIL", _failures, "" if _failures == 1 else "s"])
	quit(1 if _failures > 0 else 0)


func _check(ok: bool, label: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + label)
	if not ok:
		_failures += 1


func _run(sim: Simulation, seconds: float) -> void:
	for i in int(seconds / Simulation.TICK):
		sim.step(Simulation.TICK)


func _ids(sim: Simulation, player: int) -> Array:
	return sim.units_of(player).map(func(u: SimUnit) -> int: return u.id)


func _duel() -> Simulation:
	var sim := Simulation.new()
	sim.setup_duel()
	return sim


func _test_capture() -> void:
	print("capture")
	var sim := _duel()
	var north := sim.zones[1]
	sim.apply_command({"type": "move", "player": 0, "units": _ids(sim, 0), "to": north.pos})
	_run(sim, 6.0)
	_check(north.owner == Simulation.NEUTRAL and north.progress > 0.0, "capture is in progress, not instant")
	_run(sim, 8.0)
	_check(north.owner == 0, "blue owns North Ford after holding it")
	_check(is_equal_approx(sim.income(0), Simulation.BASE_INCOME + 2 * Simulation.ZONE_INCOME), "income grows with territory")


func _test_neutral_guards_block_capture() -> void:
	print("neutral guards")
	var sim := _duel()
	var mill := sim.zones[2]
	_check(sim.units_of(Simulation.NEUTRAL).size() == 3, "South Mill starts with 3 neutral guards")
	var u: SimUnit = sim.units_of(0)[0]
	u.pos = mill.pos + Vector2(0, 3)
	_run(sim, 1.0)
	_check(mill.progress == 0.0, "can't capture while guards are inside")


func _test_training_and_rally() -> void:
	print("training")
	var sim := _duel()
	var home := sim.zones[0]
	var before := sim.units_of(0).size()
	var gold_before: float = sim.gold[0]
	sim.apply_command({"type": "rally", "player": 0, "zone": 0, "to": Vector2(25, 40)})
	sim.apply_command({"type": "train", "player": 0, "unit_type": "infantry", "zone": 0})
	_check(home.queue.size() == 1, "train queues at the chosen base")
	_check(sim.gold[0] < gold_before, "training costs gold")
	sim.apply_command({"type": "train", "player": 0, "unit_type": "infantry", "zone": 1})
	_check(sim.zones[1].queue.is_empty(), "can't train at a base you don't own")
	sim.apply_command({"type": "train", "player": 0, "unit_type": "hero", "zone": 0})
	_check(home.queue.size() == 1, "second hero is refused")
	_run(sim, 4.2)
	_check(sim.units_of(0).size() == before + 1, "unit spawns after its training time")
	_run(sim, 4.0)
	var newest: SimUnit = sim.units_of(0).back()
	_check(newest.pos.distance_to(Vector2(25, 40)) < 3.0, "new unit walks to the rally point")


func _test_rejects_bad_commands() -> void:
	print("command validation")
	var sim := _duel()
	var u: SimUnit = sim.units_of(0)[0]
	var start := u.pos
	sim.apply_command({"type": "move", "player": 1, "units": [u.id], "to": Vector2(90, 50)})
	_run(sim, 1.0)
	_check(u.pos.distance_to(start) < 1.0, "red can't move blue's units")
	sim.apply_command({"type": "rally", "player": 1, "zone": 0, "to": Vector2(1, 1)})
	_check(sim.zones[0].rally != Vector2(1, 1), "red can't set blue's rally point")
	sim.apply_command({"type": "move", "player": 0, "units": "junk", "to": 5})
	sim.apply_command({"type": "train", "player": 0, "unit_type": "dragon", "zone": 0})
	sim.apply_command({"type": "train", "player": 5, "unit_type": "infantry", "zone": 0})
	_check(sim.zones[0].queue.is_empty(), "malformed or unknown-player commands are ignored")


func _test_counter_bonus() -> void:
	print("combat")
	var sim := _duel()
	var heavy: SimUnit = sim.units_of(0).filter(func(x: SimUnit) -> bool: return x.type == "heavy")[0]
	var inf: SimUnit = sim.units_of(Simulation.NEUTRAL).filter(func(x: SimUnit) -> bool: return x.type == "infantry")[0]
	heavy.pos = Vector2(60, 30)  # out of the hero's aura
	var hp := inf.hp
	sim._attack(heavy, inf)
	_check(is_equal_approx(hp - inf.hp, heavy.stats.dmg * UnitTypes.COUNTER_MULT), "heavy deals bonus damage to infantry")


func _test_alliances() -> void:
	print("alliances")
	var sim := Simulation.new()
	sim.setup(MapDef.for_players(4), [
		{"slot": 0, "alliance": 0}, {"slot": 1, "alliance": 1},
		{"slot": 2, "alliance": 0}, {"slot": 3, "alliance": 1}])
	_check(not sim.are_enemies(0, 2) and sim.are_enemies(0, 1), "teammates are friendly, opponents hostile")
	_check(sim.are_enemies(0, Simulation.NEUTRAL), "neutral guards are hostile to everyone")
	var a: SimUnit = sim.units_of(0)[0]
	var b: SimUnit = sim.units_of(2)[0]
	b.pos = a.pos + Vector2(1.5, 0)
	_run(sim, 1.0)
	_check(a.hp == a.stats.hp and b.hp == b.stats.hp, "allies don't attack each other")
	# Two allies standing in an enemy base capture it together.
	var target := sim.zones[sim.map.starts[1]]
	for u in sim.units_of(1):
		u.hp = 0.0
	sim.apply_command({"type": "move", "player": 0, "units": _ids(sim, 0), "to": target.pos})
	sim.apply_command({"type": "move", "player": 2, "units": _ids(sim, 2), "to": target.pos})
	_run(sim, 40.0)
	_check(target.owner == 0 or target.owner == 2, "allies capture together")


func _test_snapshot_mirror() -> void:
	print("snapshots")
	var host := _duel()
	host.apply_command({"type": "move", "player": 0, "units": _ids(host, 0), "to": Vector2(50, 14)})
	host.apply_command({"type": "train", "player": 0, "unit_type": "ranged", "zone": 0})
	var client := Simulation.new()
	client.setup(MapDef.for_players(2), [{"slot": 0, "alliance": 0}, {"slot": 1, "alliance": 1}], false)
	var spawned := [0]
	client.unit_spawned.connect(func(_u: SimUnit) -> void: spawned[0] += 1)
	var captured := [false]
	client.zone_captured.connect(func(_z: SimZone, _p: int) -> void: captured[0] = true)
	for i in int(16.0 / Simulation.TICK):
		host.step(Simulation.TICK)
		if i % 2 == 0:
			var bytes := var_to_bytes(host.encode_snapshot())
			client.apply_snapshot(bytes_to_var(bytes))
	client.apply_snapshot(bytes_to_var(var_to_bytes(host.encode_snapshot())))
	_check(client.units.size() == host.units.size(), "client has the same units as the host")
	var hu: SimUnit = host.units[0]
	_check(client.get_unit(hu.id) != null and client.get_unit(hu.id).pos.distance_to(hu.pos) < 1.0, "unit positions match")
	_check(client.zones[1].owner == host.zones[1].owner and captured[0], "client sees the capture")
	_check(is_equal_approx(client.gold[0], host.gold[0]), "gold matches")
	print("    snapshot size: %d bytes for %d units" % [var_to_bytes(host.encode_snapshot()).size(), host.units.size()])


func _test_ring_maps() -> void:
	print("maps")
	for n in range(3, 9):
		var m := MapDef.for_players(n)
		var center := m.size / 2.0
		var d0: float = m.zones[m.starts[0]].pos.distance_to(center)
		var fair := true
		for s in m.starts:
			fair = fair and is_equal_approx(m.zones[s].pos.distance_to(center), d0)
		_check(m.starts.size() == n and m.zones.size() == 2 * n + 1 and fair, "%d-player map has fair starts" % n)


func _test_full_match_runs(n: int) -> void:
	print("AI match, %d players" % n)
	var sim := Simulation.new()
	var roster := []
	for i in n:
		roster.append({"slot": i, "alliance": i % 2})
	sim.setup(MapDef.for_players(n), roster)
	var ais := []
	for i in n:
		ais.append(AiPlayer.new(sim, i))
	var deaths := [0]
	sim.unit_died.connect(func(_u: SimUnit) -> void: deaths[0] += 1)
	for i in int(300.0 / Simulation.TICK):
		for ai in ais:
			for c in ai.think(Simulation.TICK):
				sim.apply_command(c)
		sim.step(Simulation.TICK)
		if sim.winner != Simulation.NO_WINNER:
			break
	print("    after %.0fs: winner=%d deaths=%d zones=%s" % [sim.time, sim.winner, deaths[0], sim.zones.map(func(z: SimZone) -> int: return z.owner)])
	_check(deaths[0] > 0, "armies actually fight")
	var capped := true
	for p in sim.players:
		capped = capped and sim.army_size(p) <= Simulation.POP_CAP
	_check(capped, "army cap holds")
