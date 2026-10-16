class_name Hud
extends CanvasLayer
## On-screen UI, built in code: economy readout, scoreboard, training panel, toasts,
## in-game menu (F10) with settings, and the end screen.

var game: Game
var overlay: WorldOverlay
var _gold: Label
var _income: Label
var _army: Label
var _scoreboard: VBoxContainer
var _training: Label
var _bases: HBoxContainer
var _queue: Label
var _toasts: VBoxContainer
var _menu: CenterContainer
var _end_screen: CenterContainer
var _end_label: Label
var _again_btn: Button
var _train_buttons := {}
var _bases_key := ""
var _score_timer := 0.0
var _warning: Label
var _homeless_since := -1.0


func _init(p_game: Game) -> void:
	game = p_game


func _ready() -> void:
	overlay = WorldOverlay.new(game)
	add_child(overlay)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	# Economy and scoreboard, top left
	var eco := UiKit.panel()
	eco.position = Vector2(16, 16)
	root.add_child(eco)
	var eco_box := UiKit.vbox(4)
	eco.add_child(eco_box)
	_gold = UiKit.label("0 gold", 26, Palette.GOLD)
	_income = UiKit.label("", 15, UiKit.MUTED)
	_army = UiKit.label("", 15, UiKit.MUTED)
	for l in [_gold, _income, _army]:
		eco_box.add_child(l)
	eco_box.add_child(HSeparator.new())
	_scoreboard = UiKit.vbox(2)
	eco_box.add_child(_scoreboard)

	# Training, bottom centre
	var train := UiKit.panel()
	train.set_anchors_and_offsets_preset(Control.PRESET_CENTER_BOTTOM, Control.PRESET_MODE_MINSIZE, 16)
	train.grow_horizontal = Control.GROW_DIRECTION_BOTH
	train.grow_vertical = Control.GROW_DIRECTION_BEGIN
	root.add_child(train)
	var col := UiKit.vbox(8)
	train.add_child(col)
	var head := UiKit.hbox(10)
	col.add_child(head)
	_training = UiKit.label("", 15, Palette.GOLD)
	head.add_child(_training)
	_bases = HBoxContainer.new()
	head.add_child(_bases)
	var buttons := UiKit.hbox(8)
	col.add_child(buttons)
	var keys := {"infantry": "Q", "ranged": "W", "heavy": "E", "healer": "R", "hero": "T", "sloop": "Z", "galleon": "X"}
	for type in UnitTypes.LAND_ORDER + UnitTypes.NAVAL_ORDER:
		var s := UnitTypes.get_stats(type)
		var b := Button.new()
		b.text = "%s  [%s]\n%d gold · %ds" % [s.name, keys[type], s.cost, s.time]
		b.custom_minimum_size = Vector2(132, 54)
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = _tooltip(type)
		b.pressed.connect(game.request_train.bind(type))
		buttons.add_child(b)
		_train_buttons[type] = b
	_queue = UiKit.label("", 14, UiKit.MUTED)
	col.add_child(_queue)

	# Menu button and controls help, top right
	var right := UiKit.vbox(8)
	right.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 16)
	right.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	root.add_child(right)
	var menu_btn := UiKit.button("Menu (F10)", toggle_menu)
	menu_btn.size_flags_horizontal = Control.SIZE_SHRINK_END
	right.add_child(menu_btn)
	var help_panel := UiKit.panel()
	help_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	help_panel.add_child(UiKit.label("Drag: select units\nRight-click: move / attack\nA + click: attack-move\nClick a country, then Q W E R T: train\nPorts: Z sloop (5), X galleon (10)\nRight-click your boat: board it\nLoaded boat + right-click land: land troops\nRight-click with country selected: rally point\nTab: next base   Ctrl+A: all units\nCtrl+1-9: save group   1-9: recall\nScroll: zoom   Arrows / edges: pan", 13, UiKit.MUTED))
	right.add_child(help_panel)

	# Minimap, bottom left
	var map_panel := UiKit.panel()
	map_panel.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_LEFT, Control.PRESET_MODE_MINSIZE, 16)
	map_panel.grow_vertical = Control.GROW_DIRECTION_BEGIN
	root.add_child(map_panel)
	map_panel.add_child(Minimap.new(game))

	# Toasts, top centre
	_toasts = UiKit.vbox(6)
	_toasts.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 16)
	_toasts.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toasts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_toasts)

	# "Retake a country" countdown
	_warning = UiKit.label("", 22, Color("ff8a7a"))
	_warning.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 90)
	_warning.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_warning.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_warning.add_theme_constant_override("outline_size", 6)
	_warning.add_theme_color_override("font_outline_color", Color.BLACK)
	root.add_child(_warning)

	# In-game menu: settings + leave
	_menu = CenterContainer.new()
	_menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu.visible = false
	root.add_child(_menu)
	var menu_col := UiKit.vbox(10)
	_menu.add_child(menu_col)
	var settings := SettingsPanel.new()
	settings.closed.connect(toggle_menu)
	menu_col.add_child(settings)
	menu_col.add_child(UiKit.button("Leave game", game.leave_match))

	# End screen
	_end_screen = CenterContainer.new()
	_end_screen.set_anchors_preset(Control.PRESET_FULL_RECT)
	_end_screen.visible = false
	root.add_child(_end_screen)
	var end_panel := UiKit.panel()
	_end_screen.add_child(end_panel)
	var end_box := UiKit.vbox(14)
	end_panel.add_child(end_box)
	_end_label = UiKit.label("Victory", 44, Palette.GOLD)
	_end_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	end_box.add_child(_end_label)
	_again_btn = UiKit.button("Play again", game.play_again, 220)
	end_box.add_child(_again_btn)
	end_box.add_child(UiKit.button("Main menu", game.leave_match, 220))


