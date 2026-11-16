class_name UnitTypes
extends RefCounted
## Unit stats. All balance numbers live here.

## Index order matters: snapshots send units as an index into this list.
const ORDER := ["infantry", "ranged", "heavy", "hero", "sloop", "galleon", "healer"]
## Land units in training-button order.
const LAND_ORDER := ["infantry", "ranged", "heavy", "healer", "hero"]
const NAVAL_ORDER := ["sloop", "galleon"]

const DATA := {
	"infantry": {
		"name": "Infantry", "cost": 50, "time": 3.0, "hp": 120.0, "dmg": 18.0, "range": 0.6,
		"cooldown": 0.9, "speed": 6.5, "radius": 0.9, "strong_vs": "ranged", "unique": false,
		"naval": false, "capacity": 0,
	},
	"ranged": {
		"name": "Archer", "cost": 60, "time": 4.0, "hp": 65.0, "dmg": 14.0, "range": 9.0,
		"cooldown": 1.2, "speed": 6.0, "radius": 0.8, "strong_vs": "heavy", "unique": false,
		"naval": false, "capacity": 0,
	},
	"heavy": {
		"name": "Heavy", "cost": 115, "time": 6.5, "hp": 340.0, "dmg": 38.0, "range": 0.8,
		"cooldown": 1.7, "speed": 4.2, "radius": 1.3, "strong_vs": "infantry", "unique": false,
		"naval": false, "capacity": 0,
	},
	# Heals the most-wounded ally in range; never attacks.
	"healer": {
		"name": "Healer", "cost": 70, "time": 4.0, "hp": 75.0, "dmg": 0.0, "range": 0.0,
		"cooldown": 1.4, "speed": 6.2, "radius": 0.8, "strong_vs": "", "unique": false,
		"naval": false, "capacity": 0, "heal": 16.0, "heal_range": 7.0,
	},
	"hero": {
		"name": "Hero", "cost": 350, "time": 11.0, "hp": 560.0, "dmg": 48.0, "range": 0.8,
		"cooldown": 0.9, "speed": 7.0, "radius": 1.1, "strong_vs": "", "unique": true,
		"naval": false, "capacity": 0,
	},
	# Boats are built at ports. Sloops only carry troops (and use no supply); galleons also
	# sink other boats.
	"sloop": {
		"name": "Sloop", "cost": 80, "time": 5.0, "hp": 160.0, "dmg": 0.0, "range": 0.0,
		"cooldown": 1.0, "speed": 11.0, "radius": 1.5, "strong_vs": "", "unique": false,
		"naval": true, "capacity": 5, "supply": 0,
	},
	"galleon": {
		"name": "Galleon", "cost": 220, "time": 11.0, "hp": 650.0, "dmg": 48.0, "range": 11.0,
		"cooldown": 2.0, "speed": 6.0, "radius": 2.2, "strong_vs": "", "unique": false,
		"naval": true, "capacity": 10,
	},
}

## Range from which a land unit counts as "ranged" (can shoot at boats near the shore).
const RANGED_MIN := 5.0

## Damage multiplier when attacking the type listed in "strong_vs".
const COUNTER_MULT := 1.5
## Allies within this radius of their hero deal extra damage.
const HERO_AURA_RADIUS := 8.0
const HERO_AURA_MULT := 1.2


static func get_stats(type: String) -> Dictionary:
	return DATA[type]


## Who can hit whom: galleons only fight boats; melee can't reach boats; sloops never attack.
static func can_attack(attacker: Dictionary, target: Dictionary) -> bool:
	if attacker.dmg <= 0.0:
		return false
	if attacker.naval:
		return target.naval
	if target.naval:
		return attacker.range >= RANGED_MIN
	return true
