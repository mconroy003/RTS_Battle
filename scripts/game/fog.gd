class_name Fog
extends MeshInstance3D
## Fog of war for the local player (lobby option). Enemies are only shown near your team's
## units and countries, and the ground you can't see is darkened. Purely visual: the host
## simulates everything, and computer players see the whole map.

const CELL := 2.0
const UNIT_SIGHT := 12.0
const COUNTRY_SIGHT := 14.0
const REFRESH := 0.15

var game: Game
var _cols := 0
var _rows := 0
var _vis := PackedByteArray()
var _image: Image
var _texture: ImageTexture
var _timer := 0.0


func _init(p_game: Game) -> void:
	game = p_game
	name = "Fog"


func _ready() -> void:
	var size := game.sim.map_size
	_cols = ceili(size.x / CELL)
	_rows = ceili(size.y / CELL)
	_vis.resize(_cols * _rows)
	_image = Image.create_empty(_cols, _rows, false, Image.FORMAT_L8)
	_texture = ImageTexture.create_from_image(_image)
	var plane := PlaneMesh.new()
	plane.size = size
	mesh = plane
	position = Vector3(size.x / 2.0, 0.3, size.y / 2.0)
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var mat := ShaderMaterial.new()
	mat.shader = load("res://shaders/fog.gdshader")
	mat.set_shader_parameter("vis", _texture)
	material_override = mat
	refresh()


func _process(delta: float) -> void:
	_timer -= delta
	if _timer <= 0.0:
		_timer = REFRESH
		refresh()


## Recompute what the local player's team can see.
func refresh() -> void:
	var sim := game.sim
	_vis.fill(0)
	var me := game.local_player
	for u in sim.units:
		if u.is_deployed() and u.owner != Simulation.NEUTRAL and not sim.are_enemies(u.owner, me):
			_stamp(u.pos, UNIT_SIGHT)
	for z in sim.zones:
		if z.owner != Simulation.NEUTRAL and not sim.are_enemies(z.owner, me):
			_stamp(z.pos, COUNTRY_SIGHT)
	_image.set_data(_cols, _rows, false, Image.FORMAT_L8, _vis)
	_texture.update(_image)


func _stamp(p: Vector2, r: float) -> void:
	var cx := int(p.x / CELL)
	var cy := int(p.y / CELL)
	var cr := int(ceil(r / CELL))
	var r2 := (r / CELL) * (r / CELL)
	for y in range(maxi(0, cy - cr), mini(_rows, cy + cr + 1)):
		for x in range(maxi(0, cx - cr), mini(_cols, cx + cr + 1)):
			if (x - cx) * (x - cx) + (y - cy) * (y - cy) <= r2:
				_vis[y * _cols + x] = 255


func visible_at(p: Vector2) -> bool:
	var x := int(p.x / CELL)
	var y := int(p.y / CELL)
	if x < 0 or y < 0 or x >= _cols or y >= _rows:
		return false
	return _vis[y * _cols + x] > 0
