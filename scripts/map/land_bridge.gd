@tool
class_name LandBridge
extends Node3D
## A straight strip of land, e.g. a narrow crossing between two continents.
## Scale X = width, scale Z = length (in map units); rotate around Y to aim it.
## It belongs to the continent it's placed under (that decides which countries own it).


func _ready() -> void:
	set_notify_local_transform(true)
	if Engine.is_editor_hint():
		var outline := MeshInstance3D.new()
		outline.mesh = Palette.box(1.0, 0.05, 1.0)
		outline.material_override = Palette.flat(Color("f2e3b3"), 0.35)
		outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		outline.position.y = 0.6
		add_child(outline, false, Node.INTERNAL_MODE_BACK)


func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		MapLayout.request_rebuild(self)
