extends Control
## In-game map editor. Paint land and sea, place countries, save, and test-play.
##   Land / Sea brush: drag to paint (brush size slider)
##   Fill: click to flip a connected area of land or sea
##   Countries: click land to add a capital, click a capital to select it, drag to move it
##   Delete: remove the selected country      Ctrl+Z / Ctrl+Y: undo / redo
## While painting, a flat map is shown; the real 3D terrain rebuilds when you let go.

const TOOLS := ["land", "sea", "fill", "country"]
const TOOL_NAMES := {"land": "Land brush", "sea": "Sea brush", "fill": "Fill area", "country": "Countries"}
const TIER_NAMES := ["Outer country", "Middle country", "Great prize"]
const COUNTRY_COLORS := [
	Color("e07a5f"), Color("81b29a"), Color("f2cc8f"), Color("6d9dc5"), Color("b388c9"),
	Color("e9a3b0"), Color("9cc5a1"), Color("d4a373"),
]
const SEA := Color("2c5f80")
const LAND := Color("6f9a4c")
const MAX_UNDO := 40

var map_name := "New map"
var size_v := Vector2(240, 150)
var cols := 240
var rows := 150
var land := PackedByteArray()
var countries: Array[Dictionary] = []  # {"name", "pos": Vector2, "tier", "port", "start"}

var _tool := "land"
var _brush := 6.0
var _selected := -1
var _painting := false
var _dragging := false
var _undo: Array = []
var _redo: Array = []
var _rebuild_ticket := 0

var _world: Node3D
var _terrain: Node3D
var _markers: Node3D
var _camera: RtsCamera
var _overlay: MeshInstance3D
var _overlay_img: Image
var _overlay_tex: ImageTexture
var _cursor: MeshInstance3D
var _marker_nodes: Array[Node3D] = []
var _edge: Node3D

var _name_edit: LineEdit
var _tool_buttons := {}
var _brush_label: Label
var _props: VBoxContainer
var _warnings: Label
var _status: Label
var _dialog: Control


func _ready() -> void:
	Settings.load_settings()
	set_anchors_preset(Control.PRESET_FULL_RECT)
	theme = UiKit.theme()
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_world = Node3D.new()
	add_child(_world)
	WorldBuilder._environment(_world)
	for n in _world.get_children():
		if n is WorldEnvironment:
			(n as WorldEnvironment).environment.fog_enabled = false  # keep far edges clear when zoomed out
		if n is DirectionalLight3D:
			(n as DirectionalLight3D).directional_shadow_max_distance = 600.0
	_terrain = Node3D.new()
	_world.add_child(_terrain)
	_markers = Node3D.new()
	_world.add_child(_markers)
	_camera = RtsCamera.new()
	_world.add_child(_camera)
	_overlay = MeshInstance3D.new()
	_overlay.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_world.add_child(_overlay)
	_cursor = Palette.part(_world, Palette.ring(0.95, 1.0, 48), Palette.flat(Color.WHITE, 0.9), Vector3.ZERO, Vector3.ZERO, false)
	_cursor.scale.y = 0.2
	_build_ui()
	_new_map(MapDef.SIZES["Medium"], false)


# ---------------------------------------------------------------- UI

