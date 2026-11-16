extends Node
## Test harness that runs as a normal scene (so autoloads like Net exist) and survives
## scene changes. Usage (user args after --):
##   Godot --path . res://tests/harness.tscn -- screenshot <out.png> [players]
##   Godot_console --headless --path . res://tests/harness.tscn -- host
##   Godot_console --headless --path . res://tests/harness.tscn -- client
## host/client: the client orders its army to move; both print where that army ended up.

const PORT := 7799
var _args: PackedStringArray
var _mode := ""
var _game_time := 0.0
var _frames := 0
var _sent := false
var _started := false


func _ready() -> void:
	_args = OS.get_cmdline_user_args()
	_mode = _args[0] if _args.size() > 0 else "screenshot"
	Settings.load_settings()
	Settings.edge_pan_pixels = 0.0  # the test window's mouse must not scroll the camera
	Settings.unit_models = "classic" if _args.has("classic") else "kaykit"
	_detach.call_deferred()
	get_tree().create_timer(60.0 if _args.has("longend") else 30.0, true, false, true).timeout.connect(func() -> void:
		print("[%s] TIMEOUT roster=%s" % [_mode, Net.roster])
		get_tree().quit(1))
	match _mode:
		"menu":
			get_tree().create_timer(0.2).timeout.connect(func() -> void: get_tree().change_scene_to_file(Net.MENU_SCENE))
		"editor":
			get_tree().create_timer(0.2).timeout.connect(func() -> void: get_tree().change_scene_to_file("res://scenes/map_editor.tscn"))
		"mappreview":
			_map_preview.call_deferred()
		"host":
			Net.host(PORT, "Host")
			if _args.size() > 1 and _args[1] == "custom":
				var saved := MapStore.list().filter(func(m: Dictionary) -> bool: return not m.id.is_empty())
				if not saved.is_empty():
					Net.set_map(saved[0].data)
		"client":
			Net.join("127.0.0.1", PORT, "Guest")
		_:
			var ais := int(_args[2]) - 1 if _args.size() > 2 else 1
			Net.start_offline("Tester", ais)
			if _args.has("fog"):
				Net.set_option("fog", true)
			if _args.has("longend"):
				Engine.time_scale = 8.0  # play a few minutes quickly, then show the end screen
			get_tree().create_timer(0.2).timeout.connect(Net.start_game)


## Move out of the current-scene slot so changing scenes doesn't free this node.
func _detach() -> void:
	var tree := get_tree()
	var placeholder := Node.new()
	reparent(tree.root)
	tree.root.add_child(placeholder)
	tree.current_scene = placeholder


## Show what the editor preview of maps/world.tscn looks like, from above, and save it.
func _map_preview() -> void:
	var layout: MapLayout = (load(MapDef.LAYOUT_PATH) as PackedScene).instantiate()
	get_tree().root.add_child(layout)
	layout.rebuild()
	var light := DirectionalLight3D.new()
	light.rotation_degrees = Vector3(-60, -30, 0)
	get_tree().root.add_child(light)
	var cam := Camera3D.new()
	get_tree().root.add_child(cam)
	cam.position = Vector3(120, 210, 150)
	cam.look_at(Vector3(120, 0, 72))
	cam.make_current()
	for i in 5:
		await get_tree().process_frame
	get_viewport().get_texture().get_image().save_png(_args[1])
	print("saved ", _args[1])
	get_tree().quit(0)


