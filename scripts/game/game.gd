class_name Game
extends Node3D
## Root of a match. Owns the Simulation, steps it at a fixed rate, and keeps the 3D views,
## input and HUD in sync with it. Local player input becomes commands; for multiplayer the
## host will collect commands from every player and apply them the same way.

const LOCAL_TEAM := 0
const AI_TEAM := 1

var sim: Simulation
var ai: AiPlayer
var camera: RtsCamera
var input: InputController
var hud: Hud
var unit_views := {}  # unit id -> UnitView
var zone_views: Array[ZoneView] = []

## Local selection state (never part of the simulation).
var selected := {}  # unit id -> true
var groups := {}  # key code -> [unit ids]
var training_base_id := 0
var base_focused := false
var attack_move_armed := false

var _pending: Array[Dictionary] = []
var _accum := 0.0
var _match_root: Node3D
var _arrows := {}  # shot id -> Node3D
var _rally_flag: Node3D
var _rally_line := ImmediateMesh.new()
var _rally_mat: StandardMaterial3D


func _ready() -> void:
	WorldBuilder.build(self)
	camera = RtsCamera.new()
	add_child(camera)
	input = InputController.new(self)
	add_child(input)
	hud = Hud.new(self)
	add_child(hud)
	_build_rally_marker()
	start_game()


func start_game() -> void:
	if _match_root != null:
		_match_root.free()
	_match_root = Node3D.new()
	_match_root.name = "Match"
	add_child(_match_root)
	unit_views.clear()
	zone_views.clear()
	_arrows.clear()
	selected.clear()
	groups.clear()
	_pending.clear()
	base_focused = false
	attack_move_armed = false
	training_base_id = 0
	_accum = 0.0

	sim = Simulation.new()
	sim.unit_spawned.connect(_on_unit_spawned)
	sim.unit_died.connect(_on_unit_died)
	sim.zone_captured.connect(_on_zone_captured)
	sim.zone_under_attack.connect(_on_zone_under_attack)
	sim.game_over.connect(_on_game_over)
	sim.setup_skirmish()
	ai = AiPlayer.new(sim, AI_TEAM)
	for z in sim.zones:
		var zv := ZoneView.new()
		_match_root.add_child(zv)
		zv.setup(z)
		zone_views.append(zv)
	camera.look_at_point(sim.zones[0].pos + Vector2(14, 0), 52.0)
	hud.hide_end()


func _process(delta: float) -> void:
	_accum += delta
	var steps := 0
	while _accum >= Simulation.TICK and steps < 5:
		_tick()
		_accum -= Simulation.TICK
		steps += 1
	if steps == 5:
		_accum = 0.0
	_render(_accum / Simulation.TICK)


func _tick() -> void:
	for view in unit_views.values():
		view.begin_tick()
	for cmd in _pending:
		sim.apply_command(cmd)
	_pending.clear()
	for cmd in ai.think(Simulation.TICK):
		sim.apply_command(cmd)
	sim.step(Simulation.TICK)
	for u in sim.units:
		unit_views[u.id].end_tick(u)


func _render(alpha: float) -> void:
	var t := Time.get_ticks_msec() / 1000.0
	for u in sim.units:
		unit_views[u.id].render(u, alpha, t, selected.has(u.id))
	var base := training_base()
	for zv in zone_views:
		var z := sim.zones[zv.zone_id]
		zv.render(z, t, base == z, base_focused)
	_render_arrows()
	_render_rally(base)
	hud.refresh()


# ---------------------------------------------------------------- player actions

## Queue a command for the next simulation tick.
func issue(cmd: Dictionary) -> void:
	_pending.append(cmd)


func request_train(type: String) -> void:
	var base := training_base()
	if base != null:
		issue({"type": "train", "team": LOCAL_TEAM, "unit_type": type, "zone": base.id})


func select_units(ids: Array, additive: bool) -> void:
	if not additive:
		selected.clear()
	for id in ids:
		var u := sim.get_unit(id)
		if u != null and u.team == LOCAL_TEAM:
			selected[id] = true
	if not selected.is_empty():
		base_focused = false


func clear_selection() -> void:
	selected.clear()
	base_focused = false


func focus_base(zone_id: int) -> void:
	var z := sim.get_zone(zone_id)
	if z == null or z.owner_team != LOCAL_TEAM:
		return
	selected.clear()
	training_base_id = zone_id
	base_focused = true


