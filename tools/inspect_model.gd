extends SceneTree
## Prints the node tree, skeleton bones and animation names of an imported model.
##   -s res://tools/inspect_model.gd -- res://path/model.glb

func _init() -> void:
	var path := OS.get_cmdline_user_args()[0]
	var root: Node = (load(path) as PackedScene).instantiate()
	_dump(root, 0)
	for sk in root.find_children("*", "Skeleton3D", true, false):
		var bones := []
		for i in (sk as Skeleton3D).get_bone_count():
			bones.append(sk.get_bone_name(i))
		print("BONES: ", bones)
	var aabb := AABB()
	for mi in root.find_children("*", "MeshInstance3D", true, false):
		aabb = aabb.merge((mi as MeshInstance3D).get_aabb())
	print("AABB: ", aabb)
	root.free()
	quit()


func _dump(n: Node, depth: int) -> void:
	if depth > 6:
		return
	var extra := ""
	if n is MeshInstance3D:
		extra = " mesh=%s" % (n as MeshInstance3D).mesh.resource_name
	if n is BoneAttachment3D:
		extra = " bone=%s" % (n as BoneAttachment3D).bone_name
	print("  ".repeat(depth) + "%s (%s)%s" % [n.name, n.get_class(), extra])
	for c in n.get_children():
		_dump(c, depth + 1)
