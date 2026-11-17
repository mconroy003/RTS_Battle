class_name Game
extends Node3D
## Root of a match. Works in three modes, all set up from the Net roster:
##   offline - runs the Simulation locally, computer players included
##   host    - same, plus applies clients' commands and broadcasts snapshots
##   client  - never runs the rules; sends commands and mirrors the host's snapshots
## Views interpolate between updates (sim ticks or snapshots) so movement stays smooth.

const SNAPSHOT_EVERY := 2  # ticks per snapshot: 30 Hz sim -> 15 Hz network updates
## Clients draw units this far in the past, between two received updates, to hide jitter.
const INTERP_DELAY := 0.12

var sim: Simulation
var local_player := 0
var is_client := false
var ais := {}  # player slot -> AiPlayer (host/offline only)
var camera: RtsCamera
var input: InputController
var hud: Hud
var unit_views := {}  # unit id -> UnitView
var zone_views: Array[ZoneView] = []

## Local selection state (never part of the simulation).
var selected := {}  # unit id -> true
var groups := {}  # group number 1-9 -> [unit ids]
const DOUBLE_TAP := 0.35  # seconds between taps of a group key to jump the camera there
var _last_group := 0
var _last_group_time := -10.0
## Seconds of frames since the match began. Used instead of the wall clock for animation
## and tap timing, so recordings (Movie Maker's fixed frame rate) look and behave right.
var clock := 0.0
var training_base_id := 0
var base_focused := false
var attack_move_armed := false
## Floating "+gold" numbers from kills: [{"pos": Vector2, "text": String, "t": float}]
var floating_text: Array[Dictionary] = []

## Stats for the end screen: player -> {"trained", "kills", "lost", "captured", "kill_gold"}.
var stats := {}
## Countries held per player, sampled every few seconds, for the end-of-game graph.
var history: Array[Dictionary] = []
const HISTORY_EVERY := 5.0
## Fog of war (lobby option), or null.
var fog: Fog
var portraits: Portraits
## Offline games pause while the menu is open.
var paused := false
## Last seen region owners, research levels and turn, to announce changes
## (works the same on clients, which only see snapshots).
var _region_owners: Array[int] = []
var _seen_research := {}
var _seen_turn := 0
## Knocked out but still watching the match.
var spectating := false
var _defeat_shown := false

var _pending: Array[Dictionary] = []
var _accum := 0.0
var _since_update := 0.0
var _update_interval := Simulation.TICK
var _tick_count := 0
var _codec := SnapshotCodec.new()
var _match_root: Node3D
var _arrows := {}  # shot id -> Node3D
var _rally_flag: Node3D
var _rally_line := ImmediateMesh.new()
var _rally_mat: StandardMaterial3D


