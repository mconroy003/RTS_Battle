@tool
class_name WorldBuilder
extends RefCounted
## Builds the static scenery from a MapDef: lighting, land and sea floor, the water surface,
## country borders, docks, trees and rocks. Also builds one flat "tint" mesh per country
## that ZoneView colours by owner.

const MARGIN := 30.0
const CELL := 2.0  # terrain mesh resolution (the map grid itself is finer)
const SKY := Color("a9c4d6")
const WATER_Y := -0.4
const SEA_FLOOR := -2.4
const BORDER_WIDTH := 0.6


static func build(root: Node3D, map: MapDef) -> void:
	_environment(root)
	build_terrain(root, map, true)


## Everything except lighting (the editor preview uses the editor's own lights).
static func build_terrain(root: Node3D, map: MapDef, scenery: bool) -> void:
	_ground(root, map)
	_water(root, map)
	_borders(root, map)
	_docks(root, map)
	if scenery:
		_decor(root, map)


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
	env.fog_density = 0.0015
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


static func _noise(x: float, z: float) -> float:
	return sin(x * 0.31 + z * 0.17) * 0.5 + sin(x * 0.07 - z * 0.23 + 1.3) * 0.35 + sin(x * 0.9 + z * 0.7) * 0.15


## Distance (in grid cells, capped) from a land point to the nearest sea.
static func _coast_distance(map: MapDef, p: Vector2, cap: int) -> int:
	for r in range(1, cap + 1):
		for d in [Vector2(r, 0), Vector2(-r, 0), Vector2(0, r), Vector2(0, -r), Vector2(r, r) * 0.7, Vector2(-r, r) * 0.7, Vector2(r, -r) * 0.7, Vector2(-r, -r) * 0.7]:
			if not map.is_land(p + d):
				return r
	return cap + 1


static func _ground(root: Node3D, map: MapDef) -> void:
	var grass := Color(0.33, 0.5, 0.22)
	var sand := Color(0.78, 0.71, 0.5)
	var floor_col := Color(0.18, 0.3, 0.32)
	var cols := int((map.size.x + 2 * MARGIN) / CELL)
	var rows := int((map.size.y + 2 * MARGIN) / CELL)
	var points := PackedVector3Array()
	var colors := PackedColorArray()
	for j in rows + 1:
		for i in cols + 1:
			var x := -MARGIN + i * CELL
			var z := -MARGIN + j * CELL
			var p := Vector2(x, z)
			var n := _noise(x, z)
			if map.is_land(p):
				var coast := _coast_distance(map, p, 3)
				var g := Color(grass.r + 0.05 * n, grass.g + 0.06 * n, grass.b + 0.03 * n)
				points.append(Vector3(x, 0.0 if coast > 1 else -0.15, z))
				colors.append(sand if coast <= 1 else (sand.lerp(g, 0.6) if coast == 2 else g))
			else:
				points.append(Vector3(x, SEA_FLOOR + 0.3 * n, z))
				colors.append(floor_col)
	var w := cols + 1
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in rows:
		for i in cols:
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


static func _water(root: Node3D, map: MapDef) -> void:
	var plane := PlaneMesh.new()
	plane.size = map.size + Vector2.ONE * MARGIN * 2.0
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.17, 0.45, 0.62, 0.8)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.roughness = 0.15
	mat.metallic = 0.1
	var water := MeshInstance3D.new()
	water.name = "Water"
	water.mesh = plane
	water.material_override = mat
	water.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	water.position = Vector3(map.size.x / 2.0, WATER_Y, map.size.y / 2.0)
	root.add_child(water)


## Flat meshes covering each country's land, built from horizontal runs of grid cells.
static func country_tint_meshes(map: MapDef) -> Array[ArrayMesh]:
	var tools: Array[SurfaceTool] = []
	for i in map.zones.size():
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		st.set_normal(Vector3.UP)
		tools.append(st)
	var c := MapDef.CELL
	for y in map.rows:
		var x := 0
		while x < map.cols:
			var id := map.country[y * map.cols + x]
			var end := x
			while end + 1 < map.cols and map.country[y * map.cols + end + 1] == id:
				end += 1
			if id >= 0:
				var st := tools[id]
				var x0 := x * c
				var x1 := (end + 1) * c
				var z0 := y * c
				var z1 := (y + 1) * c
				for v in [Vector3(x0, 0, z0), Vector3(x1, 0, z0), Vector3(x0, 0, z1), Vector3(x1, 0, z0), Vector3(x1, 0, z1), Vector3(x0, 0, z1)]:
					st.add_vertex(v + Vector3(0, 0.05, 0))
			x = end + 1
	var out: Array[ArrayMesh] = []
	for st in tools:
		out.append(st.commit())
	return out


