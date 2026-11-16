extends SceneTree
## Headless rules tests. Run with:
##   Godot_console.exe --headless --path . -s res://tests/test_simulation.gd

var _failures := 0

# Country indices in MapDef.COUNTRIES
const HIGHWOLD := 0
const WESTMARCH := 1
const FROSTMARK := 3
const SALTMERE := 6


func _init() -> void:
	# If any game script fails to compile, everything below errors without failing a check.
	var probe = Simulation.new()
	if probe == null or AiPlayer.new(probe, 0) == null or SnapshotCodec.new() == null or MapDef.new() == null:
		print("FAIL game scripts did not compile")
		quit(1)
		return
	_test_world_map()
	_test_map_editing()
	_test_painted_maps()
	_test_neutral_guards_and_capture()
	_test_training_and_rally()
	_test_rejects_bad_commands()
	_test_counter_bonus()
	_test_anti_snowball()
	_test_kill_bounty()
	_test_pathfinding_stays_on_land()
	_test_boat_transport()
	_test_naval_combat()
	_test_healer()
	_test_elimination()
	_test_alliances()
	_test_snapshot_mirror()
	_test_regions()
	_test_towers()
	_test_research()
	_test_capitals_and_victory()
	_test_plunder_and_tribute()
	_test_ai_levels()
	_test_full_match_runs(2)
	_test_full_match_runs(4)
	print("\n%s (%d failure%s)" % ["PASS" if _failures == 0 else "FAIL", _failures, "" if _failures == 1 else "s"])
	quit(1 if _failures > 0 else 0)


func _check(ok: bool, label: String) -> void:
	print(("  ok   " if ok else "  FAIL ") + label)
	if not ok:
		_failures += 1


func _run(sim: Simulation, seconds: float, each_tick := Callable()) -> void:
	for i in int(seconds / Simulation.TICK):
		sim.step(Simulation.TICK)
		if each_tick.is_valid():
			each_tick.call()


func _ids(units: Array) -> Array:
	return units.map(func(u: SimUnit) -> int: return u.id)


func _of_type(sim: Simulation, player: int, type: String) -> Array:
	return sim.units_of(player).filter(func(u: SimUnit) -> bool: return u.type == type)


func _duel() -> Simulation:
	var sim := Simulation.new()
	sim.setup_duel()
	return sim


func _kill_guards(sim: Simulation, zone: int) -> void:
	for u in sim.units_of(Simulation.NEUTRAL):
		if u.pos.distance_to(sim.zones[zone].pos) < 15.0:
			u.hp = 0.0


func _test_world_map() -> void:
	print("world map")
	var m := MapDef.for_players(8)
	var ok := true
	for z in m.zones:
		ok = ok and m.is_land(z.pos) and m.country_at(z.pos) == m.zones.find(z)
		if z.port:
			ok = ok and m.is_sea(z.port_pos) and z.port_pos.distance_to(z.pos) < 30.0
	_check(ok, "every capital is on its own land, every port in nearby water")
	var mid: float = m.zones[9].value
	_check(mid > m.zones[4].value and m.zones[4].value > m.zones[0].value, "central countries pay more")
	var sim := _duel()
	_check(sim.land_route_exists(sim.zones[HIGHWOLD].pos, sim.zones[12].pos), "Westmark to Eastmark is walkable via the land bridges")
	_check(not sim.land_route_exists(sim.zones[HIGHWOLD].pos, sim.zones[13].pos), "islands need boats")


func _test_map_editing() -> void:
	print("map editing")
	var layout := (load(MapDef.LAYOUT_PATH) as PackedScene).instantiate()
	var base := MapDef.from_layout(layout)
	_check(base.validate().is_empty(), "the shipped map has no warnings %s" % [base.validate()])
	var highwold: Node3D = layout.get_node("Westmark/Highwold")
	highwold.position = Vector3(3, 0, 3)  # out at sea
	var island: Node3D = layout.get_node("Isle of Gulls/Land1")
	island.scale = Vector3(16, 1, 9)  # bigger island
	var edited := MapDef.from_layout(layout)
	var warnings := " ".join(edited.validate())
	_check(warnings.contains("Highwold's capital is in the sea"), "moving a capital into the sea is reported")
	var gulls := edited.zones.map(func(z: Dictionary) -> String: return z.name).find("Isle of Gulls")
	var cells := func(m: MapDef, id: int) -> int: return Array(m.country).count(id)
	_check(cells.call(edited, gulls) > cells.call(base, gulls), "scaling a land blob grows the island")
	layout.free()


