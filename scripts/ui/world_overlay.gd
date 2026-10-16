class_name WorldOverlay
extends Control
## 2D drawing on top of the 3D world: health bars, territory names, drag-select box,
## and the attack-move hint.

var game: Game


func _init(p_game: Game) -> void:
	game = p_game
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_preset(Control.PRESET_FULL_RECT)


func _process(_delta: float) -> void:
	queue_redraw()


func _draw() -> void:
	if game.sim == null:
		return
	var cam := game.camera
	var font := get_theme_default_font()
	for z in game.sim.zones:
		var p := Vector3(z.pos.x, 0, z.pos.y + 4.5)
		if cam.is_position_behind(p):
			continue
		var s := cam.unproject_position(p)
		_text_centered(font, s, z.name.to_upper(), 15, Color.WHITE)
		_text_centered(font, s + Vector2(0, 16), "+%.1f gold/s" % z.value, 12, Palette.GOLD)
		if z.progress > 0.0 and z.capturer >= 0:
			var who := "You are" if z.capturer == game.local_player else "%s is" % game.player_name(z.capturer)
			_text_centered(font, s + Vector2(0, 32), "%s capturing · %d%%" % [who, int(z.progress * 100)], 13, Palette.player_color(z.capturer, "light"))

	for u in game.sim.units:
		var hp_max: float = u.stats.hp
		var selected := game.selected.has(u.id)
		if not selected and u.hp >= hp_max:
			continue
		var view: UnitView = game.unit_views.get(u.id)
		if view == null or not u.is_deployed() or cam.is_position_behind(view.head_position()):
			continue
		var s := cam.unproject_position(view.head_position())
		var edge := cam.unproject_position(view.head_position() + Vector3(u.radius, 0, 0))
		var w := maxf(18.0, (edge.x - s.x) * 2.4)
		var f := u.hp / hp_max
		var bar := Rect2(s.x - w / 2, s.y, w, 5)
		draw_rect(bar.grow(1), Color(0, 0, 0, 0.7))
		var c := Palette.SELECT if f > 0.5 else (Palette.GOLD if f > 0.25 else Color("e05a4a"))
		draw_rect(Rect2(bar.position, Vector2(w * f, 5)), c)

	for u in game.sim.units:
		if u.naval and u.owner == game.local_player and not u.cargo.is_empty():
			var view: UnitView = game.unit_views.get(u.id)
			if view != null and not cam.is_position_behind(view.head_position()):
				var s := cam.unproject_position(view.head_position()) - Vector2(0, 10)
				_text_centered(font, s, "%d/%d aboard" % [u.cargo.size(), u.stats.capacity], 13, Color.WHITE)

	for f in game.floating_text:
		var p := Vector3(f.pos.x, 2.5 + f.t * 2.0, f.pos.y)
		if not cam.is_position_behind(p):
			var c := Color(Palette.GOLD, clampf(1.6 - f.t, 0.0, 1.0))
			_text_centered(font, cam.unproject_position(p), f.text, 18, c)

	var input := game.input
	if input.dragging:
		var r := Rect2(input.drag_start, Vector2.ZERO).expand(input.drag_end)
		draw_rect(r, Color(Palette.SELECT, 0.12))
		draw_rect(r, Palette.SELECT, false, 1.0)
	if game.attack_move_armed:
		var m := get_local_mouse_position()
		draw_arc(m, 10, 0, TAU, 24, Palette.GOLD, 2.0)
		draw_string(font, m + Vector2(14, -8), "Attack-move", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Palette.GOLD)


func _text_centered(font: Font, at: Vector2, text: String, size: int, color: Color) -> void:
	var w := font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, size).x
	var pos := at - Vector2(w / 2, 0)
	draw_string_outline(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, 5, Color(0, 0, 0, 0.75 * color.a))
	draw_string(font, pos, text, HORIZONTAL_ALIGNMENT_LEFT, -1, size, color)
