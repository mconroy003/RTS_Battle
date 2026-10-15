class_name MapDef
extends RefCounted
## Map layout: size, territories, roads, start territories and neutral guards.
## Two players get the hand-made map; 3 to 8 players get a generated ring map where every
## start has the same distances to its neighbours and to the contested centre.

const MAX_PLAYERS := 8
const START_NAMES := ["Westhold", "Easthold", "Northwatch", "Southgate", "Highmoor", "Lowfen", "Ironcrag", "Ashvale"]
const MID_NAMES := ["North Ford", "South Mill", "Old Quarry", "Fen Bridge", "Stone Circle", "Miller's Rest", "Copper Hill", "Watchtower"]

var size: Vector2
## [{"name": String, "pos": Vector2, "radius": float}]
var zones: Array[Dictionary] = []
## [[from zone, to zone, curve control point]]
var roads: Array = []
## Start territory for each player slot, in seat order.
var starts: Array[int] = []
## Neutral defenders: [[zone index, [unit types]]]
var guards: Array = []


static func for_players(count: int) -> MapDef:
	return _duel() if count <= 2 else _ring(clampi(count, 3, MAX_PLAYERS))


static func _duel() -> MapDef:
	var m := MapDef.new()
	m.size = Vector2(100, 60)
	m.zones = [
		{"name": "Westhold", "pos": Vector2(13, 30), "radius": 7.0},
		{"name": "North Ford", "pos": Vector2(50, 14), "radius": 7.0},
		{"name": "South Mill", "pos": Vector2(50, 46), "radius": 7.0},
		{"name": "Easthold", "pos": Vector2(87, 30), "radius": 7.0},
	]
	m.roads = [
		[0, 1, Vector2(28, 14)], [0, 2, Vector2(28, 46)], [1, 3, Vector2(72, 14)],
		[2, 3, Vector2(72, 46)], [1, 2, Vector2(55, 30)],
	]
	m.starts = [0, 3]
	m.guards = [[2, ["infantry", "infantry", "ranged"]]]
	return m


static func _ring(n: int) -> MapDef:
	var m := MapDef.new()
	var side := 70.0 + 16.0 * n
	m.size = Vector2(side, side)
	var center := m.size / 2.0
	var start_r := side / 2.0 - 12.0
	var mid_r := start_r * 0.62
	for i in n:
		var a := TAU * i / n + PI  # seat 0 on the west side
		m.zones.append({"name": START_NAMES[i], "pos": center + Vector2.from_angle(a) * start_r, "radius": 7.0})
		m.starts.append(i)
	for i in n:
		var a := TAU * (i + 0.5) / n + PI
		m.zones.append({"name": MID_NAMES[i], "pos": center + Vector2.from_angle(a) * mid_r, "radius": 6.5})
	var crown := m.zones.size()
	m.zones.append({"name": "The Crown", "pos": center, "radius": 8.5})
	for i in n:
		var mid := n + i
		var prev_mid := n + (i - 1 + n) % n
		m.roads.append([i, mid, _bend(m.zones[i].pos, m.zones[mid].pos, 3.0)])
		m.roads.append([i, prev_mid, _bend(m.zones[i].pos, m.zones[prev_mid].pos, -3.0)])
		m.roads.append([mid, crown, _bend(m.zones[mid].pos, center, 2.0)])
	m.guards = [[crown, ["heavy", "infantry", "infantry", "ranged", "ranged"]]]
	return m


static func _bend(a: Vector2, b: Vector2, amount: float) -> Vector2:
	var mid := (a + b) / 2.0
	return mid + (b - a).normalized().orthogonal() * amount


## Points along every road, for scenery (road colouring, keeping trees off roads).
func road_points(step := 1.0 / 140.0) -> PackedVector2Array:
	var pts := PackedVector2Array()
	for r in roads:
		var a: Vector2 = zones[r[0]].pos
		var b: Vector2 = zones[r[1]].pos
		var c: Vector2 = r[2]
		var t := 0.0
		while t <= 1.0:
			pts.append(a.lerp(c, t).lerp(c.lerp(b, t), t))
			t += step
	return pts