func _build_ui() -> void:
	# Top bar: name and file actions
	var top := UiKit.panel()
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE, Control.PRESET_MODE_MINSIZE, 10)
	add_child(top)
	var row := UiKit.hbox(8)
	top.add_child(row)
	row.add_child(UiKit.title("Map Editor", 22))
	_name_edit = LineEdit.new()
	_name_edit.custom_minimum_size = Vector2(240, 0)
	_name_edit.max_length = 40
	_name_edit.text_changed.connect(func(t: String) -> void: map_name = t)
	row.add_child(_name_edit)
	_status = UiKit.label("", 14, UiKit.MUTED)
	_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_status)
	row.add_child(UiKit.button("New", _show_new_dialog))
	row.add_child(UiKit.button("Open", _show_open_dialog))
	row.add_child(UiKit.button("Save", _save))
	row.add_child(UiKit.button("Test play", _test_play))
	row.add_child(UiKit.button("Back", func() -> void: get_tree().change_scene_to_file(Net.MENU_SCENE)))

	# Left: tools
	var left := UiKit.panel()
	left.set_anchors_and_offsets_preset(Control.PRESET_CENTER_LEFT, Control.PRESET_MODE_MINSIZE, 10)
	left.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(left)
	var tools := UiKit.vbox(6)
	tools.custom_minimum_size = Vector2(190, 0)
	left.add_child(tools)
	tools.add_child(UiKit.title("Tools", 16))
	for t in TOOLS:
		var b := UiKit.button("%s  [%d]" % [TOOL_NAMES[t], TOOLS.find(t) + 1], func() -> void: _set_tool(t))
		b.toggle_mode = true
		tools.add_child(b)
		_tool_buttons[t] = b
	tools.add_child(HSeparator.new())
	_brush_label = UiKit.label("", 14)
	tools.add_child(_brush_label)
	var slider := HSlider.new()
	slider.min_value = 1
	slider.max_value = 20
	slider.step = 1
	slider.value = _brush
	slider.focus_mode = Control.FOCUS_NONE
	slider.value_changed.connect(func(v: float) -> void:
		_brush = v
		_brush_label.text = "Brush size %d" % int(v))
	tools.add_child(slider)
	_brush_label.text = "Brush size %d" % int(_brush)
	tools.add_child(HSeparator.new())
	tools.add_child(UiKit.label(
		"Drag to paint land or sea.\nFill flips a whole connected\narea of land or sea.\n\n" +
		"Countries: click land to add a\ncapital, click one to edit it,\ndrag to move it. Borders\nfollow the coastline.\n\n" +
		"Ctrl+Z undo · Ctrl+Y redo\nDelete removes a country\nScroll to zoom · arrows to pan", 12, UiKit.MUTED))

	# Right: selected country
	var right := UiKit.panel()
	right.set_anchors_and_offsets_preset(Control.PRESET_CENTER_RIGHT, Control.PRESET_MODE_MINSIZE, 10)
	right.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	right.grow_vertical = Control.GROW_DIRECTION_BOTH
	add_child(right)
	_props = UiKit.vbox(8)
	_props.custom_minimum_size = Vector2(240, 0)
	right.add_child(_props)

	# Bottom: warnings
	var bottom := UiKit.panel()
	bottom.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE, Control.PRESET_MODE_MINSIZE, 10)
	bottom.grow_vertical = Control.GROW_DIRECTION_BEGIN
	add_child(bottom)
	_warnings = UiKit.label("", 14)
	_warnings.autowrap_mode = TextServer.AUTOWRAP_WORD
	bottom.add_child(_warnings)
	_set_tool("land")


func _set_tool(t: String) -> void:
	_tool = t
	for k in _tool_buttons:
		(_tool_buttons[k] as Button).button_pressed = k == t
	_cursor.visible = t in ["land", "sea"]


