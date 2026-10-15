extends SceneTree
## Renders the game for a moment and saves a screenshot. Usage:
##   Godot.exe --path . -s res://tests/screenshot.gd -- <output.png>

var _frames := 0
var _game: Game


func _initialize() -> void:
	_game = load("res://scenes/main.tscn").instantiate()
	root.add_child(_game)


func _process(_delta: float) -> bool:
	_frames += 1
	if _frames == 20:
		_game.select_units(_game.sim.units_of(Game.LOCAL_TEAM).map(func(u: SimUnit) -> int: return u.id), false)
		_game.issue({"type": "move", "team": 0, "units": _game.selected.keys(), "to": Vector2(36, 24)})
	if _frames == 150:
		_game.focus_base(0)
		_game.request_train("infantry")
		_game.request_train("ranged")
		_game.select_units(_game.sim.units_of(Game.LOCAL_TEAM).map(func(u: SimUnit) -> int: return u.id), false)
	if _frames == 200:
		var args := OS.get_cmdline_user_args()
		var path: String = args[0] if args.size() > 0 else "user://screenshot.png"
		root.get_viewport().get_texture().get_image().save_png(path)
		print("saved ", path)
		return true
	return false
