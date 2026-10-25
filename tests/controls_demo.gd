class_name ControlsDemo
extends CanvasLayer
## A scripted walkthrough of the touch controls, for recording with Movie Maker:
##   Godot --path . --write-movie demo.avi --fixed-fps 30 res://tests/harness.tscn -- screenshot x 4 demo
## Real touch events go through the normal input pipeline; each finger is drawn as a circle
## and a caption says what's being shown.

var game: Game
var _fingers := {}  # index -> screen position
var _caption: Label
var _caption_panel: PanelContainer
var _canvas: Control


func _init(p_game: Game) -> void:
	game = p_game
	layer = 100


func _ready() -> void:
	_canvas = Control.new()
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_canvas.draw.connect(_draw_fingers)
	add_child(_canvas)
	_caption_panel = UiKit.panel()
	_caption_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_caption_panel.theme = UiKit.theme()
	_caption_panel.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 250)
	_caption_panel.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_caption_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(_caption_panel)
	_caption = UiKit.label("", 24, UiKit.GOLD)
	_caption.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_caption_panel.add_child(_caption)
	_caption_panel.visible = false


func _process(_delta: float) -> void:
	_canvas.queue_redraw()


func _draw_fingers() -> void:
	for p in _fingers.values():
		_canvas.draw_circle(p, 26, Color(1, 1, 1, 0.28))
		_canvas.draw_arc(p, 26, 0, TAU, 32, Color(1, 1, 1, 0.9), 3.0)


# ---------------------------------------------------------------- finger helpers

func _down(i: int, at: Vector2) -> void:
	_fingers[i] = at
	var t := InputEventScreenTouch.new()
	t.index = i
	t.position = at
	t.pressed = true
	Input.parse_input_event(t)


func _move(i: int, to: Vector2) -> void:
	var d := InputEventScreenDrag.new()
	d.index = i
	d.position = to
	d.relative = to - _fingers[i]
	_fingers[i] = to
	Input.parse_input_event(d)


func _up(i: int) -> void:
	var t := InputEventScreenTouch.new()
	t.index = i
	t.position = _fingers[i]
	t.pressed = false
	_fingers.erase(i)
	Input.parse_input_event(t)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _frame() -> void:
	await get_tree().process_frame


func _tap(at: Vector2, pause := 0.5) -> void:
	_down(0, at)
	await _wait(0.1)
	_up(0)
	await _wait(pause)


func _double_tap(at: Vector2) -> void:
	await _tap(at, 0.12)
	await _tap(at, 0.6)


func _drag(i: int, from: Vector2, to: Vector2, seconds: float, hold := 0.0) -> void:
	_down(i, from)
	if hold > 0.0:
		await _wait(hold)
	var frames := maxi(2, int(seconds * 30))
	for f in range(1, frames + 1):
		_move(i, from.lerp(to, f / float(frames)))
		await _frame()
	_up(i)


func _pinch(center: Vector2, from_gap: float, to_gap: float, seconds: float) -> void:
	_down(0, center - Vector2(from_gap / 2, 0))
	_down(1, center + Vector2(from_gap / 2, 0))
	var frames := int(seconds * 30)
	for f in range(1, frames + 1):
		var gap := lerpf(from_gap, to_gap, f / float(frames))
		_move(0, center - Vector2(gap / 2, 0))
		_move(1, center + Vector2(gap / 2, 0))
		await _frame()
	_up(0)
	_up(1)


func _say(text: String) -> void:
	_caption.text = text
	_caption_panel.visible = not text.is_empty()
	print("[demo] ", text)


func _screen(world: Vector2) -> Vector2:
	return game.camera.unproject_position(Vector3(world.x, 0.5, world.y))


func _unit_screen(u: SimUnit) -> Vector2:
	var view: UnitView = game.unit_views[u.id]
	return game.camera.unproject_position(view.global_position + Vector3(0, 1, 0))


## Centre of the first HUD button matching `test`.
func _button(test: Callable) -> Vector2:
	var stack: Array[Node] = [game.hud]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Button and (n as Button).is_visible_in_tree() and test.call(n):
			return (n as Button).get_global_rect().get_center()
		stack.append_array(n.get_children())
	push_warning("demo: button not found")
	return Vector2(-100, -100)


func _text_button(text: String) -> Vector2:
	return _button(func(b: Button) -> bool: return b.text == text)


func _army_center(ids: Array) -> Vector2:
	var c := Vector2.ZERO
	for id in ids:
		c += game.sim.get_unit(id).pos
	return c / maxi(1, ids.size())


# ---------------------------------------------------------------- the walkthrough