func _refresh_props() -> void:
	for c in _props.get_children():
		c.queue_free()
	if _selected < 0 or _selected >= countries.size():
		_props.add_child(UiKit.title("Country", 16))
		_props.add_child(UiKit.label("Pick the Countries tool and click\non the land to add a capital, or\nclick an existing one to edit it.\n\n%d countries · %d starting" % [countries.size(), countries.filter(func(c: Dictionary) -> bool: return c.start >= 0).size()], 13, UiKit.MUTED))
		return
	var c: Dictionary = countries[_selected]
	_props.add_child(UiKit.title("Country", 16))
	var name_edit := LineEdit.new()
	name_edit.text = c.name
	name_edit.max_length = 24
	name_edit.text_submitted.connect(func(t: String) -> void: _edit_country("name", t))
	name_edit.focus_exited.connect(func() -> void: _edit_country("name", name_edit.text))
	_props.add_child(name_edit)
	var tier := OptionButton.new()
	for i in TIER_NAMES.size():
		tier.add_item("%s (+%.1f gold/s)" % [TIER_NAMES[i], MapDef.TIERS[i + 1].value])
	tier.select(c.tier - 1)
	tier.focus_mode = Control.FOCUS_NONE
	tier.item_selected.connect(func(i: int) -> void: _edit_country("tier", i + 1))
	_props.add_child(tier)
	_props.add_child(UiKit.label("Higher tiers pay more but start\nwith a bigger neutral garrison.", 12, UiKit.MUTED))
	var port := CheckBox.new()
	port.text = "Has a port (can build boats)"
	port.button_pressed = c.port
	port.focus_mode = Control.FOCUS_NONE
	port.toggled.connect(func(on: bool) -> void: _edit_country("port", on))
	_props.add_child(port)
	var start := OptionButton.new()
	start.add_item("Not a starting country")
	for i in MapDef.MAX_PLAYERS:
		start.add_item("Start for player %d" % (i + 1))
	start.select(c.start + 1)
	start.focus_mode = Control.FOCUS_NONE
	start.item_selected.connect(func(i: int) -> void: _edit_country("start", i - 1))
	_props.add_child(start)
	_props.add_child(UiKit.label("Players are seated in order, so\nspread the first starts apart.", 12, UiKit.MUTED))
	_props.add_child(UiKit.button("Delete country", _delete_selected))


# ---------------------------------------------------------------- map state

func _new_map(new_size: Vector2, copy_world: bool) -> void:
	_undo.clear()
	_redo.clear()
	_selected = -1
	if copy_world:
		_load_data(MapDef.for_players(8).to_data())
		map_name = "My %s" % MapDef.BUILTIN_NAME
	else:
		size_v = new_size
		cols = int(size_v.x / MapDef.CELL)
		rows = int(size_v.y / MapDef.CELL)
		land = PackedByteArray()
		land.resize(cols * rows)
		countries.clear()
		map_name = "New map"
	_name_edit.text = map_name
	_after_resize()


func _load_data(d: Dictionary) -> void:
	var sz: Array = d.get("size", [240, 150])
	size_v = Vector2(sz[0], sz[1])
	cols = int(size_v.x / MapDef.CELL)
	rows = int(size_v.y / MapDef.CELL)
	land = MapDef.decode_land(str(d.get("land", "")), cols * rows)
	countries.clear()
	for c in d.get("countries", []):
		var pos: Array = c.get("pos", [0, 0])
		countries.append({"name": str(c.get("name", "Country")), "pos": Vector2(pos[0], pos[1]), "tier": int(c.get("tier", 1)), "port": bool(c.get("port", false)), "start": int(c.get("start", -1))})
	map_name = str(d.get("name", "Map"))
	if _name_edit != null:
		_name_edit.text = map_name


func _after_resize() -> void:
	_camera.map_size = size_v
	# Let the editor zoom out far enough to see the whole map at once (and a bit more).
	_camera.max_distance = maxf(size_v.x, size_v.y * 1.7) * 1.15
	_camera.look_at_point(size_v / 2.0, _camera.max_distance * 0.85)
	_overlay_img = Image.create(cols, rows, false, Image.FORMAT_RGBA8)
	for y in rows:
		for x in cols:
			_overlay_img.set_pixel(x, y, LAND if land[y * cols + x] == 1 else SEA)
	_overlay_tex = ImageTexture.create_from_image(_overlay_img)
	var plane := PlaneMesh.new()
	plane.size = size_v
	_overlay.mesh = plane
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_texture = _overlay_tex
	mat.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	_overlay.material_override = mat
	_overlay.position = Vector3(size_v.x / 2.0, 0.3, size_v.y / 2.0)
	_draw_edge()
	_rebuild()