func cycle_base() -> void:
	var mine := sim.zones_of(LOCAL_TEAM)
	if mine.is_empty():
		return
	var i := mine.find(training_base())
	focus_base(mine[(i + 1) % mine.size()].id)
	camera.look_at_point(sim.get_zone(training_base_id).pos)


## The base that Q/W/E/R train at. Falls back to the front base if the chosen one was lost.
func training_base() -> SimZone:
	var z := sim.get_zone(training_base_id)
	if z == null or z.owner_team != LOCAL_TEAM:
		z = sim.front_zone(LOCAL_TEAM)
		training_base_id = z.id if z != null else -1
	return z


func toast(text: String) -> void:
	hud.toast(text)


# ---------------------------------------------------------------- sim events

func _on_unit_spawned(u: SimUnit) -> void:
	var view := UnitView.new()
	_match_root.add_child(view)
	view.setup(u)
	unit_views[u.id] = view


func _on_unit_died(u: SimUnit) -> void:
	selected.erase(u.id)
	var view: UnitView = unit_views.get(u.id)
	if view != null:
		view.queue_free()
		unit_views.erase(u.id)
	FxRing.spawn(_match_root, u.pos, Palette.team_color(u.team, "light"), 1.6, 0.6)


func _on_zone_captured(z: SimZone, team: int) -> void:
	FxRing.spawn(_match_root, z.pos, Palette.team_color(team, "light"), z.radius, 1.2)
	toast(("You captured %s" if team == LOCAL_TEAM else "The enemy captured %s") % z.name)


func _on_zone_under_attack(z: SimZone, _attacker: int) -> void:
	if z.owner_team == LOCAL_TEAM:
		toast("%s is under attack" % z.name)


func _on_game_over(winner: int) -> void:
	hud.show_end(winner == LOCAL_TEAM)


# ---------------------------------------------------------------- effects

func _render_arrows() -> void:
	var live := {}
	for s in sim.shots:
		live[s.id] = true
		var arrow: Node3D = _arrows.get(s.id)
		if arrow == null:
			arrow = Node3D.new()
			Palette.part(arrow, Palette.box(0.06, 0.06, 1.0), Palette.mat(Color("f3ead2")), Vector3.ZERO)
			_match_root.add_child(arrow)
			_arrows[s.id] = arrow
		var p: float = minf(1.0, s.t / s.dur)
		var here := _arc_point(s.from, s.last, p)
		var ahead := _arc_point(s.from, s.last, minf(1.0, p + 0.05))
		arrow.position = here
		if here.distance_to(ahead) > 0.01:
			arrow.look_at(ahead, Vector3.UP)
	for id in _arrows.keys():
		if not live.has(id):
			_arrows[id].queue_free()
			_arrows.erase(id)


func _arc_point(from: Vector2, to: Vector2, p: float) -> Vector3:
	var flat := from.lerp(to, p)
	return Vector3(flat.x, 1.2 + sin(PI * p) * 1.6, flat.y)


func _build_rally_marker() -> void:
	_rally_flag = Node3D.new()
	Palette.part(_rally_flag, Palette.cylinder(0.06, 0.06, 2.2, 5), Palette.mat(UnitModels.WOOD), Vector3(0, 1.1, 0))
	Palette.part(_rally_flag, Palette.box(1.0, 0.6, 0.05), Palette.mat(Palette.GOLD), Vector3(0.5, 1.9, 0))
	add_child(_rally_flag)
	_rally_mat = Palette.flat(Palette.GOLD, 0.85)
	var line := MeshInstance3D.new()
	line.mesh = _rally_line
	line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(line)


func _render_rally(base: SimZone) -> void:
	_rally_line.clear_surfaces()
	var show := base_focused and base != null
	_rally_flag.visible = show
	if not show:
		return
	_rally_flag.position = Vector3(base.rally.x, 0, base.rally.y)
	var length := base.pos.distance_to(base.rally)
	if length < 1.0:
		return
	_rally_line.surface_begin(Mesh.PRIMITIVE_LINES, _rally_mat)
	var dashes := int(length / 1.0)
	for i in dashes:
		var a := base.pos.lerp(base.rally, float(i) / dashes)
		var b := base.pos.lerp(base.rally, (i + 0.6) / dashes)
		_rally_line.surface_add_vertex(Vector3(a.x, 0.15, a.y))
		_rally_line.surface_add_vertex(Vector3(b.x, 0.15, b.y))
	_rally_line.surface_end()
