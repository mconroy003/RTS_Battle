class_name Hud
extends CanvasLayer
## In-game interface, sized for fingers:
##   top bar      gold, income, army, countries; Scores / Help / Menu buttons
##   right column Army (select all), Next country, control groups 1-5
##                (tap: select, tap twice: jump there, hold: save the selection)
##   bottom bar   minimap | selection panel (unit card, group portraits, or country card)
##                | command card (train buttons, or unit commands)
##   overlays     toasts, "no countries" countdown, scoreboard, help, menu, end screen

const CARD := Vector2(84, 84)
const GROUPS := 5
const HOLD_TO_SAVE := 0.45
const DESCRIPTIONS := {
	"infantry": "Sturdy front-line soldier. Strong against Archers.",
	"ranged": "Crossbowman. Fragile, attacks from range, can shoot boats. Strong against Heavy.",
	"heavy": "Slow, tough axeman. Strong against Infantry.",
	"healer": "Heals the most-wounded ally nearby. Can't attack.",
	"hero": "One per player, trained at capitals. Nearby allies deal +20% damage.",
	"sloop": "Fast, unarmed transport. Carries 5 troops.",
	"galleon": "Slow warship. Carries 10 troops and sinks other boats.",
}

var game: Game
var overlay: WorldOverlay
var _gold: Label
var _income: Label
var _army: Label
var _countries: Label
var _turn: Label
var _research_buttons := []  # [Button, research kind]
var _research_bar: ProgressBar
var _research_label: Label
var _scores: PanelContainer
var _score_rows: VBoxContainer
var _scores_key := ""
var _graph: HistoryGraph
var _help: PanelContainer
var _toasts: VBoxContainer
var _warning: Label
var _selection: VBoxContainer
var _group_col: VBoxContainer
var _groups_key := "-"  # anything but "" so the first refresh labels the buttons
var _group_down := {}  # group number -> time its button was pressed
var _armed_banner: Label
var _attack_btn: Button
var _commands: GridContainer
var _command_title: Label
var _menu: Control
var _menu_main: VBoxContainer
var _menu_settings: SettingsPanel
var _end_screen: Control
var _end_title: Label
var _end_table: GridContainer
var _end_time: Label
var _again_btn: Button
var _watch_btn: Button
var _end_note: Label
var _spectating: PanelContainer
var _selection_key := ""
var _commands_key := ""
var _bars := []  # [ProgressBar, unit id] for live health bars in the selection panel
var _queue_bar: ProgressBar
var _timer := 0.0
var _homeless_since := -1.0


func _init(p_game: Game) -> void:
	game = p_game


func _ready() -> void:
	overlay = WorldOverlay.new(game)
	add_child(overlay)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.theme = UiKit.theme()
	add_child(root)
	_build_top_bar(root)
	_build_bottom_bar(root)
	_build_side_column(root)
	_build_scores(root)
	_build_help(root)

	_toasts = UiKit.vbox(6)
	_toasts.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 70)
	_toasts.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_toasts.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_toasts)

	_warning = UiKit.label("", 22, UiKit.DANGER)
	_warning.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 190)
	_warning.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_warning.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_warning.add_theme_constant_override("outline_size", 6)
	_warning.add_theme_color_override("font_outline_color", Color.BLACK)
	root.add_child(_warning)

	# "Tap the map to ..." while attack-move or a rally point is waiting for a tap.
	_armed_banner = UiKit.label("", 20, UiKit.GOLD)
	_armed_banner.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 150)
	_armed_banner.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_armed_banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_armed_banner.add_theme_constant_override("outline_size", 6)
	_armed_banner.add_theme_color_override("font_outline_color", Color.BLACK)
	root.add_child(_armed_banner)

	_build_menu(root)
	_build_end_screen(root)


# ---------------------------------------------------------------- layout