func refresh() -> void:
	var sim := game.sim
	var me := game.local_player
	var owned := sim.zones_of(me).size()
	_gold.text = "%d gold" % int(sim.gold.get(me, 0.0))
	_income.text = "+%.1f per second · %d of %d countries" % [sim.income(me), owned, sim.zones.size()]
	_army.text = "Army %d / %d · %d selected" % [sim.army_size(me), Simulation.POP_CAP, game.selected.size()]

	var base := game.training_base()
	_training.text = ("TRAINING AT %s%s" % [base.name.to_upper(), " · PORT" if base.has_port else ""]) if base != null else "NO COUNTRIES · CAPTURE ONE TO TRAIN"
	for type in _train_buttons:
		var naval: bool = UnitTypes.get_stats(type).naval
		_train_buttons[type].visible = not naval or (base != null and base.has_port)
		_train_buttons[type].disabled = not sim.can_train(me, type, base)

	var key := ""
	for z in sim.zones_of(me):
		key += "%d:%d:%s," % [z.id, z.queue.size(), z == base]
	if key != _bases_key:
		_bases_key = key
		for c in _bases.get_children():
			c.queue_free()
		for z in sim.zones_of(me):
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

	var homeless := sim.zones_of(me).is_empty() and not sim.units_of(me).is_empty() and sim.winner == Simulation.NO_WINNER
	if homeless and _homeless_since < 0.0:
		_homeless_since = sim.time
	elif not homeless:
		_homeless_since = -1.0
	_warning.visible = homeless
	if homeless:
		var left := maxi(0, int(Simulation.HOMELESS_GRACE - (sim.time - _homeless_since)))
		_warning.text = "You have no countries! Capture one within %d seconds or you're out." % left

	_score_timer -= get_process_delta_time()
	if _score_timer <= 0.0:
		_score_timer = 0.5
		_refresh_scoreboard()


func _refresh_scoreboard() -> void:
	var sim := game.sim
	for c in _scoreboard.get_children():
		c.queue_free()
	for slot in sim.players:
		var row := UiKit.hbox(8)
		var swatch := ColorRect.new()
		swatch.color = Palette.player_color(slot)
		swatch.custom_minimum_size = Vector2(12, 12)
		swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(swatch)
		var zones := sim.zones_of(slot).size()
		var out := zones == 0 and sim.units_of(slot).is_empty()
		var relation := "you" if slot == game.local_player else ("ally" if not sim.are_enemies(slot, game.local_player) else "")
		var text := "%s%s · %s" % [game.player_name(slot), " (%s)" % relation if relation != "" else "", "defeated" if out else "%d countr%s" % [zones, "y" if zones == 1 else "ies"]]
		row.add_child(UiKit.label(text, 13, UiKit.MUTED if out else Color.WHITE))
		_scoreboard.add_child(row)


func toggle_menu() -> void:
	_menu.visible = not _menu.visible


func toast(text: String) -> void:
	var p := UiKit.panel()
	p.add_child(UiKit.label(text, 16))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_toasts.add_child(p)
	while _toasts.get_child_count() > 3:
		var old := _toasts.get_child(0)
		_toasts.remove_child(old)
		old.queue_free()
	get_tree().create_timer(3.0).timeout.connect(func() -> void:
		if is_instance_valid(p):
			p.queue_free())


func show_end(won: bool, can_replay: bool) -> void:
	_end_label.text = "Victory" if won else "Defeat"
	_again_btn.visible = can_replay
	_end_screen.visible = true


func _tooltip(type: String) -> String:
	match type:
		"infantry": return "Sturdy front line. Strong against Archers."
		"ranged": return "Fragile, attacks from range. Strong against Heavy."
		"heavy": return "Slow and tough. Strong against Infantry."
		"healer": return "Heals the most-wounded ally nearby. Can't attack."
		"sloop": return "Fast, unarmed transport. Carries 5 troops."
		"galleon": return "Slow warship. Carries 10 troops and sinks other boats."
		_: return "One per player. Nearby allies deal +20% damage."