func run() -> void:
	var sim := game.sim
	var me := game.local_player
	var home := game.training_base()
	var towards := home.pos
	var best := INF
	for n in sim.map.neighbors[home.id]:
		var d := sim.zones[n].pos.distance_to(home.pos)
		if d < best:
			best = d
			towards = sim.zones[n].pos
	var land := sim.units_of(me).filter(func(u: SimUnit) -> bool: return not u.naval)
	var army_ids: Array = land.map(func(u: SimUnit) -> int: return u.id)
	game.camera.look_at_point(_army_center(army_ids) + Vector2(0, -2), 42.0)

	_say("RTS Battle on mobile: the touch controls")
	await _wait(2.5)

	_say("Drag one finger to pan the camera")
	await _drag(0, Vector2(900, 300), Vector2(560, 360), 1.2)
	await _wait(0.3)
	await _drag(0, Vector2(560, 360), Vector2(900, 300), 1.2)
	await _wait(0.6)

	_say("Pinch to zoom in and out")
	await _pinch(Vector2(780, 300), 140, 420, 1.2)
	await _wait(0.4)
	await _pinch(Vector2(780, 300), 420, 120, 1.2)
	await _wait(0.6)
	game.camera.look_at_point(_army_center(army_ids) + Vector2(0, -2), 40.0)
	await _wait(0.4)

	_say("Tap a unit to select it")
	var pick: SimUnit = land.filter(func(u: SimUnit) -> bool: return u.type == "infantry")[0]
	await _tap(_unit_screen(pick), 1.4)

	_say("Double-tap a unit: every unit of that type on screen")
	await _double_tap(_unit_screen(pick))
	await _wait(1.2)

	_say("Tap the map to move there")
	var ahead := _army_center(army_ids).lerp(towards, 0.22)
	await _tap(_screen(ahead), 2.2)

	_say("Press and hold, then drag to box-select")
	var pts: Array[Vector2] = []
	for id in army_ids:
		pts.append(_unit_screen(sim.get_unit(id)))
	var box := Rect2(pts[0], Vector2.ZERO)
	for p in pts:
		box = box.expand(p)
	box = box.grow(40)
	await _drag(0, box.position, box.end, 1.0, 0.6)
	await _wait(1.2)
	print("[demo] box selected %d units" % game.selected.size())

	_say("Hold a group button to save the selection as group 1")
	var g1 := _button(func(b: Button) -> bool: return b.get_meta("group", 0) == 1)
	_down(0, g1)
	await _wait(0.8)
	_up(0)
	await _wait(1.2)
	print("[demo] group 1 has %d units" % game.group_members(1).size())

	_say("Deselect clears the selection")
	await _tap(_text_button("Deselect"), 1.0)
	await _drag(0, Vector2(500, 250), Vector2(1100, 330), 1.0)
	await _wait(0.3)

	_say("Tap group 1 to select it, tap twice to jump to it")
	g1 = _button(func(b: Button) -> bool: return b.get_meta("group", 0) == 1)
	await _tap(g1, 0.12)
	await _tap(g1, 1.5)

	_say("Attack move: tap the button, then the map. They fight anything on the way")
	await _tap(_text_button("Attack\nmove"), 1.0)
	await _tap(_screen(_army_center(army_ids).lerp(towards, 0.5)), 2.5)

	_say("Tap one of your countries (nothing selected) to train there")
	await _tap(_text_button("Deselect"), 0.4)
	game.camera.look_at_point(home.pos + Vector2(4, 3), 40.0)
	await _wait(0.5)
	await _tap(_screen(home.pos), 1.2)

	_say("Tap a unit card to train it")
	for type in ["infantry", "ranged", "heavy"]:
		await _tap(_button(func(b: Button) -> bool: return b.get_meta("type", "") == type), 0.5)
	await _wait(0.8)

	_say("Set rally point: tap the button, then the map")
	var rally := home.pos.lerp(towards, 0.25)
	game.camera.look_at_point(home.pos.lerp(rally, 0.5) + Vector2(0, 3), 40.0)
	await _tap(_text_button("Set rally point"), 0.8)
	await _tap(_screen(rally), 1.6)
	print("[demo] rally set: %s" % (not game.input.rally_armed))

	_say("Army selects everything you have")
	await _tap(_text_button("Army"), 1.6)

	_say("Tap or drag on the minimap to look somewhere else")
	var minimap := _find_minimap()
	if minimap != null:
		var r := minimap.get_global_rect()
		await _tap(r.position + r.size * Vector2(0.55, 0.5), 1.5)
		await _tap(r.position + r.size * Vector2(0.2, 0.25), 1.2)

	_say("That's it. Help in the top right lists every control")
	await _wait(2.5)
	print("[demo] done")
	get_tree().quit(0)


func _find_minimap() -> Minimap:
	var stack: Array[Node] = [game.hud]
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		if n is Minimap:
			return n
		stack.append_array(n.get_children())
	return null