func _ready() -> void:
	if Net.roster.is_empty():
		Net.start_offline(Settings.player_name, 1)  # e.g. launched straight into this scene
	Net.in_game = true
	local_player = Net.my_slot
	is_client = Net.mode == Net.Mode.CLIENT
	_update_interval = Simulation.TICK * (SNAPSHOT_EVERY if is_client else 1)

	var map := MapDef.for_game(Net.map_data, Net.roster.size())
	WorldBuilder.build(self, map)
	camera = RtsCamera.new()
	camera.map_size = map.size
	camera.max_distance = maxf(RtsCamera.MAX_DISTANCE, map.size.x * 0.65)
	add_child(camera)
	input = InputController.new(self)
	add_child(input)
	portraits = Portraits.new()
	add_child(portraits)
	hud = Hud.new(self)
	add_child(hud)
	_build_rally_marker()
	_match_root = Node3D.new()
	_match_root.name = "Match"
	add_child(_match_root)

	sim = Simulation.new()
	sim.unit_spawned.connect(_on_unit_spawned)
	sim.unit_died.connect(_on_unit_died)
	sim.zone_captured.connect(_on_zone_captured)
	sim.zone_under_attack.connect(_on_zone_under_attack)
	sim.bounty_earned.connect(_on_bounty)
	sim.player_eliminated.connect(func(p: int) -> void:
		toast("You are out of the game." if p == local_player else "%s is out of the game." % player_name(p)))
	sim.game_over.connect(_on_game_over)
	for slot in Net.roster:
		stats[slot] = {"trained": 0, "kills": 0, "lost": 0, "captured": 0, "kill_gold": 0}
	sim.unit_spawned.connect(func(u: SimUnit) -> void:
		if sim.time > 0.5 and stats.has(u.owner):
			stats[u.owner].trained += 1)
	sim.unit_died.connect(func(u: SimUnit) -> void:
		if stats.has(u.owner):
			stats[u.owner].lost += 1
		if stats.has(u.last_hit_by) and u.last_hit_by != u.owner:
			stats[u.last_hit_by].kills += 1)
	sim.zone_captured.connect(func(_z: SimZone, p: int) -> void:
		if stats.has(p):
			stats[p].captured += 1)
	sim.bounty_earned.connect(func(p: int, amount: int, _at: Vector2) -> void:
		if stats.has(p):
			stats[p].kill_gold += amount)
	sim.setup(map, Net.sim_roster(), not is_client, Net.options)
	_update_ais()
	sim.plundered.connect(func(p: int, amount: int, z: SimZone) -> void:
		if stats.has(p):
			stats[p].kill_gold += amount
		if p == local_player:
			floating_text.append({"pos": z.pos, "text": "+%d plunder" % amount, "t": 0.0})
			Audio.play("coins", z.pos))
	sim.tribute_sent.connect(func(from: int, to: int, amount: int) -> void:
		if to == local_player:
			toast("%s sent you %d gold." % [player_name(from), amount])
			Audio.play("coins"))
	if sim.options.fog:
		fog = Fog.new(self)
		_match_root.add_child(fog)
	var tints := WorldBuilder.country_tint_meshes(map)
	for z in sim.zones:
		var zv := ZoneView.new()
		_match_root.add_child(zv)
		zv.setup(z, tints[z.id])
		zone_views.append(zv)

	var home := sim.zones[map.starts[Net.seats().find(local_player)]]
	training_base_id = home.id
	camera.look_at_point(home.pos + (map.size / 2.0 - home.pos).normalized() * 14.0, 52.0)

	Net.command_received.connect(func(cmd: Dictionary) -> void: _pending.append(cmd))
	Net.snapshot_received.connect(_on_snapshot)
	Net.roster_changed.connect(_update_ais)
	Net.disconnected.connect(_on_disconnected)


func _process(delta: float) -> void:
	clock += delta
	if is_client:
		_since_update += delta
	elif paused:
		_since_update = _accum
	else:
		_accum += delta
		var steps := 0
		while _accum >= Simulation.TICK and steps < 5:
			_tick()
			_accum -= Simulation.TICK
			steps += 1
		if steps == 5:
			_accum = 0.0
		_since_update = _accum
	_render(clampf(_since_update / _update_interval, 0.0, 1.0))
	for i in range(floating_text.size() - 1, -1, -1):
		floating_text[i].t += delta
		if floating_text[i].t > 1.6:
			floating_text.remove_at(i)


func _tick() -> void:
	for view in unit_views.values():
		view.begin_tick()
	for cmd in _pending:
		sim.apply_command(cmd)
	_pending.clear()
	for slot in ais:
		for cmd in ais[slot].think(Simulation.TICK):
			sim.apply_command(cmd)
	sim.step(Simulation.TICK)
	for u in sim.units:
		unit_views[u.id].end_tick(u)
	_tick_count += 1
	if Net.mode == Net.Mode.HOST and _tick_count % SNAPSHOT_EVERY == 0 and multiplayer.get_peers().size() > 0:
		Net.broadcast_snapshot(_codec.encode(sim))


func _on_snapshot(chunk: PackedByteArray) -> void:
	var now := clock
	for id in SnapshotCodec.apply(sim, chunk):
		var view: UnitView = unit_views.get(id)
		var u := sim.get_unit(id)
		if view != null and u != null:
			view.push_sample(now, u.pos)


