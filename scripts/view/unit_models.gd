@tool
class_name UnitModels
extends RefCounted
## Low-poly models built from flat-shaded primitives, facing +Z.
## People share one rig (hips, torso, head, arms, legs as separate pivots) so UnitView can
## animate walking, attacking, bow drawing, healing and dying by rotating the pivots.
## build() returns the rig: {"kind", "hips", "head", "l_arm", "r_arm", "l_leg", "r_leg",
## "weapon", "glow"}; boats return {"kind": "boat"}.

const WOOD := Color("7a5230")
const LEATHER := Color("6b4a2c")
const METAL := Color("b9c1c8")
const DARK_METAL := Color("6f777e")
const SKIN := Color("e0b08a")
const CLOTH := Color("e9e1cc")
const TROUSERS := Color("4a4038")
const GOLD := Color("e6b64c")

## Imported characters (KayKit Adventurers, CC0). For each unit type: the model, which of
## its built-in weapon meshes to show (all others are hidden), the cape to paint in the
## team colour, and the animations to use.
const ASSET_DIR := "res://assets/kaykit/adventurers/"
const ASSETS := {
	"infantry": {"model": "Knight", "show": ["1H_Sword", "Round_Shield", "Knight_Helmet"], "cape": "Knight_Cape", "accent": [315, 358],
		"idle": "Idle", "move": "Running_A", "attack": "1H_Melee_Attack_Chop", "scale": 0.8},
	"heavy": {"model": "Barbarian", "show": ["2H_Axe", "Barbarian_Hat"], "cape": "Barbarian_Cape", "accent": [188, 216],
		"idle": "2H_Melee_Idle", "move": "Walking_A", "attack": "2H_Melee_Attack_Chop", "scale": 0.95},
	"ranged": {"model": "Rogue_Hooded", "show": ["2H_Crossbow"], "cape": "Rogue_Cape", "accent": [145, 196],
		"idle": "Idle", "move": "Running_A", "attack": "2H_Ranged_Shoot", "scale": 0.78},
	"healer": {"model": "Mage", "show": ["2H_Staff", "Mage_Hat"], "cape": "Mage_Cape", "accent": [232, 262],
		"idle": "Idle", "move": "Walking_A", "attack": "Spellcast_Shoot", "scale": 0.78},
	"hero": {"model": "Knight", "show": ["2H_Sword", "Knight_Helmet"], "cape": "Knight_Cape", "accent": [315, 358],
		"idle": "2H_Melee_Idle", "move": "Running_A", "attack": "2H_Melee_Attack_Slice", "scale": 0.95},
}
## Imported ships (Kenney Pirate Kit, CC0): model, size, and which parts fly the team colour.
const SHIPS := {
	"sloop": {"path": "res://assets/kenney/ships/ship-small.glb", "scale": 0.42, "team": ["flag-a", "flag-b"]},
	"galleon": {"path": "res://assets/kenney/ships/ship-large.glb", "scale": 0.42, "team": ["flag-a", "flag-b", "flag-c"]},
}
const ASSET_ATTACHMENTS := ["handslot_l", "handslot_r", "head", "chest"]
const RECOLOR_SHADER := preload("res://shaders/team_recolor.gdshader")
static var _recolor_mats := {}  # "model|accent|colour" -> ShaderMaterial


## Instance the imported character for `type` under `body`, with the team-coloured cape.
## Returns {"kind": "asset", "anim": AnimationPlayer, "def": {...}} or {} if none exists.
static func build_asset(body: Node3D, type: String, team: int) -> Dictionary:
	if SHIPS.has(type):
		return _build_ship(body, type, team)
	if not ASSETS.has(type):
		return {}
	var def: Dictionary = ASSETS[type]
	var scene := load(ASSET_DIR + def.model + ".glb") as PackedScene
	if scene == null:
		return {}
	var model := scene.instantiate() as Node3D
	model.scale = Vector3.ONE * def.scale
	body.add_child(model)
	for slot_name in ASSET_ATTACHMENTS:
		for slot in model.find_children(slot_name, "BoneAttachment3D", true, false):
			for item in slot.get_children():
				item.visible = def.show.has(str(item.name))
	# Repaint the accent colour in the team colour (shader), and the cape solid team colour.
	for mi in model.find_children("*", "MeshInstance3D", true, false):
		var src := (mi as MeshInstance3D).mesh.surface_get_material(0) as BaseMaterial3D
		if src != null and src.albedo_texture != null:
			(mi as MeshInstance3D).material_override = _recolor(def, src.albedo_texture, team)
	for cape in model.find_children(def.cape, "MeshInstance3D", true, false):
		(cape as MeshInstance3D).material_override = Palette.mat(Palette.player_color(team))
	var anim := model.find_child("AnimationPlayer", true, false) as AnimationPlayer
	for loop_name in [def.idle, def.move]:
		if anim.has_animation(loop_name):
			anim.get_animation(loop_name).loop_mode = Animation.LOOP_LINEAR
	anim.play(def.idle)
	return {"kind": "asset", "anim": anim, "def": def}


