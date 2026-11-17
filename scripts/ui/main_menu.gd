extends Control
## Main menu and lobby. "Play vs computer" uses the same lobby as online games,
## so you can add computer players and set teams before starting.

const TEAM_NAMES := ["Team 1", "Team 2", "Team 3", "Team 4", "Team 5", "Team 6", "Team 7", "Team 8"]
const AI_LEVELS := ["easy", "normal", "hard"]
## Lobby game rules: [option key, label, [[choice label, value], ...], tooltip]
const GAME_OPTIONS := [
	["victory", "Victory", [["Hold 75% of countries", 0.75], ["Hold 60% of countries", 0.6], ["Conquer every country", 1.0]],
		"How much of the map a team must hold to win."],
	["turn_time", "Turn length", [["45 seconds", 45.0], ["30 seconds", 30.0], ["60 seconds", 60.0]],
		"Each turn, every complete region sends its owner a free unit."],
	["towers", "Country towers", [["On", true], ["Off", false]],
		"Owned countries shoot at enemies near their capital."],
	["start_gold", "Starting gold", [["Normal (200)", 200.0], ["Rich (500)", 500.0]],
		"Gold each player starts with."],
	["fog", "Fog of war", [["Off", false], ["On", true]],
		"Only see enemies near your own units and countries."],
]

var _name_edit: LineEdit
var _address_edit: LineEdit
var _port_edit: SpinBox
var _status: Label
var _home: Control
var _lobby: Control
var _lobby_title: Label
var _lobby_info: Label
var _rows: VBoxContainer
var _add_ai_btn: Button
var _start_btn: Button
var _settings: SettingsPanel
var _map_pick: OptionButton
var _map_label: Label
var _maps: Array[Dictionary] = []
var _option_picks := {}  # option key -> OptionButton
var _camera: Camera3D
var _t := 0.0


func _ready() -> void:
	Settings.load_settings()
	set_anchors_preset(Control.PRESET_FULL_RECT)
	theme = UiKit.theme()
	_build_backdrop()
	var shade := ColorRect.new()  # darken the world a little so the menu reads clearly
	shade.color = Color(0.03, 0.04, 0.05, 0.35)
	shade.set_anchors_preset(Control.PRESET_FULL_RECT)
	shade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(shade)
	var center := CenterContainer.new()
	center.set_anchors_preset(Control.PRESET_FULL_RECT)
	add_child(center)
	var stack := UiKit.vbox(18)
	center.add_child(stack)
	var title := UiKit.title("RTS Battle", 64)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	stack.add_child(title)
	var subtitle := UiKit.label("Conquer the realm, one country at a time", 16, UiKit.TEXT)
	subtitle.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	subtitle.add_theme_constant_override("outline_size", 5)
	subtitle.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.7))
	stack.add_child(subtitle)
	_home = _build_home()
	stack.add_child(_home)
	_lobby = _build_lobby()
	stack.add_child(_lobby)
	_status = UiKit.label("", 15, UiKit.DANGER)
	_status.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD
	_status.custom_minimum_size = Vector2(480, 0)
	stack.add_child(_status)

	_settings = SettingsPanel.new()
	_settings.visible = false
	_settings.closed.connect(func() -> void: _settings.visible = false)
	var settings_center := CenterContainer.new()
	settings_center.set_anchors_preset(Control.PRESET_FULL_RECT)
	settings_center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	settings_center.add_child(_settings)
	add_child(settings_center)

	Net.roster_changed.connect(_refresh_lobby)
	Net.map_changed.connect(_refresh_lobby)
	Net.options_changed.connect(_refresh_lobby)
	Net.join_failed.connect(_on_join_failed)
	if has_meta("message"):
		_status.text = get_meta("message")
	if Net.has_meta("menu_message"):
		_status.text = Net.get_meta("menu_message")
		Net.remove_meta("menu_message")
	_show_lobby(false)


func _build_home() -> Control:
	var p := UiKit.panel()
	var col := UiKit.vbox(12)
	col.custom_minimum_size = Vector2(480, 0)
	p.add_child(col)

	col.add_child(UiKit.label("Your name", 14, UiKit.MUTED))
	_name_edit = LineEdit.new()
	_name_edit.text = Settings.player_name
	_name_edit.max_length = 20
	col.add_child(_name_edit)

	col.add_child(UiKit.button("Play vs computer", _on_play_offline))
	col.add_child(UiKit.button("Map editor", func() -> void: get_tree().change_scene_to_file("res://scenes/map_editor.tscn")))
	col.add_child(HSeparator.new())

	var host_row := UiKit.hbox()
	col.add_child(host_row)
	var host_btn := UiKit.button("Host game", _on_host)
	host_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	host_row.add_child(host_btn)
	host_row.add_child(UiKit.label("Port", 14, UiKit.MUTED))
	_port_edit = SpinBox.new()
	_port_edit.min_value = 1024
	_port_edit.max_value = 65535
	_port_edit.value = Net.DEFAULT_PORT
	host_row.add_child(_port_edit)

	var join_row := UiKit.hbox()
	col.add_child(join_row)
	_address_edit = LineEdit.new()
	_address_edit.text = Settings.last_address
	_address_edit.placeholder_text = "Host's IP address"
	_address_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	join_row.add_child(_address_edit)
	join_row.add_child(UiKit.button("Join game", _on_join, 120))

	col.add_child(HSeparator.new())
	var bottom := UiKit.hbox()
	col.add_child(bottom)
	var settings_btn := UiKit.button("Settings", func() -> void: _settings.visible = true)
	settings_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(settings_btn)
	var quit_btn := UiKit.button("Quit", func() -> void: get_tree().quit())
	quit_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	bottom.add_child(quit_btn)
	return p


