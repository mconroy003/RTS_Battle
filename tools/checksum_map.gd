extends SceneTree
## Prints a fingerprint of the generated map (land cells, per-country cell counts, ports).

func _init() -> void:
	var m := MapDef.for_players(8)
	var land := 0
	var counts := {}
	for i in m.land.size():
		land += m.land[i]
		if m.country[i] >= 0:
			counts[m.country[i]] = counts.get(m.country[i], 0) + 1
	print("land=%d countries=%d starts=%s" % [land, m.zones.size(), m.starts])
	for i in m.zones.size():
		print("  %s cells=%d port=%s" % [m.zones[i].name, counts.get(i, 0), m.zones[i].port_pos])
	quit()