func _build_top_bar(root: Control) -> void:
	var bar := UiKit.panel()
	bar.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 10)
	bar.grow_horizontal = Control.GROW_DIRECTION_BOTH
	root.add_child(bar)
	var row := UiKit.hbox(22)
	bar.add_child(row)
	_gold = UiKit.title("0", 24)
	row.add_child(_gold)
	_income = UiKit.label("", 15, UiKit.MUTED)
	_army = UiKit.label("", 15)
	_countries = UiKit.label("", 15)
	_turn = UiKit.label("", 15, UiKit.GOLD)
	_turn.tooltip_text = "Each turn, every region you hold completely sends you a free unit."
	_turn.mouse_filter = Control.MOUSE_FILTER_PASS
	for l in [_income, _army, _countries, _turn]:
		l.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(l)

	var right := UiKit.hbox(6)
	right.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 10)
	right.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	root.add_child(right)
	for b in [UiKit.button("Scores", toggle_scores), UiKit.button("Help", toggle_help), UiKit.button("Menu", toggle_menu)]:
		b.custom_minimum_size = Vector2(96, 48)
		right.add_child(b)


func _build_bottom_bar(root: Control) -> void:
	var bar := UiKit.hbox(8)
	bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE, Control.PRESET_MODE_MINSIZE, 10)
	bar.grow_vertical = Control.GROW_DIRECTION_BEGIN
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(bar)

	var map_panel := UiKit.panel()
	map_panel.add_child(Minimap.new(game))
	bar.add_child(map_panel)

	var sel_panel := UiKit.panel()
	sel_panel.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sel_panel.custom_minimum_size = Vector2(0, 150)
	bar.add_child(sel_panel)
	_selection = UiKit.vbox(6)
	sel_panel.add_child(_selection)

	var cmd_panel := UiKit.panel()
	bar.add_child(cmd_panel)
	var cmd_col := UiKit.vbox(6)
	cmd_panel.add_child(cmd_col)
	_command_title = UiKit.label("", 13, UiKit.MUTED)
	cmd_col.add_child(_command_title)
	_commands = GridContainer.new()
	_commands.columns = 4
	_commands.add_theme_constant_override("h_separation", 6)
	_commands.add_theme_constant_override("v_separation", 6)
	_commands.custom_minimum_size = Vector2(CARD.x * 4 + 18, CARD.y * 2 + 6)
	cmd_col.add_child(_commands)


## Big always-there buttons down the right edge (under the right thumb), between the
## top buttons and the command card: select army, next country, control groups.
func _build_side_column(root: Control) -> void:
	var col := UiKit.vbox(6)
	col.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 10)
	col.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	col.offset_top = 66
	col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(col)
	col.add_child(_side_button("Army", "Select your whole army", func() -> void:
		Audio.play("click")
		game.select_units(game.sim.units_of(game.local_player).map(func(u: SimUnit) -> int: return u.id), false)))
	col.add_child(_side_button("Next\ncountry", "Jump to your next country to train there", func() -> void:
		Audio.play("click")
		game.cycle_base()))
	_group_col = UiKit.vbox(6)
	_group_col.mouse_filter = Control.MOUSE_FILTER_IGNORE
	col.add_child(_group_col)
	for n in range(1, GROUPS + 1):
		var b := _side_button("", "", Callable())
		b.set_meta("group", n)
		b.button_down.connect(func() -> void: _group_down[n] = game.clock)
		b.button_up.connect(_group_released.bind(n))
		_group_col.add_child(b)


