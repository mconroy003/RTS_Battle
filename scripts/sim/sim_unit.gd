class_name SimUnit
extends RefCounted
## One unit's simulation state. Plain data; Simulation owns all the rules.

var id: int
## Player slot that owns this unit, or Simulation.NEUTRAL for map guards.
var owner: int
var type: String
var stats: Dictionary
var naval: bool
var pos: Vector2
var hp: float
var facing := 0.0
## {"kind": "idle"} | {"kind": "move"/"amove", "to"} | {"kind": "attack", "target"}
## | {"kind": "board", "boat"} | {"kind": "unload", "to"}
var order: Dictionary = {"kind": "idle"}
## Waypoints for the current order (from pathfinding), and the next one to reach.
var path := PackedVector2Array()
var path_i := 0
## Where an idle unit returns to after chasing something.
var guard: Vector2
var target_id := 0
var cooldown := 0.0
var moving := false
## Boat this unit is riding in (0 = on foot). Boats list their passengers in `cargo`.
var carrier := 0
var cargo: Array[int] = []
## Player who last damaged this unit, for kill rewards.
var last_hit_by := -1
## Visual hints only: time since last hit taken / attack swung.
var flash := 0.0
var swing := 0.0

var stuck_time := 0.0
var last_dist := INF
var repath_timer := 0.0
## Blocked-movement detection: route length left when the timer started, and re-plan attempts.
var progress_left := INF
var progress_timer := 0.0
var repaths := 0
## Chasing: closest we've got to the current target and how long since we improved.
## Targets we couldn't reach are ignored for a while: {unit id: until time}.
var chase_best := INF
var chase_timer := 0.0
var ignore := {}

var radius: float:
	get:
		return stats.radius


func _init(p_id: int, p_owner: int, p_type: String, p_pos: Vector2) -> void:
	id = p_id
	owner = p_owner
	type = p_type
	pos = p_pos
	guard = p_pos
	stats = UnitTypes.get_stats(p_type)
	naval = stats.naval
	hp = stats.hp


func is_alive() -> bool:
	return hp > 0.0


## On the map (not riding in a boat).
func is_deployed() -> bool:
	return carrier == 0
