shader_type spatial;
// Film-look skinned citizens near the camera and the city NPCs (scripts/world/crowd.gd, city_npc.gd):
// the person's tint and palette indices are a per-instance uniform (tint_cd).
#define FILM_SKINNED
#include "res://shaders/crowd_film.gdshaderinc"
