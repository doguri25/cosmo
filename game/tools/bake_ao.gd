extends SceneTree
## v4.8 P5: writes every map's terrain occlusion grid (assets/terrain/<map>_ao.bin, TerrainAO) from its
## height map. Run it after tools/terrain has baked or changed a map (about 15 s; test_perf_cpu_v48.gd
## fails when a grid is older than its map):
##   tools/godot.sh --headless --path game -s res://tools/bake_ao.gd

const Planets := preload("res://data/planets.gd")
const Regions := preload("res://data/regions.gd")

func _initialize() -> void:
	var n := 0
	for id in Planets.ALL:
		for r in Regions.ids(id):
			var hf := HeightField.load_planet(id, r)
			var g := TerrainAO.new_grid()
			for row in TerrainAO.M:
				TerrainAO.compute_row(hf, g, row)
			var f := FileAccess.open(TerrainAO.BAKED % hf.map_id, FileAccess.WRITE)
			f.store_buffer(TerrainAO.to_bytes(g))
			f.close()
			n += 1
	print("BAKED %d grids" % n)
	quit()
