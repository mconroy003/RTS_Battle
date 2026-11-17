class_name HistoryGraph
extends Control
## End-of-game chart: how many countries each player held over the match.

var game: Game


func _init(p_game: Game) -> void:
	game = p_game
	custom_minimum_size = Vector2(600, 170)
	mouse_filter = Control.MOUSE_FILTER_IGNORE


func _draw() -> void:
	var history: Array = game.history
	var rect := Rect2(Vector2(28, 6), size - Vector2(36, 26))
	draw_rect(rect, Color(0, 0, 0, 0.25))
	var font := get_theme_default_font()
	var top := 1
	for sample in history:
		for v in sample.values():
			top = maxi(top, v)
	for i in [0, top]:
		var y: float = rect.end.y - rect.size.y * i / float(top)
		draw_line(Vector2(rect.position.x, y), Vector2(rect.end.x, y), Color(1, 1, 1, 0.12))
		draw_string(font, Vector2(2, y + 5), str(i), HORIZONTAL_ALIGNMENT_LEFT, -1, 12, UiKit.MUTED)
	var minutes := game.sim.time / 60.0
	draw_string(font, Vector2(rect.position.x, size.y - 4), "Countries held over %d:%02d" % [int(game.sim.time) / 60, int(game.sim.time) % 60], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, UiKit.MUTED)
	if history.size() < 2 or minutes <= 0.0:
		return
	for slot in game.sim.players:
		var pts := PackedVector2Array()
		for i in history.size():
			var x := rect.position.x + rect.size.x * i / float(history.size() - 1)
			var y: float = rect.end.y - rect.size.y * history[i].get(slot, 0) / float(top)
			pts.append(Vector2(x, y))
		draw_polyline(pts, Palette.player_color(slot, "light"), 3.0 if slot == game.local_player else 2.0, true)
