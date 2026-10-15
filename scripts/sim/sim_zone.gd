class_name SimZone
extends RefCounted
## A capturable territory. Its owner can train units here.

var id: int
var name: String
var pos: Vector2
var radius: float
var owner_team := -1
## Team currently filling the capture bar, and how full it is (0..1).
var capture_team := -1
var progress := 0.0
## Training queue: [{"type": String, "t": float}]. Only the first item progresses.
var queue: Array[Dictionary] = []
## Where freshly trained units walk to.
var rally: Vector2
