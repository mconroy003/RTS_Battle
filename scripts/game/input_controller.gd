class_name InputController
extends Node
## Turns touch input into local selection changes and simulation commands.
##   Tap your unit: select it          Double-tap your unit: select all of that type on screen
##   Tap the map (units selected): move there, or attack the enemy you tapped
##   Tap your boat with troops selected: board it
##   Tap the map with a loaded boat selected: sail there and land the troops
##   Tap your country (nothing selected): train there
##   One-finger drag: pan the camera    Pinch: zoom (two-finger drag also pans)
##   Press and hold, then drag: box-select
## Attack-move, stop, rally points and control groups are buttons on the HUD.
## On a PC, the mouse acts as a finger (project setting), and right-click / keys still work.

const TAP_SLOP := 14.0  # how far a finger may wander and still count as a tap
const HOLD_TIME := 0.38  # press this long without moving to start a selection box
const DOUBLE_TAP := 0.35
const TRAIN_KEYS := {KEY_Q: "infantry", KEY_W: "ranged", KEY_E: "heavy", KEY_R: "healer", KEY_T: "hero", KEY_Z: "sloop", KEY_X: "galleon"}

var game: Game
## Selection box (drawn by WorldOverlay).
var dragging := false
var drag_start := Vector2.ZERO
var drag_end := Vector2.ZERO
## The next tap on the map sets the focused country's rally point.
var rally_armed := false

var _touches := {}  # finger index -> screen position
var _single := false  # one finger down, may still become a tap, pan or box
var _panning := false
var _press_pos := Vector2.ZERO
var _press_time := 0.0
var _pinch_dist := 0.0
var _pinch_mid := Vector2.ZERO
var _last_tap_type := ""
var _last_tap_time := -10.0


func _init(p_game: Game) -> void:
	game = p_game


func _now() -> float:
	return game.clock


func _process(_delta: float) -> void:
	# Holding still turns the press into a selection box.
	if _single and not _panning and not dragging and _now() - _press_time > HOLD_TIME:
		dragging = true
		drag_start = _press_pos
		drag_end = _press_pos
		Input.vibrate_handheld(25)


func _unhandled_input(event: InputEvent) -> void:
	if game.sim.winner != Simulation.NO_WINNER:
		_touches.clear()
		_single = false
		dragging = false
		return
	if event is InputEventScreenTouch:
		_touch(event)
	elif event is InputEventScreenDrag:
		_drag(event)
	elif event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT:
		_order_at(event.position, game.attack_move_armed)  # PC convenience
	elif event is InputEventKey and event.pressed and not event.echo:
		_key(event)


func _touch(t: InputEventScreenTouch) -> void:
	if t.pressed:
		_touches[t.index] = t.position
		if _touches.size() == 1:
			_single = true
			_panning = false
			dragging = false
			_press_pos = t.position
			_press_time = _now()
		else:
			# A second finger cancels any tap / box and starts a pinch.
			_single = false
			dragging = false
			_start_pinch()
		return
	if not _touches.has(t.index):
		return
	_touches.erase(t.index)
	if _touches.size() >= 2:
		_start_pinch()
	if not _single:
		return
	_single = false
	if dragging:
		dragging = false
		drag_end = t.position
		if drag_start.distance_to(drag_end) > TAP_SLOP:
			_box_select()
	elif not _panning:
		_tap(t.position)
	_panning = false


func _drag(d: InputEventScreenDrag) -> void:
	if not _touches.has(d.index):
		return
	var before: Vector2 = _touches[d.index]
	_touches[d.index] = d.position
	if _touches.size() >= 2:
		_pinch()
		return
	if not _single:
		return
	if dragging:
		drag_end = d.position
	elif _panning or d.position.distance_to(_press_pos) > TAP_SLOP:
		if not _panning:
			_panning = true
			before = _press_pos  # don't lose the slop distance
		game.camera.pan_screen(before, d.position)


func _start_pinch() -> void:
	var pts := _touches.values()
	_pinch_dist = maxf(1.0, (pts[0] as Vector2).distance_to(pts[1]))
	_pinch_mid = ((pts[0] as Vector2) + (pts[1] as Vector2)) / 2.0


