#!/usr/bin/env python3
"""Test the web version in headless Edge or Chrome with a stand-in headset:  python tools/test_web.py

Serves www/ on localhost, injects a fake WebXR device and a test script into the page, and
reads the results back. Pass --shots DIR to also save pictures of what was drawn.
"""
import argparse
import base64
import functools
import http.server
import json
import shutil
import subprocess
import sys
import tempfile
import threading
from pathlib import Path

WWW = Path(__file__).resolve().parent.parent / "www"
BROWSERS = [r"C:\Program Files (x86)\Microsoft\Edge\Application\msedge.exe",
            r"C:\Program Files\Microsoft\Edge\Application\msedge.exe",
            r"C:\Program Files\Google\Chrome\Application\chrome.exe",
            "msedge", "google-chrome", "chromium"]

MOCK = r"""
<script>
window.onerror = (m, src, line) => fetch('/__result__', { method: 'POST', body: JSON.stringify({ error: m + ' @' + line }) });
localStorage.clear();
localStorage.setItem('hypno.v1', JSON.stringify({wobble: false}));
const S = 1024;
const head = { x: 0, y: 1.5, z: 0 };
const mock = { session: null, t: 0, aim: [0, 1.5, -1.3], layer: null };
const source = hand => ({ handedness: hand, targetRaySpace: { hand },
  gamepad: { buttons: Array.from({ length: 7 }, () => ({ pressed: false })), axes: [0, 0, 0, 0], hapticActuators: [{ pulse() {} }] } });
class Session {
  constructor(kind) { this.listeners = {}; this.inputSources = [source('left'), source('right')]; this.visibilityState = 'visible';
    this.environmentBlendMode = kind === 'immersive-ar' ? 'alpha-blend' : 'opaque'; this.renderState = {}; this.kind = kind; }
  addEventListener(n, f) { (this.listeners[n] = this.listeners[n] || []).push(f); }
  emit(n, e) { for (const f of this.listeners[n] || []) f(e); }
  updateRenderState(s) { Object.assign(this.renderState, s); return Promise.resolve(); }
  requestReferenceSpace() { return Promise.resolve({}); }
  requestAnimationFrame(cb) { this.cb = cb; }
  end() { this.ended = true; this.emit('end', {}); return Promise.resolve(); }
}
window.XRWebGLLayer = class {
  static getNativeFramebufferScaleFactor() { return 1.5; }
  constructor(session, gl, options) {
    this.options = options; mock.layer = this;
    this.framebuffer = gl.createFramebuffer();
    const tex = gl.createTexture();
    gl.bindTexture(gl.TEXTURE_2D, tex);
    gl.texStorage2D(gl.TEXTURE_2D, 1, gl.RGBA8, S, S);
    gl.bindFramebuffer(gl.FRAMEBUFFER, this.framebuffer);
    gl.framebufferTexture2D(gl.FRAMEBUFFER, gl.COLOR_ATTACHMENT0, gl.TEXTURE_2D, tex, 0);
  }
  getViewport() { return { x: 0, y: 0, width: S, height: S }; }
};
Object.defineProperty(navigator, 'xr', { value: {
  isSessionSupported: () => Promise.resolve(true),
  requestSession: kind => Promise.resolve(mock.session = new Session(kind)),
  addEventListener() {},
} });
const norm = a => { const l = Math.hypot(...a); return a.map(v => v / l); };
const cross = (a, b) => [a[1] * b[2] - a[2] * b[1], a[2] * b[0] - a[0] * b[2], a[0] * b[1] - a[1] * b[0]];
function frame() {
  const f = 1 / Math.tan(40 * Math.PI / 180);
  return {
    session: mock.session,
    getViewerPose: () => ({
      transform: { position: head, orientation: { x: 0, y: 0, z: 0, w: 1 } },
      views: [{ projectionMatrix: new Float32Array([f, 0, 0, 0, 0, f, 0, 0, 0, 0, -1, -1, 0, 0, -0.1, 0]),
        transform: { inverse: { matrix: new Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -head.x, -head.y, -head.z, 1]) } } }],
    }),
    getPose: () => {                                  // the controller: at the head, aimed at mock.aim
      const back = norm([head.x - mock.aim[0], head.y - mock.aim[1], head.z - mock.aim[2]]);
      const right = norm(cross([0, 1, 0], back)), up = cross(back, right);
      return { transform: { matrix: new Float32Array([...right, 0, ...up, 0, ...back, 0, head.x, head.y, head.z, 1]) } };
    },
  };
}
</script>
"""