func _render(alpha: float) -> void:
	var t := clock
	_check_defeat()
	_announce_changes()
	Audio.listener_focus = camera.focus
	Audio.listener_zoom = camera.distance
	if history.is_empty() or sim.time >= history.size() * HISTORY_EVERY:
		var sample := {}
		for p in sim.players:
			sample[p] = sim.zones_of(p).size()
		history.append(sample)
	for u in sim.units:
		var view: UnitView = unit_views[u.id]
		view.fogged = not can_see(u)
		if is_client:
			view.render_at(view.buffered_pos(t - INTERP_DELAY), u, t, selected.has(u.id))
		else:
			view.render(u, alpha, t, selected.has(u.id))
	var base := training_base()
	for zv in zone_views:
		var z := sim.zones[zv.zone_id]
		zv.render(z, t, base == z, base_focused)
	_render_arrows()
	_render_rally(base)
	hud.refresh()


## Host/offline: computer players for AI seats, including players who left mid-game.
func _update_ais() -> void:
	if is_client or sim == null:
		return
	for slot in Net.roster:
		var p: Dictionary = Net.roster[slot]
		if p.ai and not ais.has(slot) and sim.players.has(slot):
			ais[slot] = AiPlayer.new(sim, slot, p.get("level", "normal"))
			if not p.name.begins_with("Computer"):
				toast("%s left. The computer takes over their army." % p.name.trim_suffix(" (left)"))


# ---------------------------------------------------------------- player actions

## Send a command as the local player: straight into the sim, or to the host.
func issue(cmd: Dictionary) -> void:
	cmd["player"] = local_player
	if is_client:
		Net.send_command(cmd)
	else:
		_pending.append(cmd)


func request_train(type: String) -> void:
	var base := training_base()
	if base != null:
		if sim.can_train(local_player, type, base):
			Audio.play("train")
		issue({"type": "train", "unit_type": type, "zone": base.id})


func select_units(ids: Array, additive: bool) -> void:
	if not additive:
		selected.clear()
	for id in ids:
		var u := sim.get_unit(id)
		if u != null and u.owner == local_player and u.is_deployed():
			selected[id] = true
	if not selected.is_empty():
		base_focused = false


# ---------------------------------------------------------------- control groups

func save_group(n: int) -> void:
	if selected.is_empty():
		groups.erase(n)
		toast("Group %d cleared" % n)
	else:
		groups[n] = selected.keys()
		toast("Group %d: %d units" % [n, selected.size()])


func add_selection_to_group(n: int) -> void:
	var members := group_members(n)
	for id in selected:
		if not members.has(id):
			members.append(id)
	if not members.is_empty():
		groups[n] = members


## Select group `n`; tapping the same number twice quickly also centres the camera on it.
func recall_group(n: int) -> void:
	var members := group_members(n)
	if members.is_empty():
		return
	var now := clock
	if _last_group == n and now - _last_group_time < DOUBLE_TAP:
		center_on_group(n)
	_last_group = n
	_last_group_time = now
	select_units(members, false)


## Living, on-the-map members of group `n` (the group forgets units that died).
func group_members(n: int) -> Array:
	var alive := []
	for id in groups.get(n, []):
		var u := sim.get_unit(id)
		if u != null:
			alive.append(id)
	if alive.is_empty():
		groups.erase(n)
	else:
		groups[n] = alive
	return alive


func center_on_group(n: int) -> void:
	var members := group_members(n)
	if members.is_empty():
		return
	var center := Vector2.ZERO
	for id in members:
		center += sim.get_unit(id).pos
	camera.look_at_point(center / members.size())


func stop_selected() -> void:
	if not selected.is_empty():
		issue({"type": "stop", "units": selected.keys()})


func clear_selection() -> void:
	selected.clear()
	base_focused = false


func focus_base(zone_id: int) -> void:
	var z := sim.get_zone(zone_id)
	if z == null or z.owner != local_player:
		return
	selected.clear()
	training_base_id = zone_id
	base_focused = true


