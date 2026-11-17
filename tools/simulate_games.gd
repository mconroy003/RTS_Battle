extends SceneTree
## Plays computer-vs-computer matches headless and reports bugs and balance numbers.
##   Godot_console.exe --headless --path . -s res://tools/simulate_games.gd [-- <first> <last>]
## Each line of output starting with "RESULT" or "ISSUE" is meant to be machine-read.

const MAX_MINUTES := 20.0
const PROBE_EVERY := 30  # ticks (once per simulated second)
const STUCK_SECONDS := 12.0

## [label, alliances per seat]
const GAMES := [
	["Duel A", [0, 1]],
	["Duel B", [0, 1]],
	["3 FFA", [0, 1, 2]],
	["4 FFA", [0, 1, 2, 3]],
	["2v2", [0, 1, 0, 1]],
	["6 FFA", [0, 1, 2, 3, 4, 5]],
	["3v3", [0, 1, 0, 1, 0, 1]],
	["8 FFA", [0, 1, 2, 3, 4, 5, 6, 7]],
	["4v4", [0, 1, 0, 1, 0, 1, 0, 1]],
	["2v2v2v2", [0, 1, 2, 3, 0, 1, 2, 3]],
]


## Simulation that also records who dealt damage with what, for balance stats.
class TracedSim extends Simulation:
	var damage_by_type := {}  # attacker type -> damage dealt
	var kills_by_type := {}  # killer type -> kills

	func _damage(t: SimUnit, dmg: float, src: SimUnit, owner := NEUTRAL) -> void:
		var by := src.type if src != null else ("tower" if owner != NEUTRAL else "")
		if by != "":
			damage_by_type[by] = damage_by_type.get(by, 0.0) + minf(dmg, maxf(t.hp, 0.0))
			if t.hp > 0.0 and t.hp - dmg <= 0.0:
				kills_by_type[by] = kills_by_type.get(by, 0) + 1
		super._damage(t, dmg, src, owner)


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var first := int(args[0]) if args.size() > 0 else 0
	var last := int(args[1]) if args.size() > 1 else GAMES.size() - 1
	for g in range(first, last + 1):
		_play(g, GAMES[g][0], GAMES[g][1])
	quit()