func _test_painted_maps() -> void:
	print("painted maps")
	var world := MapDef.for_players(8)
	var copy := MapDef.from_data(JSON.parse_string(JSON.stringify(world.to_data())))
	_check(copy.land == world.land, "the built-in world survives saving and loading as a map file")
	_check(copy.zones.size() == world.zones.size() and copy.all_starts == world.all_starts, "its countries and starts come back intact")
	_check(copy.validate().is_empty(), "and the copy has no warnings %s" % [copy.validate()])
	var ports_ok := true
	for i in copy.zones.size():
		ports_ok = ports_ok and copy.zones[i].port_ok == world.zones[i].port_ok
	_check(ports_ok, "ports are found the same way")
	# Hand-paint two islands, one capital each.
	var w := 100
	var h := 60
	var land := PackedByteArray()
	land.resize(w * h)
	for y in h:
		for x in w:
			var in_a := Vector2(x, y).distance_to(Vector2(25, 30)) < 15
			var in_b := Vector2(x, y).distance_to(Vector2(75, 30)) < 15
			land[y * w + x] = 1 if in_a or in_b else 0
	var data := {"name": "Two Isles", "size": [w, h], "land": MapDef.encode_land(land), "countries": [
		{"name": "West", "pos": [25, 30], "tier": 1, "port": true, "start": 0},
		{"name": "East", "pos": [75, 30], "tier": 1, "port": true, "start": 1}]}
	var m := MapDef.from_data(data)
	_check(m.country_at(Vector2(15, 30)) == 0 and m.country_at(Vector2(85, 30)) == 1, "painted land belongs to the capital on it")
	_check(m.neighbors[0].is_empty(), "separate islands don't border each other")
	_check(m.validate().is_empty() and m.zones[0].port_ok, "a simple painted map is valid, with working ports")
	data.countries[1].pos = [50, 5]
	_check(" ".join(MapDef.from_data(data).validate()).contains("in the sea"), "a capital painted in the sea is reported")
	_check(MapDef.max_players(data) == 2, "the map says how many players it supports")
	var sim := Simulation.new()
	sim.setup(MapDef.for_game(data, 2), [{"slot": 0, "alliance": 0}, {"slot": 1, "alliance": 1}])
	_check(sim.units_of(0).size() == Simulation.START_ARMY.size(), "a game starts on a painted map")


func _test_neutral_guards_and_capture() -> void:
	print("neutral guards and capture")
	var sim := _duel()
	var west := sim.zones[WESTMARCH]
	var army := sim.units_of(0)
	_check(sim.units_of(Simulation.NEUTRAL).size() > 20, "neutral countries start guarded")
	var crown_guards := 0
	for u in sim.units_of(Simulation.NEUTRAL):
		if u.pos.distance_to(sim.zones[9].pos) < 12.0:
			crown_guards += 1
	_check(crown_guards >= 9, "The Crown has the biggest garrison (%d)" % crown_guards)
	army[0].pos = west.pos + Vector2(2, 0)
	_run(sim, 0.5)
	_check(west.progress == 0.0, "can't capture while guards are inside")
	sim = _duel()
	west = sim.zones[WESTMARCH]
	_kill_guards(sim, WESTMARCH)
	sim.apply_command({"type": "move", "player": 0, "units": _ids(sim.units_of(0)), "to": west.pos})
	_run(sim, 30.0)
	_check(west.owner == 0, "blue captures Westmarch once it's cleared")
	_check(is_equal_approx(sim.income(0), Simulation.BASE_INCOME + sim.zones[HIGHWOLD].value + west.value), "income is the sum of country values")
	# Capture is by border: a lone unit deep inside the country, far from the capital, counts.
	sim = _duel()
	var fen := sim.zones[2]
	_kill_guards(sim, 2)
	var spot := fen.pos
	for y in sim.map.rows:
		for x in sim.map.cols:
			var p := sim.map.cell_center(Vector2i(x, y))
			if sim.map.country_at(p) == 2 and p.distance_to(fen.pos) > spot.distance_to(fen.pos) and sim.map.country_at(p + Vector2(2, 2)) == 2:
				spot = p
	var scout: SimUnit = sim.units_of(0)[0]
	scout.pos = spot
	sim._go_idle(scout)
	_run(sim, 1.0)
	_check(fen.progress > 0.0 and spot.distance_to(fen.pos) > 15.0, "a unit inside the border (%.0f from the capital) starts capturing" % spot.distance_to(fen.pos))
	_run(sim, sim.capture_time_of(fen, 0) + 0.5)
	_check(fen.owner == 0, "and captures it without visiting the capital")
	_check(sim.capture_time_of(sim.zones[9]) > sim.capture_time_of(fen), "The Crown takes longer to capture")


