shader_type spatial;
// v4.1 trees: bark, mushroom stalks and caps, glowing pods and spots (opaque, back faces culled).
// The wind, tint and LOD code is shared with tree_sway_leaf.gdshader (alpha-cut leaf cards).
render_mode world_vertex_coords;

#include "res://shaders/tree_sway.gdshaderinc"
