shader_type spatial;
render_mode cull_disabled;
// First-person arm copies: the rider suit plus the near-camera fade.
#define NEAR_FADE
#include "res://shaders/rider_suit.gdshaderinc"