static func _recolor(def: Dictionary, tex: Texture2D, team: int) -> ShaderMaterial:
	var color := Palette.player_color(team)
	var key := "%s|%s|%s" % [def.model, def.accent, color.to_html()]
	if not _recolor_mats.has(key):
		var m := ShaderMaterial.new()
		m.shader = RECOLOR_SHADER
		m.set_shader_parameter("albedo_tex", tex)
		m.set_shader_parameter("team_color", color)
		m.set_shader_parameter("hue_min", def.accent[0] / 360.0)
		m.set_shader_parameter("hue_max", def.accent[1] / 360.0)
		_recolor_mats[key] = m
	return _recolor_mats[key]


static func _build_ship(body: Node3D, type: String, team: int) -> Dictionary:
	var def: Dictionary = SHIPS[type]
	var scene := load(def.path) as PackedScene
	if scene == null:
		return {}
	var ship := scene.instantiate() as Node3D
	ship.scale = Vector3.ONE * def.scale
	ship.position.y = -0.25
	body.add_child(ship)
	for part_name in def.team:
		for part in ship.find_children(part_name, "MeshInstance3D", true, false):
			(part as MeshInstance3D).material_override = Palette.mat(Palette.player_color(team))
	return {"kind": "boat"}


## Rig proportions (unit height is about 2 before per-type scaling).
const HIP_Y := 0.95
const SHOULDER := Vector3(0.36, 0.6, 0.0)
const ARM_LEN := 0.55


static func build(body: Node3D, type: String, team: int) -> Dictionary:
	var c := {
		"main": Palette.mat(Palette.player_color(team)),
		"dark": Palette.mat(Palette.player_color(team, "dark")),
		"light": Palette.mat(Palette.player_color(team, "light")),
		"wood": Palette.mat(WOOD), "leather": Palette.mat(LEATHER), "metal": Palette.mat(METAL),
		"dmetal": Palette.mat(DARK_METAL), "skin": Palette.mat(SKIN), "cloth": Palette.mat(CLOTH),
		"trousers": Palette.mat(TROUSERS), "gold": Palette.mat(GOLD, Color("5a3d00")),
	}
	match type:
		"sloop":
			_sloop(body, c)
			return {"kind": "boat"}
		"galleon":
			_galleon(body, c)
			return {"kind": "boat"}
	var rig := _person(body, c)
	match type:
		"infantry": _infantry(rig, c)
		"ranged": _archer(rig, c)
		"heavy": _heavy(rig, c)
		"healer": _healer(rig, c)
		"hero": _hero(rig, c)
	return rig


## The shared humanoid: legs and arms hang from pivots so they can swing.
static func _person(body: Node3D, c: Dictionary) -> Dictionary:
	var hips := Node3D.new()
	hips.position.y = HIP_Y
	body.add_child(hips)
	var rig := {"kind": "melee", "hips": hips, "glow": null}
	for side in [-1, 1]:
		var leg := Node3D.new()
		leg.position = Vector3(0.14 * side, 0, 0)
		hips.add_child(leg)
		Palette.part(leg, Palette.box(0.17, 0.62, 0.2), c.trousers, Vector3(0, -0.31, 0))
		Palette.part(leg, Palette.box(0.19, 0.2, 0.3), c.leather, Vector3(0, -0.62, 0.04))
		rig["l_leg" if side < 0 else "r_leg"] = leg
		var arm := Node3D.new()
		arm.position = Vector3(SHOULDER.x * side, SHOULDER.y, 0)
		hips.add_child(arm)
		Palette.part(arm, Palette.box(0.13, ARM_LEN, 0.14), c.cloth, Vector3(0, -ARM_LEN / 2.0, 0))
		Palette.part(arm, Palette.sphere(0.075, 5), c.skin, Vector3(0, -ARM_LEN, 0))
		rig["l_arm" if side < 0 else "r_arm"] = arm
	var head := Node3D.new()
	head.position.y = 0.82
	hips.add_child(head)
	Palette.part(head, Palette.sphere(0.18, 7), c.skin, Vector3(0, 0.08, 0))
	rig.head = head
	return rig