func _side_button(text: String, tip: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.tooltip_text = tip
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(96, 52)
	b.add_theme_font_size_override("font_size", 15)
	if action.is_valid():
		b.pressed.connect(action)
	return b


## Tap a group button to select it (twice to jump there); hold it to save the selection.
func _group_released(n: int) -> void:
	var held := game.clock - float(_group_down.get(n, 0.0))
	if held >= HOLD_TO_SAVE:
		if not game.selected.is_empty():
			game.save_group(n)
			Input.vibrate_handheld(30)
	elif game.groups.has(n):
		game.recall_group(n)
	else:
		toast("Select units, then hold %d to save them as group %d" % [n, n])
	_groups_key = ""


func _build_scores(root: Control) -> void:
	_scores = UiKit.panel()
	_scores.position = Vector2(10, 10)
	root.add_child(_scores)
	var col := UiKit.vbox(4)
	_scores.add_child(col)
	col.add_child(UiKit.title("Players", 16))
	_score_rows = UiKit.vbox(3)
	col.add_child(_score_rows)


func _build_help(root: Control) -> void:
	_help = UiKit.panel()
	_help.set_anchors_and_offsets_preset(Control.PRESET_TOP_RIGHT, Control.PRESET_MODE_MINSIZE, 10)
	_help.grow_horizontal = Control.GROW_DIRECTION_BEGIN
	_help.offset_top = 56
	_help.visible = false
	_help.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_help)
	var col := UiKit.vbox(4)
	_help.add_child(col)
	col.add_child(UiKit.title("Controls", 16))
	col.add_child(UiKit.label(
		"Tap a unit: select it   Double-tap: all of that type on screen
" +
		"Hold, then drag: box-select   Army button: select everything
" +
		"Tap the map: move there   Tap an enemy: attack it
" +
		"Attack move button, then tap: fight along the way
" +
		"Tap one of your countries (nothing selected): train there
" +
		"Ports train boats: sloop carries 5, galleon carries 10
" +
		"Troops selected + tap your boat: board it
" +
		"Loaded boat selected + tap land: land the troops
" +
		"Group buttons: hold to save, tap to select, tap twice to jump
" +
		"Drag: pan   Pinch: zoom   Minimap: jump there
" +
		"Hold a whole region: bonus gold + a free unit every turn
" +
		"Research (country panel): Weapons, Armor, Fortifications
" +
		"Heroes train at capitals; countries' towers shoot invaders
" +
		"Army limit grows with your countries; sloops are free
" +
		"Scores button: send gold to allies   Back: clear selection", 13, UiKit.MUTED))


func _build_menu(root: Control) -> void:
	_menu = Control.new()
	_menu.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu.visible = false
	root.add_child(_menu)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.55)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_menu.add_child(center)
	var stack := UiKit.vbox(0)
	center.add_child(stack)
	var panel := UiKit.panel()
	stack.add_child(panel)
	_menu_main = UiKit.vbox(10)
	_menu_main.custom_minimum_size = Vector2(300, 0)
	panel.add_child(_menu_main)
	var heading := UiKit.title("Paused" if Net.mode == Net.Mode.OFFLINE else "Menu", 30)
	heading.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_menu_main.add_child(heading)
	_menu_main.add_child(UiKit.button("Resume", toggle_menu))
	_menu_main.add_child(UiKit.button("Settings", func() -> void:
		_menu_main.visible = false
		_menu_settings.visible = true))
	_menu_main.add_child(UiKit.button("Leave game", game.leave_match))
	_menu_settings = SettingsPanel.new()
	_menu_settings.visible = false
	_menu_settings.closed.connect(func() -> void:
		_menu_settings.visible = false
		_menu_main.visible = true)
	stack.add_child(_menu_settings)


func _build_end_screen(root: Control) -> void:
	_end_screen = Control.new()
	_end_screen.set_anchors_preset(Control.PRESET_FULL_RECT)
	_end_screen.visible = false
	root.add_child(_end_screen)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_end_screen.add_child(dim)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	_end_screen.add_child(center)
	var panel := UiKit.panel()
	center.add_child(panel)
	var col := UiKit.vbox(14)
	col.custom_minimum_size = Vector2(620, 0)
	panel.add_child(col)
	_end_title = UiKit.title("Victory", 52)
	_end_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(_end_title)
	_end_note = UiKit.label("", 16)
	_end_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_end_note.autowrap_mode = TextServer.AUTOWRAP_WORD
	col.add_child(_end_note)
	_end_time = UiKit.label("", 15, UiKit.MUTED)
	_end_time.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	col.add_child(_end_time)
	_graph = HistoryGraph.new(game)
	_end_table = GridContainer.new()
	_end_table.columns = 6
	_end_table.add_theme_constant_override("h_separation", 22)
	_end_table.add_theme_constant_override("v_separation", 6)
	col.add_child(_end_table)
	col.add_child(_graph)
	var buttons := UiKit.hbox(10)
	buttons.alignment = BoxContainer.ALIGNMENT_CENTER
	col.add_child(buttons)
	_watch_btn = UiKit.button("Keep watching", game.spectate, 180)
	buttons.add_child(_watch_btn)
	_again_btn = UiKit.button("Play again", game.play_again, 180)
	buttons.add_child(_again_btn)
	buttons.add_child(UiKit.button("Main menu", game.leave_match, 180))

	# Banner shown while watching a match you've been knocked out of.
	_spectating = UiKit.panel()
	_spectating.set_anchors_and_offsets_preset(Control.PRESET_CENTER_TOP, Control.PRESET_MODE_MINSIZE, 70)
	_spectating.grow_horizontal = Control.GROW_DIRECTION_BOTH
	_spectating.visible = false
	root.add_child(_spectating)
	var row := UiKit.hbox(12)
	_spectating.add_child(row)
	row.add_child(UiKit.title("Spectating", 18))
	row.add_child(UiKit.label("You've been defeated. The battle goes on.", 14, UiKit.MUTED))
	row.add_child(UiKit.button("Leave game", game.leave_match))


