class_name UnitTypes
extends RefCounted
## Unit stats. All balance numbers live here.

const ORDER := ["infantry", "ranged", "heavy", "hero"]

const DATA := {
	"infantry": {
		"name": "Infantry", "cost": 50, "time": 4.0, "hp": 120.0, "dmg": 11.0, "range": 0.6,
		"cooldown": 0.9, "speed": 6.5, "radius": 0.9, "strong_vs": "ranged", "unique": false,
	},
	"ranged": {
		"name": "Archer", "cost": 60, "time": 5.0, "hp": 65.0, "dmg": 9.0, "range": 9.0,
		"cooldown": 1.2, "speed": 6.0, "radius": 0.8, "strong_vs": "heavy", "unique": false,
	},
	"heavy": {
		"name": "Heavy", "cost": 140, "time": 9.0, "hp": 320.0, "dmg": 24.0, "range": 0.8,
		"cooldown": 1.7, "speed": 4.2, "radius": 1.3, "strong_vs": "infantry", "unique": false,
	},
	"hero": {
		"name": "Hero", "cost": 350, "time": 14.0, "hp": 560.0, "dmg": 30.0, "range": 0.8,
		"cooldown": 0.9, "speed": 7.0, "radius": 1.1, "strong_vs": "", "unique": true,
	},
}

## Damage multiplier when attacking the type listed in "strong_vs".
const COUNTER_MULT := 1.5
## Allies within this radius of their hero deal extra damage.
const HERO_AURA_RADIUS := 8.0
const HERO_AURA_MULT := 1.2


static func get_stats(type: String) -> Dictionary:
	return DATA[type]
