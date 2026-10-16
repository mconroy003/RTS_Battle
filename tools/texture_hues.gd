extends SceneTree
## Prints which saturated colours each character texture uses (hue buckets), to find the
## accent colours we can repaint in team colours.

func _init() -> void:
	for model in ["Knight", "Barbarian", "Mage", "Rogue_Hooded"]:
		var root: Node = (load("res://assets/kaykit/adventurers/%s.glb" % model) as PackedScene).instantiate()
		var tex: Texture2D = null
		for mi in root.find_children("*", "MeshInstance3D", true, false):
			var m := (mi as MeshInstance3D).mesh.surface_get_material(0) as StandardMaterial3D
			if m != null and m.albedo_texture != null:
				tex = m.albedo_texture
				break
		var img := tex.get_image()
		img.decompress()
		var buckets := {}
		for y in range(0, img.get_height(), 2):
			for x in range(0, img.get_width(), 2):
				var c := img.get_pixel(x, y)
				if c.s < 0.3 or c.v < 0.2:
					continue
				var b := int(c.h * 24)
				buckets[b] = buckets.get(b, 0) + 1
		var keys := buckets.keys()
		keys.sort()
		var parts := []
		for k in keys:
			if buckets[k] > 20:
				parts.append("%d-%d deg: %d" % [k * 15, k * 15 + 15, buckets[k]])
		print("%s (%dx%d): %s" % [model, img.get_width(), img.get_height(), ", ".join(parts)])
		root.free()
	quit()