func _test_anti_snowball() -> void:
	print("anti-snowball")
	var sim := _duel()
	var home := sim.zones[HIGHWOLD]
	var other := sim.zones[1]
	_check(sim.capture_time_of(home, 1) > sim.capture_time_of(other, 1) * 1.9, "a homeland takes about twice as long to capture")
	var t1 := sim.capture_time_of(other, 0)
	for z in sim.zones.slice(3, 9):
		z.owner = 0
	_check(sim.capture_time_of(other, 0) > t1 * 1.3, "a big empire captures more slowly")
	sim.step(Simulation.TICK)
	_check(sim.catch_up_bonus(1) > 0.0 and sim.catch_up_bonus(0) == 0.0, "the player who is behind gets catch-up gold (%.1f/s)" % sim.catch_up_bonus(1))
	var inf: SimUnit = _of_type(sim, 0, "infantry")[0]
	var victim: SimUnit = _of_type(sim, Simulation.NEUTRAL, "ranged")[0]
	inf.pos = home.pos + Vector2(3, 0)  # inside our own country, away from the hero
	for u in _of_type(sim, 0, "hero"):
		u.pos = Vector2(122, 26)
	var hp := victim.hp
	sim._attack(inf, victim)
	var expected: float = inf.stats.dmg * UnitTypes.COUNTER_MULT * Simulation.HOME_GROUND_MULT
	_check(is_equal_approx(hp - victim.hp, expected), "units hit harder on their own ground")


func _test_training_and_rally() -> void:
	print("training")
	var sim := _duel()
	var home := sim.zones[HIGHWOLD]
	var before := sim.units_of(0).size()
	var rally := home.pos + Vector2(8, 8)
	sim.apply_command({"type": "rally", "player": 0, "zone": HIGHWOLD, "to": rally})
	sim.apply_command({"type": "train", "player": 0, "unit_type": "infantry", "zone": HIGHWOLD})
	_check(home.queue.size() == 1, "train queues at the chosen base")
	sim.apply_command({"type": "train", "player": 0, "unit_type": "infantry", "zone": WESTMARCH})
	_check(sim.zones[WESTMARCH].queue.is_empty(), "can't train in a country you don't own")
	sim.apply_command({"type": "train", "player": 0, "unit_type": "hero", "zone": HIGHWOLD})
	_check(home.queue.size() == 1, "second hero is refused")
	_run(sim, 4.2)
	_check(sim.units_of(0).size() == before + 1, "unit spawns after its training time")
	_run(sim, 5.0)
	var newest: SimUnit = sim.units_of(0).back()
	_check(newest.pos.distance_to(rally) < 3.0, "new unit walks to the rally point")


