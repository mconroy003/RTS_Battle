class_name MapDef
extends RefCounted
## The world map: continents and islands, the countries on them, ports, and a land/sea grid
## used for pathfinding and drawing. One hand-made world for 2-8 players, Risk-style:
## everyone starts with one home country and every other country starts neutral and
## guarded. Countries nearer the centre pay more and are guarded harder.
##
## Land route: Westmark - Northreach - The Heartland - Southlands - Eastmark (narrow
## land bridges). The islands, and every shortcut across the sea, need boats.

const MAX_PLAYERS := 8
const CELL := 1.0  # grid resolution in world units

## Income per second and neutral defenders, by country tier.
const TIERS := {
	1: {"value": 1.5, "guards": ["infantry", "infantry", "ranged"]},
	2: {"value": 2.5, "guards": ["heavy", "infantry", "infantry", "ranged", "ranged"]},
	3: {"value": 4.0, "guards": ["heavy", "heavy", "infantry", "infantry", "infantry", "infantry", "ranged", "ranged", "ranged"]},
}

const CONTINENT_NAMES := ["Westmark", "Northreach", "Southlands", "The Heartland", "Eastmark", "Isle of Gulls", "Isle of Embers"]

## Land shapes: [continent, center, radii] ellipses with wobbly coasts.
const BLOBS := [
	[0, Vector2(38, 44), Vector2(26, 29)], [0, Vector2(34, 104), Vector2(24, 29)], [0, Vector2(50, 74), Vector2(17, 19)],
	[1, Vector2(122, 30), Vector2(36, 19)], [1, Vector2(96, 35), Vector2(15, 13)], [1, Vector2(150, 32), Vector2(15, 13)],
	[2, Vector2(122, 120), Vector2(36, 19)], [2, Vector2(96, 116), Vector2(15, 13)], [2, Vector2(150, 115), Vector2(15, 13)],
	[3, Vector2(120, 75), Vector2(21, 13)],
	[4, Vector2(202, 44), Vector2(26, 29)], [4, Vector2(206, 104), Vector2(24, 29)], [4, Vector2(190, 74), Vector2(17, 19)],
	[5, Vector2(70, 141), Vector2(11, 6)],
	[6, Vector2(170, 9), Vector2(11, 6)],
]
## Land bridges: [continent, from, to, width]
const BRIDGES := [
	[1, Vector2(60, 38), Vector2(84, 35), 7.0],
	[3, Vector2(120, 46), Vector2(120, 64), 7.0],
	[3, Vector2(120, 86), Vector2(120, 104), 7.0],
	[2, Vector2(162, 114), Vector2(186, 108), 7.0],
]
## [name, continent, capital, tier, has port]
const COUNTRIES := [
	["Highwold", 0, Vector2(30, 32), 1, true],
	["Westmarch", 0, Vector2(52, 74), 1, true],
	["Fenmoor", 0, Vector2(30, 112), 1, true],
	["Frostmark", 1, Vector2(98, 30), 1, true],
	["Crownpass", 1, Vector2(122, 26), 2, false],
	["Pinegate", 1, Vector2(150, 30), 1, true],
	["Saltmere", 2, Vector2(96, 120), 1, true],
	["Ashford", 2, Vector2(122, 125), 2, false],
	["Sunreach", 2, Vector2(150, 118), 1, true],
	["The Crown", 3, Vector2(120, 75), 3, false],
	["Ironcoast", 4, Vector2(210, 32), 1, true],
	["Eastmarch", 4, Vector2(188, 74), 1, true],
	["Duskfall", 4, Vector2(210, 114), 1, true],
	["Isle of Gulls", 5, Vector2(70, 141), 2, true],
	["Isle of Embers", 6, Vector2(170, 9), 2, true],
]
## Start countries, ordered so that the first N are spread out for N players.
const START_ORDER := [0, 12, 10, 2, 3, 8, 5, 6]

var size := Vector2(240, 150)
## [{"name", "pos" (capital), "radius", "value", "continent", "tier", "port": bool, "port_pos": Vector2}]
var zones: Array[Dictionary] = []
## Start country for each seat.
var starts: Array[int] = []
## Neutral defenders: [[zone index, [unit types]]]
var guards: Array = []
var cols := 0
var rows := 0
## Per cell: 1 = land, 0 = sea.
var land := PackedByteArray()
## Per cell: country index, or -1 for sea.
var country := PackedInt32Array()

static var _grid_cache: Array = []  # [cols, rows, land, country, port positions]


static func for_players(count: int) -> MapDef:
	var m := MapDef.new()
	var n := clampi(count, 2, MAX_PLAYERS)
	m._build_grid()
	for i in COUNTRIES.size():
		var c: Array = COUNTRIES[i]
		var tier: int = c[3]
		m.zones.append({
			"name": c[0], "continent": c[1], "pos": c[2], "tier": tier,
			"radius": 7.0 if tier == 3 else 6.0, "value": TIERS[tier].value,
			"port": c[4], "port_pos": _grid_cache[4].get(i, Vector2.ZERO),
		})
	for seat in n:
		m.starts.append(START_ORDER[seat])
	for i in m.zones.size():
		if not m.starts.has(i):
			m.guards.append([i, TIERS[m.zones[i].tier].guards])
	return m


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

func _build_grid() -> void:
	if _grid_cache.is_empty():
		_grid_cache = _generate()
	cols = _grid_cache[0]
	rows = _grid_cache[1]
	land = _grid_cache[2]
	country = _grid_cache[3]


func _generate() -> Array:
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
	var ports := {}
	for i in COUNTRIES.size():
		if COUNTRIES[i][4]:
			ports[i] = _find_port(i)
	return [cols, rows, land, country, ports]


static func _wobble(p: Vector2) -> float:
	return 1.0 + 0.07 * sin(p.x * 0.21 + p.y * 0.13) + 0.05 * sin(p.x * 0.07 - p.y * 0.29 + 2.0)


func _continent_at(p: Vector2) -> int:
	var w := _wobble(p)
	for b in BLOBS:
		var d: Vector2 = (p - b[1]) / b[2]
		if d.length_squared() <= w * w:
			return b[0]
	for br in BRIDGES:
		var closest := Geometry2D.get_closest_point_to_segment(p, br[1], br[2])
		if p.distance_to(closest) <= br[3] * 0.5 * w:
			return br[0]
	return -1


func _nearest_capital(p: Vector2, cont: int) -> int:
	var best := -1
	var best_d := INF
	for i in COUNTRIES.size():
		if COUNTRIES[i][1] != cont:
			continue
		var d := p.distance_squared_to(COUNTRIES[i][2])
		if d < best_d:
			best_d = d
			best = i
	return best


## Open water near the capital, at least 3 cells from any land, for boats to launch.
func _find_port(i: int) -> Vector2:
	var cap: Vector2 = COUNTRIES[i][2]
	var start := Vector2i(int(cap.x / CELL), int(cap.y / CELL))
	for r in range(1, 60):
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
	return cap


func _open_water(x: int, y: int, r: int) -> bool:
	for dy in range(-r, r + 1):
		for dx in range(-r, r + 1):
			var cx := x + dx
			var cy := y + dy
			if cx < 0 or cy < 0 or cx >= cols or cy >= rows or land[cy * cols + cx] == 1:
				return false
	return true
