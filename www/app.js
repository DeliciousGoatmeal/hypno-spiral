// Hypno Spiral for the browser and Meta Quest (WebXR + WebGL2). Behaves like the Quest app in ../godot.
//
// Two styles (drone "bow-tie" and classic), with the wobble timed to the spin so one turn loops seamlessly.
//
// Ways to show it:
//   flat       fullscreen quad (normal browser window)
//   screen     VR: a big curved wall in front of you
//   immersive  VR: full view, the spiral wraps all around you
// In a passthrough session ("Enter in your room") your room shows through the gaps in the spiral.
(() => {
'use strict';

const TWO_PI = Math.PI * 2;
const DEFAULT_SPEED = TWO_PI / 5;            // one turn every 5 seconds
const MIN_SPEED = 0.1, MAX_SPEED = 30;
const TURNS = { drone: 8, classic: 7 };      // turns centre -> top / shorter edge

// VR "screen" mode: a curved wall, `radius` metres away.
const SCREEN = { radius: 2.0, height: 2.0, arc: 110 * Math.PI / 180 };
SCREEN.aspect = SCREEN.radius * SCREEN.arc / SCREEN.height;
const VIRT_H = 1000;                         // shader works in "pixels"; use ~1000 tall for VR surfaces

// VR full view: stereographic projections of the view direction. `k` scales them into shader
// pixels; resX/resY set the virtual rectangle the bow-tie/ripple are measured against.
const IMM = { resX: 3600, resY: 1800, k: 1500 };

const FADE_IN_S = 3, SLEEP_FADE_S = 20, HINT_S = 10, EXIT_HOLD_S = 1, TAP_MAX_S = 0.4;
const SLEEP_CHOICES = [0, 5, 10, 20, 30, 60];            // minutes
const BRIGHTNESS_CHOICES = [0.3, 0.5, 0.75, 1];
const WOBBLE_NAMES = ['Off', 'Gentle', 'Normal', 'Strong'];
const WOBBLE_LEVELS = [0, 0.5, 1, 1.5];
const DENSITY_NAMES = ['Low', 'Medium', 'High'];
const DENSITY_SCALES = [0.75, 1, 1.25];
const MENU_DIM = 0.25;
const POINTER_DEADZONE = 30; // panel pixels, to ignore small hand movements after stick input

const params = new URLSearchParams(location.search);

// ---------------------------------------------------------------- state ----
const saved = (() => { try { return JSON.parse(localStorage.getItem('hypno.v1')) || {}; } catch (_) { return {}; } })();
const state = {                              // remembered between visits
  speed: Number.isFinite(saved.speed) && saved.speed !== 0 ? saved.speed : DEFAULT_SPEED,
  inverted: saved.inverted !== undefined ? !!saved.inverted : true,   // white spiral on black: easier on the eyes in a headset
  style: saved.style === 'classic' ? 'classic' : 'drone',
  // Older installs stored just an on/off switch.
  wobble: Number.isInteger(saved.wobble) && WOBBLE_LEVELS[saved.wobble] !== undefined ? saved.wobble : saved.wobble === false ? 0 : 2,
  density: Number.isInteger(saved.density) && DENSITY_SCALES[saved.density] !== undefined ? saved.density : 1,
  mode: saved.mode === 'immersive' ? 'immersive' : 'screen',          // VR layout; new users get the screen
  room: saved.room === true,                                           // passthrough background
  brightness: BRIGHTNESS_CHOICES.includes(saved.brightness) ? saved.brightness : 1,
  roomOpacity: BRIGHTNESS_CHOICES.includes(saved.roomOpacity) ? saved.roomOpacity : 1,
  seenWarning: saved.seenWarning === true,
};
if (params.has('classic')) state.style = 'classic';
if (params.has('invert')) state.inverted = params.get('invert') !== '0';
if (params.get('mode') === 'immersive' || params.get('mode') === 'screen') state.mode = params.get('mode');
const iconMode = params.has('icon');           // used to render the app icon
// ?view=screen|immersive previews the VR layouts in a desktop window (drag to look around)
const preview = ['screen', 'immersive'].includes(params.get('view')) ? params.get('view') : null;

const run = {                                  // this visit only
  angle: 0, paused: false, menuLight: 1,
  gated: !state.seenWarning && !iconMode && !preview,   // waiting for the first-visit warning
  asleep: false, fade: iconMode || preview ? 1 : 0, sleepMin: 0, sleepLeft: 0, hintLeft: 0,
};
if (iconMode) { state.style = 'classic'; state.inverted = true; run.paused = true; run.angle = 0.5; document.documentElement.classList.add('icon'); }

let saveTimer = 0;
function save() {
  if (iconMode) return;
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => {
    try { localStorage.setItem('hypno.v1', JSON.stringify(state)); } catch (_) {}
  }, 400);
}

function changeSpeed(factor) {
  const sign = state.speed >= 0 ? 1 : -1;
  state.speed = sign * Math.min(Math.max(Math.abs(state.speed) * factor, MIN_SPEED), MAX_SPEED);
  save();
}

const actions = {
  pause:   () => { run.paused = !run.paused; },
  style:   () => { state.style = state.style === 'drone' ? 'classic' : 'drone'; },
  invert:  () => { state.inverted = !state.inverted; },
  wobble:  (d = 1) => {
    if (state.style !== 'drone') return false;
    state.wobble = (state.wobble + d + WOBBLE_NAMES.length) % WOBBLE_NAMES.length;
  },
  density: (d = 1) => { state.density = (state.density + d + DENSITY_NAMES.length) % DENSITY_NAMES.length; },
  reverse: () => { state.speed = -state.speed; },
  mode:    () => { state.mode = state.mode === 'screen' ? 'immersive' : 'screen'; },
};
function act(name, src) {
  if (actions[name]() === false) return;
  save();
  if (src) buzz(src);
}

function buzz(src, strength = 0.5, ms = 30) {
  try {
    const gp = src && src.gamepad;
    if (!gp) return;
    const a = gp.hapticActuators && gp.hapticActuators[0];
    if (a && a.pulse) a.pulse(strength, ms);
    else if (gp.vibrationActuator) gp.vibrationActuator.playEffect('dual-rumble', { duration: ms, strongMagnitude: strength, weakMagnitude: strength });
  } catch (_) {}
}

// ------------------------------------------------------------------ GL ----
const canvas = document.getElementById('gl');
const gl = canvas.getContext('webgl2', { antialias: false, alpha: false, depth: false, xrCompatible: true, powerPreference: 'high-performance' });
const $status = document.getElementById('vr-status');
if (!gl) {
  $status.textContent = 'WebGL2 is not available in this browser.';
  throw new Error('WebGL2 unavailable');
}

const VERT = `#version 300 es
layout(location = 0) in vec3 aPos;
layout(location = 1) in vec2 aUV;
uniform mat4 uMVP;
out vec2 vUV;
out vec3 vDir;
void main() {
  vUV = aUV;
  vDir = aPos;
  gl_Position = uMVP * vec4(aPos, 1.0);
}`;

// The same maths as the Quest app (../godot/spiral.gdshaderinc): for each pixel, undo the warp,
// then test which spiral turn the point falls in.
const FRAG = `#version 300 es
precision highp float;
in vec2 vUV;
in vec3 vDir;
out vec4 fragColor;
uniform int   uMode;     // 0 = position from surface UV (flat / screen), 1 = from view direction (full view)
uniform float uK;        // full view: scale of the stereographic projection, in shader pixels
uniform vec2  res;       // surface size in shader pixels
uniform float angle;     // spin, radians
uniform float drone;     // 1 = drone style, 0 = classic
uniform float turns;     // turns from centre to top edge (drone) / short edge (classic)
uniform float inverted;  // 1 = white spiral on black
uniform float wobble;    // 0 = rigid, 1 = default, 1.5 = strong
uniform float brightness;
uniform float fade;
uniform int   uRoom;     // 1 = only draw the stripes, so passthrough shows between them
uniform int   uSoftEdge; // 1 = fade out the edges of the floating screen
const float TWO_PI = 6.28318530718;
void main() {
  vec2 hres = res * 0.5;
  vec2 px;
  if (uMode == 0) {
    px = (vUV - 0.5) * res;                         // y grows downward
  } else {
    vec3 d = normalize(vDir);                       // forward is -Z
    // Two stereographic projections back to back: one centred straight ahead, one straight
    // behind you. They meet at your left/right with identical ring radius and phase.
    // Round the fold over the last 11 degrees of each hemisphere.
    float z = abs(d.z);
    float t = min(z / 0.19, 1.0);
    vec2 s = d.xy / (1.0 + z * t * (2.0 - t));
    px = vec2(s.x, -s.y) * uK;
  }
  float wob = wobble * drone;
  float p = mix(min(res.x, res.y), res.y, drone) * 0.5 / turns;
  float stretch = mix(1.0, 2.3, drone) * (1.0 + 0.06 * wob * sin(angle + 1.3));
  float bow     = mix(0.0, 0.9, drone) * (1.0 + 0.30 * wob * sin(angle));
  float band    = mix(0.35, 0.42, drone);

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

  if (uRoom == 1) {
    // Keep a contrasting rim on both sides of the stripe. Leave at least
    // half of each turn open for the room, even in the wider Drone style.
    float outer = clamp((sd + 0.04) / aa + 0.5, 0.0, 1.0);
    float inner = clamp((sd - 0.055) / aa + 0.5, 0.0, 1.0);
    float core = inner / max(outer, 1e-5);
    float colour = mix(1.0 - inverted, inverted, core);
    float a = outer * brightness * fade;
    if (uSoftEdge == 1) {
      vec2 e = min(vUV, 1.0 - vUV);
      a *= smoothstep(0.0, 0.08, e.x) * smoothstep(0.0, 0.1, e.y);
    }
    fragColor = vec4(vec3(colour) * a, a);        // premultiplied alpha
  } else {
    float stripe = clamp(sd / aa + 0.5, 0.0, 1.0);
    float c = mix(1.0 - stripe, stripe, inverted);  // normal: black stripe on white
    if (uSoftEdge == 1) {
      vec2 e = min(vUV, 1.0 - vUV);
      c *= smoothstep(0.0, 0.04, e.x) * smoothstep(0.0, 0.065, e.y);
    }
    fragColor = vec4(vec3(c * brightness * fade), 1.0);
  }
}`;

// Panels (menu, hint, notice) and the pointer.
const UI_VERT = `#version 300 es
layout(location = 0) in vec3 aPos;
layout(location = 1) in vec2 aUV;
uniform mat4 uMVP;
out vec2 vUV;
void main() { vUV = aUV; gl_Position = uMVP * vec4(aPos, 1.0); }`;
const UI_FRAG = `#version 300 es
precision mediump float;
in vec2 vUV;
out vec4 fragColor;
uniform sampler2D uTex;
uniform vec4 uColor;
uniform bool uSolid;
void main() { fragColor = uSolid ? uColor : texture(uTex, vUV); }`;

function compile(type, src) {
  const s = gl.createShader(type);
  gl.shaderSource(s, src);
  gl.compileShader(s);
  if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
  return s;
}
function program(vs, fs, names) {
  const prog = gl.createProgram();
  gl.attachShader(prog, compile(gl.VERTEX_SHADER, vs));
  gl.attachShader(prog, compile(gl.FRAGMENT_SHADER, fs));
  gl.linkProgram(prog);
  if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(prog));
  const u = {};
  for (const n of names) u[n] = gl.getUniformLocation(prog, n);
  return { prog, u };
}
const spiral = program(VERT, FRAG, ['uMVP', 'uMode', 'uK', 'res', 'angle', 'drone', 'turns', 'inverted', 'wobble', 'brightness', 'fade', 'uRoom', 'uSoftEdge']);
const ui = program(UI_VERT, UI_FRAG, ['uMVP', 'uTex', 'uColor', 'uSolid']);