func _process(delta: float) -> void:
	if _mode == "editor":
		_frames += 1
		var ed := get_tree().current_scene
		if _frames == 20 and _args.size() > 2 and _args[2] == "large" and ed != null:
			ed._new_map(MapDef.SIZES["Large"], false)
			ed._camera.distance = 99999.0  # scroll all the way out
			ed._camera.apply()
		if _frames == 30 and ed != null and ed.has_method("_paint") and not (_args.size() > 2 and _args[2] == "large"):
			# Paint two islands joined by a strip, then add and configure countries.
			ed._brush = 18.0
			for p in [Vector2(70, 70), Vector2(85, 85), Vector2(60, 95), Vector2(170, 70), Vector2(160, 90), Vector2(185, 60)]:
				ed._paint(p, 1)
			ed._brush = 3.0
			for x in range(85, 160, 2):
				ed._paint(Vector2(x, 80), 1)
			ed._add_country(Vector2(65, 80))
			ed._edit_country("start", 0)
			ed._edit_country("port", true)
			ed._add_country(Vector2(175, 72))
			ed._edit_country("start", 1)
			ed._add_country(Vector2(122, 80))
			ed._edit_country("tier", 3)
			ed._edit_country("name", "Bridgekeep")
			ed._rebuild()
		if _frames == 90:
			get_viewport().get_texture().get_image().save_png(_args[1])
			print("saved ", _args[1])
			print("warnings: ", get_tree().current_scene._warnings.text)
			if _args.size() > 2 and _args[2] == "large":
				print("camera distance %.0f (max %.0f) for a %s map" % [ed._camera.distance, ed._camera.max_distance, ed.size_v])
			if _args.size() > 2 and _args[2] == "play":
				ed._test_play()
			else:
				get_tree().quit(0)
		var game := get_tree().current_scene as Game
		if _frames == 330 and game != null:
			get_viewport().get_texture().get_image().save_png(_args[1].replace(".png", "_play.png"))
			print("playing map '%s': %d countries, %d units, my units %d" % [game.sim.map.name, game.sim.zones.size(), game.sim.units.size(), game.sim.units_of(game.local_player).size()])
			get_tree().quit(0)
		return
	if _mode == "menu":
		_frames += 1
		if _frames == 60 and _args.size() > 2 and _args[2] == "lobby":
			get_tree().current_scene._on_play_offline()
			Net.add_ai()
			Net.set_option("victory", 0.75)
		if _frames == 150:
			get_viewport().get_texture().get_image().save_png(_args[1])
			print("saved ", _args[1])
			get_tree().quit(0)
		return
	if _mode == "host" and not _started and Net.roster.size() == 2:
		_started = true
		print("[host] roster: %s" % [Net.roster.values().map(func(p: Dictionary) -> String: return "%s(slot %d, team %d)" % [p.name, p.slot, p.alliance])])
		Net.start_game()
	var game := get_tree().current_scene as Game
	if game == null or game.sim == null:
		return
	_game_time += delta
	_frames += 1
	if _mode == "screenshot":
		_screenshot_step(game)
	else:
		_net_step(game)


func _net_step(game: Game) -> void:
	if _mode == "client" and not _sent and _game_time > 2.0 and not game.sim.units_of(game.local_player).is_empty():
		_sent = true
		var ids := game.sim.units_of(game.local_player).map(func(u: SimUnit) -> int: return u.id)
		game.issue({"type": "move", "units": ids, "to": Vector2(190, 74)})
		print("[client] sent move for %d units" % ids.size())
	if _game_time > 12.0 and not has_meta("reported"):
		set_meta("reported", true)
		var army := game.sim.units_of(1)
		var center := Vector2.ZERO
		for u in army:
			center += u.pos
		center /= maxi(1, army.size())
		print("[%s] map='%s' countries=%d" % [_mode, game.sim.map.name, game.sim.zones.size()])
		print("[%s] local_player=%d units=%d guest_army=%d guest_army_center=(%.1f, %.1f) gold=%s" % [_mode, game.local_player, game.sim.units.size(), army.size(), center.x, center.y, game.sim.gold])
		if _mode == "client":
			get_tree().quit(0)
	if _mode == "host" and _game_time > 16.0:
		get_tree().quit(0)  # stay up a little so the client can report before we disconnect


## A line of every unit type for two teams, about to clash, seen up close.
func _showcase(game: Game) -> void:
	var sim := game.sim
	for u in sim.units.duplicate():
		if u.pos.distance_to(Vector2(40, 52)) < 30.0:
			u.hp = 0.0
	sim._remove_dead()
	var types := ["heavy", "infantry", "infantry", "hero", "ranged", "ranged", "healer"]
	for i in types.size():
		var blue := sim._add_unit(game.local_player, types[i], Vector2(30 + i * 2.6, 54 + (2.0 if types[i] in ["ranged", "healer"] else 0.0)))
		blue.facing = -PI / 2
		var red := sim._add_unit(1, types[i], Vector2(30 + i * 2.6, 46 - (2.0 if types[i] in ["ranged", "healer"] else 0.0)))
		red.facing = PI / 2
	game.camera.look_at_point(Vector2(38, 52), 26.0)


