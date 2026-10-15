class_name Hud
extends CanvasLayer
## On-screen UI, built in code: economy readout, training panel, toasts, end screen.

const PANEL_BG := Color(0.106, 0.125, 0.145, 0.92)
const PANEL_LINE := Color(0.204, 0.243, 0.278)
const MUTED := Color(0.6, 0.64, 0.66)

var game: Game
var overlay: WorldOverlay
var _gold: Label
var _income: Label
var _army: Label
var _training: Label
var _bases: HBoxContainer
var _queue: Label
var _toasts: VBoxContainer
var _end_screen: CenterContainer
var _end_label: Label
var _train_buttons := {}
var _bases_key := ""


func _init(p_game: Game) -> void:
	game = p_game


func _ready() -> void:
	overlay = WorldOverlay.new(game)
	add_child(overlay)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# Economy, top left
	var eco := _panel()
	eco.position = Vector2(16, 16)
	root.add_child(eco)
	var eco_box := VBoxContainer.new()
	eco.add_child(eco_box)
	_gold = _label("0 gold", 26, Palette.GOLD)
	_income = _label("", 15, MUTED)
	_army = _label("", 15, MUTED)
	for l in [_gold, _income, _army]:
		eco_box.add_child(l)

	# Training, bottom centre
	var train := _panel()
	train.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 16)
	train.grow_horizontal = Control.GROW_DIRECTION_BOTH
	train.grow_vertical = Control.GROW_DIRECTION_BEGIN
	root.add_child(train)
	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 8)
	train.add_child(col)
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 10)
	col.add_child(head)
	_training = _label("", 15, Palette.GOLD)
	head.add_child(_training)
	_bases = HBoxContainer.new()
	head.add_child(_bases)
	var buttons := HBoxContainer.new()
	buttons.add_theme_constant_override("separation", 8)
	col.add_child(buttons)
	var keys := {"infantry": "Q", "ranged": "W", "heavy": "E", "hero": "R"}
	for type in UnitTypes.ORDER:
		var s := UnitTypes.get_stats(type)
		var b := Button.new()
		b.text = "%s  [%s]\n%d gold · %ds" % [s.name, keys[type], s.cost, s.time]
		b.custom_minimum_size = Vector2(150, 54)
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = _tooltip(type)
		b.pressed.connect(game.request_train.bind(type))
		buttons.add_child(b)
		_train_buttons[type] = b
	_queue = _label("", 14, MUTED)
	col.add_child(_queue)

	# Controls help, bottom left
	var help_panel := _panel()
	help_panel.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 16)
	help_panel.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	help_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	help_panel.add_child(_label("Drag: select units\nRight-click: move / attack\nA + click: attack-move\nClick a base, then Q W E R: train\nRight-click with base selected: rally point\nTab: next base   Ctrl+A: all units\nCtrl+1-9: save group   1-9: recall\nScroll: zoom   Arrows / edges: pan", 13, MUTED))
	root.add_child(help_panel)

	# Toasts, top centre
	_toasts = VBoxContainer.new()
	_toasts.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 16)
	_toasts.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toasts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_toasts)

	# End screen
	_end_screen = CenterContainer.new()
	_end_screen.set_anchors_preset(Control.PRESET_FULL_RECT)
	_end_screen.visible = false
	root.add_child(_end_screen)
	var end_panel := _panel()
	_end_screen.add_child(end_panel)
	var end_box := VBoxContainer.new()
	end_box.add_theme_constant_override("separation", 14)
	end_panel.add_child(end_box)
	_end_label = _label("Victory", 44, Palette.GOLD)
	_end_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	end_box.add_child(_end_label)
	var again := Button.new()
	again.text = "Play again"
	again.pressed.connect(game.start_game)
	end_box.add_child(again)


func refresh() -> void:
	var sim := game.sim
	var team := Game.LOCAL_TEAM
	var owned := sim.zones_of(team).size()
	_gold.text = "%d gold" % int(sim.gold[team])
	_income.text = "+%.1f per second · %d of %d territories" % [sim.income(team), owned, sim.zones.size()]
	_army.text = "Army %d / %d · %d selected" % [sim.army_size(team), Simulation.POP_CAP, game.selected.size()]

	var base := game.training_base()
	_training.text = ("TRAINING AT %s" % base.name.to_upper()) if base != null else "NO BASES · CAPTURE A TERRITORY TO TRAIN"
	for type in _train_buttons:
		_train_buttons[type].disabled = not sim.can_train(team, type, base)

	var key := ""
	for z in sim.zones_of(team):
		key += "%d:%d:%s," % [z.id, z.queue.size(), z == base]
	if key != _bases_key:
		_bases_key = key
		for c in _bases.get_children():
			c.queue_free()
		for z in sim.zones_of(team):
			var b := Button.new()
			b.text = z.name + (" (%d)" % z.queue.size() if not z.queue.is_empty() else "")
			b.toggle_mode = true
			b.button_pressed = z == base
			b.focus_mode = Control.FOCUS_NONE
			b.pressed.connect(game.focus_base.bind(z.id))
			_bases.add_child(b)

	if base == null or base.queue.is_empty():
		_queue.text = "Queue empty"
	else:
		var parts := []
		for i in base.queue.size():
			var item: Dictionary = base.queue[i]
			var s := UnitTypes.get_stats(item.type)
			parts.append("%s %d%%" % [s.name, int(item.t / s.time * 100)] if i == 0 else s.name)
		_queue.text = "Queue: " + "  ·  ".join(parts)


func toast(text: String) -> void:
	var l := _label(text, 16, Color.WHITE)
	var p := _panel()
	p.add_child(l)
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toasts.add_child(p)
	while _toasts.get_child_count() > 3:
		var old := _toasts.get_child(0)
		_toasts.remove_child(old)
		old.queue_free()
	get_tree().create_timer(3.0).timeout.connect(func() -> void:
		if is_instance_valid(p):
			p.queue_free())


func show_end(won: bool) -> void:
	_end_label.text = "Victory" if won else "Defeat"
	_end_screen.visible = true


func hide_end() -> void:
	_end_screen.visible = false


func _panel() -> PanelContainer:
	var p := PanelContainer.new()
	var sb := StyleBoxFlat.new()
	sb.bg_color = PANEL_BG
	sb.border_color = PANEL_LINE
	sb.set_border_width_all(1)
	sb.set_corner_radius_all(6)
	sb.set_content_margin_all(12)
	p.add_theme_stylebox_override("panel", sb)
	return p


func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


func _tooltip(type: String) -> String:
	match type:
		"infantry": return "Sturdy front line. Strong against Archers."
		"ranged": return "Fragile, attacks from range. Strong against Heavy."
		"heavy": return "Slow and tough. Strong against Infantry."
		_: return "One per player. Nearby allies deal +20% damage."
