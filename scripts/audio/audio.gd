extends Node
## Autoload "Audio": sound effects and music.
## - Effects are played at a map position; they're louder near where the camera is looking
##   and fade with distance, so a battle across the map is quiet.
## - Each sound has a voice limit and a minimum gap, so a 100-unit fight doesn't turn into noise.
## - Music keeps playing across scene changes (menu -> game -> menu).

const SFX_DIR := "res://assets/audio/sfx/"
const MUSIC := "res://assets/audio/music/the_bards_tale.mp3"
const HEARING_RANGE := 70.0  # map units from the camera's focus point
const VOICES := 24

## Sound name -> [files], max simultaneous voices, min seconds between plays, volume dB.
const SOUNDS := {
	"hit": [["impactMetal_medium_000.ogg", "impactMetal_medium_001.ogg", "impactMetal_medium_002.ogg", "impactMetal_medium_003.ogg"], 4, 0.05, -8.0],
	"hit_heavy": [["impactPlate_heavy_000.ogg", "impactPlate_heavy_001.ogg", "impactPlate_heavy_002.ogg"], 3, 0.08, -6.0],
	"hit_wood": [["impactWood_heavy_000.ogg", "impactWood_heavy_001.ogg", "impactWood_heavy_002.ogg"], 3, 0.08, -4.0],
	"swing": [["swish_2.wav", "swish_3.wav", "swish_4.wav", "knifeSlice.ogg", "knifeSlice2.ogg"], 4, 0.05, -12.0],
	"chop": [["chop.ogg"], 2, 0.1, -8.0],
	"bow": [["bow.wav"], 3, 0.06, -10.0],
	"cannon": [["cannon_fire.ogg"], 3, 0.15, -3.0],
	"death": [["impactSoft_heavy_000.ogg", "impactSoft_heavy_001.ogg", "impactSoft_heavy_002.ogg"], 3, 0.08, -6.0],
	"heal": [["impactGlass_light_000.ogg", "impactGlass_light_001.ogg"], 2, 0.15, -14.0],
	"capture": [["impactBell_heavy_000.ogg", "impactBell_heavy_001.ogg"], 1, 0.5, -4.0],
	"coins": [["handleCoins.ogg", "handleCoins2.ogg"], 2, 0.1, -8.0],
	"click": [["metalClick.ogg"], 2, 0.03, -10.0],
	"train": [["drawKnife1.ogg"], 2, 0.1, -10.0],
}

var listener_focus := Vector2.ZERO  # where the camera looks; set by the game each frame
var listener_zoom := 60.0  # camera distance, so zoomed-out views hear a wider area
var _streams := {}  # file -> AudioStream
var _players: Array[AudioStreamPlayer] = []
var _last_played := {}  # sound -> time
var _music: AudioStreamPlayer


func _ready() -> void:
	Settings.load_settings()
	for i in VOICES:
		var p := AudioStreamPlayer.new()
		add_child(p)
		_players.append(p)
	_music = AudioStreamPlayer.new()
	add_child(_music)
	_music.finished.connect(func() -> void: _music.play())  # loop
	play_music()


## Play a sound heard from `at` on the map (or anywhere, if `at` is null: UI sounds).
func play(sound: String, at: Variant = null) -> void:
	if not SOUNDS.has(sound) or Settings.sfx_volume <= 0.0:
		return
	var def: Array = SOUNDS[sound]
	var now := Time.get_ticks_msec() / 1000.0
	if now - _last_played.get(sound, -10.0) < def[2]:
		return
	var busy := 0
	for p in _players:
		if p.playing and p.get_meta("sound", "") == sound:
			busy += 1
	if busy >= def[1]:
		return
	var volume: float = def[3]
	if at is Vector2:
		var reach := HEARING_RANGE * maxf(1.0, listener_zoom / 60.0)
		var d := (at as Vector2).distance_to(listener_focus)
		if d > reach:
			return
		volume += linear_to_db(clampf(1.0 - d / reach, 0.05, 1.0))
	var player := _free_player()
	if player == null:
		return
	var files: Array = def[0]
	player.stream = _stream(files[randi() % files.size()])
	player.volume_db = volume + linear_to_db(maxf(0.001, Settings.sfx_volume))
	player.pitch_scale = randf_range(0.92, 1.08)
	player.set_meta("sound", sound)
	player.play()
	_last_played[sound] = now


func play_music() -> void:
	if _music.stream == null:
		_music.stream = load(MUSIC)
	apply_music_volume()
	if not _music.playing and Settings.music_volume > 0.0:
		_music.play()


func apply_music_volume() -> void:
	_music.volume_db = linear_to_db(maxf(0.001, Settings.music_volume)) - 10.0
	if Settings.music_volume <= 0.0:
		_music.stop()
	elif not _music.playing and _music.stream != null:
		_music.play()


func _free_player() -> AudioStreamPlayer:
	for p in _players:
		if not p.playing:
			return p
	return null


func _stream(file: String) -> AudioStream:
	if not _streams.has(file):
		_streams[file] = load(SFX_DIR + file)
	return _streams[file]
