class_name SimZone
extends RefCounted
## A country. Its capital is the capture point and spawner; coastal ones may have a port.

var id: int
var name: String
var pos: Vector2
var radius: float
## Gold per second while owned.
var value := 1.5
var tier := 1
var has_port := false
## Open water where boats are launched.
var port_pos := Vector2.ZERO
## Owning player slot, or Simulation.NEUTRAL if unclaimed.
var owner := -1
## Player who started here (NEUTRAL if nobody). Homelands are slower to capture.
var home_of := -1
## Player currently capturing (for colour), their alliance, and how far along (0..1).
var capturer := -1
var capture_alliance := -1
var progress := 0.0
## Region index in map.regions, or -1. Seconds until this country's tower can shoot again.
var region := -1
var tower_cd := 0.0
## Training queue: [{"type": String, "t": float}]. Only the first item progresses.
var queue: Array[Dictionary] = []
## Where freshly trained land units walk to, and where new boats sail to.
var rally: Vector2
var sea_rally: Vector2