## Something held in a hand, pointing forward when the arm hangs down.
static func _hand(arm: Node3D) -> Node3D:
	var grip := Node3D.new()
	grip.position.y = -ARM_LEN
	grip.rotation.x = 0.0
	arm.add_child(grip)
	return grip


static func _sleeves(rig: Dictionary, mat: Material) -> void:
	for a in [rig.l_arm, rig.r_arm]:
		(a.get_child(0) as MeshInstance3D).material_override = mat


static func _infantry(rig: Dictionary, c: Dictionary) -> void:
	var hips: Node3D = rig.hips
	Palette.part(hips, Palette.cylinder(0.3, 0.26, 0.66, 8), c.metal, Vector3(0, 0.33, 0))  # mail shirt
	Palette.part(hips, Palette.box(0.5, 0.6, 0.06), c.main, Vector3(0, 0.3, 0.27))  # tabard front
	Palette.part(hips, Palette.box(0.5, 0.6, 0.06), c.main, Vector3(0, 0.3, -0.27))
	Palette.part(hips, Palette.box(0.56, 0.07, 0.56), c.leather, Vector3(0, 0.02, 0))  # belt
	_sleeves(rig, c.metal)
	Palette.part(rig.head, Palette.sphere(0.21, 7, true), c.metal, Vector3(0, 0.12, 0))  # helmet
	Palette.part(rig.head, Palette.box(0.04, 0.16, 0.04), c.metal, Vector3(0, 0.06, 0.19))  # nose guard
	var shield := _hand(rig.l_arm)
	shield.position.x = -0.1
	Palette.part(shield, Palette.box(0.07, 0.72, 0.48), c.dmetal, Vector3(-0.04, 0.12, 0.1))
	Palette.part(shield, Palette.box(0.08, 0.64, 0.4), c.main, Vector3(-0.05, 0.12, 0.1))
	Palette.part(shield, Palette.box(0.09, 0.3, 0.08), c.light, Vector3(-0.06, 0.15, 0.1))
	var sword := _hand(rig.r_arm)
	Palette.part(sword, Palette.box(0.05, 0.05, 0.22), c.leather, Vector3(0, 0, 0.02))
	Palette.part(sword, Palette.box(0.3, 0.05, 0.05), c.dmetal, Vector3(0, 0, 0.14))
	Palette.part(sword, Palette.box(0.07, 0.03, 0.85), c.metal, Vector3(0, 0, 0.58))
	rig.weapon = sword


static func _archer(rig: Dictionary, c: Dictionary) -> void:
	rig.kind = "bow"
	var hips: Node3D = rig.hips
	Palette.part(hips, Palette.cylinder(0.27, 0.24, 0.64, 7), c.leather, Vector3(0, 0.32, 0))
	Palette.part(hips, Palette.box(0.46, 0.7, 0.05), c.main, Vector3(0, 0.25, -0.25))  # cloak
	Palette.part(hips, Palette.box(0.5, 0.06, 0.5), c.dark, Vector3(0, 0.02, 0))
	_sleeves(rig, c.dark)
	Palette.part(rig.head, Palette.cylinder(0.0, 0.25, 0.42, 6), c.dark, Vector3(0, 0.26, -0.02))  # hood
	var quiver := Palette.part(hips, Palette.cylinder(0.09, 0.08, 0.55, 6), c.leather, Vector3(0.12, 0.45, -0.3), Vector3(0.35, 0, 0.2))
	for i in 3:
		Palette.part(quiver, Palette.box(0.03, 0.12, 0.03), c.cloth, Vector3(-0.03 + 0.03 * i, 0.33, 0))
	var bow := _hand(rig.l_arm)
	for seg in [[0.0, 0.0], [0.38, 0.55], [-0.38, -0.55]]:
		Palette.part(bow, Palette.box(0.05, 0.42, 0.05), c.wood, Vector3(0, seg[0], 0.08 - absf(seg[0]) * 0.18), Vector3(seg[1], 0, 0))
	rig.weapon = bow