func _test_rejects_bad_commands() -> void:
	print("command validation")
	var sim := _duel()
	var u: SimUnit = sim.units_of(0)[0]
	var start := u.pos
	sim.apply_command({"type": "move", "player": 1, "units": [u.id], "to": Vector2(90, 50)})
	_run(sim, 1.0)
	_check(u.pos.distance_to(start) < 1.0, "red can't move blue's units")
	sim.apply_command({"type": "rally", "player": 1, "zone": HIGHWOLD, "to": Vector2(20, 40)})
	_check(sim.zones[HIGHWOLD].rally != Vector2(20, 40), "red can't set blue's rally point")
	sim.apply_command({"type": "move", "player": 0, "units": "junk", "to": 5})
	sim.apply_command({"type": "train", "player": 0, "unit_type": "dragon", "zone": HIGHWOLD})
	sim.apply_command({"type": "train", "player": 5, "unit_type": "infantry", "zone": HIGHWOLD})
	sim.apply_command({"type": "train", "player": 0, "unit_type": "sloop", "zone": 9})
	_check(sim.zones[HIGHWOLD].queue.is_empty(), "malformed or unknown-player commands are ignored")


func _test_counter_bonus() -> void:
	print("combat")
	var sim := _duel()
	var heavy: SimUnit = _of_type(sim, 0, "heavy")[0]
	var inf: SimUnit = _of_type(sim, Simulation.NEUTRAL, "infantry")[0]
	heavy.pos = Vector2(120, 26)  # far from the hero's aura
	var hp := inf.hp
	sim._attack(heavy, inf)
	_check(is_equal_approx(hp - inf.hp, heavy.stats.dmg * UnitTypes.COUNTER_MULT), "heavy deals bonus damage to infantry")


func _test_kill_bounty() -> void:
	print("kill gold")
	var sim := _duel()
	var killer: SimUnit = _of_type(sim, 0, "infantry")[0]
	var victim: SimUnit = _of_type(sim, Simulation.NEUTRAL, "infantry")[0]
	var paid := []
	sim.bounty_earned.connect(func(p: int, amount: int, _at: Vector2) -> void: paid.append([p, amount]))
	var g: float = sim.gold[0]
	sim._damage(victim, 9999.0, killer)
	sim._remove_dead()
	var expected := roundi(UnitTypes.get_stats("infantry").cost * Simulation.KILL_BOUNTY)
	_check(is_equal_approx(sim.gold[0] - g, expected) and paid == [[0, expected]], "killing a unit pays %d gold" % expected)


func _test_pathfinding_stays_on_land() -> void:
	print("pathfinding")
	var sim := _duel()
	var army := sim.units_of(0)
	var goal := sim.zones[FROSTMARK].pos
	sim.apply_command({"type": "move", "player": 0, "units": _ids(army), "to": goal})
	var wet := [0]
	_run(sim, 25.0, func() -> void:
		for u in army:
			if not sim.map.is_land(u.pos):
				wet[0] += 1)
	var arrived := army.filter(func(u: SimUnit) -> bool: return u.pos.distance_to(goal) < 8.0).size()
	_check(wet[0] == 0, "units never walk into the sea")
	_check(arrived == army.size(), "whole army walked around the coast to Frostmark (%d/%d)" % [arrived, army.size()])


func _test_boat_transport() -> void:
	print("boats")
	var sim := _duel()
	sim.gold[0] = 1000.0
	sim.apply_command({"type": "train", "player": 0, "unit_type": "sloop", "zone": HIGHWOLD})
	_check(sim.zones[HIGHWOLD].queue.size() == 1, "ports can build boats")
	sim.apply_command({"type": "train", "player": 0, "unit_type": "sloop", "zone": 9})
	_run(sim, 7.0)
	var sloops := _of_type(sim, 0, "sloop")
	_check(sloops.size() == 1 and sim.map.is_sea(sloops[0].pos), "sloop launches at sea")
	var sloop: SimUnit = sloops[0]
	var infantry := _of_type(sim, 0, "infantry")
	sim.apply_command({"type": "board", "player": 0, "units": _ids(infantry) + _ids(_of_type(sim, 0, "ranged")), "boat": sloop.id})
	_run(sim, 15.0)
	_check(sloop.cargo.size() == 5, "sloop takes 5 passengers (%d aboard)" % sloop.cargo.size())
	var target := sim.zones[SALTMERE].pos
	sim.apply_command({"type": "unload", "player": 0, "units": [sloop.id], "to": target})
	_run(sim, 40.0)
	var landed := sim.units_of(0).filter(func(u: SimUnit) -> bool: return not u.naval and u.is_deployed() and u.pos.distance_to(target) < 25.0)
	_check(sloop.cargo.is_empty() and landed.size() == 5, "passengers land across the sea near Saltmere (%d)" % landed.size())
	_check(landed.all(func(u: SimUnit) -> bool: return sim.map.is_land(u.pos)), "they land on land")


