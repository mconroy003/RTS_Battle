class_name FxRing
extends MeshInstance3D
## A ring on the ground that expands and fades, then frees itself (move pings, deaths, captures).

var _t := 0.0
var _duration := 0.5
var _size := 1.2
var _mat: StandardMaterial3D


static func spawn(parent: Node, at: Vector2, color: Color, size := 1.2, duration := 0.5) -> void:
	var fx := FxRing.new()
	fx._size = size
	fx._duration = duration
	fx._mat = Palette.flat(color, 1.0)
	fx.mesh = Palette.ring(0.75, 1.0, 40)
	fx.material_override = fx._mat
	fx.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	fx.position = Vector3(at.x, 0.12, at.y)
	parent.add_child(fx)


func _process(delta: float) -> void:
	_t += delta
	var p := _t / _duration
	if p >= 1.0:
		queue_free()
		return
	var s := _size * (0.4 + p)
	scale = Vector3(s, 0.15, s)
	_mat.albedo_color.a = 1.0 - p