# ---------------------------------------------------------------- per-frame updates

func refresh() -> void:
	var sim := game.sim
	var me := game.local_player
	_gold.text = "%d gold" % int(sim.gold.get(me, 0.0))
	_income.text = "+%.1f / s" % sim.income(me)
	_army.text = "Army %d / %d" % [sim.army_size(me), sim.supply_cap(me)]
	_army.tooltip_text = "Army limit: %d + %d per country you hold, up to %d." % [Simulation.SUPPLY_BASE, Simulation.SUPPLY_PER_COUNTRY, Simulation.POP_CAP]
	_countries.text = "Countries %d / %d" % [sim.zones_of(me).size(), sim.victory_target()]
	_countries.tooltip_text = "Your team wins by holding %d of the %d countries." % [sim.victory_target(), sim.zones.size()]
	_turn.text = "Turn %d · %d s" % [int(sim.time / sim.turn_time()) + 1, ceili(sim.turn_left())]
	_update_warning()

	_timer -= get_process_delta_time()
	if _timer > 0.0:
		_update_live_bars()
		return
	_timer = 0.1
	_refresh_groups()
	_refresh_selection()
	_refresh_commands()
	_refresh_armed()
	_update_live_bars()
	if _scores.visible:
		_refresh_scores()


func _update_warning() -> void:
	var sim := game.sim
	var me := game.local_player
	var homeless := sim.zones_of(me).is_empty() and not sim.units_of(me).is_empty() and sim.winner == Simulation.NO_WINNER
	if homeless and _homeless_since < 0.0:
		_homeless_since = sim.time
	elif not homeless:
		_homeless_since = -1.0
	_warning.visible = homeless
	if homeless:
		var left := maxi(0, int(Simulation.HOMELESS_GRACE - (sim.time - _homeless_since)))
		_warning.text = "You have no countries! Capture one within %d seconds or you're out." % left


func _update_live_bars() -> void:
	for entry in _bars:
		var u := game.sim.get_unit(entry[1])
		if u != null:
			(entry[0] as ProgressBar).value = u.hp / u.stats.hp
	for entry in _research_buttons:
		var b: Button = entry[0]
		if is_instance_valid(b):
			b.disabled = not game.sim.can_research(game.local_player, entry[1])
	var current: Dictionary = game.sim.researching.get(game.local_player, {})
	if _research_bar != null and is_instance_valid(_research_bar) and not current.is_empty():
		_research_bar.value = current.t / Simulation.RESEARCH[current.kind].time
	if _queue_bar != null and is_instance_valid(_queue_bar):
		var base := game.training_base()
		if base != null and not base.queue.is_empty():
			var item: Dictionary = base.queue[0]
			_queue_bar.value = item.t / UnitTypes.get_stats(item.type).time


# ---------------------------------------------------------------- control groups

## Label the group buttons: "1 · 12" for a saved group, a dim "1 +" for an empty one.
func _refresh_groups() -> void:
	var key := ""
	for n in range(1, GROUPS + 1):
		if game.groups.has(n):
			key += "%d:%d," % [n, game.group_members(n).size()]
	if key == _groups_key:
		return
	_groups_key = key
	for b in _group_col.get_children():
		var n: int = b.get_meta("group")
		var members := game.group_members(n) if game.groups.has(n) else []
		b.text = "%d · %d" % [n, members.size()] if not members.is_empty() else "%d  +" % n
		b.modulate = Color.WHITE if not members.is_empty() else Color(1, 1, 1, 0.55)
		b.icon = null
		if not members.is_empty():
			var first: SimUnit = game.sim.get_unit(members[0])
			if first != null:
				b.icon = game.portraits.get_portrait(first.type, first.owner)
				b.expand_icon = true