function mesh(verts, idx) {            // verts: x y z u v (interleaved)
  const vao = gl.createVertexArray();
  gl.bindVertexArray(vao);
  gl.bindBuffer(gl.ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ARRAY_BUFFER, new Float32Array(verts), gl.STATIC_DRAW);
  gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, gl.createBuffer());
  gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array(idx), gl.STATIC_DRAW);
  gl.enableVertexAttribArray(0); gl.vertexAttribPointer(0, 3, gl.FLOAT, false, 20, 0);
  gl.enableVertexAttribArray(1); gl.vertexAttribPointer(1, 2, gl.FLOAT, false, 20, 12);
  gl.bindVertexArray(null);
  return { vao, count: idx.length };
}

// Fullscreen quad in clip space (v = 0 at the top).
const quad = mesh([-1, -1, 0, 0, 1,   1, -1, 0, 1, 1,   1, 1, 0, 1, 0,   -1, 1, 0, 0, 0], [0, 1, 2, 0, 2, 3]);
// 1 x 1 quad for panels and the pointer.
const unit = mesh([-.5, -.5, 0, 0, 1,   .5, -.5, 0, 1, 1,   .5, .5, 0, 1, 0,   -.5, .5, 0, 0, 0], [0, 1, 2, 0, 2, 3]);

// Curved wall: a cylinder section centred on the origin (the viewer), facing -Z.
const wall = (() => {
  const cols = 64, v = [], idx = [];
  for (let i = 0; i <= cols; i++) {
    const u = i / cols, az = (u - 0.5) * SCREEN.arc;
    const x = SCREEN.radius * Math.sin(az), z = -SCREEN.radius * Math.cos(az);
    v.push(x, SCREEN.height / 2, z, u, 0,   x, -SCREEN.height / 2, z, u, 1);
  }
  for (let i = 0; i < cols; i++) { const a = 2 * i; idx.push(a, a + 1, a + 2,  a + 2, a + 1, a + 3); }
  return mesh(v, idx);
})();

