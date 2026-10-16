@tool
class_name Palette
extends RefCounted
## Team colors plus cached materials and primitive meshes for the procedural models.

static var TEAMS: Array[Dictionary] = [
	{"main": Color("3f7fe0"), "dark": Color("1d3c78"), "light": Color("a4c6ff")},  # blue
	{"main": Color("d8483c"), "dark": Color("6e1e18"), "light": Color("ffb0a4")},  # red
	{"main": Color("4fae4a"), "dark": Color("1f5a1d"), "light": Color("b4f0a8")},  # green
	{"main": Color("e3c13b"), "dark": Color("7a5f0e"), "light": Color("fff0a0")},  # yellow
	{"main": Color("9b5fd6"), "dark": Color("472370"), "light": Color("d8bcff")},  # purple
	{"main": Color("e88a2e"), "dark": Color("7a3e0c"), "light": Color("ffd0a0")},  # orange
	{"main": Color("2fb5b0"), "dark": Color("135a57"), "light": Color("a6f0ec")},  # teal
	{"main": Color("e05fa6"), "dark": Color("7a1f52"), "light": Color("ffbfe0")},  # pink
]
static var NEUTRAL := Color("d8d0b8")
static var GOLD := Color("e6b64c")
static var SELECT := Color("86d86f")

static var _materials := {}
static var _meshes := {}


static var NEUTRAL_UNITS := {"main": Color("8a8478"), "dark": Color("4a463e"), "light": Color("d8d0b8")}


## Colour for a player slot; negative slots are neutral map guards.
static func player_color(player: int, shade := "main") -> Color:
	if player < 0:
		return NEUTRAL_UNITS[shade]
	return TEAMS[player % TEAMS.size()][shade]


## Shared lit material for model parts.
static func mat(color: Color, glow := Color.BLACK) -> StandardMaterial3D:
	var key := color.to_html() + glow.to_html()
	if not _materials.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = color
		m.roughness = 0.85
		if glow != Color.BLACK:
			m.emission_enabled = true
			m.emission = glow
		_materials[key] = m
	return _materials[key]


## New unshaded, see-through material (not shared, so its color can be animated).
static func flat(color: Color, alpha := 1.0) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = Color(color, alpha)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	m.no_depth_test = false
	return m


static func box(x: float, y: float, z: float) -> BoxMesh:
	var key := "box%s,%s,%s" % [x, y, z]
	if not _meshes.has(key):
		var m := BoxMesh.new()
		m.size = Vector3(x, y, z)
		_meshes[key] = m
	return _meshes[key]


## Cylinder or cone (top = 0), flat-shaded so each side is a crisp facet.
static func cylinder(top: float, bottom: float, height: float, sides := 8) -> Mesh:
	var key := "cyl%s,%s,%s,%s" % [top, bottom, height, sides]
	if not _meshes.has(key):
		var m := CylinderMesh.new()
		m.top_radius = top
		m.bottom_radius = bottom
		m.height = height
		m.radial_segments = sides
		m.rings = 1
		_meshes[key] = _facet(m)
	return _meshes[key]


## Low-poly ball (or dome), flat-shaded.
static func sphere(radius: float, sides := 8, hemisphere := false) -> Mesh:
	var key := "sph%s,%s,%s" % [radius, sides, hemisphere]
	if not _meshes.has(key):
		var m := SphereMesh.new()
		m.radius = radius
		m.height = radius if hemisphere else radius * 2.0
		m.radial_segments = sides
		m.rings = maxi(3, sides / 2)
		m.is_hemisphere = hemisphere
		_meshes[key] = _facet(m)
	return _meshes[key]


## Triangular prism (a wedge), e.g. for hull bows, roofs and blades. Point faces +Y.
static func wedge(x: float, y: float, z: float) -> Mesh:
	var key := "wedge%s,%s,%s" % [x, y, z]
	if not _meshes.has(key):
		var m := PrismMesh.new()
		m.size = Vector3(x, y, z)
		_meshes[key] = _facet(m)
	return _meshes[key]


## Split shared vertices so every face gets its own normal: the faceted low-poly look.
static func _facet(m: PrimitiveMesh) -> ArrayMesh:
	var st := SurfaceTool.new()
	st.create_from(m, 0)
	st.deindex()
	st.generate_normals()
	return st.commit()


## Flat ring lying on the ground. `sides` = 6 gives a hexagon.
static func ring(inner: float, outer: float, sides := 32) -> TorusMesh:
	var key := "ring%s,%s,%s" % [inner, outer, sides]
	if not _meshes.has(key):
		var m := TorusMesh.new()
		m.inner_radius = inner
		m.outer_radius = outer
		m.rings = sides
		m.ring_segments = 4
		_meshes[key] = m
	return _meshes[key]


## Adds a mesh part to `parent` and returns it.
static func part(parent: Node3D, mesh: Mesh, material: Material, at: Vector3, rot := Vector3.ZERO, shadows := true) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = material
	mi.position = at
	mi.rotation = rot
	if not shadows:
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	parent.add_child(mi)
	return mi
