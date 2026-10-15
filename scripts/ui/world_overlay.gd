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
		var p := Vector3(z.pos.x, 0, z.pos.y + z.radius + 1.2)
		if cam.is_position_behind(p):
			continue
		var s := cam.unproject_position(p)
		var label := z.name.to_upper()
		var w := font.get_string_size(label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15).x
		draw_string_outline(font, s - Vector2(w / 2, 0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, 5, Color(0, 0, 0, 0.75))
		draw_string(font, s - Vector2(w / 2, 0), label, HORIZONTAL_ALIGNMENT_LEFT, -1, 15, Color.WHITE)

	for u in game.sim.units:
		var hp_max: float = u.stats.hp
		var selected := game.selected.has(u.id)
		if not selected and u.hp >= hp_max:
			continue
		var view: UnitView = game.unit_views.get(u.id)
		if view == null or cam.is_position_behind(view.head_position()):
			continue
		var s := cam.unproject_position(view.head_position())
		var edge := cam.unproject_position(view.head_position() + Vector3(u.radius, 0, 0))
		var w := maxf(18.0, (edge.x - s.x) * 2.4)
		var f := u.hp / hp_max
		var bar := Rect2(s.x - w / 2, s.y, w, 5)
		draw_rect(bar.grow(1), Color(0, 0, 0, 0.7))
		var c := Palette.SELECT if f > 0.5 else (Palette.GOLD if f > 0.25 else Color("e05a4a"))
		draw_rect(Rect2(bar.position, Vector2(w * f, 5)), c)

	var input := game.input
	if input.dragging:
		var r := Rect2(input.drag_start, Vector2.ZERO).expand(input.drag_end)
		draw_rect(r, Color(Palette.SELECT, 0.12))
		draw_rect(r, Palette.SELECT, false, 1.0)
	if game.attack_move_armed:
		var m := get_local_mouse_position()
		draw_arc(m, 10, 0, TAU, 24, Palette.GOLD, 2.0)
		draw_string(font, m + Vector2(14, -8), "Attack-move", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, Palette.GOLD)
