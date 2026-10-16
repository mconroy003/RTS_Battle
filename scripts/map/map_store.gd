class_name MapStore
extends RefCounted
## Saved maps from the Map Editor, kept as JSON files in user://maps/.
## An entry with empty "data" stands for the built-in world.

const DIR := "user://maps/"


## Every playable map: the built-in world first, then saved maps by name.
## [{"id": file name ("" for built-in), "name", "players", "data"}]
static func list() -> Array[Dictionary]:
	var out: Array[Dictionary] = [{"id": "", "name": MapDef.BUILTIN_NAME, "players": MapDef.max_players(), "data": {}}]
	var saved: Array[Dictionary] = []
	var dir := DirAccess.open(DIR)
	if dir != null:
		for file in dir.get_files():
			if file.ends_with(".json"):
				var data := load_map(file)
				if not data.is_empty():
					saved.append({"id": file, "name": str(data.get("name", file)), "players": MapDef.max_players(data), "data": data})
	saved.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.name.naturalnocasecmp_to(b.name) < 0)
	out.append_array(saved)
	return out


static func load_map(id: String) -> Dictionary:
	var f := FileAccess.open(DIR + id, FileAccess.READ)
	if f == null:
		return {}
	var parsed = JSON.parse_string(f.get_as_text())
	return parsed if parsed is Dictionary else {}


## Save under a file name made from the map's name. Returns the id (file name) or "".
static func save(data: Dictionary) -> String:
	DirAccess.make_dir_recursive_absolute(DIR)
	var id := file_name_for(str(data.get("name", "map")))
	var f := FileAccess.open(DIR + id, FileAccess.WRITE)
	if f == null:
		return ""
	f.store_string(JSON.stringify(data))
	return id


static func delete(id: String) -> void:
	if not id.is_empty():
		DirAccess.remove_absolute(DIR + id)


static func file_name_for(map_name: String) -> String:
	var safe := ""
	for ch in map_name.strip_edges().to_lower():
		safe += ch if ch.is_valid_identifier() or ch.is_valid_int() else "_"
	return (safe if not safe.is_empty() else "map") + ".json"