// Cube around the viewer; the shader only uses the position as a direction.
const cube = (() => {
  const s = 10, v = [];
  for (const x of [-s, s]) for (const y of [-s, s]) for (const z of [-s, s]) v.push(x, y, z, 0, 0);
  // vertex index = x*4 + y*2 + z (0 = negative side)
  const idx = [0, 1, 3, 0, 3, 2,   4, 5, 7, 4, 7, 6,   0, 1, 5, 0, 5, 4,
               2, 3, 7, 2, 7, 6,   0, 2, 6, 0, 6, 4,   1, 3, 7, 1, 7, 5];
  return mesh(v, idx);
})();

gl.disable(gl.CULL_FACE);
gl.disable(gl.DEPTH_TEST);
gl.disable(gl.BLEND);

// kind: 'flat' | 'screen' | 'immersive'.  w/h only matter for 'flat' (canvas size in pixels).
function draw(mvp, kind, w, h, room = false) {
  const U = spiral.u;
  gl.useProgram(spiral.prog);
  const drone = state.style === 'drone' ? 1 : 0;
  let m, rx, ry;
  if (kind === 'flat')           { m = quad; rx = w; ry = h; }
  else if (kind === 'screen')    { m = wall; rx = VIRT_H * SCREEN.aspect; ry = VIRT_H; }
  else                           { m = cube; rx = IMM.resX; ry = IMM.resY; }
  gl.uniformMatrix4fv(U.uMVP, false, mvp);
  gl.uniform1i(U.uMode, kind === 'immersive' ? 1 : 0);
  gl.uniform1f(U.uK, IMM.k);
  gl.uniform2f(U.res, rx, ry);
  gl.uniform1f(U.angle, run.angle);
  gl.uniform1f(U.drone, drone);
  gl.uniform1f(U.turns, TURNS[state.style] * DENSITY_SCALES[state.density]);
  gl.uniform1f(U.inverted, state.inverted ? 1 : 0);
  gl.uniform1f(U.wobble, WOBBLE_LEVELS[state.wobble]);
  gl.uniform1f(U.brightness, room ? state.roomOpacity : state.brightness * run.menuLight);
  gl.uniform1f(U.fade, run.fade * run.fade * (3 - 2 * run.fade));
  gl.uniform1i(U.uRoom, room ? 1 : 0);
  gl.uniform1i(U.uSoftEdge, kind === 'screen' ? 1 : 0);
  gl.bindVertexArray(m.vao);
  gl.drawElements(gl.TRIANGLES, m.count, gl.UNSIGNED_SHORT, 0);
  gl.bindVertexArray(null);
}

// --------------------------------------------------------------- maths ----
const IDENTITY = new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1]);
function mul4(o, a, b) {               // o = a * b (column-major); o must not alias a or b
  for (let c = 0; c < 4; c++) {
    for (let r = 0; r < 4; r++) {
      o[c * 4 + r] = a[r] * b[c * 4] + a[4 + r] * b[c * 4 + 1] + a[8 + r] * b[c * 4 + 2] + a[12 + r] * b[c * 4 + 3];
    }
  }
  return o;
}
function perspective(fovY, aspect, near, far) {
  const f = 1 / Math.tan(fovY / 2), nf = 1 / (near - far);
  return new Float32Array([f / aspect, 0, 0, 0,  0, f, 0, 0,  0, 0, (far + near) * nf, -1,  0, 0, 2 * far * near * nf, 0]);
}
const tmpA = new Float32Array(16), tmpB = new Float32Array(16), tmpMVP = new Float32Array(16);
const dot3 = (a, b) => a[0] * b[0] + a[1] * b[1] + a[2] * b[2];
const sub3 = (a, b) => [a[0] - b[0], a[1] - b[1], a[2] - b[2]];
const cross3 = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
const unit3 = a => { const l = Math.hypot(...a) || 1; return [a[0] / l, a[1] / l, a[2] / l]; };

// Head position and orientation with roll removed and pitch kept (so it also works lying down),
// as a model matrix; null if it can't be worked out.
function headMatrix(pose) {
  const q = pose.transform.orientation, p = pose.transform.position;
  const x = q.x, y = q.y, z = q.z, w = q.w;
  let rx = 1 - 2 * (y * y + z * z), rz = 2 * (x * z - w * y);       // head's +X axis, flattened to horizontal
  const rl = Math.hypot(rx, rz);
  if (rl < 1e-3) return null;
  rx /= rl; rz /= rl;
  let fx = -2 * (x * z + w * y), fy = -2 * (y * z - w * x), fz = -(1 - 2 * (x * x + y * y));  // head forward (-Z)
  const d = fx * rx + fz * rz;                                        // remove any component along "right"
  fx -= d * rx; fz -= d * rz;
  const fl = Math.hypot(fx, fy, fz);
  if (fl < 1e-3) return null;
  fx /= fl; fy /= fl; fz /= fl;
  const zx = -fx, zy = -fy, zz = -fz;                                 // model +Z
  const yx = zy * rz, yy = zz * rx - zx * rz, yz = -zy * rx;          // model +Y = Z x X
  return new Float32Array([rx, 0, rz, 0,  yx, yy, yz, 0,  zx, zy, zz, 0,  p.x, p.y, p.z, 1]);
}

// ----------------------------------------------------------- frame clock ----
let lastT = null, dt = 0;
function advance(t) {
  dt = lastT === null ? 0 : Math.min((t - lastT) / 1000, 0.1);
  lastT = t;
  const still = run.paused || run.gated || xr.blurred;
  if (!still) run.angle = (((run.angle + state.speed * dt) % TWO_PI) + TWO_PI) % TWO_PI;

  if (xr.session && run.sleepMin && !run.asleep && !xr.blurred) {
    run.sleepLeft -= dt;
    if (run.sleepLeft <= 0) { run.sleepMin = 0; setMenu(false); run.hintLeft = 0; run.asleep = true; }
  }
  run.menuLight = xr.menu ? Math.max(MENU_DIM, run.menuLight - dt * 4) : Math.min(1, run.menuLight + dt * 4);
  if (run.gated) run.fade = 0;
  else if (run.asleep) run.fade = Math.max(0, run.fade - dt / SLEEP_FADE_S);
  else run.fade = Math.min(1, run.fade + dt / FADE_IN_S);
  if (run.hintLeft > 0) run.hintLeft -= dt;
}