func _screenshot_step(game: Game) -> void:
	var mine := func() -> Array: return game.sim.units_of(game.local_player).map(func(u: SimUnit) -> int: return u.id)
	if _args.size() > 3 and _args[3] in ["units", "boats"]:
		if _frames == 20:
			_showcase(game)
			if _args[3] == "boats":
				var home := game.sim.zones[0]
				game.sim._add_unit(game.local_player, "galleon", home.port_pos)
				game.sim._add_unit(1, "sloop", game.sim.nearest_navigable(home.port_pos + Vector2(8, 3), true))
				game.camera.look_at_point(home.port_pos + Vector2(3, 4), 30.0)
		if _frames == int(_args[4]) if _args.size() > 4 else 140:
			get_viewport().get_texture().get_image().save_png(_args[1])
			print("saved ", _args[1])
			get_tree().quit(0)
		return
	if _args.has("longend"):
		if _frames == 1500:
			Engine.time_scale = 1.0
			game.hud.show_end(true, true)
		if _frames == 1530:
			get_viewport().get_texture().get_image().save_png(_args[1])
			print("saved %s after %.0f game seconds" % [_args[1], game.sim.time])
			get_tree().quit(0)
		return
	if _frames == 20:
		var home := game.training_base()
		if home.has_port:
			game.sim._add_unit(game.local_player, "galleon", home.port_pos)
			game.sim._add_unit(game.local_player, "sloop", game.sim.nearest_navigable(home.port_pos + Vector2(6, 2), true))
		game.select_units(mine.call(), false)
		game.issue({"type": "move", "units": game.selected.keys(), "to": home.pos.lerp(game.sim.map_size / 2.0, 0.15)})
	if _frames == 150 and game.training_base() != null:
		game.focus_base(game.training_base().id)
		game.request_train("infantry")
		game.request_train("ranged")
		game.select_units(mine.call(), false)
	if _frames == 199 and _args.size() > 3 and _args[3] == "capture":
		var west := game.sim.zones[1]
		west.capturer = game.local_player
		west.capture_alliance = game.sim.alliance_of(game.local_player)
		west.progress = 0.6
		game.camera.look_at_point(west.pos + Vector2(0, -10), 110.0)
		game._render(1.0)
	if _frames == 160 and _args.size() > 3 and _args[3] == "groups":
		game.save_group(1)
		var some: Array = mine.call().slice(0, 4)
		game.select_units(some, false)
		game.save_group(2)
		game.camera.look_at_point(Vector2(200, 120))
		game.recall_group(1)
		game.recall_group(1)  # double tap
		var center := Vector2.ZERO
		for id in game.group_members(1):
			center += game.sim.get_unit(id).pos
		center /= game.group_members(1).size()
		print("group 1: %d units, camera at %s, group centre %s" % [game.group_members(1).size(), game.camera.focus, center])
		game.add_selection_to_group(2)
		print("group 2 after re-adding: %d units (no duplicates)" % game.group_members(2).size())
	if _frames == 120 and _args.size() > 3 and _args[3] in ["defeat", "spectate"]:
		# Lose everything while the computer players fight on.
		for u in game.sim.units_of(game.local_player):
			u.hp = 0.0
		game.sim._remove_dead()
		for z in game.sim.zones_of(game.local_player):
			z.owner = Simulation.NEUTRAL
	if _frames == 170 and _args.size() > 3 and _args[3] == "spectate":
		game.spectate()
	if _frames == 190 and _args.size() > 3 and _args[3] == "country":
		game.focus_base(game.training_base().id)
	if _frames == 190 and _args.size() > 3 and _args[3] == "end":
		game.hud.show_end(true, true)
	if _frames == 190 and _args.size() > 3 and _args[3] == "castle":
		game.camera.look_at_point(game.sim.zones[0].pos + Vector2(0, 5), 30.0)
	if _frames == 190 and _args.size() > 3 and _args[3] == "overview":
		game.camera.look_at_point(game.sim.map_size / 2.0 + Vector2(0, 8), game.camera.max_distance)
	if _frames == 200:
		var path := _args[1] if _args.size() > 1 else "user://screenshot.png"
		get_viewport().get_texture().get_image().save_png(path)
		print("saved ", path)
		get_tree().quit(0)
