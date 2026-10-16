@tool
class_name MapDef
extends RefCounted
## A map ready to play on: countries (capital, value, port), start countries, neutral
## garrisons, and a land/sea grid used for pathfinding and drawing.
##
## The layout itself is authored as a scene (res://maps/world.tscn, edited in Godot's 3D
## view): continents made of LandBlob ovals and LandBridge strips, with Country capitals.
## from_layout() turns that scene into a MapDef. A country's land is the part of its
## continent closest to its capital.

const LAYOUT_PATH := "res://maps/world.tscn"
const MAX_PLAYERS := 8
const CELL := 1.0  # grid resolution in world units
const PORT_SEARCH := 30  # how far from its capital a port's launch point may be

## Income per second and neutral defenders, by country tier.
const TIERS := {
	1: {"value": 1.5, "guards": ["infantry", "infantry", "ranged"]},
	2: {"value": 2.5, "guards": ["heavy", "infantry", "infantry", "ranged", "ranged"]},
	3: {"value": 4.0, "guards": ["heavy", "heavy", "infantry", "infantry", "infantry", "infantry", "ranged", "ranged", "ranged"]},
}

var size := Vector2(240, 150)
## [{"name", "continent", "pos" (capital), "radius", "value", "tier", "port": bool,
##   "port_pos": Vector2, "port_ok": bool}]
var zones: Array[Dictionary] = []
## Start countries for this game, one per seat, and every start the map offers (in seat order).
var starts: Array[int] = []
var all_starts: Array[int] = []
## Neutral defenders: [[zone index, [unit types]]]
var guards: Array = []
var cols := 0
var rows := 0
## Per cell: 1 = land, 0 = sea.
var land := PackedByteArray()
## Per cell: country index, or -1 for sea.
var country := PackedInt32Array()
## For each country, the countries it shares a land border with.
var neighbors: Array[PackedInt32Array] = []

## Land shapes in map space: [continent, inverse transform] (unit circle / unit square).
var _blobs: Array = []
var _bridges: Array = []
static var _template: MapDef


## The standard world, set up for `count` players (seats get the first N start countries).
static func for_players(count: int) -> MapDef:
	if _template == null:
		_template = load_layout(LAYOUT_PATH)
	var t := _template
	var m := MapDef.new()
	m.size = t.size
	m.cols = t.cols
	m.rows = t.rows
	m.land = t.land
	m.country = t.country
	m.neighbors = t.neighbors
	m.zones = t.zones.duplicate(true)
	m.all_starts = t.all_starts.duplicate()
	var n := clampi(count, 2, maxi(2, t.all_starts.size()))
	for seat in mini(n, t.all_starts.size()):
		m.starts.append(t.all_starts[seat])
	for i in m.zones.size():
		if not m.starts.has(i):
			m.guards.append([i, TIERS[m.zones[i].tier].guards])
	return m


## Most players the standard world supports.
static func max_players() -> int:
	if _template == null:
		_template = load_layout(LAYOUT_PATH)
	return mini(MAX_PLAYERS, _template.all_starts.size())


static func load_layout(path: String) -> MapDef:
	var layout := (load(path) as PackedScene).instantiate()
	var m := from_layout(layout)
	layout.free()
	return m


## Read a MapLayout scene (it doesn't need to be in the scene tree).
static func from_layout(layout: Node) -> MapDef:
	var m := MapDef.new()
	m.size = layout.map_size
	var starts_by_slot := {}
	var cont := 0
	for c in layout.get_children():
		if not (c is Continent):
			continue
		for piece in c.get_children():
			var xf := _relative_transform(piece, layout)
			if piece is LandBlob:
				m._blobs.append([cont, xf.affine_inverse()])
			elif piece is LandBridge:
				m._bridges.append([cont, xf.affine_inverse()])
			elif piece is Country:
				var tier: int = clampi(piece.tier, 1, 3)
				if piece.start_slot >= 0:
					starts_by_slot[piece.start_slot] = starts_by_slot.get(piece.start_slot, []) + [m.zones.size()]
				m.zones.append({
					"name": str(piece.name), "continent": cont, "pos": Vector2(xf.origin.x, xf.origin.z),
					"tier": tier, "radius": 4.0, "value": TIERS[tier].value,
					"port": piece.has_port, "port_pos": Vector2.ZERO, "port_ok": false, "slot": piece.start_slot,
				})
		cont += 1
	var slots := starts_by_slot.keys()
	slots.sort()
	for s in slots:
		m.all_starts.append_array(starts_by_slot[s])
	m._generate()
	return m


static func _relative_transform(node: Node, root: Node) -> Transform3D:
	var t := Transform3D.IDENTITY
	var n := node
	while n != null and n != root:
		if n is Node3D:
			t = (n as Node3D).transform * t
		n = n.get_parent()
	return t


## Problems a map maker should fix, in plain words.
func validate() -> PackedStringArray:
	var out := PackedStringArray()
	if all_starts.size() < 2:
		out.append("The map needs at least 2 starting countries (set Start Slot on Country nodes).")
	var seen := {}
	for z in zones:
		if z.slot >= 0:
			if seen.has(z.slot):
				out.append("%s and %s both use start slot %d." % [seen[z.slot], z.name, z.slot])
			seen[z.slot] = z.name
	for i in zones.size():
		var z: Dictionary = zones[i]
		if not is_land(z.pos):
			out.append("%s's capital is in the sea. Move it onto land." % z.name)
		elif country_at(z.pos) != i:
			out.append("%s's capital isn't inside its own country. Is it under the right continent?" % z.name)
		if z.port and not z.port_ok:
			out.append("%s has a port but no open water within %d units of its capital." % [z.name, PORT_SEARCH])
		for j in range(i + 1, zones.size()):
			if z.pos.distance_to(zones[j].pos) < 10.0:
				out.append("%s and %s have their capitals very close together." % [z.name, zones[j].name])
	return out


