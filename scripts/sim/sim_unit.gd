class_name SimUnit
extends RefCounted
## One unit's simulation state. Plain data; Simulation owns all the rules.

var id: int
## Player slot that owns this unit, or Simulation.NEUTRAL for map guards.
var owner: int
var type: String
var stats: Dictionary
var pos: Vector2
var hp: float
var facing := 0.0
## {"kind": "idle"} | {"kind": "move"/"amove", "to": Vector2} | {"kind": "attack", "target": id}
var order: Dictionary = {"kind": "idle"}
## Where an idle unit returns to after chasing something.
var guard: Vector2
var target_id := 0
var cooldown := 0.0
var moving := false
## Visual hints only: time since last hit taken / attack swung.
var flash := 0.0
var swing := 0.0

var stuck_time := 0.0
var last_dist := INF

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
	hp = stats.hp


func is_alive() -> bool:
	return hp > 0.0