func _test_naval_combat() -> void:
	print("naval combat")
	var sim := _duel()
	sim.gold[0] = 1000.0
	sim.gold[1] = 1000.0
	sim.apply_command({"type": "train", "player": 0, "unit_type": "galleon", "zone": HIGHWOLD})
	sim.apply_command({"type": "train", "player": 1, "unit_type": "sloop", "zone": 12})
	_run(sim, 15.0)
	var galleon: SimUnit = _of_type(sim, 0, "galleon")[0]
	var sloop: SimUnit = _of_type(sim, 1, "sloop")[0]
	var rider: SimUnit = _of_type(sim, 1, "infantry")[0]
	rider.carrier = sloop.id
	sloop.cargo.append(rider.id)
	sloop.pos = sim.nearest_navigable(galleon.pos + Vector2(6, 0), true)
	sim._go_idle(sloop)
	var land_inf: SimUnit = _of_type(sim, 0, "infantry")[0]
	_check(not sim.can_attack(land_inf, sloop), "melee units can't attack boats")
	_check(not sim.can_attack(sloop, galleon), "sloops can't attack")
	_check(not sim.can_attack(galleon, land_inf), "galleons only fight boats")
	var bounty := [0]
	sim.bounty_earned.connect(func(p: int, amount: int, _at: Vector2) -> void:
		if p == 0:
			bounty[0] += amount)
	_run(sim, 25.0)
	_check(not sloop.is_alive() and not rider.is_alive(), "galleon sinks the sloop, and its passenger goes down too")
	var expected := roundi((UnitTypes.get_stats("sloop").cost + UnitTypes.get_stats("infantry").cost) * Simulation.KILL_BOUNTY)
	_check(bounty[0] == expected, "sinking a loaded boat pays for the boat and its passenger (%d gold)" % bounty[0])


func _test_healer() -> void:
	print("healer")
	var sim := _duel()
	var medic := sim._add_unit(0, "healer", Vector2(26, 44))  # at home, away from guards
	var hurt: SimUnit = _of_type(sim, 0, "infantry")[0]
	hurt.pos = Vector2(31, 44)
	sim._go_idle(hurt)
	hurt.hp = 40.0
	_check(not sim.can_attack(medic, hurt) and not UnitTypes.can_attack(medic.stats, sim.units_of(1)[0].stats), "healers never attack")
	_run(sim, 4.0)
	_check(hurt.hp > 70.0, "a healer heals a wounded ally nearby (40 -> %.0f hp)" % hurt.hp)
	hurt.pos = medic.pos + Vector2(10, 0)  # just outside heal range: the healer walks over
	hurt.hp = 40.0
	_run(sim, 4.0)
	_check(hurt.hp > 40.0, "and walks over to wounded allies a little further away")
	_run(sim, 20.0)
	_check(is_equal_approx(hurt.hp, hurt.stats.hp), "never heals above full health")


func _test_elimination() -> void:
	print("elimination")
	var sim := _duel()
	sim.zones[12].owner = 0  # blue takes red's only country; red still has its army
	var out := [-1]
	sim.player_eliminated.connect(func(p: int) -> void: out[0] = p)
	for u in sim.units_of(1):
		u.pos = Vector2(4, 4)  # hiding somewhere they can't capture anything
		sim._go_idle(u)
	_run(sim, Simulation.HOMELESS_GRACE - 5.0)
	_check(out[0] == -1 and not sim.units_of(1).is_empty(), "a player with no countries gets a grace period")
	_run(sim, 6.5)
	_check(out[0] == 1 and sim.units_of(1).is_empty(), "after %d seconds without a country they're out" % Simulation.HOMELESS_GRACE)
	_check(sim.winner == 0, "and the game ends")


