// Hypno Spiral for Meta Quest (WebXR + WebGL2).
//
// Port of the `hypno-spiral` Python/GTK script. The spiral itself is drawn by the same
// fragment shader as the Plasma wallpaper (drone "bow-tie" style + classic style, wobble
// timed to the spin so one turn loops seamlessly).
//
// Three ways to show it:
//   flat       fullscreen quad, exactly like the desktop app (normal browser window)
//   screen     VR: a big curved wall in front of you
//   immersive  VR: the spiral wraps your whole field of view (spiral centre straight ahead)
(() => {
'use strict';

const TWO_PI = Math.PI * 2;
const DEFAULT_SPEED = TWO_PI / 5;            // one turn every 5 seconds (same as the script)
const MIN_SPEED = 0.1, MAX_SPEED = 30;
const TURNS = { drone: 8, classic: 7 };      // turns centre -> top / shorter edge (same as the script)

// VR "screen" mode: a curved wall, `radius` metres away.
const SCREEN = { radius: 2.0, height: 2.0, arc: 110 * Math.PI / 180 };
SCREEN.aspect = SCREEN.radius * SCREEN.arc / SCREEN.height;
const VIRT_H = 1000;                         // shader works in "pixels"; use ~1000 tall for VR surfaces

// VR "immersive" mode: stereographic projection of the view direction. `k` scales it into
// shader pixels; resX/resY set the virtual rectangle the bow-tie/ripple are measured against.
const IMM = { resX: 3600, resY: 1800, k: 1500 };

const params = new URLSearchParams(location.search);

// ---------------------------------------------------------------- state ----
const saved = (() => { try { return JSON.parse(localStorage.getItem('hypno.v1')) || {}; } catch (_) { return {}; } })();
const state = {
  angle: 0,
  speed: Number.isFinite(saved.speed) && saved.speed !== 0 ? saved.speed : DEFAULT_SPEED,
  paused: false,
  inverted: saved.inverted !== undefined ? !!saved.inverted : true,   // white spiral on black: easier on the eyes in a headset
  style: saved.style === 'classic' ? 'classic' : 'drone',
  wobble: saved.wobble !== undefined ? !!saved.wobble : true,
  mode: saved.mode === 'immersive' ? 'immersive' : 'screen',          // VR layout
};
if (params.has('classic')) state.style = 'classic';
if (params.has('invert')) state.inverted = params.get('invert') !== '0';
if (params.get('mode') === 'immersive' || params.get('mode') === 'screen') state.mode = params.get('mode');
const iconMode = params.has('icon');           // used to render the app icon
if (iconMode) { state.style = 'classic'; state.inverted = true; state.paused = true; state.angle = 0.5; document.documentElement.classList.add('icon'); }
// ?view=screen|immersive previews the VR layouts in a desktop window (drag to look around)
const preview = ['screen', 'immersive'].includes(params.get('view')) ? params.get('view') : null;

let saveTimer = 0;
function save() {
  if (iconMode) return;
  clearTimeout(saveTimer);
  saveTimer = setTimeout(() => {
    try {
      localStorage.setItem('hypno.v1', JSON.stringify({
        speed: state.speed, inverted: state.inverted, style: state.style, wobble: state.wobble, mode: state.mode,
      }));
    } catch (_) {}
  }, 400);
}

function changeSpeed(factor) {
  const sign = state.speed >= 0 ? 1 : -1;
  state.speed = sign * Math.min(Math.max(Math.abs(state.speed) * factor, MIN_SPEED), MAX_SPEED);
  save();
}

const actions = {
  pause:   () => { state.paused = !state.paused; },
  style:   () => { state.style = state.style === 'drone' ? 'classic' : 'drone'; },
  invert:  () => { state.inverted = !state.inverted; },
  wobble:  () => { state.wobble = !state.wobble; },
  reverse: () => { state.speed = -state.speed; },
  mode:    () => { state.mode = state.mode === 'screen' ? 'immersive' : 'screen'; },
};
function act(name, src) { actions[name](); save(); if (src) buzz(src); }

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

// Same maths as the Plasma wallpaper shader (spiral.frag): for each pixel, undo the warp,
// then test which spiral turn the point falls in.
const FRAG = `#version 300 es
precision highp float;
in vec2 vUV;
in vec3 vDir;
out vec4 fragColor;
uniform int   uMode;     // 0 = position from surface UV (flat / screen), 1 = from view direction (immersive)
uniform float uK;        // immersive: scale of the stereographic projection, in shader pixels
uniform vec2  res;       // surface size in shader pixels
uniform float angle;     // spin, radians
uniform float drone;     // 1 = drone style, 0 = classic
uniform float turns;     // turns from centre to top edge (drone) / short edge (classic)
uniform float inverted;  // 1 = white spiral on black
uniform float wobble;    // 0 = rigid, 1 = default, 2 = strong
const float TWO_PI = 6.28318530718;
void main() {
  vec2 hres = res * 0.5;
  vec2 px;
  if (uMode == 0) {
    px = (vUV - 0.5) * res;                         // y grows downward, like the desktop app
  } else {
    vec3 d = normalize(vDir);                       // forward is -Z
    vec2 s = d.xy / max(1.0 - d.z, 1e-3);           // stereographic: 0 straight ahead, 1 at 90 degrees
    px = vec2(s.x, -s.y) * uK;
  }
  float wob = wobble * drone;
  float p = mix(min(res.x, res.y), res.y, drone) * 0.5 / turns;
  float stretch = mix(1.0, 2.3, drone) * (1.0 + 0.06 * wob * sin(angle + 1.3));
  float bow     = mix(0.0, 0.9, drone) * (1.0 + 0.30 * wob * sin(angle));
  float band    = mix(0.35, 0.42, drone);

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

  float c = mix(1.0 - stripe, stripe, inverted);   // normal: black stripe on white
  fragColor = vec4(vec3(c), 1.0);
}`;

function compile(type, src) {
  const s = gl.createShader(type);
  gl.shaderSource(s, src);
  gl.compileShader(s);
  if (!gl.getShaderParameter(s, gl.COMPILE_STATUS)) throw new Error(gl.getShaderInfoLog(s));
  return s;
}
const prog = gl.createProgram();
gl.attachShader(prog, compile(gl.VERTEX_SHADER, VERT));
gl.attachShader(prog, compile(gl.FRAGMENT_SHADER, FRAG));
gl.linkProgram(prog);
if (!gl.getProgramParameter(prog, gl.LINK_STATUS)) throw new Error(gl.getProgramInfoLog(prog));
const U = {};
for (const n of ['uMVP', 'uMode', 'uK', 'res', 'angle', 'drone', 'turns', 'inverted', 'wobble']) U[n] = gl.getUniformLocation(prog, n);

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
function draw(mvp, kind, w, h) {
  gl.useProgram(prog);
  const drone = state.style === 'drone' ? 1 : 0;
  let m, rx, ry;
  if (kind === 'flat')           { m = quad; rx = w; ry = h; }
  else if (kind === 'screen')    { m = wall; rx = VIRT_H * SCREEN.aspect; ry = VIRT_H; }
  else                           { m = cube; rx = IMM.resX; ry = IMM.resY; }
  gl.uniformMatrix4fv(U.uMVP, false, mvp);
  gl.uniform1i(U.uMode, kind === 'immersive' ? 1 : 0);
  gl.uniform1f(U.uK, IMM.k);
  gl.uniform2f(U.res, rx, ry);
  gl.uniform1f(U.angle, state.angle);
  gl.uniform1f(U.drone, drone);
  gl.uniform1f(U.turns, drone ? TURNS.drone : TURNS.classic);
  gl.uniform1f(U.inverted, state.inverted ? 1 : 0);
  gl.uniform1f(U.wobble, state.wobble ? 1 : 0);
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

// ----------------------------------------------------------- frame clock ----
let lastT = null, dt = 0;
function advance(t) {
  dt = lastT === null ? 0 : Math.min((t - lastT) / 1000, 0.1);
  lastT = t;
  if (!state.paused) state.angle = (((state.angle + state.speed * dt) % TWO_PI) + TWO_PI) % TWO_PI;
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
  session: null, refSpace: null, layer: null,
  needRecenter: true, modelFull: new Float32Array(IDENTITY), modelRot: new Float32Array(IDENTITY),
  prev: {}, exitHold: 0,
};

// Put the screen / spiral centre where the head is looking right now (roll removed, pitch kept,
// so it also works lying down).
function recenter(pose) {
  xr.needRecenter = false;
  const q = pose.transform.orientation, p = pose.transform.position;
  const x = q.x, y = q.y, z = q.z, w = q.w;
  let rx = 1 - 2 * (y * y + z * z), rz = 2 * (x * z - w * y);       // head's +X axis, flattened to horizontal
  const rl = Math.hypot(rx, rz);
  if (rl < 1e-3) return;
  rx /= rl; rz /= rl;
  let fx = -2 * (x * z + w * y), fy = -2 * (y * z - w * x), fz = -(1 - 2 * (x * x + y * y));  // head forward (-Z)
  const d = fx * rx + fz * rz;                                        // remove any component along "right"
  fx -= d * rx; fz -= d * rz;
  const fl = Math.hypot(fx, fy, fz);
  if (fl < 1e-3) return;
  fx /= fl; fy /= fl; fz /= fl;
  const zx = -fx, zy = -fy, zz = -fz;                                 // model +Z
  const yx = zy * rz - zz * 0, yy = zz * rx - zx * rz, yz = zx * 0 - zy * rx;   // model +Y = Z x X
  xr.modelFull.set([rx, 0, rz, 0,  yx, yy, yz, 0,  zx, zy, zz, 0,  p.x, p.y, p.z, 1]);
  xr.modelRot.set(xr.modelFull); xr.modelRot[12] = xr.modelRot[13] = xr.modelRot[14] = 0;
}

function pollInput(session) {
  let stickY = 0, leftClick = false;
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
    if (hand === 'right') {
      if (edge(4)) act('style', src);     // A
      if (edge(5)) act('invert', src);    // B
      if (edge(3)) act('mode', src);      // right stick click
    } else if (hand === 'left') {
      if (edge(4)) act('wobble', src);    // X
      if (edge(5)) act('reverse', src);   // Y
      if (down(3)) leftClick = true;      // left stick click (hold to exit)
    }
    const ay = gp.axes.length >= 4 ? gp.axes[3] : gp.axes[1];
    if (Math.abs(ay) > 0.25) stickY += ay;
    for (let i = 0; i < gp.buttons.length; i++) st.b[i] = down(i);
  }
  if (stickY) changeSpeed(Math.exp(Math.LN2 * -stickY * dt));         // stick up = faster (doubles per second)
  xr.exitHold = leftClick ? xr.exitHold + dt : 0;
  if (xr.exitHold > 1.0) { xr.exitHold = 0; session.end(); }
}

function onXRFrame(t, frame) {
  const session = frame.session;
  session.requestAnimationFrame(onXRFrame);
  advance(t);
  pollInput(session);
  const pose = frame.getViewerPose(xr.refSpace);
  if (!pose) return;
  if (xr.needRecenter) recenter(pose);

  const layer = session.renderState.baseLayer;
  gl.bindFramebuffer(gl.FRAMEBUFFER, layer.framebuffer);
  gl.clearColor(0.015, 0.015, 0.015, 1);
  gl.clear(gl.COLOR_BUFFER_BIT);

  const immersive = state.mode === 'immersive';
  const model = immersive ? xr.modelRot : xr.modelFull;
  for (const view of pose.views) {
    const vp = layer.getViewport(view);
    gl.viewport(vp.x, vp.y, vp.width, vp.height);
    let vm = view.transform.inverse.matrix;
    if (immersive) {                      // drop the eye offset: the spiral sits at infinity
      tmpB.set(vm); tmpB[12] = tmpB[13] = tmpB[14] = 0; vm = tmpB;
    }
    mul4(tmpA, vm, model);
    mul4(tmpMVP, view.projectionMatrix, tmpA);
    draw(tmpMVP, state.mode);
  }
}

async function enterVR() {
  if (xr.session || !navigator.xr) return;
  $status.textContent = 'Starting VR…';
  try {
    const session = await navigator.xr.requestSession('immersive-vr', { optionalFeatures: ['local-floor'] });
    // The context was created xrCompatible already; this is only a belt-and-braces call, so a failure here isn't fatal.
    try { if (gl.makeXRCompatible) await gl.makeXRCompatible(); } catch (_) {}
    const layer = new XRWebGLLayer(session, gl, { antialias: true, depth: false, alpha: false });
    try { layer.fixedFoveation = 0; } catch (_) {}                    // keep the stripes sharp in the periphery
    await session.updateRenderState({ baseLayer: layer });
    try { if (session.supportedFrameRates && session.supportedFrameRates.includes(90)) await session.updateTargetFrameRate(90); } catch (_) {}
    const refSpace = await session.requestReferenceSpace('local');
    refSpace.onreset = () => { xr.needRecenter = true; };             // Quest "recenter" (long-press Meta button)

    session.addEventListener('select', ev => act('pause', ev.inputSource));                       // trigger / pinch
    session.addEventListener('squeeze', ev => { xr.needRecenter = true; buzz(ev.inputSource); });  // grip
    session.addEventListener('end', () => {
      xr.session = null; xr.prev = {}; xr.exitHold = 0; lastT = null;
      document.body.classList.remove('in-vr');
      $status.textContent = 'Ready for VR.';
      requestAnimationFrame(tick2D);
    });

    Object.assign(xr, { session, refSpace, layer, needRecenter: true, prev: {}, exitHold: 0 });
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
const $enter = document.getElementById('enter-vr');
$enter.addEventListener('click', enterVR);
if (navigator.xr && navigator.xr.isSessionSupported) {
  const check = () => navigator.xr.isSessionSupported('immersive-vr').then(ok => {
    $enter.disabled = !ok;
    $status.textContent = ok ? 'Ready for VR.' : 'No VR headset detected. Open this page in Meta Quest Browser (over HTTPS) to use VR.';
  }).catch(() => { $enter.disabled = true; });
  check();
  if (navigator.xr.addEventListener) navigator.xr.addEventListener('devicechange', check);
} else {
  $enter.disabled = true;
  $status.textContent = 'WebXR is not available here. Open this page in Meta Quest Browser (over HTTPS) to use VR.';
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
  if (e.ctrlKey || e.metaKey || e.altKey) return;
  switch (e.key.toLowerCase()) {
    case 'd': act('style'); break;
    case 'w': act('wobble'); break;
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
  if (e.target.closest && e.target.closest('#panel')) return;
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

requestAnimationFrame(tick2D);
})();