func _play(index: int, label: String, alliances: Array) -> void:
	var n := alliances.size()
	var sim := TracedSim.new()
	var roster := []
	for seat in n:
		roster.append({"slot": seat, "alliance": alliances[seat]})
	sim.setup(MapDef.for_players(n), roster)
	sim.rng.seed = 1000 + index * 77
	var ais := []
	for seat in n:
		var ai := AiPlayer.new(sim, seat)
		ai._rng.seed = index * 31 + seat
		ais.append(ai)

	var issues := {}  # kind -> [count, example]
	var issue := func(kind: String, example: String) -> void:
		if not issues.has(kind):
			issues[kind] = [0, example]
		issues[kind][0] += 1

	# Event tallies
	var deaths := {}  # type -> count
	var bounty := {}  # player -> gold
	var captures := [0]
	var flips := {}  # zone id -> times changed hands
	var last_capture_time := [0.0]
	var first_capture := {}  # player -> time of first capture beyond home
	var spent := {}  # player -> gold spent
	var trained := {}  # type -> count
	sim.unit_died.connect(func(u: SimUnit) -> void: deaths[u.type] = deaths.get(u.type, 0) + 1)
	sim.bounty_earned.connect(func(p: int, amount: int, _at: Vector2) -> void: bounty[p] = bounty.get(p, 0) + amount)
	sim.zone_captured.connect(func(z: SimZone, p: int) -> void:
		captures[0] += 1
		flips[z.id] = flips.get(z.id, 0) + 1
		last_capture_time[0] = sim.time
		if not first_capture.has(p):
			first_capture[p] = sim.time)
	sim.unit_spawned.connect(func(u: SimUnit) -> void:
		if sim.time > 0.0:
			trained[u.type] = trained.get(u.type, 0) + 1
			spent[u.owner] = spent.get(u.owner, 0) + UnitTypes.get_stats(u.type).cost)

	var stuck_since := {}  # unit id -> [time, pos]
	var max_tick_ms := 0.0
	var total_ms := 0.0
	var max_snapshot := 0
	var total_snapshot := 0
	var codec := SnapshotCodec.new()
	var longest_quiet := 0.0
	var timeline := []  # countries owned per player each 2 minutes
	var ticks := int(MAX_MINUTES * 60.0 / Simulation.TICK)
	var t_start := Time.get_ticks_msec()
	var tick := 0
	while tick < ticks and sim.winner == Simulation.NO_WINNER:
		var t0 := Time.get_ticks_usec()
		for ai in ais:
			for c in ai.think(Simulation.TICK):
				sim.apply_command(c)
		sim.step(Simulation.TICK)
		var ms := (Time.get_ticks_usec() - t0) / 1000.0
		total_ms += ms
		max_tick_ms = maxf(max_tick_ms, ms)
		tick += 1
		if tick % PROBE_EVERY != 0:
			continue
		# ---- probes, once per simulated second
		longest_quiet = maxf(longest_quiet, sim.time - last_capture_time[0])
		for u in sim.units:
			if not u.is_deployed():
				continue
			if is_nan(u.pos.x) or is_nan(u.pos.y) or not sim.map.in_bounds(u.pos):
				issue.call("bad position", "%s#%d at %s" % [u.type, u.id, u.pos])
			elif u.naval and sim.map.is_land(u.pos):
				issue.call("boat on land", "%s#%d at %s" % [u.type, u.id, u.pos])
			elif not u.naval and not sim.map.is_land(u.pos):
				issue.call("land unit in sea", "%s#%d owner %d at %s order %s" % [u.type, u.id, u.owner, u.pos, u.order.kind])
			if u.hp > u.stats.hp + 0.01:
				issue.call("hp above max", "%s#%d" % [u.type, u.id])
			var moving_order: bool = u.order.kind in ["move", "amove", "board", "unload"]
			if moving_order and u.target_id == 0:
				if not stuck_since.has(u.id) or stuck_since[u.id][1].distance_to(u.pos) > 1.5:
					stuck_since[u.id] = [sim.time, u.pos]
				elif sim.time - stuck_since[u.id][0] > STUCK_SECONDS:
					issue.call("unit stuck on an order", "%s#%d owner %d at %s order %s to %s" % [u.type, u.id, u.owner, u.pos, u.order.kind, u.order.get("to", "-")])
					stuck_since[u.id] = [sim.time, u.pos]
			else:
				stuck_since.erase(u.id)
		for p in sim.players:
			if sim.army_size(p) > Simulation.POP_CAP:
				issue.call("army over cap", "player %d has %d" % [p, sim.army_size(p)])
			if sim.gold[p] < -0.01:
				issue.call("negative gold", "player %d: %.1f" % [p, sim.gold[p]])
		if tick % (PROBE_EVERY * 120) == 0:
			var row := []
			for p in sim.players:
				row.append(sim.zones_of(p).size())
			timeline.append(row)
			var chunks := codec.encode(sim)
			for c in chunks:
				max_snapshot = maxi(max_snapshot, c.size())
			total_snapshot = maxi(total_snapshot, chunks.reduce(func(acc: int, c: PackedByteArray) -> int: return acc + c.size(), 0))

	# ---- report
	var wall := (Time.get_ticks_msec() - t_start) / 1000.0
	var winner := "alliance %d" % sim.winner if sim.winner != Simulation.NO_WINNER else "none (time limit)"
	var holdings := []
	for p in sim.players:
		holdings.append("P%d(a%d):%dc/%du/%dg" % [p, sim.alliance_of(p), sim.zones_of(p).size(), sim.units_of(p).size(), int(sim.gold[p])])
	var neutral_left := sim.zones.filter(func(z: SimZone) -> bool: return z.owner == Simulation.NEUTRAL).map(func(z: SimZone) -> String: return z.name)
	print("RESULT %d %s | players=%d minutes=%.1f winner=%s wall=%.0fs avg_tick=%.2fms max_tick=%.1fms biggest_packet=%dB biggest_update=%dB" % [
		index, label, n, sim.time / 60.0, winner, wall, total_ms / maxi(1, tick), max_tick_ms, max_snapshot, total_snapshot])
	print("  end: %s" % ", ".join(holdings))
	print("  never captured: %s" % (", ".join(neutral_left) if not neutral_left.is_empty() else "-"))
	print("  captures=%d  longest gap without a capture=%.0fs  most-contested=%s" % [captures[0], longest_quiet, _top(flips, sim)])
	print("  first expansion (s): %s" % _fmt_dict(first_capture, "%.0f"))
	print("  trained: %s" % _fmt_dict(trained, "%d"))
	print("  deaths: %s" % _fmt_dict(deaths, "%d"))
	print("  kills by type: %s" % _fmt_dict(sim.kills_by_type, "%d"))
	var eff := {}
	for type in sim.damage_by_type:
		var made: int = trained.get(type, 0) + (sim.START_ARMY.count(type) * n)
		if made > 0:
			eff[type] = sim.damage_by_type[type] / (made * UnitTypes.get_stats(type).cost)
	print("  damage per gold invested: %s" % _fmt_dict(eff, "%.2f"))
	print("  kill gold earned: %s   gold spent: %s" % [_fmt_dict(bounty, "%d"), _fmt_dict(spent, "%d")])
	print("  countries per player every 2 min: %s" % [timeline])
	if issues.is_empty():
		print("  ISSUES none")
	for kind in issues:
		print("  ISSUE %s x%d  e.g. %s" % [kind, issues[kind][0], issues[kind][1]])


func _fmt_dict(d: Dictionary, fmt: String) -> String:
	var keys := d.keys()
	keys.sort()
	return "{" + ", ".join(keys.map(func(k: Variant) -> String: return "%s: %s" % [k, fmt % d[k]])) + "}"


func _top(flips: Dictionary, sim: Simulation) -> String:
	var best := -1
	for z in flips:
		if best < 0 or flips[z] > flips[best]:
			best = z
	return "%s (%dx)" % [sim.zones[best].name, flips[best]] if best >= 0 else "-"