// ------------------------------------------------------- desktop / flat ----
const cam = { yaw: 0, pitch: 0 };
function resize2D() {
  const dpr = Math.min(window.devicePixelRatio || 1, 2);
  const w = Math.max(1, Math.round(canvas.clientWidth * dpr)), h = Math.max(1, Math.round(canvas.clientHeight * dpr));
  if (canvas.width !== w || canvas.height !== h) { canvas.width = w; canvas.height = h; }
}
function tick2D(t) {
  if (xr.session) return;
  requestAnimationFrame(tick2D);
  advance(t);
  resize2D();
  gl.bindFramebuffer(gl.FRAMEBUFFER, null);
  gl.viewport(0, 0, canvas.width, canvas.height);
  if (!preview) {
    draw(IDENTITY, 'flat', canvas.width, canvas.height);
    return;
  }
  // desktop preview of the VR layouts: camera at the origin, drag to look around
  const cy = Math.cos(cam.yaw), sy = Math.sin(cam.yaw), cp = Math.cos(cam.pitch), sp = Math.sin(cam.pitch);
  const view = new Float32Array([cy, sy * sp, sy * cp, 0,  0, cp, -sp, 0,  -sy, cy * sp, cy * cp, 0,  0, 0, 0, 1]);
  const proj = perspective(80 * Math.PI / 180, canvas.width / canvas.height, 0.1, 1000);
  gl.clearColor(0.015, 0.015, 0.015, 1);
  gl.clear(gl.COLOR_BUFFER_BIT);
  draw(mul4(tmpMVP, proj, view), preview, canvas.width, canvas.height);
}

// ------------------------------------------------------------------- XR ----
const xr = {
  session: null, refSpace: null, layer: null, ar: false, blurred: false,
  needRecenter: true, anchored: false, modelFull: new Float32Array(IDENTITY), modelRot: new Float32Array(IDENTITY),
  prev: {}, hold: 0, leftDown: false,
  menu: false, selected: 0, hovered: -1, navDir: '', navWait: 0, pointer: 'right', beam: null,
  stickFocus: false, pointerAnchor: null, cursor: null, resetPending: false,
  place: { menu: false, hint: false, notice: false },
};

// ---------------------------------------------------------------- panels ----
// The same design as the Quest app (../godot/panel.gd), drawn on a canvas and textured onto a quad.
const PPM = 1200;                 // design pixels per metre
const ROW_H = 74, VALUE_W = 420, RADIUS = 36;
const BG = 'rgba(9, 9, 11, .975)', HAIRLINE = 'rgba(255, 255, 255, .10)', TEXT = '#f4f4f5';
const MUTED = '#a8a8b3', FAINT = '#787885', SELECT = 'rgba(255, 255, 255, .11)';
// style: [family, weight, size, letter spacing, colour, line height]
const STYLES = {
  eyebrow:  ['Jost', 500, 26, 7, FAINT, 40],
  title:    ['Jost', 500, 40, 10, TEXT, 56],
  headline: ['Jost', 400, 82, 0, TEXT, 100],
  body:     ['Inter', 400, 35, 0, MUTED, 52],
  section:  ['Jost', 500, 23, 6, FAINT, 62],
  label:    ['Inter', 400, 34, 0, MUTED, 0],
  value:    ['Inter', 500, 34, 0, TEXT, 0],
  chevron:  ['Inter', 300, 44, 0, FAINT, 0],
  button:   ['Inter', 600, 32, 0, TEXT, 0],
  footer:   ['Inter', 400, 27, 0, FAINT, 36],
};
const anisotropy = gl.getExtension('EXT_texture_filter_anisotropic');

function write(g, text, x, y, style, align = 'left', colour) {
  const [family, weight, size, spacing, base] = STYLES[style];
  g.font = `${weight} ${size}px ${family}, system-ui, sans-serif`;
  g.letterSpacing = `${spacing}px`;
  g.textAlign = align;
  g.textBaseline = 'middle';
  g.fillStyle = colour || base;
  g.fillText(text, x, y);
}
function box(g, x, y, w, h, radius, fill, border) {
  g.beginPath();
  g.roundRect(x, y, w, h, radius);
  if (fill) { g.fillStyle = fill; g.fill(); }
  if (border) { g.strokeStyle = border; g.lineWidth = 2; g.stroke(); }
}

function texture(surface) {
  const tex = gl.createTexture();
  gl.bindTexture(gl.TEXTURE_2D, tex);
  for (const [k, v] of [[gl.TEXTURE_MIN_FILTER, gl.LINEAR_MIPMAP_LINEAR], [gl.TEXTURE_MAG_FILTER, gl.LINEAR], [gl.TEXTURE_WRAP_S, gl.CLAMP_TO_EDGE], [gl.TEXTURE_WRAP_T, gl.CLAMP_TO_EDGE]]) gl.texParameteri(gl.TEXTURE_2D, k, v);
  if (anisotropy) gl.texParameterf(gl.TEXTURE_2D, anisotropy.TEXTURE_MAX_ANISOTROPY_EXT, 4);
  if (surface) upload(tex, surface);
  return tex;
}
function upload(tex, surface) {
  gl.bindTexture(gl.TEXTURE_2D, tex);
  gl.pixelStorei(gl.UNPACK_PREMULTIPLY_ALPHA_WEBGL, true);
  gl.texImage2D(gl.TEXTURE_2D, 0, gl.RGBA, gl.RGBA, gl.UNSIGNED_BYTE, surface);
  gl.generateMipmap(gl.TEXTURE_2D);
}

// Lays a panel out top to bottom. `define` calls header / line / option / buttons / pair / gap.
function makePanel(widthM, pad, define) {
  const w = Math.round(widthM * PPM), ops = [], items = [];
  let y = pad;
  const add = {
    gap: n => { y += n; },
    header: (title, aside) => {
      const cy = y + 28;
      ops.push(g => { write(g, title, pad, cy, 'title'); write(g, aside, w - pad, cy, 'eyebrow', 'right'); });
      y += 56;
    },
    line: (text, style, centred) => {
      const cy = y + STYLES[style][5] / 2;
      ops.push(g => write(g, text, centred ? w / 2 : pad, cy, style, centred ? 'center' : 'left'));
      y += STYLES[style][5];
    },
    divider: () => { const at = y; ops.push(g => { g.fillStyle = HAIRLINE; g.fillRect(pad, at, w - pad * 2, 2); }); y += 2; },
    option: () => { items.push({ kind: 'option', x: pad - 24, y, w: w - (pad - 24) * 2, h: ROW_H }); y += ROW_H; },
    buttons: (count, h = 84) => {
      const width = (w - pad * 2 - 24 * (count - 1)) / count;
      for (let i = 0; i < count; i++) items.push({ kind: i ? 'secondary' : 'primary', x: pad + i * (width + 24), y, w: width, h });
      y += h;
    },
    pair: (key, action) => {
      const cy = y + 25;
      ops.push(g => { write(g, key, w / 2 - 18, cy, 'label', 'right', FAINT); write(g, action, w / 2 + 18, cy, 'value'); });
      y += 50;
    },
  };
  define(add);
  const h = Math.ceil(y + pad);
  const surface = document.createElement('canvas');
  surface.width = w;
  surface.height = h;
  return {
    pad, ops, items, surface, px: { w, h }, width: w / PPM, height: h / PPM,
    tex: texture(), drawn: null, visible: false, model: new Float32Array(IDENTITY),
  };
}
const itemCentre = (p, i) => ({ x: p.items[i].x + p.items[i].w / 2, y: p.items[i].y + p.items[i].h / 2 });

