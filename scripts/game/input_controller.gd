class_name InputController
extends Node
## Turns mouse and keyboard input into local selection changes and simulation commands.
##   Left click / drag: select units, or click a base to train there
##   Right click: move, attack an enemy, or (with a base selected) set its rally point
##   Right click your boat with troops selected: board it
##   Right click land with a loaded boat selected: sail there and land the troops
##   A then click: attack-move     Ctrl+A: select army     Tab: next base
##   Q W E R T: train troops, Z X: train boats (ports only)
##   Ctrl+1-9: save control group   Shift+1-9: add to it   1-9: select it (tap twice: jump camera)

const DRAG_THRESHOLD := 8.0
const TRAIN_KEYS := {KEY_Q: "infantry", KEY_W: "ranged", KEY_E: "heavy", KEY_R: "healer", KEY_T: "hero", KEY_Z: "sloop", KEY_X: "galleon"}

var game: Game
var dragging := false
var drag_start := Vector2.ZERO
var drag_end := Vector2.ZERO
var _pressing := false


func _init(p_game: Game) -> void:
	game = p_game


func _unhandled_input(event: InputEvent) -> void:
	if game.sim.winner != Simulation.NO_WINNER:
		return
	if event is InputEventMouseButton:
		_mouse_button(event)
	elif event is InputEventMouseMotion and _pressing:
		drag_end = event.position
		if drag_start.distance_to(drag_end) > DRAG_THRESHOLD:
			dragging = true
	elif event is InputEventKey and event.pressed and not event.echo:
		_key(event)


func _mouse_button(mb: InputEventMouseButton) -> void:
	if mb.button_index == MOUSE_BUTTON_LEFT:
		if mb.pressed:
			if game.attack_move_armed:
				_order_at(mb.position, true)
				return
			_pressing = true
			dragging = false
			drag_start = mb.position
			drag_end = mb.position
		elif _pressing:
			_pressing = false
			if dragging:
				_box_select(mb.shift_pressed)
			else:
				_click(mb.position, mb.shift_pressed)
			dragging = false
	elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
		_order_at(mb.position, game.attack_move_armed)


func _key(k: InputEventKey) -> void:
	var code := k.keycode
	if k.ctrl_pressed and code == KEY_A:
		game.select_units(game.sim.units_of(game.local_player).map(func(u: SimUnit) -> int: return u.id), false)
	elif code >= KEY_1 and code <= KEY_9:
		var n := code - KEY_0
		if k.ctrl_pressed:
			game.save_group(n)
		elif k.shift_pressed:
			game.add_selection_to_group(n)
		else:
			game.recall_group(n)  # double-tap to centre the camera on it
	elif code == KEY_A and not game.selected.is_empty():
		game.attack_move_armed = true
	elif code == KEY_S and not game.selected.is_empty():
		game.stop_selected()
	elif code == KEY_ESCAPE:
		# Esc backs out of whatever is active; with nothing active it opens the menu.
		if game.attack_move_armed or not game.selected.is_empty() or game.base_focused:
			game.attack_move_armed = false
			game.clear_selection()
		else:
			game.hud.toggle_menu()
	elif code == KEY_F10:
		game.hud.toggle_menu()
	elif code == KEY_F2:
		game.hud.toggle_scores()
	elif code == KEY_F1:
		game.hud.toggle_help()
	elif code == KEY_TAB:
		game.cycle_base()
	elif TRAIN_KEYS.has(code):
		game.request_train(TRAIN_KEYS[code])
	get_viewport().set_input_as_handled()


func _click(screen: Vector2, additive: bool) -> void:
	var u := pick_unit(screen)
	if u != null and u.owner == game.local_player:
		if additive and game.selected.has(u.id):
			game.selected.erase(u.id)
		else:
			game.select_units([u.id], additive)
		return
	var ground = game.camera.screen_to_ground(screen)
	if ground != null:
		for z in game.sim.zones_of(game.local_player):
			if z.pos.distance_to(ground) < 3.0:
				game.focus_base(z.id)
				return
	if not additive:
		game.clear_selection()


func _box_select(additive: bool) -> void:
	var rect := Rect2(drag_start, Vector2.ZERO).expand(drag_end)
	var ids := []
	for u in game.sim.units_of(game.local_player):
		var view: UnitView = game.unit_views.get(u.id)
		if view == null or not u.is_deployed() or not view.visible:
			continue
		var p := view.global_position + Vector3(0, 1, 0)
		if not game.camera.is_position_behind(p) and rect.has_point(game.camera.unproject_position(p)):
			ids.append(u.id)
	if not ids.is_empty() or not additive:
		game.select_units(ids, additive)


func _order_at(screen: Vector2, attack_move: bool) -> void:
	order_to(game.camera.screen_to_ground(screen), pick_unit(screen), attack_move)


## Right-click order at a map point (from the 3D view or the minimap): move, attack,
## board a boat, land troops, or set the selected country's rally point.
func order_to(ground: Variant, target: SimUnit, attack_move: bool) -> void:
	game.attack_move_armed = false
	var ids: Array = game.selected.keys()
	if ids.is_empty():
		var base := game.training_base()
		if game.base_focused and base != null and ground != null:
			game.issue({"type": "rally", "zone": base.id, "to": ground})
			FxRing.spawn(game, ground, Palette.GOLD)
		return
	var sim := game.sim
	var troops := []
	var boats := []
	for id in ids:
		var u := sim.get_unit(id)
		if u != null:
			(boats if u.naval else troops).append(id)
	if target != null and sim.are_enemies(game.local_player, target.owner):
		game.issue({"type": "attack", "units": ids, "target": target.id})
		FxRing.spawn(game, target.pos, Color("e05a4a"))
		return
	if target != null and target.naval and target.owner == game.local_player and not troops.is_empty():
		game.issue({"type": "board", "units": troops, "boat": target.id})
		FxRing.spawn(game, target.pos, Palette.SELECT)
		return
	if ground == null:
		return
	var loaded := boats.filter(func(id: int) -> bool: return not sim.get_unit(id).cargo.is_empty())
	if game.sim.map.is_land(ground) and not loaded.is_empty():
		game.issue({"type": "unload", "units": loaded, "to": ground})
		boats = boats.filter(func(id: int) -> bool: return not loaded.has(id))
		FxRing.spawn(game, ground, Palette.GOLD)
	var movers: Array = troops + boats
	if not movers.is_empty():
		game.issue({"type": "amove" if attack_move else "move", "units": movers, "to": ground})
		FxRing.spawn(game, ground, Palette.GOLD if attack_move else Palette.SELECT)


## Unit under the cursor (any team), using each unit's on-screen size.
func pick_unit(screen: Vector2) -> SimUnit:
	var best: SimUnit = null
	var best_d := INF
	for u in game.sim.units:
		var view: UnitView = game.unit_views.get(u.id)
		if view == null or not u.is_deployed() or not view.visible:
			continue
		var p := view.global_position + Vector3(0, 1, 0)
		if game.camera.is_position_behind(p):
			continue
		var center := game.camera.unproject_position(p)
		var edge := game.camera.unproject_position(p + Vector3(u.radius, 0, 0))
		var d := center.distance_to(screen)
		if d < center.distance_to(edge) + 10.0 and d < best_d:
			best_d = d
			best = u
	return best
