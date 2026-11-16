class_name Minimap
extends Control
## Overview of the whole map: land and sea, borders, who owns each country, every unit,
## and the area the camera is looking at.
##   Left-click or drag: move the camera there.
##   Right-click: order the selected units there (same as right-clicking the ground).

const WIDTH := 270.0
const SEA := Color("2c5f80")
const LAND := Color("6f9a4c")
const BORDER := Color("33402a")

var game: Game
var _terrain: ImageTexture
var _owners: ImageTexture
var _owner_key := ""
## Owner tint layer is half resolution; pixel indices per country, precomputed.
var _tint_size := Vector2i.ZERO
var _cells_by_country: Array[PackedInt32Array] = []
var _scale := 1.0
var _dragging := false


func _init(p_game: Game) -> void:
	game = p_game
	mouse_filter = Control.MOUSE_FILTER_STOP
	custom_minimum_size = Vector2(WIDTH, WIDTH * 0.625)


## Built on the first frame, once the match (and its map) exists.
func _build() -> void:
	var map := game.sim.map
	_scale = WIDTH / map.size.x
	custom_minimum_size = Vector2(WIDTH, map.size.y * _scale)
	var img := Image.create(map.cols, map.rows, false, Image.FORMAT_RGBA8)
	for y in map.rows:
		for x in map.cols:
			var c := map.country[y * map.cols + x]
			var color := SEA
			if c >= 0:
				var right := map.country[y * map.cols + x + 1] if x + 1 < map.cols else c
				var down := map.country[(y + 1) * map.cols + x] if y + 1 < map.rows else c
				color = BORDER if (right >= 0 and right != c) or (down >= 0 and down != c) else LAND
			img.set_pixel(x, y, color)
	_terrain = ImageTexture.create_from_image(img)
	_tint_size = Vector2i(map.cols / 2, map.rows / 2)
	for i in game.sim.zones.size():
		_cells_by_country.append(PackedInt32Array())
	for y in _tint_size.y:
		for x in _tint_size.x:
			var c := map.country[(y * 2) * map.cols + x * 2]
			if c >= 0:
				_cells_by_country[c].append(y * _tint_size.x + x)


func _process(_delta: float) -> void:
	if game.sim == null:
		return
	if _terrain == null:
		_build()
	_refresh_owners()
	queue_redraw()


## Re-colour countries only when ownership changes (or a capture is in progress).
func _refresh_owners() -> void:
	var sim := game.sim
	var key := ""
	for z in sim.zones:
		key += "%d:%d:%d," % [z.owner, z.capturer, int(z.progress * 4)]
	if key == _owner_key:
		return
	_owner_key = key
	var tint := []
	for z in sim.zones:
		var c := Color(0, 0, 0, 0)
		if z.owner >= 0:
			c = Color(Palette.player_color(z.owner), 0.6)
		if z.progress > 0.0 and z.capturer >= 0:
			c = c.lerp(Color(Palette.player_color(z.capturer), 0.6), z.progress) if c.a > 0 else Color(Palette.player_color(z.capturer), 0.6 * z.progress)
		tint.append(c)
	var data := PackedByteArray()
	data.resize(_tint_size.x * _tint_size.y * 4)
	for c in tint.size():
		var col: Color = tint[c]
		if col.a <= 0.0:
			continue
		var r := col.r8
		var g := col.g8
		var b := col.b8
		var a := col.a8
		for idx in _cells_by_country[c]:
			var o := idx * 4
			data[o] = r
			data[o + 1] = g
			data[o + 2] = b
			data[o + 3] = a
	_owners = ImageTexture.create_from_image(Image.create_from_data(_tint_size.x, _tint_size.y, false, Image.FORMAT_RGBA8, data))


func _draw() -> void:
	if _terrain == null:
		return
	var rect := Rect2(Vector2.ZERO, custom_minimum_size)
	draw_texture_rect(_terrain, rect, false)
	if _owners != null:
		draw_texture_rect(_owners, rect, false)
	var sim := game.sim
	for z in sim.zones:
		draw_circle(z.pos * _scale, 2.5, Color(1, 1, 1, 0.9))
	for u in sim.units:
		if not u.is_deployed() or not game.can_see(u):
			continue
		var s := 3.5 if u.naval else 2.5
		var p := u.pos * _scale - Vector2(s, s) / 2.0
		if game.selected.has(u.id):
			draw_rect(Rect2(p - Vector2.ONE, Vector2(s, s) + Vector2(2, 2)), Color.WHITE)
		draw_rect(Rect2(p, Vector2(s, s)), Palette.player_color(u.owner, "light") if u.owner >= 0 else Palette.NEUTRAL)
	_draw_camera_view()
	draw_rect(rect, Color(0, 0, 0, 0.8), false, 2.0)


## Outline of what the camera currently shows.
func _draw_camera_view() -> void:
	var vp := get_viewport().get_visible_rect().size
	var corners := [Vector2.ZERO, Vector2(vp.x, 0), vp, Vector2(0, vp.y)]
	var pts := PackedVector2Array()
	for c in corners:
		var g = game.camera.screen_to_ground(c)
		if g == null:
			return
		pts.append((g as Vector2) * _scale)
	pts.append(pts[0])
	draw_polyline(pts, Color(1, 1, 1, 0.85), 1.5)


func _gui_input(event: InputEvent) -> void:
	if _terrain == null:
		return
	if event is InputEventMouseButton:
		var mb := event as InputEventMouseButton
		if mb.button_index == MOUSE_BUTTON_LEFT:
			_dragging = mb.pressed
			if mb.pressed:
				_look(mb.position)
		elif mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			game.input.order_to(_to_world(mb.position), null, game.attack_move_armed)
		accept_event()
	elif event is InputEventMouseMotion and _dragging:
		_look(event.position)
		accept_event()


func _look(local: Vector2) -> void:
	game.camera.look_at_point(_to_world(local))


func _to_world(local: Vector2) -> Vector2:
	var p := local / _scale
	return Vector2(clampf(p.x, 0, game.sim.map_size.x), clampf(p.y, 0, game.sim.map_size.y))
