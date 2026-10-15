@tool
class_name UnitModels
extends RefCounted
## Placeholder low-poly models built from primitives. Models face +Z.
## Swap these for real assets later; UnitView only needs `body` and `weapon` nodes.

const WOOD := Color("7a5230")
const METAL := Color("b9c1c8")
const DARK_METAL := Color("7d858c")
const SKIN := Color("e0b08a")


static func build(body: Node3D, weapon: Node3D, type: String, team: int) -> void:
	var main := Palette.mat(Palette.player_color(team))
	var dark := Palette.mat(Palette.player_color(team, "dark"))
	var wood := Palette.mat(WOOD)
	var metal := Palette.mat(METAL)
	var dmetal := Palette.mat(DARK_METAL)
	var skin := Palette.mat(SKIN)
	var gold := Palette.mat(Palette.GOLD, Color("5a3d00"))
	match type:
		"infantry":
			Palette.part(body, Palette.box(0.55, 0.6, 0.35), dark, Vector3(0, 0.3, 0))
			Palette.part(body, Palette.cylinder(0.36, 0.44, 0.8, 7), main, Vector3(0, 0.95, 0))
			Palette.part(body, Palette.sphere(0.27), skin, Vector3(0, 1.55, 0))
			Palette.part(body, Palette.sphere(0.31, 8, true), metal, Vector3(0, 1.6, 0))
			Palette.part(body, Palette.box(0.12, 0.8, 0.62), dark, Vector3(-0.5, 1.0, 0.15))
			weapon.position = Vector3(0.5, 1.0, 0.05)
			Palette.part(weapon, Palette.box(0.08, 0.08, 1.0), metal, Vector3(0, 0.05, 0.5))
			Palette.part(weapon, Palette.box(0.3, 0.08, 0.08), wood, Vector3(0, 0.05, 0))
		"ranged":
			Palette.part(body, Palette.box(0.45, 0.6, 0.3), dark, Vector3(0, 0.3, 0))
			Palette.part(body, Palette.cylinder(0.3, 0.38, 0.75, 6), main, Vector3(0, 0.92, 0))
			Palette.part(body, Palette.sphere(0.25), skin, Vector3(0, 1.48, 0))
			Palette.part(body, Palette.cylinder(0.0, 0.33, 0.55, 6), dark, Vector3(0, 1.72, -0.03))
			Palette.part(body, Palette.cylinder(0.11, 0.11, 0.65, 6), wood, Vector3(0.12, 1.1, -0.35), Vector3(0.3, 0, 0))
			# Bow: three angled staves curving forward.
			weapon.position = Vector3(0.1, 1.05, 0.3)
			Palette.part(weapon, Palette.box(0.06, 0.5, 0.06), wood, Vector3(0, 0, 0.12))
			Palette.part(weapon, Palette.box(0.06, 0.45, 0.06), wood, Vector3(0, 0.42, 0), Vector3(-0.6, 0, 0))
			Palette.part(weapon, Palette.box(0.06, 0.45, 0.06), wood, Vector3(0, -0.42, 0), Vector3(0.6, 0, 0))
		"heavy":
			Palette.part(body, Palette.box(0.85, 0.65, 0.55), dark, Vector3(0, 0.33, 0))
			Palette.part(body, Palette.box(1.2, 0.95, 0.8), metal, Vector3(0, 1.1, 0))
			Palette.part(body, Palette.box(0.8, 0.75, 0.84), main, Vector3(0, 1.05, 0))
			Palette.part(body, Palette.sphere(0.32, 6), main, Vector3(-0.68, 1.5, 0))
			Palette.part(body, Palette.sphere(0.32, 6), main, Vector3(0.68, 1.5, 0))
			Palette.part(body, Palette.box(0.55, 0.55, 0.55), dmetal, Vector3(0, 1.85, 0))
			Palette.part(body, Palette.box(0.4, 0.06, 0.05), Palette.mat(Color("2a2f34")), Vector3(0, 1.9, 0.28))
			weapon.position = Vector3(0.85, 1.1, 0.1)
			Palette.part(weapon, Palette.box(0.1, 0.1, 1.4), wood, Vector3(0, 0, 0.6))
			Palette.part(weapon, Palette.box(0.55, 0.4, 0.4), dmetal, Vector3(0, 0, 1.25))
		"hero":
			Palette.part(body, Palette.box(0.6, 0.7, 0.4), dark, Vector3(0, 0.35, 0))
			Palette.part(body, Palette.cylinder(0.42, 0.5, 1.0, 8), main, Vector3(0, 1.15, 0))
			Palette.part(body, Palette.box(0.6, 0.5, 0.15), gold, Vector3(0, 1.3, 0.38))
			Palette.part(body, Palette.sphere(0.3), skin, Vector3(0, 1.9, 0))
			Palette.part(body, Palette.box(1.0, 1.5, 0.06), dark, Vector3(0, 1.05, -0.45), Vector3(0.18, 0, 0))
			Palette.part(body, Palette.ring(0.2, 0.3, 10), gold, Vector3(0, 2.12, 0))
			for i in 5:
				var a := TAU * i / 5.0
				Palette.part(body, Palette.cylinder(0.0, 0.07, 0.22, 4), gold, Vector3(cos(a) * 0.25, 2.25, sin(a) * 0.25))
			weapon.position = Vector3(0.55, 1.15, 0.1)
			Palette.part(weapon, Palette.box(0.1, 0.1, 1.5), Palette.mat(Color("fff6d0"), Color("b08a20")), Vector3(0, 0.05, 0.75))
			Palette.part(weapon, Palette.box(0.4, 0.1, 0.1), gold, Vector3(0, 0.05, 0))
		"sloop":
			var hull := Palette.mat(Color("6b4a2c"))
			var sail := Palette.mat(Color("efe6d0"))
			Palette.part(body, Palette.box(1.3, 0.6, 3.4), hull, Vector3(0, 0.2, 0))
			Palette.part(body, Palette.cylinder(0.0, 0.65, 1.0, 4), hull, Vector3(0, 0.2, 2.1), Vector3(PI / 2, PI / 4, 0))
			Palette.part(body, Palette.box(1.1, 0.08, 3.0), Palette.mat(WOOD), Vector3(0, 0.52, 0))
			Palette.part(body, Palette.cylinder(0.07, 0.07, 3.2, 5), Palette.mat(WOOD), Vector3(0, 2.1, 0.2))
			Palette.part(body, Palette.box(0.05, 2.0, 1.6), sail, Vector3(0.05, 2.2, -0.3))
			Palette.part(body, Palette.box(0.06, 0.5, 0.8), main, Vector3(0.05, 3.5, 0.2))
			weapon.position = Vector3(0, 0.6, -1.2)
		"galleon":
			var hull := Palette.mat(Color("553821"))
			var sail := Palette.mat(Color("efe6d0"))
			Palette.part(body, Palette.box(2.1, 1.0, 4.8), hull, Vector3(0, 0.35, 0))
			Palette.part(body, Palette.cylinder(0.0, 1.05, 1.4, 4), hull, Vector3(0, 0.35, 3.0), Vector3(PI / 2, PI / 4, 0))
			Palette.part(body, Palette.box(2.0, 1.0, 1.4), hull, Vector3(0, 1.2, -1.8))
			Palette.part(body, Palette.box(1.9, 0.1, 4.4), Palette.mat(WOOD), Vector3(0, 0.88, 0))
			Palette.part(body, Palette.box(2.15, 0.25, 4.85), main, Vector3(0, 0.75, 0))
			for z in [0.9, -0.4]:
				Palette.part(body, Palette.cylinder(0.09, 0.09, 4.2, 5), Palette.mat(WOOD), Vector3(0, 2.9, z))
				Palette.part(body, Palette.box(2.4, 1.6, 0.06), sail, Vector3(0, 3.2, z + 0.1))
				Palette.part(body, Palette.box(1.6, 0.5, 0.07), main, Vector3(0, 4.4, z + 0.1))
			for side in [-1.0, 1.0]:
				for z in [-0.8, 0.4, 1.6]:
					Palette.part(body, Palette.cylinder(0.12, 0.12, 0.6, 6), Palette.mat(Color("2a2f34")), Vector3(side * 1.15, 0.6, z), Vector3(0, 0, PI / 2))
			weapon.position = Vector3(0, 0.6, -1.2)