// values: [label, value, disabled] per item.
function paint(p, values = [], selected = -1) {
  const key = JSON.stringify([values, selected]);
  if (key === p.drawn) return;
  p.drawn = key;
  const g = p.surface.getContext('2d'), { w, h } = p.px;
  g.clearRect(0, 0, w, h);
  box(g, 1, 1, w - 2, h - 2, RADIUS, BG, HAIRLINE);
  for (const op of p.ops) op(g);
  p.items.forEach((it, i) => {
    const [label, value, disabled] = values[i] || ['', ''];
    const on = i === selected, cx = it.x + it.w / 2, cy = it.y + it.h / 2;
    if (it.kind === 'option') {
      if (disabled) {
        write(g, label, p.pad, cy, 'label', 'left', FAINT);
        write(g, value, w - p.pad - VALUE_W / 2, cy, 'value', 'center', MUTED);
        return;
      }
      if (on) box(g, it.x, it.y, it.w, it.h, 18, SELECT);
      const left = w - p.pad - VALUE_W;
      write(g, label, p.pad, cy, 'label', 'left', on ? TEXT : MUTED);
      write(g, value, left + VALUE_W / 2, cy, 'value', 'center');
      write(g, '‹', left, cy - 3, 'chevron', 'left', on ? TEXT : FAINT);
      write(g, '›', w - p.pad, cy - 3, 'chevron', 'right', on ? TEXT : FAINT);
    } else {
      const filled = it.kind === 'primary', r = it.h / 2;
      box(g, it.x, it.y, it.w, it.h, r, filled ? TEXT : on ? SELECT : null, filled ? null : on ? TEXT : HAIRLINE);
      if (filled && on) box(g, it.x - 7, it.y - 7, it.w + 14, it.h + 14, r + 7, null, 'rgba(244, 244, 245, .55)');
      write(g, label, cx, cy, 'button', 'center', filled ? '#0a0a0d' : TEXT);
    }
  });
  upload(p.tex, p.surface);
}

const cycle = (choices, current, dir) => choices[(choices.indexOf(current) + dir + choices.length) % choices.length];

const inRoom = () => xr.ar && state.room;
const intensityKey = () => inRoom() ? 'roomOpacity' : 'brightness';

const MENU = [
  { name: 'Style', value: () => state.style === 'drone' ? 'Drone' : 'Classic', change: () => actions.style() },
  { name: 'View', value: () => state.mode === 'immersive' ? 'Full view' : 'Curved screen', change: () => actions.mode() },
  { name: 'Background', disabled: () => !xr.ar, value: () => !xr.ar ? 'Black only' : state.room ? 'Your room' : 'Black',
    change: () => { state.room = !state.room; } },
  { name: 'Colours', label: () => inRoom() ? 'Stripe colour' : 'Colours',
    value: () => inRoom() ? (state.inverted ? 'White' : 'Black') : (state.inverted ? 'White on black' : 'Black on white'),
    change: () => actions.invert() },
  { name: 'Brightness', label: () => inRoom() ? 'Stripe opacity' : 'Brightness',
    value: () => `${Math.round(state[intensityKey()] * 100)}%`,
    change: d => {
      const key = intensityKey();
      const next = BRIGHTNESS_CHOICES[BRIGHTNESS_CHOICES.indexOf(state[key]) + d];
      if (next === undefined) return false;
      state[key] = next;
    } },
  { name: 'Ring density', value: () => DENSITY_NAMES[state.density], change: actions.density },
  { name: 'Wobble', disabled: () => state.style !== 'drone',
    value: () => state.style === 'drone' ? WOBBLE_NAMES[state.wobble] : 'Drone only', change: actions.wobble },
  { name: 'Speed', value: () => `${(Math.abs(state.speed) / DEFAULT_SPEED).toFixed(2)}×`, change: d => changeSpeed(d > 0 ? 1.25 : 0.8) },
  { name: 'Direction', value: () => state.speed > 0 ? 'Inward' : 'Outward', change: () => actions.reverse() },
  { name: 'Sleep timer',
    value: () => {
      if (!run.sleepMin) return 'Off';
      const left = Math.ceil(run.sleepLeft);
      return `${run.sleepMin} min  ·  ${Math.floor(left / 60)}:${String(left % 60).padStart(2, '0')}`;
    },
    change: d => { run.sleepMin = cycle(SLEEP_CHOICES, run.sleepMin, d); run.sleepLeft = run.sleepMin * 60; } },
  { name: 'Close', button: () => setMenu(false) },
  { name: 'Reset', label: () => xr.resetPending ? 'Confirm reset' : 'Reset', button: () => {
    if (!xr.resetPending) { xr.resetPending = true; return; }
    Object.assign(state, { speed: DEFAULT_SPEED, style: 'drone', inverted: true, wobble: 2, density: 1,
      mode: 'screen', room: false, brightness: 1, roomOpacity: 1 });
    run.sleepMin = run.sleepLeft = 0;
    xr.resetPending = false;
    save();
  } },
  { name: 'Exit VR', button: () => { if (xr.session) xr.session.end(); } },
];

const panels = {
  menu: makePanel(0.92, 68, add => {
    add.header('SETTINGS', 'HYPNO SPIRAL');
    add.gap(26); add.divider(); add.gap(8);
    add.line('LOOK', 'section');
    for (let i = 0; i < 6; i++) add.option();
    add.line('MOTION', 'section');
    for (let i = 0; i < 3; i++) add.option();
    add.line('SESSION', 'section');
    add.option();
    add.gap(34); add.buttons(3); add.gap(30);
    add.line('Trigger to choose  ·  Stick to browse  ·  B to close', 'footer', true);
  }),
  notice: makePanel(0.7, 76, add => {
    add.line('SLEEP TIMER', 'eyebrow', true); add.gap(14);
    add.line('Time’s up', 'headline', true); add.gap(18);
    add.line('Pull the trigger to carry on', 'body', true);
  }),
  hint: makePanel(0.66, 56, add => {
    add.line('HYPNO SPIRAL', 'title', true); add.gap(30);
    add.pair('Left stick', 'Settings');
    add.pair('Trigger', 'Pause');
    add.pair('Grip', 'Recenter');
    add.pair('Stick', 'Speed');
    add.gap(28);
    add.line('Stop if you feel unwell', 'footer', true);
  }),
};
// Redraw once the web fonts arrive.
if (document.fonts) {
  Promise.all([...new Set(Object.values(STYLES).map(([family, weight, size]) => `${weight} ${size}px ${family}`))].map(f => document.fonts.load(f)))
    .then(() => { for (const p of Object.values(panels)) p.drawn = null; })
    .catch(() => {});
}
// The pointer's dot.
const dotTexture = (() => {
  const c = document.createElement('canvas');
  c.width = c.height = 64;
  const g = c.getContext('2d');
  for (const [r, colour] of [[30, 'rgba(0, 0, 0, .55)'], [20, '#fff']]) { g.fillStyle = colour; g.beginPath(); g.arc(32, 32, r, 0, TWO_PI); g.fill(); }
  return texture(c);
})();