## A thin outline around the playable area, so you can see where the map ends.
func _draw_edge() -> void:
	if _edge != null:
		_edge.queue_free()
	_edge = Node3D.new()
	_world.add_child(_edge)
	var mat := Palette.flat(Color(1, 1, 1, 0.8))
	var t := maxf(0.4, size_v.x / 400.0)
	for side in [[Vector3(size_v.x / 2.0, 0.6, 0), Vector3(size_v.x, 0.1, t)], [Vector3(size_v.x / 2.0, 0.6, size_v.y), Vector3(size_v.x, 0.1, t)],
			[Vector3(0, 0.6, size_v.y / 2.0), Vector3(t, 0.1, size_v.y)], [Vector3(size_v.x, 0.6, size_v.y / 2.0), Vector3(t, 0.1, size_v.y)]]:
		Palette.part(_edge, Palette.box(side[1].x, side[1].y, side[1].z), mat, side[0], Vector3.ZERO, false)


func to_data() -> Dictionary:
	var list := []
	for c in countries:
		list.append({"name": c.name, "pos": [c.pos.x, c.pos.y], "tier": c.tier, "port": c.port, "start": c.start})
	return {"version": 1, "name": map_name, "size": [size_v.x, size_v.y], "land": MapDef.encode_land(land), "countries": list}


func _push_undo() -> void:
	_undo.append([land.duplicate(), countries.duplicate(true)])
	if _undo.size() > MAX_UNDO:
		_undo.pop_front()
	_redo.clear()


func _undo_redo(from: Array, to: Array) -> void:
	if from.is_empty():
		return
	to.append([land.duplicate(), countries.duplicate(true)])
	var state: Array = from.pop_back()
	land = state[0]
	countries.assign(state[1])
	_selected = -1
	_after_resize()


# ---------------------------------------------------------------- editing

func _paint(at: Vector2, value: int) -> void:
	var r := _brush
	var x0 := maxi(0, int(at.x - r))
	var x1 := mini(cols - 1, int(at.x + r))
	var y0 := maxi(0, int(at.y - r))
	var y1 := mini(rows - 1, int(at.y + r))
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			if Vector2(x + 0.5, y + 0.5).distance_to(at) <= r:
				land[y * cols + x] = value
				_overlay_img.set_pixel(x, y, LAND if value == 1 else SEA)
	_overlay_tex.update(_overlay_img)
	_overlay.visible = true


## Flip the connected area of land (or sea) under `at`.
func _fill(at: Vector2) -> void:
	var start := Vector2i(clampi(int(at.x), 0, cols - 1), clampi(int(at.y), 0, rows - 1))
	var from := land[start.y * cols + start.x]
	var to := 1 - from
	var stack: Array[int] = [start.y * cols + start.x]
	land[stack[0]] = to
	while not stack.is_empty():
		var idx: int = stack.pop_back()
		var x := idx % cols
		var y := idx / cols
		for n in [idx - 1 if x > 0 else -1, idx + 1 if x + 1 < cols else -1, idx - cols if y > 0 else -1, idx + cols if y + 1 < rows else -1]:
			if n >= 0 and land[n] == from:
				land[n] = to
				stack.append(n)
	_after_resize()


func _country_at(at: Vector2) -> int:
	for i in countries.size():
		if countries[i].pos.distance_to(at) < 4.0:
			return i
	return -1


func _add_country(at: Vector2) -> void:
	_push_undo()
	var n := countries.size() + 1
	countries.append({"name": "Country %d" % n, "pos": at, "tier": 1, "port": false, "start": -1})
	_selected = countries.size() - 1
	_rebuild()


func _edit_country(field: String, value: Variant) -> void:
	if _selected < 0 or countries[_selected][field] == value:
		return
	_push_undo()
	countries[_selected][field] = value
	_rebuild()


func _delete_selected() -> void:
	if _selected < 0:
		return
	_push_undo()
	countries.remove_at(_selected)
	_selected = -1
	_rebuild()


# ---------------------------------------------------------------- input

