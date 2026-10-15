class_name WorldBuilder
extends RefCounted
## Builds the static scenery: lighting, ground with dirt roads, surrounding hills, trees, rocks.

const MARGIN := 35.0
const CELL := 1.25
const SKY := Color("a9c4d6")


static func build(root: Node3D) -> void:
	_environment(root)
	var road := _road_distance_field()
	_ground(root, road)
	_decor(root, road)


static func height_at(x: float, z: float) -> float:
	var size := Simulation.MAP_SIZE
	var outside := maxf(maxf(-x, x - size.x), maxf(maxf(-z, z - size.y), 0.0))
	if outside <= 0.0:
		return 0.0
	return minf(outside, 12.0) * 0.45 * (0.75 + 0.25 * _noise(x, z))


static func _noise(x: float, z: float) -> float:
	return sin(x * 0.31 + z * 0.17) * 0.5 + sin(x * 0.07 - z * 0.23 + 1.3) * 0.35 + sin(x * 0.9 + z * 0.7) * 0.15


static func _environment(root: Node3D) -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color("dfe8f0")
	env.ambient_light_energy = 0.6
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.fog_enabled = true
	env.fog_light_color = SKY
	env.fog_density = 0.002
	var world_env := WorldEnvironment.new()
	world_env.environment = env
	root.add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.light_color = Color("fff0d4")
	sun.light_energy = 1.15
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 220.0
	sun.rotation_degrees = Vector3(-55, -35, 0)
	root.add_child(sun)


## Grid of "distance to the nearest road", sampled every CELL units.
class RoadField:
	var origin: Vector2
	var cols: int
	var rows: int
	var dist: PackedFloat32Array

	func at(x: float, z: float) -> float:
		var i := clampi(roundi((x - origin.x) / CELL), 0, cols)
		var j := clampi(roundi((z - origin.y) / CELL), 0, rows)
		return dist[j * (cols + 1) + i]


static func _road_distance_field() -> RoadField:
	var f := RoadField.new()
	f.origin = Vector2(-MARGIN, -MARGIN)
	f.cols = int((Simulation.MAP_SIZE.x + 2 * MARGIN) / CELL)
	f.rows = int((Simulation.MAP_SIZE.y + 2 * MARGIN) / CELL)
	f.dist.resize((f.cols + 1) * (f.rows + 1))
	f.dist.fill(99.0)
	var reach := 6.0
	for path in Simulation.PATHS:
		var a: Vector2 = Simulation.ZONE_DEFS[path[0]].pos
		var b: Vector2 = Simulation.ZONE_DEFS[path[1]].pos
		var c: Vector2 = path[2]
		for s in 141:
			var t := s / 140.0
			var p := a.lerp(c, t).lerp(c.lerp(b, t), t)  # quadratic bezier
			var i0 := int((p.x - reach - f.origin.x) / CELL)
			var j0 := int((p.y - reach - f.origin.y) / CELL)
			var span := int(reach * 2 / CELL) + 2
			for j in range(maxi(j0, 0), mini(j0 + span, f.rows + 1)):
				for i in range(maxi(i0, 0), mini(i0 + span, f.cols + 1)):
					var gp := f.origin + Vector2(i, j) * CELL
					var idx := j * (f.cols + 1) + i
					f.dist[idx] = minf(f.dist[idx], gp.distance_to(p))
	return f