# ---------------------------------------------------------------- terrain queries

func cell_of(p: Vector2) -> Vector2i:
	return Vector2i(clampi(int(p.x / CELL), 0, cols - 1), clampi(int(p.y / CELL), 0, rows - 1))


func cell_center(c: Vector2i) -> Vector2:
	return (Vector2(c) + Vector2(0.5, 0.5)) * CELL


func in_bounds(p: Vector2) -> bool:
	return p.x >= 0 and p.y >= 0 and p.x < size.x and p.y < size.y


func is_land(p: Vector2) -> bool:
	return in_bounds(p) and land[_idx(cell_of(p))] == 1


func is_sea(p: Vector2) -> bool:
	return in_bounds(p) and land[_idx(cell_of(p))] == 0


func country_at(p: Vector2) -> int:
	return country[_idx(cell_of(p))] if in_bounds(p) else -1


## Closest point to `p` on land (want_land) or at sea, searching outward ring by ring.
func nearest(p: Vector2, want_land: bool) -> Vector2:
	var start := cell_of(p)
	if land[_idx(start)] == int(want_land):
		return p
	for r in range(1, 60):
		var best := Vector2.INF
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var c := start + Vector2i(dx, dy)
				if c.x < 0 or c.y < 0 or c.x >= cols or c.y >= rows or land[_idx(c)] != int(want_land):
					continue
				var q := cell_center(c)
				if best == Vector2.INF or q.distance_to(p) < best.distance_to(p):
					best = q
		if best != Vector2.INF:
			return best
	return p


func _idx(c: Vector2i) -> int:
	return c.y * cols + c.x


# ---------------------------------------------------------------- grid generation

func _generate() -> void:
	cols = int(size.x / CELL)
	rows = int(size.y / CELL)
	land.resize(cols * rows)
	country.resize(cols * rows)
	for y in rows:
		for x in cols:
			var p := Vector2(x + 0.5, y + 0.5) * CELL
			var cont := _continent_at(p)
			var i := y * cols + x
			land[i] = 1 if cont >= 0 else 0
			country[i] = _nearest_capital(p, cont) if cont >= 0 else -1
	var touching := []
	for i in zones.size():
		touching.append({})
	for y in rows:
		for x in cols:
			var a := country[y * cols + x]
			if a < 0:
				continue
			for b in [country[y * cols + x + 1] if x + 1 < cols else -1, country[(y + 1) * cols + x] if y + 1 < rows else -1]:
				if b >= 0 and b != a:
					touching[a][b] = true
					touching[b][a] = true
	neighbors.clear()
	for i in zones.size():
		neighbors.append(PackedInt32Array(touching[i].keys()))
	for i in zones.size():
		if zones[i].port:
			var found := _find_port(zones[i].pos)
			zones[i].port_ok = found != Vector2.INF
			zones[i].port_pos = found if zones[i].port_ok else zones[i].pos


static func _wobble(p: Vector2) -> float:
	return 1.0 + 0.07 * sin(p.x * 0.21 + p.y * 0.13) + 0.05 * sin(p.x * 0.07 - p.y * 0.29 + 2.0)


func _continent_at(p: Vector2) -> int:
	var w := _wobble(p)
	var world := Vector3(p.x, 0, p.y)
	for b in _blobs:
		var local: Vector3 = b[1] * world
		if local.x * local.x + local.z * local.z <= w * w:
			return b[0]
	for br in _bridges:
		var local: Vector3 = br[1] * world
		if absf(local.x) <= 0.5 * w and absf(local.z) <= 0.5:
			return br[0]
	return -1


func _nearest_capital(p: Vector2, cont: int) -> int:
	var best := -1
	var best_d := INF
	for i in zones.size():
		if zones[i].continent != cont:
			continue
		var d := p.distance_squared_to(zones[i].pos)
		if d < best_d:
			best_d = d
			best = i
	return best


## Open water near the capital, at least 3 cells from any land, for boats to launch.
func _find_port(cap: Vector2) -> Vector2:
	var start := Vector2i(int(cap.x / CELL), int(cap.y / CELL))
	for r in range(1, PORT_SEARCH):
		var best := Vector2.INF
		for dy in range(-r, r + 1):
			for dx in range(-r, r + 1):
				if absi(dx) != r and absi(dy) != r:
					continue
				var c := start + Vector2i(dx, dy)
				if c.x < 0 or c.y < 0 or c.x >= cols or c.y >= rows or land[c.y * cols + c.x] == 1:
					continue
				var p := cell_center(c)
				if (best == Vector2.INF or p.distance_to(cap) < best.distance_to(cap)) and _open_water(c.x, c.y, 3):
					best = p
		if best != Vector2.INF:
			return best
	return Vector2.INF


func _open_water(x: int, y: int, r: int) -> bool:
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var cx := x + dx
			var cy := y + dy
			if cx < 0 or cy < 0 or cx >= cols or cy >= rows or land[cy * cols + cx] == 1:
				return false
	return true
