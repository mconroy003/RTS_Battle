class_name UiKit
extends RefCounted
## Shared look for every screen: dark panels with a thin gold border, gold-highlighted
## buttons, Cinzel for titles. Apply theme() to a root Control and everything under it
## picks the style up.

const PANEL_BG := Color(0.09, 0.105, 0.12, 0.94)
const PANEL_LINE := Color(0.55, 0.45, 0.25, 0.75)
const BUTTON_BG := Color(0.16, 0.18, 0.2)
const BUTTON_HOVER := Color(0.22, 0.24, 0.26)
const BUTTON_PRESSED := Color(0.3, 0.26, 0.16)
const MUTED := Color(0.62, 0.65, 0.66)
const TEXT := Color(0.93, 0.91, 0.86)
const GOLD := Color("e6b64c")
const DANGER := Color("ff8a7a")
const TITLE_FONT_PATH := "res://assets/fonts/Cinzel.ttf"

static var _theme: Theme
static var _title_font: Font


static func theme() -> Theme:
	if _theme != null:
		return _theme
	var t := Theme.new()
	t.set_stylebox("panel", "PanelContainer", _box(PANEL_BG, PANEL_LINE, 1, 6, 12))
	t.set_stylebox("panel", "TooltipPanel", _box(Color(0.06, 0.07, 0.08, 0.97), PANEL_LINE, 1, 4, 10))
	t.set_color("font_color", "TooltipLabel", TEXT)
	t.set_color("font_color", "Label", TEXT)
	for kind in ["Button", "OptionButton"]:
		t.set_stylebox("normal", kind, _box(BUTTON_BG, Color(1, 1, 1, 0.08), 1, 4, 8))
		t.set_stylebox("hover", kind, _box(BUTTON_HOVER, GOLD, 1, 4, 8))
		t.set_stylebox("pressed", kind, _box(BUTTON_PRESSED, GOLD, 1, 4, 8))
		t.set_stylebox("hover_pressed", kind, _box(BUTTON_PRESSED, GOLD, 1, 4, 8))
		t.set_stylebox("disabled", kind, _box(Color(0.12, 0.13, 0.14, 0.9), Color(1, 1, 1, 0.04), 1, 4, 8))
		t.set_stylebox("focus", kind, StyleBoxEmpty.new())
		t.set_color("font_color", kind, TEXT)
		t.set_color("font_hover_color", kind, GOLD)
		t.set_color("font_pressed_color", kind, GOLD)
		t.set_color("font_disabled_color", kind, Color(0.5, 0.5, 0.5))
	t.set_stylebox("normal", "LineEdit", _box(Color(0.05, 0.06, 0.07), Color(1, 1, 1, 0.12), 1, 4, 8))
	t.set_stylebox("focus", "LineEdit", _box(Color(0.05, 0.06, 0.07), GOLD, 1, 4, 8))
	t.set_stylebox("panel", "PopupMenu", _box(PANEL_BG, PANEL_LINE, 1, 4, 6))
	t.set_stylebox("separator", "HSeparator", _line())
	_theme = t
	return t


static func title_font() -> Font:
	if _title_font == null:
		var base := load(TITLE_FONT_PATH) as Font
		var v := FontVariation.new()
		v.base_font = base
		v.variation_opentype = {"wght": 700}
		_title_font = v
	return _title_font


static func _box(bg: Color, border: Color, width: int, radius: int, margin: int) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = bg
	sb.border_color = border
	sb.set_border_width_all(width)
	sb.set_corner_radius_all(radius)
	sb.set_content_margin_all(margin)
	return sb


static func _line() -> StyleBoxLine:
	var l := StyleBoxLine.new()
	l.color = Color(PANEL_LINE, 0.5)
	l.thickness = 1
	return l


static func panel() -> PanelContainer:
	return PanelContainer.new()


static func label(text: String, size := 15, color := TEXT) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return l


## A heading in the title font.
static func title(text: String, size := 28, color := GOLD) -> Label:
	var l := label(text, size, color)
	l.add_theme_font_override("font", title_font())
	l.add_theme_constant_override("outline_size", 4)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.6))
	return l


static func button(text: String, on_press: Callable, min_width := 0.0) -> Button:
	var b := Button.new()
	b.text = text
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(min_width, 48)  # finger-sized
	b.pressed.connect(func() -> void: Audio.play("click"))
	b.pressed.connect(on_press)
	return b


static func vbox(gap := 8) -> VBoxContainer:
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", gap)
	return v


static func hbox(gap := 8) -> HBoxContainer:
	var h := HBoxContainer.new()
	h.add_theme_constant_override("separation", gap)
	return h


## Thin horizontal bar (health, training progress).
static func bar(color: Color, height := 6) -> ProgressBar:
	var p := ProgressBar.new()
	p.show_percentage = false
	p.custom_minimum_size = Vector2(0, height)
	p.max_value = 1.0
	p.step = 0.0
	p.add_theme_stylebox_override("background", _box(Color(0, 0, 0, 0.6), Color(0, 0, 0, 0), 0, 2, 0))
	p.add_theme_stylebox_override("fill", _box(color, Color(0, 0, 0, 0), 0, 2, 0))
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return p
