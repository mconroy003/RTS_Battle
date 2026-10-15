@tool
class_name LandBlob
extends Node3D
## An oval of land (with a slightly wobbly coastline). Move it to place it, use the scale
## gizmo on X and Z to stretch it (scale = radius in map units), and rotate it around Y.
## Overlap several to make interesting coastlines.


func _ready() -> void:
	set_notify_local_transform(true)
	if Engine.is_editor_hint():
		var outline := MeshInstance3D.new()
		outline.mesh = Palette.ring(0.98, 1.0, 64)
		outline.material_override = Palette.flat(Color("f2e3b3"), 0.9)
		outline.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		outline.position.y = 0.6
		add_child(outline, false, Node.INTERNAL_MODE_BACK)


func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		MapLayout.request_rebuild(self)
