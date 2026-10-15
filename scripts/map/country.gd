@tool
class_name Country
extends Node3D
## A country's capital: the capture point and spawner. The node's name is the country's
## name. Its land is everything on the same continent that is closer to this capital than
## to any other capital there.

## 1 = outer (cheap, lightly guarded), 2 = middle, 3 = centrepiece (pays most, guarded hardest).
## Values and garrisons per tier are in MapDef.TIERS.
@export_range(1, 3) var tier := 1:
	set(v):
		tier = v
		MapLayout.request_rebuild(self)
## Coastal countries with a port can build boats. A port needs open water nearby.
@export var has_port := false:
	set(v):
		has_port = v
		MapLayout.request_rebuild(self)
## Seat that starts here: 0 = first player, 1 = second, ... -1 = not a starting country.
## Seats are filled in order, so put the first few far apart.
@export_range(-1, 7) var start_slot := -1:
	set(v):
		start_slot = v
		MapLayout.request_rebuild(self)


func _ready() -> void:
	set_notify_local_transform(true)
	if Engine.is_editor_hint():
		var marker := MeshInstance3D.new()
		marker.mesh = Palette.cylinder(1.2, 1.2, 3.0, 12)
		marker.material_override = Palette.mat(Palette.GOLD)
		marker.position.y = 1.5
		add_child(marker, false, Node.INTERNAL_MODE_BACK)


func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		MapLayout.request_rebuild(self)