func _build_lobby() -> Control:
	var p := UiKit.panel()
	var col := UiKit.vbox(10)
	col.custom_minimum_size = Vector2(560, 0)
	p.add_child(col)
	_lobby_title = UiKit.title("Lobby", 26)
	col.add_child(_lobby_title)
	_lobby_info = UiKit.label("", 14, UiKit.MUTED)
	_lobby_info.autowrap_mode = TextServer.AUTOWRAP_WORD
	col.add_child(_lobby_info)
	var map_row := UiKit.hbox(10)
	col.add_child(map_row)
	map_row.add_child(UiKit.label("Map", 15, UiKit.MUTED))
	_map_pick = OptionButton.new()
	_map_pick.focus_mode = Control.FOCUS_NONE
	_map_pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_map_pick.item_selected.connect(func(i: int) -> void:
		Net.set_map(_maps[i].data)
		_refresh_lobby())
	map_row.add_child(_map_pick)
	_map_label = UiKit.label("", 15)
	_map_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	map_row.add_child(_map_label)
	var rules := GridContainer.new()
	rules.columns = 4
	rules.add_theme_constant_override("h_separation", 10)
	rules.add_theme_constant_override("v_separation", 6)
	col.add_child(rules)
	for opt in GAME_OPTIONS:
		var key: String = opt[0]
		var l := UiKit.label(opt[1], 14, UiKit.MUTED)
		l.tooltip_text = opt[3]
		l.mouse_filter = Control.MOUSE_FILTER_PASS
		rules.add_child(l)
		var pick := OptionButton.new()
		pick.focus_mode = Control.FOCUS_NONE
		pick.tooltip_text = opt[3]
		pick.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		for choice in opt[2]:
			pick.add_item(choice[0])
		pick.item_selected.connect(func(i: int) -> void: Net.set_option(key, opt[2][i][1]))
		rules.add_child(pick)
		_option_picks[key] = pick
	col.add_child(HSeparator.new())
	_rows = UiKit.vbox(6)
	col.add_child(_rows)
	var buttons := UiKit.hbox()
	col.add_child(buttons)
	_add_ai_btn = UiKit.button("Add computer", func() -> void: Net.add_ai())
	buttons.add_child(_add_ai_btn)
	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	buttons.add_child(spacer)
	buttons.add_child(UiKit.button("Leave", _on_leave_lobby))
	_start_btn = UiKit.button("Start game", func() -> void: Net.start_game(), 140)
	buttons.add_child(_start_btn)
	return p


func _show_lobby(show: bool) -> void:
	_home.visible = not show
	_lobby.visible = show
	if show:
		_refresh_lobby()