func _refresh_armed() -> void:
	if game.attack_move_armed:
		_armed_banner.text = "Tap the map to attack-move"
	elif game.input.rally_armed:
		_armed_banner.text = "Tap the map to set where new troops gather"
	else:
		_armed_banner.text = ""
	if _attack_btn != null and is_instance_valid(_attack_btn):
		_attack_btn.modulate = UiKit.GOLD if game.attack_move_armed else Color.WHITE


# ---------------------------------------------------------------- selection panel

func _refresh_selection() -> void:
	var ids: Array = game.selected.keys()
	ids.sort()
	var base := game.training_base()
	var key := "%s|%s|%s|%s" % [ids, base.id if base != null else -1, game.base_focused, game.spectating]
	if base != null:
		key += "|%s|%d" % [base.queue.map(func(q: Dictionary) -> String: return q.type), base.owner]
		key += "|%s|%s" % [game.sim.research.get(game.local_player, {}), game.sim.researching.get(game.local_player, {}).get("kind", "")]
		if base.region >= 0:
			key += "|r%d" % game.sim.region_count(base.region, game.local_player)
	if key == _selection_key:
		return
	_selection_key = key
	for c in _selection.get_children():
		c.queue_free()
	_bars.clear()
	_queue_bar = null
	_research_buttons.clear()
	_research_bar = null
	if game.spectating:
		_selection.add_child(UiKit.label("You're watching the rest of the battle. Pan around or use the minimap to follow the fighting.", 15, UiKit.MUTED))
	elif ids.size() == 1:
		_unit_card(game.sim.get_unit(ids[0]))
	elif ids.size() > 1:
		_group_card(ids)
	elif base != null:
		_country_card(base)
	else:
		_selection.add_child(UiKit.label("Tap a unit or hold and drag to select. Tap one of your countries to train troops.", 15, UiKit.MUTED))


func _unit_card(u: SimUnit) -> void:
	if u == null:
		return
	var s := u.stats
	var row := UiKit.hbox(14)
	_selection.add_child(row)
	row.add_child(_portrait(u.type, u.owner, Vector2(100, 100)))
	var col := UiKit.vbox(4)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(col)
	col.add_child(UiKit.title(s.name, 22))
	var hp_row := UiKit.hbox(8)
	col.add_child(hp_row)
	var bar := UiKit.bar(Palette.SELECT, 10)
	bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	hp_row.add_child(bar)
	_bars.append([bar, u.id])
	hp_row.add_child(UiKit.label("%d hp" % int(s.hp), 13, UiKit.MUTED))
	var lines := []
	if s.get("heal", 0.0) > 0.0:
		lines.append("Heals %d every %.1fs · range %d" % [s.heal, s.cooldown, s.heal_range])
	elif s.dmg > 0.0:
		lines.append("Damage %d every %.1fs · %s" % [s.dmg, s.cooldown, "range %d" % s.range if s.range >= 2.0 else "melee"])
	lines.append("Speed %.1f" % s.speed)
	if s.strong_vs != "":
		lines.append("Strong against %s" % UnitTypes.get_stats(s.strong_vs).name)
	if s.capacity > 0:
		lines.append("Carrying %d / %d" % [u.cargo.size(), s.capacity])
	col.add_child(UiKit.label(" · ".join(lines), 14))
	col.add_child(UiKit.label(DESCRIPTIONS.get(u.type, ""), 13, UiKit.MUTED))


func _group_card(ids: Array) -> void:
	_selection.add_child(UiKit.label("%d units selected · tap a portrait to select just that unit" % ids.size(), 13, UiKit.MUTED))
	var grid := GridContainer.new()
	grid.columns = 10
	grid.add_theme_constant_override("h_separation", 4)
	grid.add_theme_constant_override("v_separation", 4)
	_selection.add_child(grid)
	for id in ids.slice(0, 20):
		var u := game.sim.get_unit(id)
		if u == null:
			continue
		var cell := UiKit.vbox(2)
		grid.add_child(cell)
		var b := Button.new()
		b.icon = game.portraits.get_portrait(u.type, u.owner)
		b.expand_icon = true
		b.custom_minimum_size = Vector2(48, 48)
		b.focus_mode = Control.FOCUS_NONE
		b.tooltip_text = u.stats.name
		b.pressed.connect(func() -> void: game.select_units([id], false))
		cell.add_child(b)
		var bar := UiKit.bar(Palette.SELECT, 4)
		cell.add_child(bar)
		_bars.append([bar, id])


