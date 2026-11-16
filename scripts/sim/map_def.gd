@tool
class_name MapDef
extends RefCounted
## A map ready to play on: countries (capital, value, port), start countries, neutral
## garrisons, and a land/sea grid used for pathfinding and drawing.
##
## Maps come from two places:
## - the built-in world, authored as a scene (res://maps/world.tscn) of LandBlob / LandBridge
##   shapes and Country capitals; a country's land is the part of its continent closest
##   to its capital (from_layout)
## - painted maps from the in-game Map Editor, saved as data: a land/sea grid plus a list
##   of countries; a country's land is the land reachable from its capital before anyone
##   else's (from_data)
## to_data() turns any map into the saveable / network-sendable form.

const LAYOUT_PATH := "res://maps/world.tscn"
const MAX_PLAYERS := 8
const CELL := 1.0  # grid resolution in world units
const PORT_SEARCH := 30  # how far from its capital a port's launch point may be

## Region bonus: this share of the region's countries' income, on top of it.
const REGION_BONUS := 0.4
## Free unit each turn for holding a whole region, by region (cycled).
const SUPPORT_TYPES := ["infantry", "ranged", "heavy"]
## Painted-map landmasses with more countries than this are split into several regions.
const REGION_MAX := 4

## Income per second and neutral defenders, by country tier.
const TIERS := {
	1: {"value": 1.5, "guards": ["infantry", "infantry", "ranged"]},
	2: {"value": 2.5, "guards": ["heavy", "infantry", "infantry", "ranged", "ranged"]},
	3: {"value": 4.0, "guards": ["heavy", "heavy", "infantry", "infantry", "infantry", "infantry", "ranged", "ranged", "ranged"]},
}

const BUILTIN_NAME := "The Known World"
const SIZES := {"Small": Vector2(160, 100), "Medium": Vector2(240, 150), "Large": Vector2(320, 200)}

var name := BUILTIN_NAME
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
## Regions (Risk "continents"): groups of 2+ neighbouring countries. Hold every country in a
## region for a bonus: extra gold and a free unit each turn.
##   [{"name", "zones": PackedInt32Array, "bonus": gold/s, "support": unit type}]
## Each zone dict also has "region": its index here, or -1.
var regions: Array[Dictionary] = []

## Land shapes in map space: [continent, inverse transform] (unit circle / unit square).
var _continent_names: PackedStringArray = []
var _blobs: Array = []
var _bridges: Array = []
static var _template: MapDef


## The map for a match: the built-in world if `data` is empty, otherwise a painted map.
static func for_game(data: Dictionary, count: int) -> MapDef:
	if data.is_empty():
		return for_players(count)
	return _for_count(from_data(data), count)


## The standard world, set up for `count` players (seats get the first N start countries).
static func for_players(count: int) -> MapDef:
	if _template == null:
		_template = load_layout(LAYOUT_PATH)
	return _for_count(_template, count)


## A copy of map `t` with seats and neutral garrisons set up for `count` players.
static func _for_count(t: MapDef, count: int) -> MapDef:
	var m := MapDef.new()
	m.name = t.name
	m.size = t.size
	m.cols = t.cols
	m.rows = t.rows
	m.land = t.land
	m.country = t.country
	m.neighbors = t.neighbors
	m.regions = t.regions
	m.zones = t.zones.duplicate(true)
	m.all_starts = t.all_starts.duplicate()
	var n := clampi(count, 2, maxi(2, t.all_starts.size()))
	for seat in mini(n, t.all_starts.size()):
		m.starts.append(t.all_starts[seat])
	for i in m.zones.size():
		if not m.starts.has(i):
			m.guards.append([i, TIERS[m.zones[i].tier].guards])
	return m


## Most players a map supports (the built-in world if `data` is empty).
static func max_players(data: Dictionary = {}) -> int:
	if not data.is_empty():
		var n := 0
		for c in data.get("countries", []):
			if int(c.get("start", -1)) >= 0:
				n += 1
		return mini(MAX_PLAYERS, n)
	if _template == null:
		_template = load_layout(LAYOUT_PATH)
	return mini(MAX_PLAYERS, _template.all_starts.size())


# ---------------------------------------------------------------- painted maps

## A painted map from its saved form:
## {"name", "size": [w, h], "land": base64 of zstd-compressed land bytes,
##  "countries": [{"name", "pos": [x, y], "tier", "port", "start"}]}
static func from_data(d: Dictionary) -> MapDef:
	var m := MapDef.new()
	m.name = str(d.get("name", "Custom map"))
	var sz: Array = d.get("size", [240, 150])
	m.size = Vector2(clampf(sz[0], 40, 400), clampf(sz[1], 40, 300))
	m.cols = int(m.size.x / CELL)
	m.rows = int(m.size.y / CELL)
	m.land = decode_land(str(d.get("land", "")), m.cols * m.rows)
	m.country.resize(m.cols * m.rows)
	var starts_by_slot := {}
	for c in d.get("countries", []):
		var tier := clampi(int(c.get("tier", 1)), 1, 3)
		var slot := int(c.get("start", -1))
		if slot >= 0:
			starts_by_slot[slot] = starts_by_slot.get(slot, []) + [m.zones.size()]
		var pos: Array = c.get("pos", [0, 0])
		m.zones.append({
			"name": str(c.get("name", "Country")), "continent": -1, "pos": Vector2(pos[0], pos[1]),
			"tier": tier, "radius": 4.0, "value": TIERS[tier].value,
			"port": bool(c.get("port", false)), "port_pos": Vector2.ZERO, "port_ok": false, "slot": slot,
		})
	var slots := starts_by_slot.keys()
	slots.sort()
	for slot in slots:
		m.all_starts.append_array(starts_by_slot[slot])
	m._assign_by_reach()
	m._finish()
	return m


