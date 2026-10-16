class_name SettingsPanel
extends PanelContainer
## Settings sliders. Changes apply immediately and are saved.

signal closed


func _ready() -> void:
	Settings.load_settings()
	var src := UiKit.panel()
	add_theme_stylebox_override("panel", src.get_theme_stylebox("panel"))
	src.free()
	var col := UiKit.vbox(10)
	col.custom_minimum_size = Vector2(360, 0)
	add_child(col)
	col.add_child(UiKit.label("Settings", 22, Palette.GOLD))
	_slider(col, "Edge scroll area", 0, 200, 5, Settings.edge_pan_pixels,
		func(v: float) -> String: return "Off" if v == 0 else "%d px" % v,
		func(v: float) -> void: Settings.edge_pan_pixels = v)
	_slider(col, "Camera pan speed", 0.3, 2.5, 0.1, Settings.pan_speed,
		func(v: float) -> String: return "%.1fx" % v,
		func(v: float) -> void: Settings.pan_speed = v)
	_slider(col, "Sound effects", 0.0, 1.0, 0.05, Settings.sfx_volume,
		func(v: float) -> String: return "Off" if v == 0 else "%d%%" % int(v * 100),
		func(v: float) -> void: Settings.sfx_volume = v)
	_slider(col, "Music", 0.0, 1.0, 0.05, Settings.music_volume,
		func(v: float) -> String: return "Off" if v == 0 else "%d%%" % int(v * 100),
		func(v: float) -> void:
			Settings.music_volume = v
			Audio.apply_music_volume())
	var styles := ["kaykit", "classic"]
	var style_row := UiKit.hbox()
	col.add_child(style_row)
	var style_label := UiKit.label("Unit models", 15)
	style_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	style_row.add_child(style_label)
	var style := OptionButton.new()
	style.add_item("Animated (KayKit)")
	style.add_item("Classic blocks")
	style.select(styles.find(Settings.unit_models))
	style.focus_mode = Control.FOCUS_NONE
	style.item_selected.connect(func(i: int) -> void:
		Settings.unit_models = styles[i]
		Settings.save())
	style_row.add_child(style)
	col.add_child(UiKit.label("Unit model changes apply to newly trained units and the next game.", 12, UiKit.MUTED))
	col.add_child(UiKit.button("Close", func() -> void: closed.emit()))


func _slider(parent: Control, title: String, lo: float, hi: float, step: float, value: float, fmt: Callable, apply: Callable) -> void:
	var row := UiKit.vbox(2)
	parent.add_child(row)
	var head := UiKit.hbox()
	row.add_child(head)
	var name_label := UiKit.label(title, 15)
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(name_label)
	var value_label := UiKit.label(fmt.call(value), 15, UiKit.MUTED)
	head.add_child(value_label)
	var s := HSlider.new()
	s.min_value = lo
	s.max_value = hi
	s.step = step
	s.value = value
	s.focus_mode = Control.FOCUS_NONE
	s.value_changed.connect(func(v: float) -> void:
		apply.call(v)
		value_label.text = fmt.call(v)
		Settings.save())
	row.add_child(s)