func _unhandled_input(event: InputEvent) -> void:
	if _dialog != null:
		return
	if event is InputEventKey and event.pressed and not event.echo:
		var k := event as InputEventKey
		if k.ctrl_pressed and k.keycode == KEY_Z:
			_undo_redo(_undo, _redo)
		elif k.ctrl_pressed and k.keycode == KEY_Y:
			_undo_redo(_redo, _undo)
		elif k.keycode == KEY_DELETE:
			_delete_selected()
		elif k.keycode >= KEY_1 and k.keycode <= KEY_4:
			_set_tool(TOOLS[k.keycode - KEY_1])
		return
	if event is InputEventMouseMotion:
		var g = _camera.screen_to_ground(event.position)
		if g != null:
			_cursor.position = Vector3(g.x, 0.4, g.y)
			_cursor.scale = Vector3(_brush, 0.2, _brush)
			if _painting:
				_paint(g, 1 if _tool == "land" else 0)
			elif _dragging and _selected >= 0:
				countries[_selected].pos = _clamp(g)
				_place_marker(_selected)
	elif event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var g = _camera.screen_to_ground(event.position)
		if event.pressed and g != null:
			_press(_clamp(g))
		elif not event.pressed:
			if _painting or _dragging:
				_painting = false
				_dragging = false
				_schedule_rebuild()


func _press(at: Vector2) -> void:
	match _tool:
		"land", "sea":
			_push_undo()
			_painting = true
			_paint(at, 1 if _tool == "land" else 0)
		"fill":
			_push_undo()
			_fill(at)
		"country":
			var hit := _country_at(at)
			if hit >= 0:
				_push_undo()
				_selected = hit
				_dragging = true
				_refresh_props()
				_refresh_markers()
			elif land[int(at.y) * cols + int(at.x)] == 1:
				_add_country(at)
			else:
				_selected = -1
				_refresh_props()
				_refresh_markers()
				_status.text = "Capitals go on land."


func _clamp(p: Vector2) -> Vector2:
	return Vector2(clampf(p.x, 1, size_v.x - 1), clampf(p.y, 1, size_v.y - 1))


# ---------------------------------------------------------------- 3D view

func _schedule_rebuild() -> void:
	_rebuild_ticket += 1
	var mine := _rebuild_ticket
	await get_tree().create_timer(0.15).timeout
	if mine == _rebuild_ticket:
		_rebuild()


## Rebuild the real terrain, borders and country markers, and re-check the map.
func _rebuild() -> void:
	for c in _terrain.get_children():
		_terrain.remove_child(c)
		c.queue_free()
	var map := MapDef.from_data(to_data())
	WorldBuilder.build_terrain(_terrain, map, false)
	var tints := WorldBuilder.country_tint_meshes(map)
	for i in tints.size():
		var tint := MeshInstance3D.new()
		tint.mesh = tints[i]
		tint.material_override = Palette.flat(COUNTRY_COLORS[i % COUNTRY_COLORS.size()], 0.35)
		tint.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_terrain.add_child(tint)
	_overlay.visible = false
	_refresh_markers(map)
	_refresh_props()
	var warnings := map.validate()
	var regions := map.regions.map(func(r: Dictionary) -> String: return "%s (%d)" % [r.name, r.zones.size()])
	var region_text := ("   Regions: " + ", ".join(regions)) if not regions.is_empty() else "   No regions yet: a landmass needs 2+ countries to form one."
	_warnings.text = ("Ready to play: %d countries, room for %d players." % [countries.size(), MapDef.max_players(to_data())] + region_text) if warnings.is_empty() else "To fix: " + "   •   ".join(warnings)
	_warnings.add_theme_color_override("font_color", UiKit.TEXT if warnings.is_empty() else UiKit.DANGER)