## The saveable form of this map (see from_data).
func to_data() -> Dictionary:
	var countries := []
	for z in zones:
		countries.append({"name": z.name, "pos": [z.pos.x, z.pos.y], "tier": z.tier, "port": z.port, "start": z.slot})
	return {"version": 1, "name": name, "size": [size.x, size.y], "land": encode_land(land), "countries": countries}


static func encode_land(bytes: PackedByteArray) -> String:
	return Marshalls.raw_to_base64(bytes.compress(FileAccess.COMPRESSION_ZSTD))


static func decode_land(text: String, cells: int) -> PackedByteArray:
	var out := PackedByteArray()
	if not text.is_empty():
		out = Marshalls.base64_to_raw(text).decompress(cells, FileAccess.COMPRESSION_ZSTD)
	if out.size() != cells:
		out.resize(cells)
	return out


## Each land cell belongs to the capital that reaches it first by walking over land,
## so borders follow painted coastlines. Land no capital can reach belongs to nobody.
func _assign_by_reach() -> void:
	country.fill(-1)
	var frontier: Array[int] = []
	for i in zones.size():
		var c := cell_of(zones[i].pos)
		var idx := c.y * cols + c.x
		if land[idx] == 1 and country[idx] == -1:
			country[idx] = i
			frontier.append(idx)
	var head := 0
	while head < frontier.size():
		var idx := frontier[head]
		head += 1
		var x := idx % cols
		var y := idx / cols
		for n in [idx - 1 if x > 0 else -1, idx + 1 if x + 1 < cols else -1, idx - cols if y > 0 else -1, idx + cols if y + 1 < rows else -1]:
			if n >= 0 and land[n] == 1 and country[n] == -1:
				country[n] = country[idx]
				frontier.append(n)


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
		m._continent_names.append(str(c.name))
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
		out.append("The map needs at least 2 starting countries (give countries a start slot).")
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
			out.append("%s's capital isn't inside its own country." % z.name)
		if z.port and not z.port_ok:
			out.append("%s has a port but no open water within %d units of its capital." % [z.name, PORT_SEARCH])
		for j in range(i + 1, zones.size()):
			if z.pos.distance_to(zones[j].pos) < 10.0:
				out.append("%s and %s have their capitals very close together." % [z.name, zones[j].name])
	var unowned := 0
	for i in land.size():
		if land[i] == 1 and country[i] == -1:
			unowned += 1
	if unowned > 20:
		out.append("Some land has no capital on it, so it belongs to nobody (an island without a country?).")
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
	_finish()


## Work out which countries border each other, and where each port launches boats.
func _finish() -> void:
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
	_build_regions()
	for i in zones.size():
		if zones[i].port:
			var found := _find_port(zones[i].pos)
			zones[i].port_ok = found != Vector2.INF
			zones[i].port_pos = found if zones[i].port_ok else zones[i].pos


## Group countries into regions: continents for the built-in world, otherwise connected
## landmasses (split into chunks of neighbours if large). Lone countries get no region.
func _build_regions() -> void:
	regions.clear()
	var groups: Array = []  # [name, [zone ids]]
	var by_continent := {}
	for i in zones.size():
		var c: int = zones[i].get("continent", -1)
		if c >= 0:
			if not by_continent.has(c):
				by_continent[c] = []
				groups.append([_continent_names[c] if c < _continent_names.size() else "", by_continent[c]])
			by_continent[c].append(i)
	if by_continent.is_empty():
		groups = _landmass_groups()
	for g in groups:
		var ids: Array = g[1]
		for i in ids:
			zones[i]["region"] = -1
		if ids.size() < 2:
			continue
		var r := regions.size()
		var value := 0.0
		for i in ids:
			value += zones[i].value
			zones[i]["region"] = r
		var region_name: String = g[0]
		if region_name.is_empty() or zones.any(func(z: Dictionary) -> bool: return z.name == region_name):
			region_name = _region_name(ids)
		regions.append({
			"name": region_name, "zones": PackedInt32Array(ids),
			"bonus": snappedf(value * REGION_BONUS, 0.1), "support": SUPPORT_TYPES[r % SUPPORT_TYPES.size()],
		})
	for z in zones:
		if not z.has("region"):
			z["region"] = -1


## Connected groups of countries (by land border), large ones split into chunks.
func _landmass_groups() -> Array:
	var out: Array = []
	var seen := {}
	for start in zones.size():
		if seen.has(start):
			continue
		var mass: Array[int] = []
		var queue: Array[int] = [start]
		seen[start] = true
		while not queue.is_empty():
			var i: int = queue.pop_front()
			mass.append(i)
			for n in neighbors[i]:
				if not seen.has(n):
					seen[n] = true
					queue.append(n)
		# Split big landmasses: grow chunks from the westmost unclaimed country.
		var left := {}
		for i in mass:
			left[i] = true
		var chunks := ceili(mass.size() / float(REGION_MAX))
		var target := ceili(mass.size() / float(chunks))
		while not left.is_empty():
			var seed: int = left.keys()[0]
			for i in left:
				if zones[i].pos.x < zones[seed].pos.x:
					seed = i
			var chunk: Array[int] = [seed]
			left.erase(seed)
			var grow: Array[int] = [seed]
			while chunk.size() < target and not grow.is_empty():
				var i: int = grow.pop_front()
				for n in neighbors[i]:
					if left.has(n) and chunk.size() < target:
						left.erase(n)
						chunk.append(n)
						grow.append(n)
			out.append(["", chunk])
	return out


func _region_name(ids: Array) -> String:
	var best: int = ids[0]
	for i in ids:
		if zones[i].tier > zones[best].tier:
			best = i
	return "%s Reach" % zones[best].name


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
