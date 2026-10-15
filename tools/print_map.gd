extends SceneTree
## Prints the world map as text (land #, sea ., capitals A-O, ports *) for a quick check.

func _init() -> void:
	var t := Time.get_ticks_msec()
	var m := MapDef.for_players(8)
	print("grid built in %d ms" % (Time.get_ticks_msec() - t))
	var marks := {}
	for i in m.zones.size():
		var z: Dictionary = m.zones[i]
		marks[m.cell_of(z.pos) / 3] = char(65 + i)
		if z.port:
			marks[m.cell_of(z.port_pos) / 3] = "*"
		print("%s %-15s land=%s port=%s value=%.1f" % [char(65 + i), z.name, m.is_land(z.pos), str(z.port_pos) if z.port else "-", z.value])
	for y in range(0, m.rows, 3):
		var line := ""
		for x in range(0, m.cols, 3):
			var c := Vector2i(x, y) / 3
			line += marks.get(c, "#" if m.land[y * m.cols + x] == 1 else ".")
		print(line)
	quit()