func cycle_base() -> void:
	var mine := sim.zones_of(local_player)
	if mine.is_empty():
		return
	var i := mine.find(training_base())
	focus_base(mine[(i + 1) % mine.size()].id)
	camera.look_at_point(sim.get_zone(training_base_id).pos)


## The base that Q/W/E/R train at. Falls back to the front base if the chosen one was lost.
func training_base() -> SimZone:
	var z := sim.get_zone(training_base_id)
	if z == null or z.owner != local_player:
		z = sim.front_zone(local_player)
		training_base_id = z.id if z != null else -1
	return z


func toast(text: String) -> void:
	hud.toast(text)


func player_name(slot: int) -> String:
	return Net.roster[slot].name if Net.roster.has(slot) else "Neutral"


func leave_match() -> void:
	Net.back_to_menu()


func play_again() -> void:
	if Net.mode == Net.Mode.OFFLINE:
		get_tree().reload_current_scene()
	else:
		leave_match()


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
		unit_views.erase(u.id)
		if u.is_deployed():
			view.die()  # falls over, then removes itself
		else:
			view.queue_free()  # lost at sea with its boat
	if u.type == "hero" or u.type == "galleon":
		_shake_if_visible(u.pos, 0.5)


func _on_zone_captured(z: SimZone, player: int) -> void:
	Audio.play("capture", z.pos if player != local_player else null)
	FxRing.spawn(_match_root, z.pos, Palette.player_color(player, "light"), z.radius, 1.2)
	if player == local_player:
		toast("You captured %s" % z.name)
	elif not sim.are_enemies(player, local_player):
		toast("%s captured %s" % [player_name(player), z.name])
	else:
		toast("%s took %s" % [player_name(player), z.name])


func _on_zone_under_attack(z: SimZone, _attacker: int) -> void:
	if z.owner == local_player:
		toast("%s is under attack" % z.name)


func _on_bounty(player: int, amount: int, at: Vector2) -> void:
	if player == local_player:
		floating_text.append({"pos": at, "text": "+%d" % amount, "t": 0.0})
		Audio.play("coins", at)


## Toasts for regions changing hands, finished research and region reinforcements.
func _announce_changes() -> void:
	if _region_owners.size() != sim.map.regions.size():
		_region_owners.resize(sim.map.regions.size())
		_region_owners.fill(Simulation.NEUTRAL)
	for r in sim.map.regions.size():
		var now := sim.region_owner(r)
		var was := _region_owners[r]
		if now == was:
			continue
		_region_owners[r] = now
		var region: Dictionary = sim.map.regions[r]
		if now == local_player:
			toast("You hold all of %s: +%.1f gold/s and a free %s every turn!" % [region.name, region.bonus, UnitTypes.get_stats(region.support).name])
			Audio.play("capture")
		elif was == local_player:
			toast("You lost your hold on %s." % region.name)
		elif now != Simulation.NEUTRAL:
			toast("%s now holds all of %s." % [player_name(now), region.name])
	var mine: Dictionary = sim.research.get(local_player, {})
	for kind in mine:
		var lvl: int = mine[kind]
		if lvl > _seen_research.get(kind, 0):
			toast("%s %d researched." % [Simulation.RESEARCH[kind].name, lvl])
		_seen_research[kind] = lvl
	var turn := int(sim.time / sim.turn_time())
	if turn != _seen_turn:
		_seen_turn = turn
		var held := []
		for r in sim.map.regions.size():
			if sim.region_owner(r) == local_player:
				held.append(sim.map.regions[r].name)
		if not held.is_empty():
			toast("Turn %d: reinforcements from %s." % [turn + 1, ", ".join(held)])


## You have no countries and no units left, but other sides are still fighting.
func _check_defeat() -> void:
	if _defeat_shown or sim.winner != Simulation.NO_WINNER or sim.time < 2.0:
		return
	if not sim.zones_of(local_player).is_empty() or not sim.units_of(local_player).is_empty():
		return
	_defeat_shown = true
	clear_selection()
	attack_move_armed = false
	var allies := false
	for p in sim.players:
		if p != local_player and not sim.are_enemies(p, local_player) and (not sim.zones_of(p).is_empty() or not sim.units_of(p).is_empty()):
			allies = true
	Audio.play("death")
	hud.show_defeated(allies)