static func _heavy(rig: Dictionary, c: Dictionary) -> void:
	rig.kind = "twohand"
	var hips: Node3D = rig.hips
	Palette.part(hips, Palette.box(0.64, 0.7, 0.44), c.metal, Vector3(0, 0.34, 0))  # breastplate
	Palette.part(hips, Palette.box(0.5, 0.5, 0.46), c.main, Vector3(0, 0.22, 0))  # surcoat
	for side in [-1, 1]:
		Palette.part(hips, Palette.sphere(0.2, 6), c.metal, Vector3(0.38 * side, 0.62, 0))
		Palette.part(hips, Palette.box(0.2, 0.42, 0.24), c.dmetal, Vector3(0.14 * side, -0.25, 0))  # tassets
	_sleeves(rig, c.metal)
	Palette.part(rig.head, Palette.cylinder(0.21, 0.23, 0.42, 6), c.dmetal, Vector3(0, 0.1, 0))  # great helm
	Palette.part(rig.head, Palette.box(0.3, 0.04, 0.05), Palette.mat(Color("1c1f22")), Vector3(0, 0.14, 0.21))
	Palette.part(rig.head, Palette.cylinder(0.0, 0.08, 0.2, 4), c.main, Vector3(0, 0.38, 0))  # crest
	var maul := _hand(rig.r_arm)
	maul.position.x = -0.18
	Palette.part(maul, Palette.box(0.07, 0.07, 1.25), c.wood, Vector3(0, 0, 0.45))
	Palette.part(maul, Palette.box(0.3, 0.3, 0.42), c.dmetal, Vector3(0, 0, 1.05))
	rig.weapon = maul


static func _healer(rig: Dictionary, c: Dictionary) -> void:
	rig.kind = "staff"
	var hips: Node3D = rig.hips
	Palette.part(hips, Palette.cylinder(0.25, 0.42, 1.15, 8), c.cloth, Vector3(0, -0.12, 0))  # robe
	Palette.part(hips, Palette.box(0.12, 0.9, 0.5), c.main, Vector3(0.12, 0.1, 0), Vector3(0, 0, 0.5))  # sash
	_sleeves(rig, c.cloth)
	Palette.part(rig.head, Palette.cylinder(0.05, 0.24, 0.36, 6), c.cloth, Vector3(0, 0.2, -0.03))  # hood
	Palette.part(hips, Palette.box(0.18, 0.2, 0.1), c.leather, Vector3(-0.25, -0.05, 0.2))  # satchel
	var staff := _hand(rig.r_arm)
	Palette.part(staff, Palette.cylinder(0.035, 0.04, 1.7, 5), c.wood, Vector3(0, 0.35, 0.1))
	rig.glow = Palette.part(staff, Palette.sphere(0.13, 6), Palette.mat(Color("d9ffd0"), Color("5cff6a")), Vector3(0, 1.25, 0.1), Vector3.ZERO, false)
	rig.weapon = staff