function setMenu(open) {
  if (open === xr.menu || (open && !xr.session)) return;
  xr.menu = open;
  xr.resetPending = xr.stickFocus = false;
  xr.cursor = null;
  xr.hovered = -1;
  xr.navDir = '';
  if (open) {
    run.asleep = false;
    run.hintLeft = 0;
    xr.selected = 0;
    xr.place.menu = true;
  }
}

// Change a settings row. `pressed` is true for trigger / A, false for a sideways stick push.
function changeRow(i, dir, pressed, src) {
  const item = MENU[i];
  if (item.disabled?.()) return;
  if (item.button) { if (pressed) item.button(); return; }
  if (item.change(dir) === false) return;
  save();
  buzz(src);
}

// Where a ray meets the panel: {point, row (-1 = no item), step (-1 on the left chevron side, else 1)}; null if it misses.
function rayHit(p, origin, dir) {
  const m = p.model, normal = [m[8], m[9], m[10]], centre = [m[12], m[13], m[14]];
  const facing = dot3(dir, normal);
  if (facing > -0.001) return null;                       // parallel, or coming from behind
  const t = dot3(sub3(centre, origin), normal) / facing;
  if (t <= 0) return null;
  const point = [origin[0] + dir[0] * t, origin[1] + dir[1] * t, origin[2] + dir[2] * t];
  const local = sub3(point, centre);
  const x = (dot3(local, [m[0], m[1], m[2]]) + p.width / 2) * PPM, y = (p.height / 2 - dot3(local, [m[4], m[5], m[6]])) * PPM;
  if (x < 0 || y < 0 || x > p.px.w || y > p.px.h) return null;
  const row = p.items.findIndex(it => x >= it.x && x <= it.x + it.w && y >= it.y && y <= it.y + it.h);
  const left = p.px.w - p.pad - VALUE_W;
  const step = row >= 0 && p.items[row].kind === 'option' && x >= left - 30 && x < left + VALUE_W / 2 ? -1 : 1;
  return { point, row, step, x, y };
}

function rayOf(frame, src) {
  const pose = src.targetRaySpace && frame && frame.getPose(src.targetRaySpace, xr.refSpace);
  if (!pose) return null;
  const m = pose.transform.matrix;
  return { origin: [m[12], m[13], m[14]], dir: unit3([-m[8], -m[9], -m[10]]) };
}

function onSelect(src, frame) {
  xr.pointer = src.handedness || 'none';
  if (xr.menu) {
    if (xr.stickFocus) {
      changeRow(xr.selected, 1, true, src);
    } else {
      const ray = rayOf(frame, src);
      const hit = ray && rayHit(panels.menu, ray.origin, ray.dir);
      if (hit && hit.row === xr.selected) changeRow(xr.selected, hit.step, true, src);
    }
  } else if (run.asleep) {
    run.asleep = false;
    buzz(src);
  } else {
    act('pause', src);
  }
}

function place(p, head, distance, drop) {
  p.model.set(head);
  for (let i = 0; i < 3; i++) p.model[12 + i] += -drop * head[4 + i] - distance * head[8 + i];
}

function recenter(pose) {
  const head = headMatrix(pose);
  if (!head) return;
  xr.needRecenter = false;
  xr.anchored = true;
  xr.modelFull.set(head);
  xr.modelRot.set(head); xr.modelRot[12] = xr.modelRot[13] = xr.modelRot[14] = 0;
  if (panels.menu.visible) xr.place.menu = true;
  if (panels.notice.visible) xr.place.notice = true;
}

function updatePanels(frame, pose) {
  const head = headMatrix(pose) || xr.modelFull;
  const dark = run.asleep && run.fade <= 0 && !xr.menu;
  if (dark && !panels.notice.visible) xr.place.notice = true;
  panels.notice.visible = dark;
  panels.menu.visible = xr.menu;
  panels.hint.visible = run.hintLeft > 0 && !xr.menu;
  if (panels.menu.visible && xr.place.menu) { place(panels.menu, head, 1.3, 0.05); xr.place.menu = false; }
  if (panels.hint.visible && xr.place.hint) { place(panels.hint, head, 1.3, 0.28); xr.place.hint = false; }
  if (panels.notice.visible && xr.place.notice) { place(panels.notice, head, 1.3, 0.1); xr.place.notice = false; }

  // pointer: the hand that last pulled the trigger, else whichever can point
  xr.beam = null;
  const active = xr.menu ? panels.menu : dark ? panels.notice : null;
  if (active) {
    const sources = [...xr.session.inputSources].filter(s => s.targetRaySpace);
    const src = sources.find(s => s.handedness === xr.pointer) || sources[0];
    const ray = src && rayOf(frame, src);
    if (ray) {
      const hit = rayHit(active, ray.origin, ray.dir);
      const anchor = xr.pointerAnchor;
      if (xr.stickFocus && hit && (!anchor || Math.hypot(hit.x - anchor.x, hit.y - anchor.y) >= POINTER_DEADZONE)) {
        xr.stickFocus = false;
      }
      if (!xr.stickFocus) {
        xr.cursor = hit;
        const row = hit && hit.row >= 0 && !MENU[hit.row].disabled?.() ? hit.row : -1;
        if (row !== xr.hovered) {
          xr.hovered = row;
          if (xr.menu && row >= 0) { xr.selected = row; buzz(src, 0.2, 10); }
        }
        xr.beam = { from: ray.origin, to: hit ? hit.point : ray.origin.map((v, i) => v + ray.dir[i] * 0.6), hit: !!hit, panel: active };
      }
    }
  } else {
    xr.hovered = -1;
  }

  if (panels.menu.visible) {
    if (MENU[xr.selected].name !== 'Reset') xr.resetPending = false;
    paint(panels.menu, MENU.map(m => [
      m.label?.() || m.name, m.value?.() || '', !!m.disabled?.(),
    ]), xr.selected);
  }
  if (panels.hint.visible) paint(panels.hint);
  if (panels.notice.visible) paint(panels.notice);
}

function drawQuad(viewProj, model, color) {
  gl.uniformMatrix4fv(ui.u.uMVP, false, mul4(tmpMVP, viewProj, model));
  gl.uniform1i(ui.u.uSolid, color ? 1 : 0);
  if (color) gl.uniform4fv(ui.u.uColor, color);
  gl.drawElements(gl.TRIANGLES, unit.count, gl.UNSIGNED_SHORT, 0);
}

