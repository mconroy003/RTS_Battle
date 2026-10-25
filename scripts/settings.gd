class_name Settings
extends RefCounted
## Player preferences, saved to user://settings.cfg so they persist between sessions.

const PATH := "user://settings.cfg"

static var edge_pan_pixels := 0.0  # no edge-scrolling on touch screens
## "kaykit" = imported animated characters, "classic" = the built-in blocky models.
static var unit_models := "kaykit"
static var pan_speed := 1.0
static var sfx_volume := 0.8
static var music_volume := 0.5
static var player_name := "Player"
static var last_address := "127.0.0.1"
static var _loaded := false


static func load_settings() -> void:
	if _loaded:
		return
	_loaded = true
	var cfg := ConfigFile.new()
	if cfg.load(PATH) != OK:
		return
	edge_pan_pixels = cfg.get_value("camera", "edge_pan_pixels", edge_pan_pixels)
	unit_models = cfg.get_value("graphics", "unit_models", unit_models)
	pan_speed = cfg.get_value("camera", "pan_speed", pan_speed)
	sfx_volume = cfg.get_value("audio", "sfx_volume", sfx_volume)
	music_volume = cfg.get_value("audio", "music_volume", music_volume)
	player_name = cfg.get_value("multiplayer", "player_name", player_name)
	last_address = cfg.get_value("multiplayer", "last_address", last_address)


static func save() -> void:
	var cfg := ConfigFile.new()
	cfg.set_value("camera", "edge_pan_pixels", edge_pan_pixels)
	cfg.set_value("graphics", "unit_models", unit_models)
	cfg.set_value("camera", "pan_speed", pan_speed)
	cfg.set_value("audio", "sfx_volume", sfx_volume)
	cfg.set_value("audio", "music_volume", music_volume)
	cfg.set_value("multiplayer", "player_name", player_name)
	cfg.set_value("multiplayer", "last_address", last_address)
	cfg.save(PATH)