## Dark strips along every edge where two countries meet.
static func _borders(root: Node3D, map: MapDef) -> void:
	# Country borders thin and dark; where two regions meet, wide and golden.
	var thin := SurfaceTool.new()
	var wide := SurfaceTool.new()
	for st in [thin, wide]:
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		st.set_normal(Vector3.UP)
	var c := MapDef.CELL
	var region_of := func(id: int) -> int: return map.zones[id].get("region", -1)
	for y in map.rows:
		for x in map.cols:
			var id := map.country[y * map.cols + x]
			if id < 0:
				continue
			for n in [[x + 1, y], [x, y + 1]]:
				if n[0] >= map.cols or n[1] >= map.rows:
					continue
				var other := map.country[n[1] * map.cols + n[0]]
				if other < 0 or other == id:
					continue
				var between: bool = region_of.call(id) != region_of.call(other)
				var h := BORDER_WIDTH * (1.6 if between else 1.0) / 2.0
				var st: SurfaceTool = wide if between else thin
				if n[0] != x:
					_quad(st, Vector2((x + 1) * c - h, y * c), Vector2((x + 1) * c + h, (y + 1) * c))
				else:
					_quad(st, Vector2(x * c, (y + 1) * c - h), Vector2((x + 1) * c, (y + 1) * c + h))
	for pair in [[thin, "Borders", Color("2b2118"), 0.8], [wide, "RegionBorders", Color("c9a24a"), 0.9]]:
		var mesh := MeshInstance3D.new()
		mesh.name = pair[1]
		mesh.mesh = (pair[0] as SurfaceTool).commit()
		mesh.material_override = Palette.flat(pair[2], pair[3])
		mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		root.add_child(mesh)


static func _quad(st: SurfaceTool, a: Vector2, b: Vector2) -> void:
	var y := 0.07
	for v in [Vector3(a.x, y, a.y), Vector3(b.x, y, a.y), Vector3(a.x, y, b.y), Vector3(b.x, y, a.y), Vector3(b.x, y, b.y), Vector3(a.x, y, b.y)]:
		st.add_vertex(v)


## A wooden pier from the shore out toward each port's launch point.
static func _docks(root: Node3D, map: MapDef) -> void:
	var wood := Palette.mat(UnitModels.WOOD)
	for z in map.zones:
		if not z.port or not z.port_ok:
			continue
		var sea: Vector2 = z.port_pos
		var shore := map.nearest(sea, true)
		var dir := sea - shore
		var length := maxf(2.0, dir.length() - 1.5)
		var dock := Node3D.new()
		dock.position = Vector3(shore.x, 0, shore.y)
		dock.rotation.y = atan2(dir.x, dir.y)
		Palette.part(dock, Palette.box(2.2, 0.2, length), wood, Vector3(0, -0.05, length / 2.0))
		for k in range(0, int(length) + 1, 3):
			for s in [-1.0, 1.0]:
				Palette.part(dock, Palette.cylinder(0.12, 0.12, 2.0, 5), wood, Vector3(s, -0.9, k))
		root.add_child(dock)


static func _decor(root: Node3D, map: MapDef) -> void:
	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	var holder := Node3D.new()
	holder.name = "Decor"
	root.add_child(holder)
	var trunk := Palette.mat(UnitModels.WOOD)
	var leaf_a := Palette.mat(Color("2f5a25"))
	var leaf_b := Palette.mat(Color("3f7531"))
	var rock_mat := Palette.mat(Color("8f8e86"))
	var trees := 0
	var rocks := 0
	# Scale scenery to how much land there is (the built-in world has about 17,000 land cells).
	var land_cells := 0
	for v in map.land:
		land_cells += v
	var tree_goal := clampi(int(land_cells / 65.0), 0, 260)
	var rock_goal := clampi(int(land_cells / 420.0), 0, 40)
	for attempt in 6000:
		if trees >= tree_goal and rocks >= rock_goal:
			break
		var p := Vector2(rng.randf() * map.size.x, rng.randf() * map.size.y)
		var k := rng.randf()
		var s := rng.randf_range(0.9, 1.6)
		if not map.is_land(p) or _coast_distance(map, p, 3) <= 3 or _near_capital(map, p, 5.0):
			continue
		if k < 0.85 and trees < tree_goal:
			var tree := Node3D.new()
			tree.position = Vector3(p.x, 0, p.y)
			tree.scale = Vector3.ONE * s
			tree.rotation.y = k * TAU
			Palette.part(tree, Palette.cylinder(0.18, 0.25, 1.2, 5), trunk, Vector3(0, 0.6, 0))
			Palette.part(tree, Palette.cylinder(0.0, 1.3, 2.2, 6), leaf_a if k < 0.4 else leaf_b, Vector3(0, 2.0, 0))
			Palette.part(tree, Palette.cylinder(0.0, 0.95, 1.8, 6), leaf_b, Vector3(0, 3.1, 0))
			holder.add_child(tree)
			trees += 1
		elif rocks < rock_goal:
			var rock := Palette.part(holder, Palette.sphere(1.0, 5), rock_mat, Vector3(p.x, s * 0.2, p.y), Vector3(k, k * 9.0, 0))
			rock.scale = Vector3(s, s * 0.7, s) * 0.8
			rocks += 1


static func _near_capital(map: MapDef, p: Vector2, extra: float) -> bool:
	for z in map.zones:
		if p.distance_to(z.pos) < z.radius + extra:
			return true
	return false
