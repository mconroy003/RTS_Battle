class_name Effects
extends RefCounted
## One-shot particle effects (sparks, dust, splashes, smoke, heal sparkles). Each effect is
## a CPUParticles3D that frees itself when done.

static var _meshes := {}
static var _shrink: Curve


## Sparks where a hit lands (wood chips for boats).
static func hit(parent: Node, at: Vector3, naval := false) -> void:
	if naval:
		burst(parent, at, Color("8a6a45"), 8, 5.0, 0.5, 0.18)
	else:
		burst(parent, at, Color("ffe08a"), 7, 4.5, 0.25, 0.1)
		burst(parent, at, Color("ffffff"), 3, 3.0, 0.15, 0.08)


static func dust(parent: Node, at: Vector3) -> void:
	burst(parent, at, Color("a59b85"), 10, 2.5, 0.7, 0.28, -2.0, 120.0)


static func splash(parent: Node, at: Vector3, size := 1.0) -> void:
	var water := Vector3(at.x, WorldBuilder.WATER_Y, at.z)
	burst(parent, water, Color("d6eef8"), int(10 * size), 5.0 * sqrt(size), 0.6, 0.2 * size, -12.0, 35.0)
	burst(parent, water, Color("7fb5d6"), int(6 * size), 2.0, 0.8, 0.3 * size, -4.0, 80.0)


static func smoke(parent: Node, at: Vector3) -> void:
	burst(parent, at, Color("cfcac0"), 8, 1.5, 1.2, 0.45, 1.5, 60.0)


static func heal(parent: Node, at: Vector3) -> void:
	burst(parent, at + Vector3(0, 0.8, 0), Color("9dff8a"), 10, 2.0, 0.8, 0.14, 2.5, 90.0)


static func explosion(parent: Node, at: Vector3) -> void:
	burst(parent, at, Color("ffb24a"), 12, 6.0, 0.35, 0.22)
	smoke(parent, at)


static func burst(parent: Node, at: Vector3, color: Color, amount := 10, speed := 4.0, life := 0.4,
		size := 0.12, gravity := -9.0, spread := 70.0) -> void:
	if parent == null or not parent.is_inside_tree():
		return
	var p := CPUParticles3D.new()
	p.one_shot = true
	p.explosiveness = 0.95
	p.amount = maxi(1, amount)
	p.lifetime = life
	p.mesh = _mesh(color, size)
	p.direction = Vector3.UP
	p.spread = spread
	p.initial_velocity_min = speed * 0.5
	p.initial_velocity_max = speed
	p.gravity = Vector3(0, gravity, 0)
	p.scale_amount_min = 0.6
	p.scale_amount_max = 1.2
	p.scale_amount_curve = _shrink_curve()
	p.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	p.position = at
	parent.add_child(p)
	p.emitting = true
	parent.get_tree().create_timer(life + 0.3).timeout.connect(p.queue_free)


static func _mesh(color: Color, size: float) -> Mesh:
	var key := color.to_html() + str(size)
	if not _meshes.has(key):
		var m := BoxMesh.new()
		m.size = Vector3.ONE * size
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.albedo_color = color
		m.material = mat
		_meshes[key] = m
	return _meshes[key]


## Particles shrink to nothing over their life instead of popping out.
static func _shrink_curve() -> Curve:
	if _shrink == null:
		_shrink = Curve.new()
		_shrink.add_point(Vector2(0, 1))
		_shrink.add_point(Vector2(1, 0))
	return _shrink