func _test_alliances() -> void:
	print("alliances")
	var sim := Simulation.new()
	sim.setup(MapDef.for_players(4), [
		{"slot": 0, "alliance": 0}, {"slot": 1, "alliance": 1},
		{"slot": 2, "alliance": 1}, {"slot": 3, "alliance": 0}])
	_check(not sim.are_enemies(0, 3) and sim.are_enemies(0, 1), "teammates are friendly, opponents hostile")
	_check(sim.are_enemies(0, Simulation.NEUTRAL), "neutral guards are hostile to everyone")
	var a: SimUnit = sim.units_of(0)[0]
	var b: SimUnit = sim.units_of(3)[0]
	b.pos = a.pos + Vector2(1.5, 0)
	_run(sim, 1.0)
	_check(a.hp == a.stats.hp and b.hp == b.stats.hp, "allies don't attack each other")


func _test_snapshot_mirror() -> void:
	print("snapshots")
	var host := _duel()
	host.gold[0] = 1000.0
	host.apply_command({"type": "train", "player": 0, "unit_type": "sloop", "zone": HIGHWOLD})
	var client := Simulation.new()
	client.setup(MapDef.for_players(2), [{"slot": 0, "alliance": 0}, {"slot": 1, "alliance": 1}], false)
	var codec := SnapshotCodec.new()
	var rng := RandomNumberGenerator.new()
	rng.seed = 5
	var boarded := false
	var dropped := [0, 0]
	for i in int(20.0 / Simulation.TICK):
		host.step(Simulation.TICK)
		var sloops := _of_type(host, 0, "sloop")
		if not boarded and not sloops.is_empty():
			boarded = true
			host.apply_command({"type": "board", "player": 0, "units": _ids(_of_type(host, 0, "infantry")), "boat": sloops[0].id})
		if i % 2 == 0:
			for chunk in codec.encode(host):
				dropped[1] += 1
				if rng.randf() < 0.2:  # a bad connection: lose 1 packet in 5
					dropped[0] += 1
					continue
				SnapshotCodec.apply(client, chunk)
	# One more second of updates over a good connection (includes a keyframe).
	for i in int(1.0 / Simulation.TICK):
		host.step(Simulation.TICK)
		if i % 2 == 0:
			for chunk in codec.encode(host):
				SnapshotCodec.apply(client, chunk)
	for chunk in codec.encode(host):
		SnapshotCodec.apply(client, chunk)
	_check(client.units.size() == host.units.size(), "client has the same units as the host after losing %d of %d packets" % dropped)
	var worst := 0.0
	for u in host.units:
		var c := client.get_unit(u.id)
		worst = maxf(worst, INF if c == null else c.pos.distance_to(u.pos))
	_check(worst < 0.2, "every unit is where the host has it (worst %.3f)" % worst)
	var hs: SimUnit = _of_type(host, 0, "sloop")[0]
	var cs := client.get_unit(hs.id)
	_check(cs != null and cs.cargo.size() == hs.cargo.size() and hs.cargo.size() > 0, "client sees who is aboard the boat (%d)" % hs.cargo.size())
	_check(absf(client.gold[0] - host.gold[0]) < 0.01, "gold matches")
	# A huge battle still fits every packet under the limit.
	for k in 400:
		host._add_unit(k % 2, UnitTypes.LAND_ORDER[k % 4], Vector2(20 + (k % 20) * 3, 20 + (k / 20) * 3))
	var chunks := codec.encode(host)
	var biggest := 0
	var total := 0
	for c in chunks:
		biggest = maxi(biggest, c.size())
		total += c.size()
	_check(biggest <= 1200, "with %d units every packet stays under 1200 bytes (biggest %d, %d packets, %d bytes total)" % [host.units.size(), biggest, chunks.size(), total])


