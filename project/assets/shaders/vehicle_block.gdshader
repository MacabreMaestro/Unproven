shader_type spatial;
render_mode unshaded, shadows_disabled, fog_disabled;
// Parts in the vehicle editor and in its pictures: flat faces in the colours of their corners, no
// lights or shadows. How bright a face is goes by the way it looks, so every edge shows.

#include "res://assets/shaders/vehicle_block.gdshaderinc"
