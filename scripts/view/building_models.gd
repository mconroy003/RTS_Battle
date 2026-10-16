class_name BuildingModels
extends RefCounted
## Capital buildings from the KayKit Medieval Hexagon pack (CC0). The pack only has blue,
## red, green and yellow versions, so we take the blue one and repaint its team-coloured
## parts for any player colour (and in stone-grey for unclaimed countries).

const DIR := "res://assets/kaykit/buildings/"
const KINDS := {
	"castle": {"file": "building_castle_blue.gltf", "scale": 2.4},
	"tower": {"file": "building_tower_A_blue.gltf", "scale": 3.0},
	"barracks": {"file": "building_barracks_blue.gltf", "scale": 3.0},
}
const ATLAS := DIR + "hexagons_medieval.png"
const ATLAS_SIZE := 256  # the pack's gradient atlas survives downsampling fine

static var _textures := {}  # colour key -> Texture2D
static var _base: Image


## Which building stands at a country's capital.
static func kind_for(z: SimZone) -> String:
	if z.home_of >= 0 or z.tier >= 3:
		return "castle"
	return "tower" if z.tier == 2 else "barracks"


## A building in `color` (or neutral stone when owner is unclaimed).
static func make(kind: String, color: Color, neutral: bool) -> Node3D:
	var def: Dictionary = KINDS[kind]
	var scene := load(DIR + def.file) as PackedScene
	if scene == null:
		return Node3D.new()
	var node := scene.instantiate() as Node3D
	node.scale = Vector3.ONE * def.scale
	var tex := _texture(color, neutral)
	for mi in node.find_children("*", "MeshInstance3D", true, false):
		var src := (mi as MeshInstance3D).mesh.surface_get_material(0) as StandardMaterial3D
		var mat := src.duplicate() as StandardMaterial3D if src != null else StandardMaterial3D.new()
		mat.albedo_texture = tex
		(mi as MeshInstance3D).material_override = mat
	return node


## The atlas with its blue swatches repainted in `color` (or greyed for neutral).
static func _texture(color: Color, neutral: bool) -> Texture2D:
	var key := "neutral" if neutral else color.to_html(false)
	if _textures.has(key):
		return _textures[key]
	if _base == null:
		_base = (load(ATLAS) as Texture2D).get_image()
		_base.decompress()
		_base.convert(Image.FORMAT_RGBA8)
		_base.resize(ATLAS_SIZE, ATLAS_SIZE, Image.INTERPOLATE_NEAREST)
	var img := _base.duplicate() as Image
	for y in img.get_height():
		for x in img.get_width():
			var c := img.get_pixel(x, y)
			if c.s < 0.25 or c.h < 0.52 or c.h > 0.72:
				continue  # not one of the blue team swatches
			var shade := c.v / 0.8  # keep each swatch's light/dark gradient
			var out := Color.from_hsv(0.1, 0.12, 0.62 * shade) if neutral else Color.from_hsv(color.h, maxf(color.s, 0.35), clampf(color.v * shade, 0.0, 1.0))
			img.set_pixel(x, y, Color(out, c.a))
	var tex := ImageTexture.create_from_image(img)
	_textures[key] = tex
	return tex
