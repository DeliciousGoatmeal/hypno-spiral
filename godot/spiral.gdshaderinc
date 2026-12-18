// Hypno spiral; the same maths as the web version in ../www/app.js. For each pixel: undo the warp, then test which spiral turn the point is in.
// Drone = round spiral stretched wide, rings taller toward the sides, with a wobble timed to
// the spin. Classic = plain spiral.
uniform int mode = 0;                 // 0 = position from surface UV (screen), 1 = from view direction (immersive)
uniform float k = 1500.0;             // immersive: scale of the stereographic projection, in shader pixels
uniform vec2 res = vec2(1920.0, 1000.0); // surface size in shader pixels
uniform float angle = 0.0;            // spin, radians
uniform float drone = 1.0;            // 1 = drone style, 0 = classic
uniform float turns = 8.0;            // turns centre -> top edge (drone) / short edge (classic)
uniform float inverted = 1.0;         // 1 = white spiral on black
uniform float wobble = 1.0;           // 0 = rigid, 1 = default, 1.5 = strong
uniform float brightness = 1.0;       // dims the whites (black background) or the stripes' opacity (room)
uniform float fade = 1.0;             // 0 = invisible, 1 = fully faded in

varying vec3 vdir;

const float TWO_PI = 6.28318530718;

void vertex() {
	vdir = VERTEX;
}

void fragment() {
	vec2 hres = res * 0.5;
	vec2 px;
	if (mode == 0) {
		px = (UV - 0.5) * res;                        // y grows downward
	} else {
		vec3 d = normalize(vdir);                     // forward is -Z
		// Two stereographic projections back to back: one centred straight ahead, one centred
		// straight behind you. Each covers its own hemisphere (|s| = 0 at the centre, 1 at the
		// sides), and they meet at your left/right with identical ring radius and phase.
		// Round the fold over the last 11 degrees of each hemisphere.
		float z = abs(d.z);
		float t = min(z / 0.19, 1.0);
		vec2 s = d.xy / (1.0 + z * t * (2.0 - t));
		px = vec2(s.x, -s.y) * k;
	}
	float wob = wobble * drone;
	float p = mix(min(res.x, res.y), res.y, drone) * 0.5 / turns;
	float stretch = mix(1.0, 2.3, drone) * (1.0 + 0.06 * wob * sin(angle + 1.3));
	float bow = mix(0.0, 0.9, drone) * (1.0 + 0.30 * wob * sin(angle));
	float band = mix(0.35, 0.42, drone);

	// Anchor the centre, then bring back the ripple over 2.5 ring spacings.
	float ripple = 0.25 * wob * p * smoothstep(0.0, 2.5 * p, length(px));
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

#ifdef ROOM
	// Keep a contrasting rim on both sides of the stripe. Leave at least
	// half of each turn open for the room, even in the wider Drone style.
	float outer = clamp((sd + 0.04) / aa + 0.5, 0.0, 1.0);
	float inner = clamp((sd - 0.055) / aa + 0.5, 0.0, 1.0);
	float core = inner / max(outer, 1e-5);
	float colour = mix(1.0 - inverted, inverted, core);
	float a = outer * brightness * fade;
	if (mode == 0) {                                  // soften the edges of the floating screen
		vec2 e = min(UV, 1.0 - UV);
		a *= smoothstep(0.0, 0.08, e.x) * smoothstep(0.0, 0.1, e.y);
	}
	ALBEDO = vec3(OUTPUT_IS_SRGB ? colour : pow(colour, 2.2));
	ALPHA = a;
#else
	float stripe = clamp(sd / aa + 0.5, 0.0, 1.0);
	float c = mix(1.0 - stripe, stripe, inverted);    // normal: black stripe on white
	c *= brightness * fade;
	if (mode == 0) {
		vec2 e = min(UV, 1.0 - UV);
		c *= smoothstep(0.0, 0.04, e.x) * smoothstep(0.0, 0.065, e.y);
	}
	// Compatibility already outputs sRGB. Only linear targets need conversion.
	ALBEDO = vec3(OUTPUT_IS_SRGB ? c : pow(c, 2.2));
#endif
}