func _test_regions() -> void:
	print("regions")
	var m := MapDef.for_players(2)
	var names := m.regions.map(func(r: Dictionary) -> String: return r.name)
	_check(names.has("Westmark") and names.has("Eastmark") and m.regions.size() == 4, "the world's continents are regions %s" % [names])
	_check(m.regions.all(func(r: Dictionary) -> bool: return r.zones.size() >= 2), "lone islands aren't regions")
	var sim := _duel()
	var west: int = names.find("Westmark")
	var region: Dictionary = sim.map.regions[west]
	for id in region.zones:
		sim.zones[id].owner = 0
	sim._catch_up_cache.clear()
	var expected: float = Simulation.BASE_INCOME + sim.catch_up_bonus(0) + region.bonus
	for z in sim.zones_of(0):
		expected += z.value
	_check(sim.region_owner(west) == 0, "holding every country completes the region")
	_check(region.bonus > 0.0 and is_equal_approx(sim.income(0), expected), "a complete region pays a bonus (+%.1f gold/s)" % region.bonus)
	var count_before := _of_type(sim, 0, region.support).size()
	_run(sim, sim.turn_left() + 0.2)
	_check(_of_type(sim, 0, region.support).size() == count_before + 1, "each turn the region sends a free %s" % region.support)
	sim.zones[region.zones[1]].owner = 1
	_check(sim.region_owner(west) == Simulation.NEUTRAL, "losing one country breaks the region")
	# Painted maps: landmasses become regions too.
	var d := m.to_data()
	var painted := MapDef.from_data(d)
	_check(painted.regions.size() >= 3 and painted.zones.all(func(z: Dictionary) -> bool: return z.has("region")), "painted maps get regions from their landmasses (%d)" % painted.regions.size())


func _test_towers() -> void:
	print("towers")
	var sim := _duel()
	var home := sim.zones[HIGHWOLD]
	for u in sim.units.duplicate():
		u.hp = 0.0
	sim._remove_dead()
	var raider := sim._add_unit(1, "infantry", home.pos + Vector2(3, 0))
	var paid := []
	sim.bounty_earned.connect(func(p: int, amount: int, _at: Vector2) -> void: paid.append(p))
	_run(sim, 1.0)
	_check(raider.hp < raider.stats.hp, "a country's tower shoots enemies near its capital")
	_run(sim, 20.0)
	_check(not raider.is_alive() and paid == [0], "tower kills pay the country's owner")
	var off := Simulation.new()
	off.setup(MapDef.for_players(2), [{"slot": 0, "alliance": 0}, {"slot": 1, "alliance": 1}], true, {"towers": false})
	for u in off.units.duplicate():
		u.hp = 0.0
	off._remove_dead()
	var safe := off._add_unit(1, "infantry", off.zones[HIGHWOLD].pos + Vector2(3, 0))
	_run(off, 3.0)
	_check(safe.hp == safe.stats.hp, "towers can be turned off in the lobby")


func _test_research() -> void:
	print("research")
	var sim := _duel()
	sim.gold[0] = 1000.0
	sim.apply_command({"type": "research", "player": 0, "research": "weapons"})
	_check(sim.gold[0] == 1000.0 - 120.0 and sim.researching.has(0), "research costs gold and takes time")
	sim.apply_command({"type": "research", "player": 0, "research": "armor"})
	_check(sim.researching[0].kind == "weapons", "one research project at a time")
	_run(sim, Simulation.RESEARCH.weapons.time + 0.1)
	_check(sim.research_level(0, "weapons") == 1 and not sim.researching.has(0), "research finishes")
	var a: SimUnit = _of_type(sim, 0, "infantry")[0]
	var b: SimUnit = _of_type(sim, 1, "infantry")[0]
	b.hp = b.stats.hp
	sim._attack(a, b)
	var hit: float = b.stats.hp - b.hp
	sim.research[0]["weapons"] = 0
	b.hp = b.stats.hp
	sim._attack(a, b)
	var plain: float = b.stats.hp - b.hp
	_check(is_equal_approx(hit / plain, 1.1), "Weapons 1 adds 10%% damage (%.1f vs %.1f)" % [hit, plain])
	sim.research[1]["armor"] = 2
	b.hp = b.stats.hp
	sim._damage(b, 100.0, a)
	_check(is_equal_approx(b.stats.hp - b.hp, 80.0), "Armor 2 takes 20% off")


