// Passthrough background: transparent between the stripes. The maths is in spiral.gdshaderinc.
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled, depth_draw_never;

#define ROOM
#include "res://spiral.gdshaderinc"