func spectate() -> void:
	spectating = true
	hud.show_spectating()
	if fog != null:
		fog.visible = false


## Whether the local player can see this unit (always, without fog of war).
func can_see(u: SimUnit) -> bool:
	if fog == null or spectating or sim.winner != Simulation.NO_WINNER:
		return true
	if u.owner != Simulation.NEUTRAL and not sim.are_enemies(u.owner, local_player):
		return true
	return fog.visible_at(u.pos)


## Send gold to an ally.
func send_tribute(to: int) -> void:
	var amount := mini(Simulation.TRIBUTE_STEP, int(sim.gold.get(local_player, 0.0)))
	if amount <= 0:
		return
	issue({"type": "tribute", "to": to, "amount": amount})
	toast("Sent %d gold to %s." % [amount, player_name(to)])
	Audio.play("coins")


func _on_game_over(winning_alliance: int) -> void:
	hud.show_end(winning_alliance == sim.alliance_of(local_player), Net.mode == Net.Mode.OFFLINE)


func _on_disconnected(reason: String) -> void:
	Net.set_meta("menu_message", reason)
	get_tree().change_scene_to_file(Net.MENU_SCENE)


# ---------------------------------------------------------------- effects

func _render_arrows() -> void:
	var live := {}
	for s in sim.shots:
		live[s.id] = true
		var arrow: Node3D = _arrows.get(s.id)
		if arrow == null:
			arrow = Node3D.new()
			if s.kind == "heal":
				Palette.part(arrow, Palette.sphere(0.35, 6), Palette.flat(Color("9dff8a"), 0.9), Vector3.ZERO, Vector3.ZERO, false)
			elif s.kind == "cannon":
				Palette.part(arrow, Palette.sphere(0.3, 6), Palette.mat(Color("2a2f34")), Vector3.ZERO)
			else:
				Palette.part(arrow, Palette.box(0.06, 0.06, 1.0), Palette.mat(Color("f3ead2")), Vector3.ZERO)
			arrow.set_meta("kind", s.kind)
			_match_root.add_child(arrow)
			_arrows[s.id] = arrow
		var p: float = minf(1.0, s.t / s.dur)
		arrow.visible = fog == null or spectating or fog.visible_at(s.from) or fog.visible_at(s.last)
		var here := _arc_point(s.from, s.last, p, s.kind == "cannon")
		var ahead := _arc_point(s.from, s.last, minf(1.0, p + 0.05), s.kind == "cannon")
		arrow.position = here
		if here.distance_to(ahead) > 0.01:
			arrow.look_at(ahead, Vector3.UP)
	for id in _arrows.keys():
		if not live.has(id):
			var arrow: Node3D = _arrows[id]
			_impact(arrow.get_meta("kind", "arrow"), arrow.position)
			arrow.queue_free()
			_arrows.erase(id)


## What a projectile does when it lands.
func _impact(kind: String, at: Vector3) -> void:
	match kind:
		"heal":
			Effects.heal(_match_root, Vector3(at.x, 0.0, at.z))
			Audio.play("heal", Vector2(at.x, at.z))
		"cannon":
			if sim.map.is_sea(Vector2(at.x, at.z)):
				Effects.splash(_match_root, at, 1.2)
			Effects.explosion(_match_root, at)
			_shake_if_visible(Vector2(at.x, at.z), 0.25)


func _shake_if_visible(p: Vector2, amount: float) -> void:
	var at := Vector3(p.x, 0, p.y)
	if not camera.is_position_behind(at) and get_viewport().get_visible_rect().has_point(camera.unproject_position(at)):
		camera.shake(amount)


func _arc_point(from: Vector2, to: Vector2, p: float, cannon := false) -> Vector3:
	var flat := from.lerp(to, p)
	var base := 0.4 if cannon else 1.2
	return Vector3(flat.x, base + sin(PI * p) * (2.5 if cannon else 1.6), flat.y)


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