func _country_card(z: SimZone) -> void:
	var row := UiKit.hbox(14)
	_selection.add_child(row)
	var col := UiKit.vbox(4)
	col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(col)
	col.add_child(UiKit.title(z.name, 22))
	var sim := game.sim
	var tier_name: String = ["", "Outer country", "Middle country", "Great prize"][clampi(z.tier, 1, 3)]
	var facts := ["%s · +%.1f gold / s" % [tier_name, z.value]]
	if z.has_port:
		facts.append("Port")
	if z.home_of != Simulation.NEUTRAL:
		facts.append("Capital: trains heroes")
	if sim.options.towers:
		facts.append("Tower %d dmg, range %.1f" % [roundi(sim.tower_damage(z)), sim.tower_range(z)])
	col.add_child(UiKit.label(" · ".join(facts), 14))
	if z.region >= 0:
		var region: Dictionary = sim.map.regions[z.region]
		var have := sim.region_count(z.region, game.local_player)
		var support: String = UnitTypes.get_stats(region.support).name
		var text := ""
		if have == region.zones.size():
			text = "%s held: +%.1f gold/s and a free %s every turn." % [region.name, region.bonus, support]
		else:
			text = "%s: you hold %d of %d. Hold them all for +%.1f gold/s and a free %s every turn." % [region.name, have, region.zones.size(), region.bonus, support]
		col.add_child(UiKit.label(text, 13, UiKit.GOLD if have == region.zones.size() else UiKit.MUTED))
	_research_row(col)
	if z.queue.is_empty():
		col.add_child(UiKit.label("Nothing training. Tap a unit on the right to train it.", 13, UiKit.MUTED))
	else:
		var q := UiKit.hbox(6)
		col.add_child(q)
		for i in z.queue.size():
			var item: Dictionary = z.queue[i]
			var cell := UiKit.vbox(2)
			q.add_child(cell)
			cell.add_child(_portrait(item.type, game.local_player, Vector2(52, 52)))
			if i == 0:
				_queue_bar = UiKit.bar(UiKit.GOLD, 5)
				cell.add_child(_queue_bar)
	var rally := UiKit.button("Set rally point", func() -> void:
		Audio.play("click")
		game.input.rally_armed = true)
	rally.custom_minimum_size = Vector2(170, 44)
	rally.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	col.add_child(rally)


## Weapons / Armor / Fortifications: one project at a time, for your whole army.
func _research_row(col: Control) -> void:
	var sim := game.sim
	var me := game.local_player
	var row := UiKit.hbox(6)
	col.add_child(row)
	var current: Dictionary = sim.researching.get(me, {})
	for kind in Simulation.RESEARCH_ORDER:
		var info: Dictionary = Simulation.RESEARCH[kind]
		var lvl := sim.research_level(me, kind)
		var b := Button.new()
		b.focus_mode = Control.FOCUS_NONE
		b.add_theme_font_size_override("font_size", 13)
		b.custom_minimum_size = Vector2(118, 40)
		if lvl >= Simulation.RESEARCH_MAX:
			b.text = "%s %d (max)" % [info.name, lvl]
		else:
			b.text = "%s %d  ·  %dg" % [info.name, lvl + 1, sim.research_cost(me, kind)]
		b.tooltip_text = "%s level %d of %d\n%s\n%d s to research. One project at a time." % [info.name, lvl, Simulation.RESEARCH_MAX, info.desc, info.time]
		b.pressed.connect(func() -> void:
			Audio.play("click")
			game.issue({"type": "research", "research": kind}))
		row.add_child(b)
		_research_buttons.append([b, kind])
	if not current.is_empty():
		var progress := UiKit.hbox(6)
		col.add_child(progress)
		_research_label = UiKit.label("Researching %s %d" % [Simulation.RESEARCH[current.kind].name, sim.research_level(me, current.kind) + 1], 12, UiKit.MUTED)
		progress.add_child(_research_label)
		_research_bar = UiKit.bar(UiKit.GOLD, 6)
		_research_bar.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		_research_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		progress.add_child(_research_bar)