func _refresh_markers(map: MapDef = null) -> void:
	for c in _markers.get_children():
		_markers.remove_child(c)
		c.queue_free()
	_marker_nodes.clear()
	for i in countries.size():
		var c: Dictionary = countries[i]
		var holder := Node3D.new()
		_markers.add_child(holder)
		_marker_nodes.append(holder)
		var kind := "castle" if c.start >= 0 or c.tier >= 3 else ("tower" if c.tier == 2 else "barracks")
		var color := Palette.player_color(c.start) if c.start >= 0 else Palette.NEUTRAL
		holder.add_child(BuildingModels.make(kind, color, c.start < 0))
		if i == _selected:
			var ring := Palette.part(holder, Palette.ring(3.6, 4.1, 32), Palette.flat(UiKit.GOLD, 0.95), Vector3(0, 0.3, 0), Vector3.ZERO, false)
			ring.scale.y = 0.3
		var label := Label3D.new()
		var lines := [c.name, "+%.1f gold/s" % MapDef.TIERS[c.tier].value]
		if c.start >= 0:
			lines.append("Start %d" % (c.start + 1))
		if c.port:
			lines.append("Port")
		label.text = "\n".join(lines)
		label.font_size = 48
		label.pixel_size = 0.04
		label.outline_size = 16
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.position = Vector3(0, 9, 0)
		holder.add_child(label)
		_place_marker(i)


func _place_marker(i: int) -> void:
	if i < _marker_nodes.size():
		_marker_nodes[i].position = Vector3(countries[i].pos.x, 0, countries[i].pos.y)


# ---------------------------------------------------------------- dialogs and files

func _save() -> void:
	if map_name.strip_edges().is_empty() or map_name == MapDef.BUILTIN_NAME:
		map_name = "My map"
		_name_edit.text = map_name
	var id := MapStore.save(to_data())
	_status.text = "Saved as %s" % id if not id.is_empty() else "Couldn't save the map."
	Audio.play("coins")


func _test_play() -> void:
	_save()
	var data := to_data()
	if MapDef.max_players(data) < 2:
		_status.text = "Give at least 2 countries a start slot before playing."
		return
	Net.start_offline(Settings.player_name, 1)
	Net.set_map(data)
	Net.start_game()


func _show_new_dialog() -> void:
	var col := _open_dialog("New map")
	for size_name in MapDef.SIZES:
		var s: Vector2 = MapDef.SIZES[size_name]
		col.add_child(UiKit.button("%s empty sea  (%d × %d)" % [size_name, s.x, s.y], func() -> void:
			_close_dialog()
			_new_map(s, false)))
	col.add_child(UiKit.button("Copy of %s" % MapDef.BUILTIN_NAME, func() -> void:
		_close_dialog()
		_new_map(Vector2.ZERO, true)))
	col.add_child(UiKit.button("Cancel", _close_dialog))


func _show_open_dialog() -> void:
	var col := _open_dialog("Open map")
	var maps := MapStore.list().filter(func(m: Dictionary) -> bool: return not m.id.is_empty())
	if maps.is_empty():
		col.add_child(UiKit.label("No saved maps yet.", 14, UiKit.MUTED))
	for m in maps:
		var row := UiKit.hbox(6)
		col.add_child(row)
		var open := UiKit.button("%s  (%d players)" % [m.name, m.players], func() -> void:
			_close_dialog()
			_undo.clear()
			_redo.clear()
			_selected = -1
			_load_data(m.data)
			_after_resize())
		open.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(open)
		row.add_child(UiKit.button("Delete", func() -> void:
			MapStore.delete(m.id)
			_close_dialog()
			_show_open_dialog()))
	col.add_child(UiKit.button("Cancel", _close_dialog))


func _open_dialog(heading: String) -> VBoxContainer:
	_close_dialog()
	_dialog = Control.new()
	_dialog.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(_dialog)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.5)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dialog.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dialog.add_child(center)
	var panel := UiKit.panel()
	center.add_child(panel)
	var col := UiKit.vbox(8)
	col.custom_minimum_size = Vector2(380, 0)
	panel.add_child(col)
	col.add_child(UiKit.title(heading, 22))
	return col


func _close_dialog() -> void:
	if _dialog != null:
		_dialog.queue_free()
		_dialog = null
