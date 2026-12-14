// Hypno spiral, ported from www/app.js (WebGL) which was ported from the Plasma wallpaper's
// spiral.frag. For each pixel: undo the warp, then test which spiral turn the point is in.
// Drone = round spiral stretched wide, rings taller toward the sides, with a wobble timed to
// the spin. Classic = plain spiral.
shader_type spatial;
render_mode unshaded, cull_disabled, fog_disabled;

uniform int mode = 0;                 // 0 = position from surface UV (screen), 1 = from view direction (immersive)
uniform float k = 1500.0;             // immersive: scale of the stereographic projection, in shader pixels
uniform vec2 res = vec2(1920.0, 1000.0); // surface size in shader pixels
uniform float angle = 0.0;            // spin, radians
uniform float drone = 1.0;            // 1 = drone style, 0 = classic
uniform float turns = 8.0;            // turns centre -> top edge (drone) / short edge (classic)
uniform float inverted = 1.0;         // 1 = white spiral on black
uniform float wobble = 1.0;           // 0 = rigid, 1 = default, 2 = strong
uniform float debug_gray = -1.0;      // >= 0 paints a flat gray (used to check the colour pipeline)

varying vec3 vdir;

const float TWO_PI = 6.28318530718;

void vertex() {
	vdir = VERTEX;
}

void fragment() {
	vec2 hres = res * 0.5;
	vec2 px;
	if (mode == 0) {
		px = (UV - 0.5) * res;                        // y grows downward, like the desktop app
	} else {
		vec3 d = normalize(vdir);                     // forward is -Z
		// Two stereographic projections back to back: one centred straight ahead, one centred
		// straight behind you. Each covers its own hemisphere (|s| = 0 at the centre, 1 at the
		// sides), and they meet at your left/right with identical ring radius and phase.
		vec2 s = d.xy / (1.0 + abs(d.z));
		px = vec2(s.x, -s.y) * k;
	}
	float wob = wobble * drone;
	float p = mix(min(res.x, res.y), res.y, drone) * 0.5 / turns;
	float stretch = mix(1.0, 2.3, drone) * (1.0 + 0.06 * wob * sin(angle + 1.3));
	float bow = mix(0.0, 0.9, drone) * (1.0 + 0.30 * wob * sin(angle));
	float band = mix(0.35, 0.42, drone);

	// undo ripple (computed from screen position; small, so close enough)
	float ripple = 0.25 * wob * p;
	vec2 n = px / hres;
	vec2 q = px - ripple * vec2(sin(3.0 * n.y - 2.0 * angle + 0.7),
	                            sin(3.0 * n.x + 2.0 * angle));
	// undo bow-tie and stretch
	float nx = q.x / hres.x;
	vec2 u = vec2(q.x / stretch, q.y / (1.0 + bow * nx * nx));

	float r = length(u);
	float phi = atan(u.y, u.x);
	float v = fract(r / p - (phi - angle) / TWO_PI);

	// antialiasing width, without the atan seam
	float aa = fwidth(r) / p + (fwidth(u.x) + fwidth(u.y)) / (TWO_PI * max(r, 1.0));
	aa = max(aa, 1e-4);
	float sd = v < band ? min(v, band - v) : -min(v - band, 1.0 - v);
	float stripe = clamp(sd / aa + 0.5, 0.0, 1.0);

	float c = mix(1.0 - stripe, stripe, inverted);    // normal: black stripe on white
	if (debug_gray >= 0.0) {
		c = debug_gray;
	}
	// ALBEDO is linear and gets sRGB-encoded on output; pre-compensate so the anti-aliased
	// edges match the web version, which writes values straight to the framebuffer.
	ALBEDO = vec3(pow(c, 2.2));
}