func _portrait(type: String, owner: int, size: Vector2) -> TextureRect:
	var tr := TextureRect.new()
	tr.texture = game.portraits.get_portrait(type, owner)
	tr.custom_minimum_size = size
	tr.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tr.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return tr


# ---------------------------------------------------------------- command card

func _refresh_commands() -> void:
	var sim := game.sim
	var units_mode := not game.selected.is_empty()
	var base := game.training_base()
	var key := "units" if units_mode else "train|%s|%s" % [base.has_port if base != null else "none", base.id if base != null else -1]
	if game.spectating or (base == null and not units_mode and game.sim.units_of(game.local_player).is_empty()):
		key = "none"
	if key != _commands_key:
		_commands_key = key
		for c in _commands.get_children():
			c.queue_free()
		if key == "none":
			_command_title.text = "SPECTATING" if game.spectating else ""
		elif units_mode:
			_command_title.text = "COMMANDS"
			_attack_btn = _command_button("Attack\nmove", "Then tap the map: move, fighting anything on the way.", func() -> void: game.attack_move_armed = not game.attack_move_armed)
			_commands.add_child(_attack_btn)
			_commands.add_child(_command_button("Stop", "Stop and hold position.", game.stop_selected))
			_commands.add_child(_command_button("Deselect", "Clear the selection.", func() -> void:
				game.attack_move_armed = false
				game.clear_selection()))
		else:
			_command_title.text = ("TRAIN AT %s" % base.name.to_upper()) if base != null else "NO COUNTRIES TO TRAIN AT"
			var types: Array = UnitTypes.LAND_ORDER.duplicate()
			if base != null and base.has_port:
				types.append_array(UnitTypes.NAVAL_ORDER)
			for type in types:
				_commands.add_child(_train_button(type))
	if not units_mode:
		for b in _commands.get_children():
			if b.has_meta("type"):
				(b as Button).disabled = not sim.can_train(game.local_player, b.get_meta("type"), base)


func _train_button(type: String) -> Button:
	var s := UnitTypes.get_stats(type)
	var b := Button.new()
	b.set_meta("type", type)
	b.custom_minimum_size = CARD
	b.focus_mode = Control.FOCUS_NONE
	b.icon = game.portraits.get_portrait(type, game.local_player)
	b.expand_icon = true
	b.tooltip_text = "%s\n%d gold · %ds to train\n%s" % [s.name, s.cost, s.time, DESCRIPTIONS[type]]
	b.pressed.connect(game.request_train.bind(type))
	_corner_label(b, s.name, Vector2(4, 2))
	_corner_label(b, str(s.cost), Vector2(4, CARD.y - 20), UiKit.GOLD)
	return b


func _command_button(text: String, tip: String, action: Callable) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = CARD
	b.focus_mode = Control.FOCUS_NONE
	b.tooltip_text = "%s\n%s" % [text.replace("\n", " "), tip]
	b.add_theme_font_size_override("font_size", 15)
	b.pressed.connect(func() -> void: Audio.play("click"))
	b.pressed.connect(action)
	return b


func _corner_label(b: Control, text: String, at: Vector2, color := Color.WHITE) -> void:
	var l := UiKit.label(text, 12, color)
	l.position = at
	l.add_theme_constant_override("outline_size", 4)
	l.add_theme_color_override("font_outline_color", Color.BLACK)
	b.add_child(l)


# ---------------------------------------------------------------- scoreboard

