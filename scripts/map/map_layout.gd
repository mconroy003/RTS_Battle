@tool
class_name MapLayout
extends Node3D
## Root of an editable map scene (res://maps/world.tscn). Its children are Continent nodes,
## each holding LandBlob / LandBridge shapes and Country capitals. The game reads the map
## from this scene (see MapDef.from_layout).
##
## In the editor it draws a live preview of the generated terrain, borders, ports and
## country names, rebuilt shortly after any change. Problems show as a warning icon on
## this node and in the Output panel.

## Playable area in map units (X by Z). The world starts at (0, 0).
@export var map_size := Vector2(240, 150):
	set(v):
		map_size = v
		request_rebuild(self)
## Rebuild the preview automatically after edits. Turn off if editing feels slow.
@export var auto_rebuild := true
## Show trees and rocks in the preview (slower to rebuild).
@export var show_scenery := false:
	set(v):
		show_scenery = v
		request_rebuild(self)
@export_tool_button("Rebuild preview", "Reload") var rebuild_action := rebuild

const COUNTRY_COLORS := [
	Color("e07a5f"), Color("81b29a"), Color("f2cc8f"), Color("6d9dc5"), Color("b388c9"),
	Color("e9a3b0"), Color("9cc5a1"), Color("d4a373"),
]

var _preview: Node3D
var _ticket := 0
var _warnings := PackedStringArray()


## Ask the MapLayout above `node` to rebuild its preview soon (editor only).
static func request_rebuild(node: Node) -> void:
	if not Engine.is_editor_hint() or node == null or not node.is_inside_tree():
		return
	var n := node
	while n != null and not (n is MapLayout):
		n = n.get_parent()
	if n != null:
		(n as MapLayout)._schedule()


func _ready() -> void:
	if Engine.is_editor_hint():
		rebuild()


func _schedule() -> void:
	if not auto_rebuild:
		return
	_ticket += 1
	var mine := _ticket
	await get_tree().create_timer(0.5).timeout
	if mine == _ticket and is_inside_tree():
		rebuild()


func rebuild() -> void:
	if not is_inside_tree():
		return
	if _preview != null:
		_preview.free()
	_preview = Node3D.new()
	_preview.name = "Preview"
	add_child(_preview, false, Node.INTERNAL_MODE_BACK)
	var started := Time.get_ticks_msec()
	var map := MapDef.from_layout(self)
	WorldBuilder.build_terrain(_preview, map, show_scenery)
	_draw_countries(map)
	_warnings = map.validate()
	update_configuration_warnings()
	for w in _warnings:
		push_warning("Map: " + w)
	print("Map preview rebuilt in %d ms (%d countries, %d starts)" % [Time.get_ticks_msec() - started, map.zones.size(), map.all_starts.size()])


func _get_configuration_warnings() -> PackedStringArray:
	return _warnings


## Colour each country and label it with its name, value, tier, start seat and port.
func _draw_countries(map: MapDef) -> void:
	var tints := WorldBuilder.country_tint_meshes(map)
	for i in map.zones.size():
		var z: Dictionary = map.zones[i]
		var tint := MeshInstance3D.new()
		tint.mesh = tints[i]
		tint.material_override = Palette.flat(COUNTRY_COLORS[i % COUNTRY_COLORS.size()], 0.35)
		tint.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		_preview.add_child(tint)

		var ring := Palette.part(_preview, Palette.ring(z.radius - 0.3, z.radius, 48), Palette.flat(Color.WHITE, 0.8), Vector3(z.pos.x, 0.2, z.pos.y), Vector3.ZERO, false)
		ring.scale.y = 0.2
		var lines := [z.name, "+%.1f gold/s · tier %d" % [z.value, z.tier]]
		var seat := map.all_starts.find(i)
		if seat >= 0:
			lines.append("Start %d" % (seat + 1))
		if z.port:
			lines.append("Port" if z.port_ok else "Port: no open water nearby!")
		var label := Label3D.new()
		label.text = "\n".join(lines)
		label.font_size = 72
		label.pixel_size = 0.06
		label.outline_size = 18
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.position = Vector3(z.pos.x, 6.0, z.pos.y)
		_preview.add_child(label)
		if z.port and z.port_ok:
			var anchor := Palette.part(_preview, Palette.cylinder(0.8, 0.8, 2.5, 8), Palette.mat(Color("2f6f9f")), Vector3(z.port_pos.x, 0.0, z.port_pos.y), Vector3.ZERO, false)
			anchor.name = "Port %s" % z.name
