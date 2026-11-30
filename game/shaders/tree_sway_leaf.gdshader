shader_type spatial;
// v4.1 trees: alpha-cut leaf-cluster cards, mushroom gills and fern fronds (two-sided).
// Same wind, tint and LOD code as tree_sway.gdshader, plus leaf flutter and alpha scissor.
render_mode world_vertex_coords, cull_disabled;

#define TREE_LEAF
#include "res://shaders/tree_sway.gdshaderinc"
