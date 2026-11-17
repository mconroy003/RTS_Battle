extends SceneTree
## Plays computer difficulty levels against each other (both seats, several random seeds)
## and prints win rates. Every level plays by the same rules; none gets free resources.
##   Godot_console --headless --path . -s res://tools/ai_levels.gd [-- <level a> <level b> [games]]

const MINUTES := 12.0


func _init() -> void:
	var args := OS.get_cmdline_user_args()
	var pairs := [["hard", "normal"], ["normal", "easy"]]
	if args.size() >= 2:
		pairs = [[args[0], args[1]]]
	var games := int(args[2]) if args.size() >= 3 else 6
	for pair in pairs:
		var wins := {pair[0]: 0, pair[1]: 0, "nobody": 0}
		var lengths := []
		for g in games:
			var flip := g % 2
			var a: String = pair[flip]
			var b: String = pair[1 - flip]
			var sim := Simulation.new()
			sim.setup_duel()
			var ais := [AiPlayer.new(sim, 0, a), AiPlayer.new(sim, 1, b)]
			ais[0]._rng.seed = 1000 + g * 31
			ais[1]._rng.seed = 2000 + g * 17
			for i in int(MINUTES * 60.0 / Simulation.TICK):
				for ai in ais:
					for c in ai.think(Simulation.TICK):
						sim.apply_command(c)
				sim.step(Simulation.TICK)
				if sim.winner != Simulation.NO_WINNER:
					break
			var win: String = a if sim.winner == 0 else (b if sim.winner == 1 else "nobody")
			wins[win] += 1
			lengths.append(snappedf(sim.time / 60.0, 0.1))
		print("%s vs %s over %d games: %s  (minutes %s)" % [pair[0], pair[1], games, wins, lengths])
	quit(0)
