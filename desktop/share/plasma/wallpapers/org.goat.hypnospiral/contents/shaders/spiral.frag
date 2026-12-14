#version 440
// Hypno spiral. For each pixel: undo the warp, then test which spiral turn
// the point falls in. Drone = round spiral stretched wide, rings taller
// toward the sides, with a wobble timed to the spin. Classic = plain spiral.
layout(location = 0) in vec2 qt_TexCoord0;
layout(location = 0) out vec4 fragColor;
layout(std140, binding = 0) uniform buf {
    mat4 qt_Matrix;
    float qt_Opacity;
    vec2 res;        // item size in pixels
    float angle;     // spin, radians
    float drone;     // 1 = drone style, 0 = classic
    float turns;     // turns from center to top edge (drone) / short edge (classic)
    float inverted;  // 1 = white spiral on black
    float wobble;    // 0 = rigid, 1 = default, 2 = strong
};
const float TWO_PI = 6.28318530718;
void main() {
    vec2 half_ = res * 0.5;
    vec2 px = (qt_TexCoord0 - 0.5) * res;
    float wob = wobble * drone;
    float p = mix(min(res.x, res.y), res.y, drone) * 0.5 / turns;
    float stretch = mix(1.0, 2.3, drone) * (1.0 + 0.06 * wob * sin(angle + 1.3));
    float bow     = mix(0.0, 0.9, drone) * (1.0 + 0.30 * wob * sin(angle));
    float band    = mix(0.35, 0.42, drone);

    // undo ripple (computed from screen position; small, so close enough)
    float ripple = 0.25 * wob * p;
    vec2 n = px / half_;
    vec2 q = px - ripple * vec2(sin(3.0 * n.y - 2.0 * angle + 0.7),
                                sin(3.0 * n.x + 2.0 * angle));
    // undo bow-tie and stretch
    float nx = q.x / half_.x;
    vec2 u = vec2(q.x / stretch, q.y / (1.0 + bow * nx * nx));

    float r = length(u);
    float phi = atan(u.y, u.x);
    float v = fract(r / p - (phi - angle) / TWO_PI);

    // antialiasing width, without the atan seam
    float aa = fwidth(r) / p + (fwidth(u.x) + fwidth(u.y)) / (TWO_PI * max(r, 1.0));
    aa = max(aa, 1e-4);
    float sd = v < band ? min(v, band - v) : -min(v - band, 1.0 - v);
    float stripe = clamp(sd / aa + 0.5, 0.0, 1.0);

    float c = mix(1.0 - stripe, stripe, inverted);  // normal: black stripe on white
    fragColor = vec4(vec3(c), 1.0) * qt_Opacity;
}