func _refresh_lobby() -> void:
	if not _lobby.visible:
		if Net.mode == Net.Mode.CLIENT and not Net.roster.is_empty():
			_show_lobby(true)
		return
	var host := Net.is_host()
	match Net.mode:
		Net.Mode.OFFLINE:
			_lobby_title.text = "Game vs computer"
			_lobby_info.text = "Add computer players and pick teams. Players on the same team are allies."
		Net.Mode.HOST:
			_lobby_title.text = "Hosting a game"
			_lobby_info.text = "Friends join with your IP address and port %d.\nYour local addresses: %s\nPlaying over the internet needs that port forwarded on your router." % [int(_port_edit.value), ", ".join(_local_addresses())]
		Net.Mode.CLIENT:
			_lobby_title.text = "Joined game"
			_lobby_info.text = "Waiting for the host to start. You can change your team."
	for c in _rows.get_children():
		c.queue_free()
	for slot in Net.seats():
		var p: Dictionary = Net.roster[slot]
		var row := UiKit.hbox(10)
		_rows.add_child(row)
		var swatch := ColorRect.new()
		swatch.color = Palette.player_color(slot)
		swatch.custom_minimum_size = Vector2(18, 18)
		row.add_child(swatch)
		var name_label := UiKit.label(p.name + ("  (you)" if slot == Net.my_slot else ""), 16)
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(name_label)
		var team := OptionButton.new()
		for t in TEAM_NAMES:
			team.add_item(t)
		team.select(p.alliance)
		team.focus_mode = Control.FOCUS_NONE
		team.disabled = not (host or slot == Net.my_slot)
		team.item_selected.connect(func(i: int) -> void: Net.set_alliance(slot, i))
		row.add_child(team)
		if p.ai:
			var level := OptionButton.new()
			level.focus_mode = Control.FOCUS_NONE
			for l in AI_LEVELS:
				level.add_item(l.capitalize())
			level.select(AI_LEVELS.find(p.get("level", "normal")))
			level.disabled = not host
			level.tooltip_text = "How well this computer plays. Hard computers counter your army; none of them cheat."
			level.item_selected.connect(func(i: int) -> void: Net.set_ai_level(slot, AI_LEVELS[i]))
			row.add_child(level)
		var remove := UiKit.button("Remove", func() -> void: Net.remove_player(slot))
		remove.visible = host and slot != Net.my_slot
		row.add_child(remove)
	_add_ai_btn.visible = host
	_add_ai_btn.disabled = Net.roster.size() >= MapDef.max_players(Net.map_data)
	_start_btn.visible = host
	var teams := {}
	for slot in Net.roster:
		teams[Net.roster[slot].alliance] = true
	var max_players := MapDef.max_players(Net.map_data)
	_start_btn.disabled = Net.roster.size() < 2 or teams.size() < 2 or Net.roster.size() > max_players
	if teams.size() < 2:
		_start_btn.tooltip_text = "Needs at least two teams."
	elif Net.roster.size() > max_players:
		_start_btn.tooltip_text = "This map has room for %d players." % max_players
	else:
		_start_btn.tooltip_text = ""
	_refresh_map_picker(host)
	for opt in GAME_OPTIONS:
		var pick: OptionButton = _option_picks[opt[0]]
		var current: Variant = Net.options.get(opt[0])
		for i in opt[2].size():
			if opt[2][i][1] == current:
				pick.select(i)
		pick.disabled = not host


func _remember_name() -> String:
	var n := _name_edit.text.strip_edges()
	if n.is_empty():
		n = "Player"
	Settings.player_name = n
	Settings.save()
	return n


func _on_play_offline() -> void:
	_status.text = ""
	Net.start_offline(_remember_name(), 1)
	_show_lobby(true)


func _on_host() -> void:
	_status.text = ""
	var err := Net.host(int(_port_edit.value), _remember_name())
	if err != OK:
		_status.text = "Couldn't host on port %d. Is another game already using it?" % int(_port_edit.value)
		return
	_show_lobby(true)


func _on_join() -> void:
	var address := _address_edit.text.strip_edges()
	if address.is_empty():
		_status.text = "Enter the host's IP address."
		return
	Settings.last_address = address
	var err := Net.join(address, int(_port_edit.value), _remember_name())
	if err != OK:
		_status.text = "Couldn't connect to %s." % address
		return
	_status.text = "Connecting to %s…" % address


func _on_leave_lobby() -> void:
	Net.leave()
	_status.text = ""
	_show_lobby(false)


func _on_join_failed(reason: String) -> void:
	_status.text = reason
	_show_lobby(false)


func _local_addresses() -> Array:
	var out := []
	for a in IP.get_local_addresses():
		if a.count(".") == 3 and not a.begins_with("127.") and not a.begins_with("169.254."):
			out.append(a)
	return out if not out.is_empty() else ["(none found)"]



## The real world map, slowly drifting past behind the menu.
func _build_backdrop() -> void:
	var world := Node3D.new()
	world.name = "Backdrop"
	add_child(world)
	var map := MapDef.for_players(8)
	WorldBuilder.build(world, map)
	for z in map.zones:
		var kind := "castle" if z.tier >= 3 or map.all_starts.has(map.zones.find(z)) else ("tower" if z.tier == 2 else "barracks")
		var b := BuildingModels.make(kind, Palette.NEUTRAL, true)
		b.position = Vector3(z.pos.x, 0, z.pos.y)
		world.add_child(b)
	_camera = Camera3D.new()
	_camera.fov = 45
	_camera.far = 800
	world.add_child(_camera)
	_place_camera()


func _process(delta: float) -> void:
	if _camera != null:
		_t += delta
		_place_camera()


func _place_camera() -> void:
	var focus := Vector2(120, 75) + Vector2(cos(_t * 0.03), sin(_t * 0.045)) * Vector2(70, 35)
	_camera.position = Vector3(focus.x, 55, focus.y + 38)
	_camera.look_at(Vector3(focus.x, 0, focus.y), Vector3.UP)



## Hosts pick the map from the built-in world and saved maps; joined players see its name.
func _refresh_map_picker(host: bool) -> void:
	_map_pick.visible = host
	_map_label.visible = not host
	_map_label.text = "%s (up to %d players)" % [Net.map_name, MapDef.max_players(Net.map_data)] if not host else ""
	if not host:
		return
	_maps = MapStore.list()
	_map_pick.clear()
	var current := 0
	for i in _maps.size():
		var m: Dictionary = _maps[i]
		_map_pick.add_item("%s  (%d players)" % [m.name, m.players])
		if m.name == Net.map_name:
			current = i
	_map_pick.select(current)