func _test_capitals_and_victory() -> void:
	print("capitals and victory")
	var sim := _duel()
	sim.gold[0] = 5000.0
	for u in _of_type(sim, 0, "hero"):
		u.hp = 0.0
	sim._remove_dead()
	var outpost := sim.zones[WESTMARCH]
	outpost.owner = 0
	_check(not sim.can_train(0, "hero", outpost) and sim.can_train(0, "hero", sim.zones[HIGHWOLD]), "heroes train only at capitals")
	var dom := Simulation.new()
	dom.setup(MapDef.for_players(2), [{"slot": 0, "alliance": 0}, {"slot": 1, "alliance": 1}], true, {"victory": 0.6})
	_check(dom.victory_target() == ceili(dom.zones.size() * 0.6), "domination needs 60%% of countries (%d of %d)" % [dom.victory_target(), dom.zones.size()])
	for i in dom.victory_target():
		dom.zones[i].owner = 0
	dom.zones[dom.map.starts[1]].owner = 1
	dom._check_victory()
	_check(dom.winner == 0, "holding that many wins")


func _test_plunder_and_tribute() -> void:
	print("plunder and tribute")
	var sim := _duel()
	var west := sim.zones[WESTMARCH]
	west.owner = 1
	var g: float = sim.gold[0]
	sim._capture(west, 0)
	_check(is_equal_approx(sim.gold[0] - g, Simulation.PLUNDER_PER_TIER * west.tier), "taking an enemy country pays plunder")
	g = sim.gold[0]
	sim._capture(sim.zones[FROSTMARK], 0)
	_check(sim.gold[0] == g, "neutral countries have nothing to plunder")
	var team := Simulation.new()
	team.setup(MapDef.for_players(3), [{"slot": 0, "alliance": 0}, {"slot": 1, "alliance": 0}, {"slot": 2, "alliance": 1}])
	team.gold[0] = 300.0
	team.apply_command({"type": "tribute", "player": 0, "to": 1, "amount": 100})
	_check(team.gold[0] == 200.0 and team.gold[1] == Simulation.DEFAULT_OPTIONS.start_gold + 100.0, "allies can send each other gold")
	team.apply_command({"type": "tribute", "player": 0, "to": 2, "amount": 100})
	_check(team.gold[0] == 200.0, "but not to enemies")
	team.apply_command({"type": "tribute", "player": 0, "to": 1, "amount": 5000})
	_check(team.gold[0] == 0.0, "and never more than they have")


func _test_ai_levels() -> void:
	print("computer difficulty")
	var sim := _duel()
	var easy := AiPlayer.new(sim, 0, "easy")
	var hard := AiPlayer.new(sim, 1, "hard")
	var easy_peak := 0
	for i in int(240.0 / Simulation.TICK):
		for c in easy.think(Simulation.TICK) + hard.think(Simulation.TICK):
			sim.apply_command(c)
		sim.step(Simulation.TICK)
		easy_peak = maxi(easy_peak, sim.army_size(0))
	var researched := func(p: int) -> int: return sim.research[p].values().reduce(func(a: int, v: int) -> int: return a + v, 0)
	_check(easy_peak <= AiPlayer.LEVELS.easy.army + 4, "easy computers keep a small army (peak %d, free region units included)" % easy_peak)
	_check(researched.call(0) == 0 and (researched.call(1) > 0 or sim.researching.has(1)), "easy computers never research; hard ones do")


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
	var started := Time.get_ticks_msec()
	var ticks := 0
	for i in int(300.0 / Simulation.TICK):
		for ai in ais:
			for c in ai.think(Simulation.TICK):
				sim.apply_command(c)
		sim.step(Simulation.TICK)
		ticks += 1
		if sim.winner != Simulation.NO_WINNER:
			break
	var ms := float(Time.get_ticks_msec() - started) / ticks
	var owned := sim.zones.filter(func(z: SimZone) -> bool: return z.owner != Simulation.NEUTRAL).size()
	print("    after %.0fs: winner=%d deaths=%d units=%d countries owned=%d/%d  %.2f ms/tick" % [sim.time, sim.winner, deaths[0], sim.units.size(), owned, sim.zones.size(), ms])
	_check(deaths[0] > 0, "armies actually fight")
	_check(owned > n, "AI expands into neutral countries")
	_check(ms < 12.0, "simulation is fast enough for 30 ticks/second")