TEST = r"""
<script>
(async () => {
  const H = window.__hypno, { state, run, xr, panels, MENU } = H, gl = H.gl;
  const fails = [], shots = {};
  let checks = 0;
  const check = (ok, what) => { checks++; if (!ok) fails.push(what); };
  const wait = ms => new Promise(r => setTimeout(r, ms));
  const step = (seconds = 0.1) => { for (let i = 0; i < Math.round(seconds / 0.1); i++) { mock.t += 100; const cb = mock.session.cb; cb(mock.t, frame()); } };
  const pad = hand => mock.session.inputSources[hand === 'left' ? 0 : 1].gamepad;
  const button = (hand, i) => { pad(hand).buttons[i].pressed = true; step(); pad(hand).buttons[i].pressed = false; step(); };
  const stick = (x, y) => { pad('right').axes[2] = x; pad('right').axes[3] = y; step(); pad('right').axes[2] = pad('right').axes[3] = 0; step(); };
  const select = () => mock.session.emit('select', { inputSource: mock.session.inputSources[1], frame: frame() });
  const aimAt = (p, x, y) => {                          // aim at a point given in the panel's design pixels
    const m = p.model, lx = x / H.PPM - p.width / 2, ly = p.height / 2 - y / H.PPM;
    mock.aim = [0, 1, 2].map(i => m[12 + i] + m[i] * lx + m[4 + i] * ly);
  };
  const pixels = () => {
    const data = new Uint8Array(1024 * 1024 * 4);
    gl.bindFramebuffer(gl.FRAMEBUFFER, mock.layer.framebuffer);
    gl.readPixels(0, 0, 1024, 1024, gl.RGBA, gl.UNSIGNED_BYTE, data);
    return data;
  };
  const share = (data, test) => { let n = 0; for (let i = 0; i < data.length; i += 4) if (test(data, i)) n++; return n / (data.length / 4); };
  const snap = name => {                                // framebuffer -> PNG, over a checkerboard where see-through
    const data = pixels(), c = document.createElement('canvas');
    c.width = c.height = 1024;
    const g = c.getContext('2d'), img = g.createImageData(1024, 1024);
    for (let y = 0; y < 1024; y++) for (let x = 0; x < 1024; x++) {
      const i = ((1023 - y) * 1024 + x) * 4, o = (y * 1024 + x) * 4, a = data[i + 3] / 255;
      const under = ((x >> 7) + (y >> 7)) % 2 ? [170, 120, 70] : [60, 110, 80];
      for (let k = 0; k < 3; k++) img.data[o + k] = data[i + k] + under[k] * (1 - a);
      img.data[o + 3] = 255;
    }
    g.putImageData(img, 0, 0);
    shots[name] = c.toDataURL();
  };

  await document.fonts.ready;
  await wait(400);
  check(state.wobble === 0, 'legacy off preference survives');
  // first visit
  check(!document.getElementById('gate').hidden, 'first visit shows the warning');
  check(run.gated && run.fade === 0, 'nothing is drawn behind the warning');
  const style = state.style;
  window.dispatchEvent(new KeyboardEvent('keydown', { key: 'd' }));
  check(state.style === style, 'keys are ignored behind the warning');
  check(state.mode === 'screen', 'new users start on the curved screen');
  document.getElementById('gate-ok').click();
  check(document.getElementById('gate').hidden && state.seenWarning && !run.gated, 'accepting closes the warning');

  // enter in the room
  check(!document.getElementById('enter-room').hidden, 'passthrough button offered');
  document.getElementById('enter-room').click();
  await wait(100);
  check(xr.ar && state.room && mock.layer.options.alpha === true, 'passthrough session is see-through');
  check(Math.abs(mock.layer.options.framebufferScaleFactor - 1.4) < 1e-6, 'renders at high resolution');
  step(0.3);
  check(run.fade > 0 && run.fade < 0.3, 'spiral fades in');
  step(3.5);
  check(run.fade === 1, 'fade-in finishes');
  check(panels.hint.visible, 'hint shown');
  snap('room');
  check(share(pixels(), (d, i) => d[i + 3] === 0) > 0.3, 'room shows between the stripes');
  step(8);
  check(!panels.hint.visible, 'hint goes away');
  // Opacity alone cannot guarantee contrast against both dark and light surfaces.
  for (const mode of ['screen', 'immersive']) {
    for (const style of ['classic', 'drone']) {
      for (const inverted of [true, false]) {
        Object.assign(state, {mode, style, inverted});
        step();
        const p = pixels(), id = mode + '/' + style + '/' + inverted;
        check(share(p, (d, i) => d[i+3] === 255 && d[i] === 255) > 0.04, 'solid white in ' + id);
        check(share(p, (d, i) => d[i+3] === 255 && d[i] === 0) > 0.04, 'solid black in ' + id);
        check(share(p, (d, i) => d[i+3] === 0) > 0.30, 'clear gaps in ' + id);
      }
    }
  }
  Object.assign(state, {mode: 'screen', inverted: true});

  // settings: left stick tap
  button('left', 3);
  step(0.2);
  check(xr.menu && panels.menu.visible, 'left stick tap opens settings');
  const names = MENU.map(m => m.name);
  const row = n => names.indexOf(n);
  for (let i = 0; i < MENU.length; i++) {
    const it = panels.menu.items[i];
    aimAt(panels.menu, it.kind === 'option' ? 200 : it.x + it.w / 2, it.y + it.h / 2);
    step();
    check(xr.hovered === i && xr.selected === i, 'pointer hits ' + names[i]);
  }
  const chevron = (n, x) => { const it = panels.menu.items[row(n)]; aimAt(panels.menu, x, it.y + it.h / 2); step(); select(); step(); };
  const w = panels.menu.px.w;
  check(MENU[row('Brightness')].label() === 'Stripe opacity' && MENU[row('Colours')].value() === 'White', 'room labels');
  check(share(pixels(), (d, i) => i % 4096 < 900 && d[i+3] === 255) > 0.03, 'room stripes stay opaque next to menu');
  chevron('Brightness', w - 450);
  check(state.roomOpacity === 0.75 && state.brightness === 1, 'opacity is independent of brightness');
  chevron('Background', 200);
  check(run.menuLight === 0.25 && state.brightness === 1 && MENU[row('Brightness')].label() === 'Brightness', 'black background still dims');
  chevron('Brightness', w - 90);
  check(state.brightness === 1, 'brightness stops at maximum');
  for (let i = 0; i < 4; i++) chevron('Brightness', w - 450);
  check(state.brightness === 0.3, 'brightness stops at minimum');
  for (let i = 0; i < 3; i++) chevron('Brightness', w - 90);
  const point = name => {
    const {x, y} = H.itemCentre(panels.menu, row(name));
    aimAt(panels.menu, x, y); step();
  };
  point('Style');
  stick(0, 1);
  check(xr.selected === row('View') && !xr.beam, 'stick owns focus while the pointer is still');
  select(); step();
  check(state.mode === 'immersive' && state.style === 'drone', 'trigger activates highlighted View');
  point('Style');
  check(xr.selected === row('View'), 'stationary pointer cannot steal focus');
  point('Ring density');
  check(xr.selected === row('Ring density') && xr.beam, 'moving the pointer restores pointing');
  select(); step();
  check(state.density === 2, 'high density');
  chevron('Style', 200);
  chevron('Wobble', 200);
  check(state.style === 'classic' && state.wobble === 0 && MENU[row('Wobble')].disabled(), 'Classic disables wobble');
  point('Ring density'); stick(0, 1);
  check(xr.selected === row('Speed'), 'stick skips disabled wobble');
  point('Reset'); select(); step();
  check(xr.resetPending && state.style === 'classic', 'reset needs confirmation');
  point('Close');
  check(!xr.resetPending, 'leaving reset cancels confirmation');
  point('Reset'); select(); step(); select(); step();
  check(!xr.resetPending && state.style === 'drone' && state.mode === 'screen' && state.wobble === 2 &&
    state.density === 1 && state.seenWarning && !state.room && state.roomOpacity === 1, 'defaults restored without repeating the warning');
  check(MENU[row('Speed')].value() === '1.00×' && MENU[row('Direction')].value() === 'Inward', 'default motion labels');
  chevron('Background', 200);
  chevron('Wobble', w - 450);
  chevron('Ring density', w - 450);
  check(state.wobble === 1 && state.density === 0, 'gentle wobble and low density');
  chevron('Brightness', w - 450);
  check(state.roomOpacity === 0.75, 'left chevron lowers room opacity');
  chevron('Brightness', w - 90);
  check(state.roomOpacity === 1, 'right chevron raises room opacity');
  chevron('Brightness', w - 450);
  chevron('View', 200);
  check(state.mode === 'immersive', 'trigger on a row changes it');
  chevron('Background', 200);
  check(state.room === false, 'background back to black');
  check(share(pixels(), (d, i) => d[i + 3] === 255) === 1, 'black background is opaque');
  mock.aim = [0, 5, 0]; step();
  xr.selected = 0;
  stick(0, 1); check(xr.selected === 1, 'stick down moves');
  stick(0, -1); stick(0, -1); check(xr.selected === MENU.length - 1, 'selection wraps');
  stick(1, 0); check(xr.menu && !mock.session.ended, 'a sideways push never exits');
  xr.selected = row('Colours'); button('right', 4); check(!state.inverted, 'A changes the highlighted row');
  button('right', 4);
  aimAt(panels.menu, 200, H.itemCentre(panels.menu, row('Speed')).y); step();
  snap('menu');
  button('right', 5);
  check(!xr.menu, 'B closes settings');
  step(0.3);
  check(run.menuLight === 1, 'closing settings restores brightness');

  // sleep timer
  button('left', 3);
  xr.selected = row('Sleep timer');
  button('right', 4);
  check(run.sleepMin === 5, 'sleep timer set');
  button('right', 5);
  run.sleepLeft = 0.25; step(1);
  check(run.asleep && run.sleepMin === 0 && run.fade > 0.9, 'timer starts a gentle fade');
  step(21);
  check(run.fade === 0 && panels.notice.visible, 'dark with a notice');
  snap('notice');
  select(); step(3.5);
  check(!run.asleep && run.fade === 1 && !panels.notice.visible, 'trigger wakes and fades in');

  // hold to exit
  pad('left').buttons[3].pressed = true; step(1.5);
  check(mock.session.ended === true && xr.session === null, 'holding the left stick exits');
  await wait(600);
  const stored = JSON.parse(localStorage.getItem('hypno.v1'));
  check(stored.roomOpacity === 0.75 && stored.brightness === 1, 'separate room opacity persists');
  check(stored.wobble === 1 && stored.density === 0, 'new levels persist');
  check(stored.seenWarning === true && stored.mode === 'immersive' && stored.room === false, 'settings are remembered');

  fetch('/__result__', { method: 'POST', body: JSON.stringify({ checks, fails, shots }) });
})().catch(e => fetch('/__result__', { method: 'POST', body: JSON.stringify({ error: String(e && e.stack || e) }) }));
</script>
"""


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--shots", type=Path)
    args = ap.parse_args()
    browser = next((b for b in BROWSERS if Path(b).exists() or shutil.which(b)), None)
    if not browser:
        sys.exit("No Edge or Chrome found.")

    page = (WWW / "index.html").read_text(encoding="utf-8")
    tag = '<script src="app.js"></script>'
    page = page.replace(tag, MOCK + tag + TEST).encode()
    result, done = {}, threading.Event()

    class Handler(http.server.SimpleHTTPRequestHandler):
        def do_GET(self):
            if self.path.startswith("/__test__.html"):
                self.send_response(200)
                self.send_header("Content-Type", "text/html; charset=utf-8")
                self.end_headers()
                self.wfile.write(page)
            else:
                super().do_GET()

        def do_POST(self):
            result.update(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
            self.send_response(204)
            self.end_headers()
            done.set()

        def log_message(self, *a):
            pass

    server = http.server.ThreadingHTTPServer(("127.0.0.1", 0), functools.partial(Handler, directory=str(WWW)))
    threading.Thread(target=server.serve_forever, daemon=True).start()
    with tempfile.TemporaryDirectory(ignore_cleanup_errors=True) as profile:
        proc = subprocess.Popen(
            [browser, "--headless=new", "--use-angle=swiftshader", "--enable-unsafe-swiftshader", "--mute-audio",
             "--no-first-run", f"--user-data-dir={profile}", "--window-size=1280,800",
             f"http://127.0.0.1:{server.server_port}/__test__.html?test"],
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
        finished = done.wait(180)
        proc.terminate()
        proc.wait(20)
    server.shutdown()

    if not finished:
        sys.exit("webtest: no result (timed out)")
    if "error" in result:
        sys.exit("webtest: " + result["error"])
    if args.shots:
        args.shots.mkdir(parents=True, exist_ok=True)
        for name, url in result["shots"].items():
            (args.shots / f"web-{name}.png").write_bytes(base64.b64decode(url.split(",", 1)[1]))
    for f in result["fails"]:
        print("FAIL:", f)
    print(f"webtest: {result['checks']} checks, {len(result['fails'])} failed")
    sys.exit(1 if result["fails"] else 0)


if __name__ == "__main__":
    main()