static func _hero(rig: Dictionary, c: Dictionary) -> void:
	var hips: Node3D = rig.hips
	Palette.part(hips, Palette.box(0.6, 0.68, 0.42), c.metal, Vector3(0, 0.34, 0))
	Palette.part(hips, Palette.box(0.48, 0.55, 0.44), c.main, Vector3(0, 0.25, 0))
	Palette.part(hips, Palette.box(0.5, 0.08, 0.46), c.gold, Vector3(0, 0.55, 0))
	for side in [-1, 1]:
		Palette.part(hips, Palette.sphere(0.2, 6), c.gold, Vector3(0.37 * side, 0.62, 0))
	Palette.part(hips, Palette.box(0.62, 1.15, 0.05), c.dark, Vector3(0, 0.05, -0.28), Vector3(0.12, 0, 0))  # cape
	_sleeves(rig, c.metal)
	Palette.part(rig.head, Palette.cylinder(0.21, 0.21, 0.08, 10), c.gold, Vector3(0, 0.27, 0))  # crown band
	for i in 5:
		var a := TAU * i / 5.0
		Palette.part(rig.head, Palette.cylinder(0.0, 0.05, 0.16, 4), c.gold, Vector3(cos(a) * 0.19, 0.38, sin(a) * 0.19))
	var shield := _hand(rig.l_arm)
	shield.position.x = -0.1
	Palette.part(shield, Palette.cylinder(0.34, 0.34, 0.07, 8), c.gold, Vector3(-0.05, 0.1, 0.1), Vector3(0, 0, PI / 2))
	Palette.part(shield, Palette.cylinder(0.29, 0.29, 0.08, 8), c.main, Vector3(-0.06, 0.1, 0.1), Vector3(0, 0, PI / 2))
	var sword := _hand(rig.r_arm)
	Palette.part(sword, Palette.box(0.05, 0.05, 0.25), c.leather, Vector3(0, 0, 0.02))
	Palette.part(sword, Palette.box(0.38, 0.06, 0.06), c.gold, Vector3(0, 0, 0.16))
	Palette.part(sword, Palette.box(0.08, 0.03, 1.1), Palette.mat(Color("eef2f6"), Color("3a4a5a")), Vector3(0, 0, 0.72))
	rig.weapon = sword


static func _hull(body: Node3D, length: float, width: float, height: float, mat: Material) -> void:
	Palette.part(body, Palette.box(width, height, length), mat, Vector3(0, height / 2.0 - 0.2, 0))
	Palette.part(body, Palette.wedge(width, length * 0.3, height), mat, Vector3(0, height / 2.0 - 0.2, length / 2.0 + length * 0.15), Vector3(PI / 2, 0, 0))


static func _sloop(body: Node3D, c: Dictionary) -> void:
	var hull := Palette.mat(Color("6b4a2c"))
	_hull(body, 3.0, 1.3, 0.7, hull)
	Palette.part(body, Palette.box(1.15, 0.08, 2.8), c.wood, Vector3(0, 0.52, 0))
	Palette.part(body, Palette.box(1.35, 0.12, 3.05), c.main, Vector3(0, 0.38, 0))  # painted stripe
	Palette.part(body, Palette.cylinder(0.07, 0.08, 3.2, 5), c.wood, Vector3(0, 2.1, 0.2))
	Palette.part(body, Palette.box(0.05, 1.9, 1.5), Palette.mat(Color("efe6d0")), Vector3(0.04, 2.15, -0.3))
	Palette.part(body, Palette.box(0.06, 0.5, 0.8), c.main, Vector3(0.04, 3.5, 0.55))  # pennant


static func _galleon(body: Node3D, c: Dictionary) -> void:
	var hull := Palette.mat(Color("553821"))
	_hull(body, 4.6, 2.1, 1.1, hull)
	Palette.part(body, Palette.box(2.0, 1.0, 1.4), hull, Vector3(0, 1.15, -1.7))  # stern castle
	Palette.part(body, Palette.box(1.6, 0.6, 0.9), hull, Vector3(0, 0.95, 1.9))  # fore castle
	Palette.part(body, Palette.box(1.9, 0.1, 4.4), c.wood, Vector3(0, 0.88, 0))
	Palette.part(body, Palette.box(2.15, 0.22, 4.7), c.main, Vector3(0, 0.6, 0))
	for z in [0.9, -0.4]:
		Palette.part(body, Palette.cylinder(0.09, 0.1, 4.4, 5), c.wood, Vector3(0, 3.0, z))
		Palette.part(body, Palette.box(2.4, 1.7, 0.06), Palette.mat(Color("efe6d0")), Vector3(0, 3.2, z + 0.1))
		Palette.part(body, Palette.box(1.7, 0.45, 0.07), c.main, Vector3(0, 4.35, z + 0.1))
	for side in [-1.0, 1.0]:
		for z in [-0.8, 0.4, 1.4]:
			Palette.part(body, Palette.cylinder(0.12, 0.13, 0.65, 6), Palette.mat(Color("2a2f34")), Vector3(side * 1.15, 0.62, z), Vector3(0, 0, PI / 2))