static func _ground(root: Node3D, road: RoadField) -> void:
	var size := Simulation.MAP_SIZE
	var grass := Color(0.33, 0.5, 0.22)
	var dirt := Color(0.62, 0.5, 0.33)
	var forest := Color(0.2, 0.32, 0.15)
	var w := road.cols + 1
	var points := PackedVector3Array()
	var colors := PackedColorArray()
	for j in road.rows + 1:
		for i in road.cols + 1:
			var x := road.origin.x + i * CELL
			var z := road.origin.y + j * CELL
			var n := _noise(x, z)
			points.append(Vector3(x, height_at(x, z), z))
			var inside := x >= 0 and x <= size.x and z >= 0 and z <= size.y
			if inside:
				var g := Color(grass.r + 0.05 * n, grass.g + 0.06 * n, grass.b + 0.03 * n)
				colors.append(dirt.lerp(g, clampf((road.dist[j * w + i] - 1.4) / 0.8, 0.0, 1.0)))
			else:
				colors.append(Color(forest.r + 0.03 * n, forest.g + 0.04 * n, forest.b))

	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in road.rows:
		for i in road.cols:
			var a := j * w + i
			var b := a + 1
			var c := a + w
			var d := c + 1
			_tri(st, points, colors, a, b, c)
			_tri(st, points, colors, b, d, c)
	var mat := StandardMaterial3D.new()
	mat.vertex_color_use_as_albedo = true
	mat.vertex_color_is_srgb = true
	mat.roughness = 1.0
	var ground := MeshInstance3D.new()
	ground.name = "Ground"
	ground.mesh = st.commit()
	ground.material_override = mat
	ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	root.add_child(ground)


## One flat-shaded triangle (own normal and averaged color) for the faceted look.
static func _tri(st: SurfaceTool, pts: PackedVector3Array, cols: PackedColorArray, a: int, b: int, c: int) -> void:
	var normal := (pts[c] - pts[a]).cross(pts[b] - pts[a]).normalized()
	var color := (cols[a] + cols[b] + cols[c]) / 3.0
	for k in [a, b, c]:
		st.set_color(color)
		st.set_normal(normal)
		st.add_vertex(pts[k])


static func _decor(root: Node3D, road: RoadField) -> void:
	var size := Simulation.MAP_SIZE
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var holder := Node3D.new()
	holder.name = "Decor"
	root.add_child(holder)
	var trunk := Palette.mat(UnitModels.WOOD)
	var leaf_a := Palette.mat(Color("2f5a25"))
	var leaf_b := Palette.mat(Color("3f7531"))
	var trees := 0
	for attempt in 900:
		if trees >= 170:
			break
		var x := rng.randf_range(-12, size.x + 12)
		var z := rng.randf_range(-12, size.y + 12)
		var k := rng.randf()
		var s := rng.randf_range(0.9, 1.7)
		var inside := x > 1 and x < size.x - 1 and z > 1 and z < size.y - 1
		if inside and (k > 0.3 or road.at(x, z) < 5.0 or _near_zone(x, z, 4.0)):
			continue
		var tree := Node3D.new()
		tree.position = Vector3(x, height_at(x, z), z)
		tree.scale = Vector3.ONE * s
		tree.rotation.y = k * TAU
		Palette.part(tree, Palette.cylinder(0.18, 0.25, 1.2, 5), trunk, Vector3(0, 0.6, 0))
		Palette.part(tree, Palette.cylinder(0.0, 1.3, 2.2, 6), leaf_a if k < 0.5 else leaf_b, Vector3(0, 2.0, 0))
		Palette.part(tree, Palette.cylinder(0.0, 0.95, 1.8, 6), leaf_b, Vector3(0, 3.1, 0))
		holder.add_child(tree)
		trees += 1
	var rock_mat := Palette.mat(Color("8f8e86"))
	var rocks := 0
	for attempt in 200:
		if rocks >= 22:
			break
		var x := rng.randf_range(3, size.x - 3)
		var z := rng.randf_range(3, size.y - 3)
		var s := rng.randf_range(0.5, 1.2)
		if road.at(x, z) < 3.5 or _near_zone(x, z, 2.0):
			continue
		var rock := Palette.part(holder, Palette.sphere(1.0, 5), rock_mat, Vector3(x, s * 0.25, z), Vector3(rng.randf(), rng.randf() * TAU, 0))
		rock.scale = Vector3(s, s * 0.7, s)
		rocks += 1


static func _near_zone(x: float, z: float, extra: float) -> bool:
	for d in Simulation.ZONE_DEFS:
		if Vector2(x, z).distance_to(d.pos) < d.radius + extra:
			return true
	return false
