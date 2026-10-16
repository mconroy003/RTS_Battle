extends SceneTree
## Replays the first simulated duel and dumps details of the first unit that gets stuck.

func _init() -> void:
	var sim := Simulation.new()
	sim.setup(MapDef.for_players(2), [{"slot": 0, "alliance": 0}, {"slot": 1, "alliance": 1}])
	sim.rng.seed = 1000
	var ais := [AiPlayer.new(sim, 0), AiPlayer.new(sim, 1)]
	ais[0]._rng.seed = 0
	ais[1]._rng.seed = 1
	var since := {}
	var reported := 0
	for tick in int(600 / Simulation.TICK):
		for ai in ais:
			for c in ai.think(Simulation.TICK):
				sim.apply_command(c)
		sim.step(Simulation.TICK)
		if tick % 30 != 0:
			continue
		for u in sim.units:
			if not (u.order.kind in ["move", "amove"] and u.target_id == 0 and u.is_deployed()):
				since.erase(u.id)
			else:
				if not since.has(u.id) or since[u.id][1].distance_to(u.pos) > 1.5:
					since[u.id] = [sim.time, u.pos]
				elif sim.time - since[u.id][0] > 12.0 and reported < 1:
					reported += 1
					since[u.id] = [sim.time, u.pos]
					var nxt: Vector2 = u.path[u.path_i] if u.path_i < u.path.size() else Vector2.INF
					print("STUCK t=%.0f %s#%d pos=%s order=%s path_i=%d/%d next=%s goal=%s" % [sim.time, u.type, u.id, u.pos, u.order, u.path_i, u.path.size(), nxt, u.path[u.path.size() - 1] if u.path.size() > 0 else null])
					print("  clear line to next: %s   pos on land: %s   stuck_time=%.2f last_dist=%.2f moving=%s" % [sim._clear_line(u.pos, nxt, false) if nxt != Vector2.INF else "-", sim.map.is_land(u.pos), u.stuck_time, u.last_dist, u.moving])
					var near := 0
					for o in sim.units:
						if o != u and o.pos.distance_to(u.pos) < 2.5:
							near += 1
					print("  neighbours within 2.5: %d   path: %s" % [near, u.path])
					for k in 45:
						for ai in ais:
							for c in ai.think(Simulation.TICK):
								if u.id in c.get("units", []):
									print("    AI order: %s" % [c])
								sim.apply_command(c)
						sim.step(Simulation.TICK)
						if k % 3 == 0:
							print("    t=%.2f pos=%s tgt=%d order=%s path_i=%d/%d" % [sim.time, u.pos, u.target_id, u.order.kind, u.path_i, u.path.size()])
		if reported >= 1:
			break
	quit()