func _pinch() -> void:
	var pts := _touches.values()
	var dist := maxf(1.0, (pts[0] as Vector2).distance_to(pts[1]))
	var mid := ((pts[0] as Vector2) + (pts[1] as Vector2)) / 2.0
	game.camera.pan_screen(_pinch_mid, mid)
	game.camera.zoom_at(mid, _pinch_dist / dist)
	_pinch_dist = dist
	_pinch_mid = mid


func _key(k: InputEventKey) -> void:
	var code := k.keycode
	if code == KEY_ESCAPE or code == KEY_BACK:
		# Back button / Esc backs out of whatever is active; with nothing active it opens the menu.
		if game.attack_move_armed or rally_armed or not game.selected.is_empty() or game.base_focused:
			game.attack_move_armed = false
			rally_armed = false
			game.clear_selection()
		else:
			game.hud.toggle_menu()
	elif code >= KEY_1 and code <= KEY_9:
		game.recall_group(code - KEY_0)
	elif code == KEY_A and not game.selected.is_empty():
		game.attack_move_armed = true
	elif code == KEY_S:
		game.stop_selected()
	elif TRAIN_KEYS.has(code):
		game.request_train(TRAIN_KEYS[code])
	else:
		return
	get_viewport().set_input_as_handled()


func _tap(screen: Vector2) -> void:
	var ground = game.camera.screen_to_ground(screen)
	if rally_armed:
		rally_armed = false
		var base := game.training_base()
		if base != null and ground != null:
			game.issue({"type": "rally", "zone": base.id, "to": ground})
			FxRing.spawn(game, ground, Palette.GOLD)
		return
	if game.attack_move_armed:
		_order_at(screen, true)
		return
	var u := pick_unit(screen)
	if u != null and u.owner == game.local_player:
		if u.naval and _has_troops_selected():
			order_to(ground, u, false)  # board it
			return
		var now := _now()
		if _last_tap_type == u.type and now - _last_tap_time < DOUBLE_TAP:
			select_type_on_screen(u.type)
			_last_tap_type = ""
		else:
			game.select_units([u.id], false)
			_last_tap_type = u.type
			_last_tap_time = now
		return
	if not game.selected.is_empty():
		_order_at(screen, false)
		return
	if ground != null:
		for z in game.sim.zones_of(game.local_player):
			if z.pos.distance_to(ground) < 4.0:
				game.focus_base(z.id)
				return
	game.clear_selection()


func _has_troops_selected() -> bool:
	for id in game.selected:
		var u := game.sim.get_unit(id)
		if u != null and not u.naval:
			return true
	return false


## Select every unit of your own of this type that's currently on screen.
func select_type_on_screen(type: String) -> void:
	var rect := get_viewport().get_visible_rect()
	var ids := []
	for u in game.sim.units_of(game.local_player):
		if u.type == type and _on_screen(u, rect):
			ids.append(u.id)
	game.select_units(ids, false)


func _on_screen(u: SimUnit, rect: Rect2) -> bool:
	var view: UnitView = game.unit_views.get(u.id)
	if view == null or not u.is_deployed() or not view.visible:
		return false
	var p := view.global_position + Vector3(0, 1, 0)
	return not game.camera.is_position_behind(p) and rect.has_point(game.camera.unproject_position(p))


func _box_select() -> void:
	var rect := Rect2(drag_start, Vector2.ZERO).expand(drag_end)
	var ids := []
	for u in game.sim.units_of(game.local_player):
		if _on_screen(u, rect):
			ids.append(u.id)
	if not ids.is_empty():
		game.select_units(ids, false)


func _order_at(screen: Vector2, attack_move: bool) -> void:
	order_to(game.camera.screen_to_ground(screen), pick_unit(screen), attack_move)


## Order at a map point (from the 3D view or the minimap): move, attack,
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


## Unit under the finger (any team). Fingers are blunt, so the hit area is generous.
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
		if d < center.distance_to(edge) + 26.0 and d < best_d:
			best_d = d
			best = u
	return best