const LASER = [0.4, 0.58, 0.9, 0.9];             // premultiplied
function drawUI(viewProj, eye) {
  gl.useProgram(ui.prog);
  gl.bindVertexArray(unit.vao);
  gl.enable(gl.BLEND);
  gl.blendFunc(gl.ONE, gl.ONE_MINUS_SRC_ALPHA);
  gl.activeTexture(gl.TEXTURE0);
  gl.uniform1i(ui.u.uTex, 0);
  for (const p of [panels.hint, panels.notice, panels.menu]) {
    if (!p.visible) continue;
    const model = new Float32Array(p.model);
    for (let i = 0; i < 3; i++) { model[i] *= p.width; model[4 + i] *= p.height; }
    gl.bindTexture(gl.TEXTURE_2D, p.tex);
    drawQuad(viewProj, model);
  }
  if (xr.beam) {
    const { from, to, hit, panel } = xr.beam;
    const along = sub3(to, from);
    const side = unit3(cross3(along, sub3(eye, from))).map(v => v * 0.003);
    const normal = unit3(cross3(side, along));
    const mid = from.map((v, i) => (v + to[i]) / 2);
    drawQuad(viewProj, new Float32Array([...side, 0, ...along, 0, ...normal, 0, ...mid, 1]), LASER);
    if (hit) {
      const model = new Float32Array(panel.model);
      for (let i = 0; i < 3; i++) { model[i] *= 0.022; model[4 + i] *= 0.022; model[12 + i] = to[i]; }
      gl.bindTexture(gl.TEXTURE_2D, dotTexture);
      drawQuad(viewProj, model);
    }
  }
  gl.disable(gl.BLEND);
  gl.bindVertexArray(null);
}

// ----------------------------------------------------------------- input ----
function navigate(sx, sy) {
  let dir = '';
  if (Math.abs(sy) > 0.6 && Math.abs(sy) >= Math.abs(sx)) dir = sy < 0 ? 'up' : 'down';
  else if (Math.abs(sx) > 0.6) dir = sx < 0 ? 'left' : 'right';
  if (!dir) { xr.navDir = ''; return; }
  if (dir !== xr.navDir) { xr.navDir = dir; xr.navWait = 0.4; }
  else {
    xr.navWait -= dt;
    if (xr.navWait > 0) return;
    xr.navWait = 0.16;
  }
  // Suppress a stationary pointer until the user moves it deliberately.
  if (!xr.stickFocus) {
    xr.stickFocus = true;
    xr.pointerAnchor = xr.cursor;
    xr.hovered = -1;
  }
  if (dir === 'up' || dir === 'down') {
    const dy = dir === 'up' ? -1 : 1;
    do {
      xr.selected = (xr.selected + dy + MENU.length) % MENU.length;
    } while (MENU[xr.selected].disabled?.());
  } else changeRow(xr.selected, dir === 'left' ? -1 : 1, false);
}

function pollInput(session) {
  let stickY = 0, navX = 0, navY = 0, leftDown = false;
  for (const src of session.inputSources) {
    const gp = src.gamepad;
    if (!gp) continue;
    const hand = src.handedness || 'none';
    const st = xr.prev[hand] || (xr.prev[hand] = { b: [], init: false });
    const down = i => !!gp.buttons[i] && gp.buttons[i].pressed;
    if (!st.init) {                       // don't fire on buttons already held when the source appears
      st.init = true;
      for (let i = 0; i < gp.buttons.length; i++) st.b[i] = down(i);
      continue;
    }
    const edge = i => down(i) && !st.b[i];
    if (xr.menu) {
      if (edge(4)) changeRow(xr.selected, 1, true, src);     // A / X
      else if (edge(5)) setMenu(false);                      // B / Y
    } else if (!run.asleep) {
      if (hand === 'right') {
        if (edge(4)) act('style', src);     // A
        if (edge(5)) act('invert', src);    // B
        if (edge(3)) act('mode', src);      // right stick click
      } else if (hand === 'left') {
        if (edge(4)) act('wobble', src);    // X
        if (edge(5)) act('reverse', src);   // Y
      }
    }
    if (hand === 'left' && down(3)) leftDown = true;
    const wide = gp.axes.length >= 4;
    const ax = gp.axes[wide ? 2 : 0] || 0, ay = gp.axes[wide ? 3 : 1] || 0;
    if (Math.hypot(ax, ay) > Math.hypot(navX, navY)) { navX = ax; navY = ay; }
    if (Math.abs(ay) > 0.25) stickY += ay;
    for (let i = 0; i < gp.buttons.length; i++) st.b[i] = down(i);
  }
  if (xr.menu) navigate(navX, navY);
  else if (stickY && !run.asleep) changeSpeed(Math.exp(Math.LN2 * -stickY * dt));   // stick up = faster (doubles per second)

  // left stick click: a tap opens or closes the settings, a hold exits
  if (leftDown) {
    xr.hold += dt;
    if (xr.hold > EXIT_HOLD_S) { xr.hold = -Infinity; session.end(); }
  } else {
    if (xr.leftDown && xr.hold < TAP_MAX_S) setMenu(!xr.menu);
    xr.hold = 0;
  }
  xr.leftDown = leftDown;
}

// ---------------------------------------------------------------- session ----
function onXRFrame(t, frame) {
  const session = frame.session;
  session.requestAnimationFrame(onXRFrame);
  xr.blurred = !!session.visibilityState && session.visibilityState !== 'visible';   // system menu in front
  advance(t);
  if (!xr.blurred) pollInput(session);
  const pose = frame.getViewerPose(xr.refSpace);
  if (!pose) return;
  if (xr.needRecenter) recenter(pose);
  updatePanels(frame, pose);

  const layer = session.renderState.baseLayer;
  const room = inRoom();
  gl.bindFramebuffer(gl.FRAMEBUFFER, layer.framebuffer);
  if (room) gl.clearColor(0, 0, 0, 0);
  else gl.clearColor(0.015, 0.015, 0.015, 1);
  gl.clear(gl.COLOR_BUFFER_BIT);

  const immersive = state.mode === 'immersive';
  const model = immersive ? xr.modelRot : xr.modelFull;
  const p = pose.transform.position, eye = [p.x, p.y, p.z];
  for (const view of pose.views) {
    const vp = layer.getViewport(view);
    gl.viewport(vp.x, vp.y, vp.width, vp.height);
    const viewMatrix = view.transform.inverse.matrix;
    if (xr.anchored && run.fade > 0) {
      let vm = viewMatrix;
      if (immersive) {                      // drop the eye offset: the spiral sits at infinity
        tmpB.set(vm); tmpB[12] = tmpB[13] = tmpB[14] = 0; vm = tmpB;
      }
      mul4(tmpA, vm, model);
      mul4(tmpMVP, view.projectionMatrix, tmpA);
      draw(tmpMVP, state.mode, 0, 0, room);
    }
    drawUI(mul4(new Float32Array(16), view.projectionMatrix, viewMatrix), eye);
  }
}

