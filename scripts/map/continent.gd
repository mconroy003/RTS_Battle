@tool
class_name Continent
extends Node3D
## A landmass in a map scene. Holds LandBlob / LandBridge shapes and the Country capitals
## on it. A country's land is the part of its continent closest to its capital, so moving
## a capital moves its borders. Moving this node moves everything on it.


func _ready() -> void:
	set_notify_local_transform(true)


func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED:
		MapLayout.request_rebuild(self)
