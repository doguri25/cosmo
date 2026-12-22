@tool
extends EditorScenePostImport
## v4.8 P6: the import script of Nova Terra's models (their .import files name it): their meshes in as few
## draws as their materials allow (FlatBatch). A model with this script needs to be imported again
## (touch it) after a change here or in flat_batch.gd.

const Batch := preload("res://scripts/world/flat_batch.gd")
const CELLS := {"colony_overview": 25.0}   # m: wide models are cut into squares the camera can skip
const SLOTS := {"stall": {"Cloth": Batch.Slot.CLOTH, "Glow": Batch.Slot.GLOW}}   # Market gives each its colours

func _post_import(scene: Node) -> Object:
	var model := get_source_file().get_file().get_basename()
	var moving := scene.find_children("Rotor_*", "Node3D", true, false)
	for ap: AnimationPlayer in scene.find_children("*", "AnimationPlayer", true, false):
		var top := ap.get_node(ap.root_node)
		for id in ap.get_animation_list():
			var anim := ap.get_animation(id)
			for t in anim.get_track_count():
				var n := top.get_node_or_null(NodePath(anim.track_get_path(t).get_concatenated_names()))
				if n is Node3D and not moving.has(n):
					moving.append(n)
	Batch.merge(scene, moving, SLOTS.get(model, {}), CELLS.get(model, 0.0), true)
	return scene