async function enterXR(kind) {
  if (xr.session || !navigator.xr) return;
  $status.textContent = 'Starting VR…';
  try {
    const session = await navigator.xr.requestSession(kind, { optionalFeatures: ['local-floor'] });
    // The context was created xrCompatible already; this is only a belt-and-braces call, so a failure here isn't fatal.
    try { if (gl.makeXRCompatible) await gl.makeXRCompatible(); } catch (_) {}
    // Headset browsers default to well under the display resolution, which makes text and edges jagged.
    const native = XRWebGLLayer.getNativeFramebufferScaleFactor ? XRWebGLLayer.getNativeFramebufferScaleFactor(session) : 1;
    const layer = new XRWebGLLayer(session, gl, { antialias: true, depth: false, alpha: kind === 'immersive-ar', framebufferScaleFactor: Math.max(1, Math.min(native, 1.4)) });
    try { layer.fixedFoveation = 0; } catch (_) {}                    // keep the stripes sharp in the periphery
    await session.updateRenderState({ baseLayer: layer });
    try { if (session.supportedFrameRates && session.supportedFrameRates.includes(90)) await session.updateTargetFrameRate(90); } catch (_) {}
    const refSpace = await session.requestReferenceSpace('local');
    refSpace.onreset = () => { xr.needRecenter = true; };             // Quest "recenter" (long-press Meta button)

    session.addEventListener('select', ev => onSelect(ev.inputSource, ev.frame));                 // trigger / pinch
    session.addEventListener('squeeze', ev => { xr.needRecenter = true; buzz(ev.inputSource); });  // grip
    session.addEventListener('end', () => {
      Object.assign(xr, { session: null, prev: {}, hold: 0, leftDown: false, menu: false, ar: false, blurred: false, beam: null });
      for (const p of Object.values(panels)) p.visible = false;
      Object.assign(run, { asleep: false, menuLight: 1, sleepMin: 0, hintLeft: 0 });
      lastT = null;
      document.body.classList.remove('in-vr');
      $status.textContent = 'Ready for VR.';
      requestAnimationFrame(tick2D);
    });

    const ar = kind === 'immersive-ar' && session.environmentBlendMode !== 'opaque';
    if (ar) { state.room = true; save(); }
    Object.assign(xr, { session, refSpace, layer, ar, needRecenter: true, anchored: false, prev: {}, hold: 0, leftDown: false, menu: false, selected: 0, hovered: -1 });
    xr.place = { menu: false, hint: true, notice: false };
    Object.assign(run, { asleep: false, fade: 0, sleepMin: 0, hintLeft: HINT_S, paused: false });
    lastT = null;
    document.body.classList.add('in-vr');
    session.requestAnimationFrame(onXRFrame);
    $status.textContent = 'In VR.';
  } catch (err) {
    console.error(err);
    $status.textContent = 'Could not start VR: ' + (err && err.message ? err.message : err);
  }
}

// ------------------------------------------------------------------ UI ----
const $enter = document.getElementById('enter-vr'), $room = document.getElementById('enter-room');
$enter.addEventListener('click', () => enterXR('immersive-vr'));
$room.addEventListener('click', () => enterXR('immersive-ar'));
const noVR = 'Open this page in Meta Quest Browser (over HTTPS) to use VR.';
if (navigator.xr && navigator.xr.isSessionSupported) {
  const check = () => {
    navigator.xr.isSessionSupported('immersive-vr').then(ok => {
      $enter.disabled = !ok;
      $status.textContent = ok ? 'Ready for VR.' : 'No VR headset detected. ' + noVR;
    }).catch(() => { $enter.disabled = true; });
    navigator.xr.isSessionSupported('immersive-ar').then(ok => { $room.hidden = !ok; }).catch(() => { $room.hidden = true; });
  };
  check();
  if (navigator.xr.addEventListener) navigator.xr.addEventListener('devicechange', check);
} else {
  $enter.disabled = true;
  $status.textContent = 'WebXR is not available here. ' + noVR;
}

// First visit: nothing moves until the warning is accepted.
const $gate = document.getElementById('gate');
if (run.gated) {
  $gate.hidden = false;
  document.body.classList.add('gated');
  const ok = document.getElementById('gate-ok');
  ok.addEventListener('click', () => {
    run.gated = false;
    state.seenWarning = true;
    save();
    $gate.hidden = true;
    document.body.classList.remove('gated');
  });
  ok.focus();
}

function toggleFullscreen() {
  if (document.fullscreenElement) document.exitFullscreen();
  else if (document.documentElement.requestFullscreen) document.documentElement.requestFullscreen().catch(() => {});
}
document.addEventListener('fullscreenchange', () => document.body.classList.toggle('fs', !!document.fullscreenElement));
const togglePanel = () => document.body.classList.toggle('hide-ui');
document.getElementById('hide-ui').addEventListener('click', togglePanel);
document.getElementById('show-ui').addEventListener('click', togglePanel);

window.addEventListener('keydown', e => {
  if (e.ctrlKey || e.metaKey || e.altKey || run.gated) return;
  switch (e.key.toLowerCase()) {
    case 'd': act('style'); break;
    case 'w': act('wobble'); break;
    case 'n': act('density'); break;
    case 'f': toggleFullscreen(); break;
    case ' ': act('pause'); e.preventDefault(); break;
    case 'r': act('reverse'); break;
    case 'i': act('invert'); break;
    case 'm': act('mode'); break;
    case '+': case '=': changeSpeed(1.25); break;
    case '-': case '_': changeSpeed(0.8); break;
    case 'h': togglePanel(); break;
  }
});
window.addEventListener('wheel', e => {
  if (run.gated || (e.target.closest && e.target.closest('#panel'))) return;
  changeSpeed(e.deltaY < 0 ? 1.15 : 1 / 1.15);
  e.preventDefault();
}, { passive: false });
canvas.addEventListener('dblclick', toggleFullscreen);

if (preview) {                                     // drag to look around in preview mode
  let drag = null;
  canvas.addEventListener('pointerdown', e => { drag = [e.clientX, e.clientY]; canvas.setPointerCapture(e.pointerId); });
  canvas.addEventListener('pointerup', () => { drag = null; });
  canvas.addEventListener('pointermove', e => {
    if (!drag) return;
    cam.yaw += (e.clientX - drag[0]) * 0.004;
    cam.pitch = Math.max(-1.5, Math.min(1.5, cam.pitch + (e.clientY - drag[1]) * 0.004));
    drag = [e.clientX, e.clientY];
  });
  const yaw = parseFloat(params.get('yaw')), pitch = parseFloat(params.get('pitch'));
  if (Number.isFinite(yaw)) cam.yaw = yaw * Math.PI / 180;
  if (Number.isFinite(pitch)) cam.pitch = pitch * Math.PI / 180;
}

if ('serviceWorker' in navigator && (location.protocol === 'https:' || location.hostname === 'localhost') && !iconMode) {
  navigator.serviceWorker.register('sw.js').catch(() => {});
}

if (params.has('test')) window.__hypno = { state, run, xr, panels, MENU, gl, itemCentre, rayHit, PPM };   // tools/test_web.py

requestAnimationFrame(tick2D);
})();