func _refresh_scores() -> void:
	var sim := game.sim
	var rows := []
	for slot in sim.players:
		var count := sim.zones_of(slot).size()
		var out := sim.eliminated.has(slot) or (count == 0 and sim.units_of(slot).is_empty())
		var relation := "you" if slot == game.local_player else ("ally" if not sim.are_enemies(slot, game.local_player) else "")
		var text := "%s%s · %s" % [game.player_name(slot), " (%s)" % relation if relation != "" else "", "defeated" if out else "%d countr%s" % [count, "y" if count == 1 else "ies"]]
		if not out:
			text += " · +%.1f/s" % sim.income(slot)
			var held := []
			for r in sim.map.regions.size():
				if sim.region_owner(r) == slot:
					held.append(sim.map.regions[r].name)
			if not held.is_empty():
				text += " · " + ", ".join(held)
			var lv: Dictionary = sim.research.get(slot, {})
			if lv.values().any(func(v: int) -> bool: return v > 0):
				text += " · W%d A%d F%d" % [lv.get("weapons", 0), lv.get("armor", 0), lv.get("forts", 0)]
		rows.append([slot, text, out])
	# Only rebuild when something changed, so the Send gold buttons stay clickable.
	var key := str(rows)
	if key == _scores_key:
		return
	_scores_key = key
	for c in _score_rows.get_children():
		c.queue_free()
	for entry in rows:
		var slot: int = entry[0]
		var out: bool = entry[2]
		var row := UiKit.hbox(8)
		var swatch := ColorRect.new()
		swatch.color = Palette.player_color(slot)
		swatch.custom_minimum_size = Vector2(12, 12)
		swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		row.add_child(swatch)
		row.add_child(UiKit.label(entry[1], 13, UiKit.MUTED if out else UiKit.TEXT))
		if slot != game.local_player and not out and not sim.are_enemies(slot, game.local_player) and not game.spectating:
			var give := UiKit.button("Send %d gold" % Simulation.TRIBUTE_STEP, game.send_tribute.bind(slot))
			give.custom_minimum_size = Vector2(0, 26)
			give.add_theme_font_size_override("font_size", 12)
			row.add_child(give)
		_score_rows.add_child(row)


# ---------------------------------------------------------------- toggles, toasts, end

func toggle_scores() -> void:
	_scores.visible = not _scores.visible


func toggle_help() -> void:
	_help.visible = not _help.visible


func toggle_menu() -> void:
	_menu.visible = not _menu.visible
	_menu_main.visible = true
	_menu_settings.visible = false
	if Net.mode == Net.Mode.OFFLINE:
		game.paused = _menu.visible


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
	_end_title.text = "Victory" if won else "Defeat"
	_end_title.add_theme_color_override("font_color", UiKit.GOLD if won else UiKit.DANGER)
	_end_note.visible = game.spectating
	_end_note.text = "Your side won the war." if won else "The battle is over."
	_watch_btn.visible = false
	_spectating.visible = false
	_fill_stats()
	_graph.queue_redraw()
	_again_btn.visible = can_replay
	_end_screen.visible = true


## You're out, but the match goes on: offer to keep watching or leave.
func show_defeated(allies_fighting: bool) -> void:
	_end_title.text = "Defeated"
	_end_title.add_theme_color_override("font_color", UiKit.DANGER)
	var lines := ["Your allies fight on without you." if allies_fighting else "Your army has fallen, but the battle goes on."]
	if Net.mode == Net.Mode.HOST:
		lines.append("You're hosting: leaving ends the game for everyone. Keep watching to let them finish.")
	_end_note.text = "\n".join(lines)
	_end_note.visible = true
	_watch_btn.visible = true
	_again_btn.visible = false
	_fill_stats()
	_graph.queue_redraw()
	_end_screen.visible = true


func show_spectating() -> void:
	_end_screen.visible = false
	_spectating.visible = true


func _fill_stats() -> void:
	var minutes := int(game.sim.time) / 60
	_end_time.text = "Game length %d:%02d" % [minutes, int(game.sim.time) % 60]
	for c in _end_table.get_children():
		c.queue_free()
	for h in ["Player", "Countries", "Trained", "Kills", "Lost", "Gold won"]:
		_end_table.add_child(UiKit.label(h, 13, UiKit.MUTED))
	for slot in game.sim.players:
		var st: Dictionary = game.stats.get(slot, {})
		var name_row := UiKit.hbox(6)
		var swatch := ColorRect.new()
		swatch.color = Palette.player_color(slot)
		swatch.custom_minimum_size = Vector2(12, 12)
		swatch.size_flags_vertical = Control.SIZE_SHRINK_CENTER
		name_row.add_child(swatch)
		name_row.add_child(UiKit.label(game.player_name(slot) + (" (you)" if slot == game.local_player else ""), 15))
		_end_table.add_child(name_row)
		for v in [game.sim.zones_of(slot).size(), st.get("trained", 0), st.get("kills", 0), st.get("lost", 0), st.get("kill_gold", 0)]:
			_end_table.add_child(UiKit.label(str(v), 15))
