class_name SimZone
extends RefCounted
## A capturable territory. Its owner can train units here.

var id: int
var name: String
var pos: Vector2
var radius: float
## Owning player slot, or Simulation.NEUTRAL if unclaimed.
var owner := -1
## Player currently capturing (for colour), their alliance, and how far along (0..1).
var capturer := -1
var capture_alliance := -1
var progress := 0.0
## Training queue: [{"type": String, "t": float}]. Only the first item progresses.
var queue: Array[Dictionary] = []
## Where freshly trained units walk to.
var rally: Vector2
