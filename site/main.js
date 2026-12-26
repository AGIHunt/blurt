/* blurt.work. The page is a camera moving over one keyboard (assets/pad, rendered in Blender): each key opens a section. */
(() => {
const B = document.body.dataset.base, V = document.body.dataset.v;
const $ = (s, r = document) => r.querySelector(s), $$ = (s, r = document) => [...r.querySelectorAll(s)];
const calm = matchMedia('(prefers-reduced-motion:reduce)').matches;
const clamp = (x, a = 0, b = 1) => Math.max(a, Math.min(b, x)), lerp = (a, b, t) => a + (b - a) * t;
const wait = ms => new Promise(r => setTimeout(r, ms));
const zh = document.documentElement.lang.startsWith('zh');
const load = (src, tries = 3) => new Promise((ok, no) => { const i = new Image(); i.onload = () => i.decode().then(() => ok(i), () => ok(i)); i.onerror = () => tries > 1 ? setTimeout(() => load(src, tries - 1).then(ok, no), 500) : no(); i.src = src });
const seen = (el, f, o = { threshold: .35 }) => { const io = new IntersectionObserver(es => es.forEach(e => f(e.isIntersecting, e)), o); io.observe(el); return io };

/* ---------------------------------------------------------------- sound: a key's thock and Peep's peep, only on a real press */
let ac;
function audio() { ac ||= new (window.AudioContext || window.webkitAudioContext)(); if (ac.state === 'suspended') ac.resume(); return ac }
function thock(low = 1) {
  try {
    const c = audio(), t = c.currentTime, n = c.createBufferSource(), b = c.createBuffer(1, c.sampleRate * .05, c.sampleRate), d = b.getChannelData(0);
    for (let i = 0; i < d.length; i++) d[i] = (Math.random() * 2 - 1) * Math.exp(-i / (c.sampleRate * .006));
    const f = c.createBiquadFilter(); f.type = 'bandpass'; f.frequency.value = 1500 * low; f.Q.value = .8;
    const g = c.createGain(); g.gain.value = .22; n.buffer = b; n.connect(f).connect(g).connect(c.destination); n.start(t);
    const o = c.createOscillator(), h = c.createGain(); o.frequency.setValueAtTime(190 * low, t); o.frequency.exponentialRampToValueAtTime(80 * low, t + .07);
    h.gain.setValueAtTime(.2, t); h.gain.exponentialRampToValueAtTime(.001, t + .09); o.connect(h).connect(c.destination); o.start(t); o.stop(t + .1);
  } catch {}
}
function chirp() {
  try {
    const c = audio(), t = c.currentTime;
    [[0, 1900, 2900], [.12, 2300, 3300]].forEach(([d, a, b]) => {
      const o = c.createOscillator(), g = c.createGain(); o.type = 'sine'; o.frequency.setValueAtTime(a, t + d); o.frequency.exponentialRampToValueAtTime(b, t + d + .05); o.frequency.exponentialRampToValueAtTime(a, t + d + .09);
      g.gain.setValueAtTime(0, t + d); g.gain.linearRampToValueAtTime(.07, t + d + .015); g.gain.exponentialRampToValueAtTime(.001, t + d + .1); o.connect(g).connect(c.destination); o.start(t + d); o.stop(t + d + .11);
    });
  } catch {}
}

/* ---------------------------------------------------------------- the camera */
const root = document.documentElement, cam = $('#cam'), cv = $('canvas', cam), cx = cv.getContext('2d'), lcd = $('.lcd:not(.tint)'), tint = $('.tint'), flies = $$('.fly');
const SAY = JSON.parse($('#lcd-text').textContent), HEX = { fn: '#5fe3c4', a: '#f5f7f4', r: '#ff5a3c', peep: '#69b4e8', glass: '#0a0d0d' };
const FROM = { a: 'fn', r: 'a', peep: 'r', glass: 'peep', end: 'glass' }, HOLD = { fn: 'fn', a: 'A', r: 'R', peep: 'peep', glass: 'glass', end: 'end' };
let kind, meta, hero = {}, frames = {}, vw, vh, map = { s: 1, x: 0, y: 0 }, geo = [];
const press = {}, goal = {}, peep = { mode: 'gaze', f: 0, tx: 0, ty: 0, x: 0, y: 0, t0: 0 };
let heroDirty = true, endDirty = false, active = null, prog = {}, lastFrame = '', sink = { fn: 0, end: 0 }, flat = '', focused = null;
/* a keycap's nine slices must meet on whole screen pixels that are also whole 64ths of a CSS pixel, all the browser keeps: steps of 2px at 150%, 4px at 125%.
   The CSS rounds the slices to --px; this moves each edge onto the same grid (small light keys stay where they are at 125%, their line is too faint to see) */
const snapped = $$('.k3,.cap,.key,.btn,.dock a,.cmd button,.wifi b,.dev'), px = () => {
  const d = devicePixelRatio, u = [.25, .5, 1, 2, 4, 8].find(n => Number.isInteger(+(n * d).toFixed(4))) || 1 / d; root.style.setProperty('--px', u + 'px');
  snapped.map(e => { const r = e.getBoundingClientRect(), n = u > 2 && r.height < 60 && !e.matches('.btn') ? 1 / d : u, off = v => Math.round((Math.round(v / n) * n - v) * 1e5) / 1e5; return r.width && [e, ...Math.abs(r.width - e.offsetWidth) > 1 ? [0, 0, 0, 0] : [off(r.left), off(r.top), -off(r.right), -off(r.bottom)]] })
    .forEach(m => m && ['--x0', '--y0', '--x1', '--y1'].forEach((k, i) => m[0].style.setProperty(k, m[i + 1] + 'px')));
  clearTimeout(fuseT); fuseT = setTimeout(fuse, 400);
};
/* Nine slices show hairlines wherever something scales the page by less than a whole number: browser zoom, a pinch, a preview pane. So once the page
   is quiet every key is drawn into one picture of its own size, up and pressed, and that takes the slices' place (.one). */
const slabs = new Map(), art = new Map();
const picture = src => { if (!art.has(src)) { const i = new Image(); i.src = src; art.set(src, i.decode().then(() => i)) } return art.get(src) };
function slab(src, w, h, at, q) {
  const id = [src, w, h, at, q].join(); if (slabs.has(id)) return slabs.get(id);
  const job = picture(src).then(i => new Promise(done => {
    const c = document.createElement('canvas'), x = c.getContext('2d'), W = c.width = Math.round(w * q), H = c.height = Math.round(h * q), [t, r, b, l] = at, T = Math.min(Math.round(t * q), H - Math.round(b * q));
    const X = [0, Math.round(l * q), W - Math.round(r * q), W], Y = [0, T, H - Math.round(b * q), H], U = [0, 160, i.naturalWidth - 240, i.naturalWidth], V = [0, 210, i.naturalHeight - 260, i.naturalHeight]; x.imageSmoothingQuality = 'high';
    for (let a = 0; a < 3; a++) for (let d = 0; d < 3; d++) if (X[a + 1] > X[a] && Y[d + 1] > Y[d]) x.drawImage(i, U[a], V[d], U[a + 1] - U[a], V[d + 1] - V[d], X[a], Y[d], X[a + 1] - X[a], Y[d + 1] - Y[d]);
    c.toBlob(z => { const m = new Image(); m.src = URL.createObjectURL(z); m.decode().then(() => done(m), () => done(null)) });
  })); slabs.set(id, job); return job;
}
let fuseT, fuseN = 0; const size = e => e.offsetWidth + 'x' + e.offsetHeight + '@' + devicePixelRatio, keys = snapped.filter(e => !e.matches('.dev'));
async function fuse() {
  const me = ++fuseN, q = Math.min(3, Math.max(2, Math.ceil(devicePixelRatio))), n = v => +v.toFixed(2);
  const stale = keys.filter(e => e.box && e.box !== size(e)); if (stale.length) { stale.forEach(e => { e.box = ''; e.classList.remove('one', 'pre') }); return px() }
  const list = keys.filter(e => !e.box && e.offsetWidth).map(e => {
    const b = getComputedStyle(e, '::before'), f = k => parseFloat(b[k]) || 0, whole = b.boxSizing === 'border-box';
    return { e, box: size(e), k: f('paddingLeft') / 11, src: b.borderImageSource.match(/url\("?(.+?)"?\)/)?.[1], w: f('width') + (whole ? 0 : f('paddingLeft') + f('paddingRight')), h: f('height') + (whole ? 0 : f('paddingTop') + f('paddingBottom')) };
  });
  for (const { e, box, k, src, w, h } of list) if (k && src) {
    const at = [210, 240, 260, 160].map(v => n(v * k)), out = [40, 130, 90, 50].map(v => n(v * k)), one = v => slab(src.replace(/-(up|dn)\./, `-${v}.`), n(w + out[1] + out[3]), n(h + out[0] + out[2]), at, q);
    const [up, dn] = await Promise.all([one('up'), one('dn')]).catch(() => []); if (me !== fuseN) return; if (!up || !dn || size(e) !== box) continue;
    e.box = box; e.style.setProperty('--ou', `url(${up.src})`); e.style.setProperty('--od', `url(${dn.src})`); e.style.setProperty('--oi', out.map(v => v + 'px').join(' ')); e.classList.add('pre');
    requestAnimationFrame(() => requestAnimationFrame(() => { e.classList.remove('pre'); if (e.box === box) e.classList.add('one') }));
  }
}
px(); { const o = new ResizeObserver(px); [document.body, ...$$('.hero-copy,.top nav'), ...snapped].forEach(e => o.observe(e)) }
addEventListener('resize', px); addEventListener('load', px); setTimeout(px, 1500); document.fonts?.ready.then(px);      // the words above a key can still change after the first pass: the visitor's system, the fonts
let snapT; addEventListener('transitionend', e => { if (e.target.matches?.('.ticket,.tk .cap')) { clearTimeout(snapT); snapT = setTimeout(px, 120) } });
if (!calm) root.classList.add('cam');                                     // sections turn transparent: the canvas draws their colour, so a frame never shows a seam

function measure() {
  vw = innerWidth; vh = $('.hero-in').offsetHeight || innerHeight;
  const k = vw / vh < .9 ? 'm' : 'd';
  geo.forEach(g => dim([...g.out || [], ...g.in || []], 1));      // the new list knows nothing of what the old one had faded
  geo = flies.map(el => { const r = el.getBoundingClientRect(); return { el, id: el.dataset.fly, top: r.top + scrollY, h: r.height } }); edges();
  if (k !== kind) { kind = k; boot() } else fit();
  kick();
}
const kids = el => [...el.children].flatMap(c => c.matches('.wrap') && !c.matches('.facts,.pass,.film,.race,.cmp,.open') ? [...c.children] : [c]);
function edges() {                                                        // the blocks that leave before a flight and the ones that come in as it lands
  if (calm) return; geo.forEach(g => { const a = g.el.previousElementSibling, b = g.el.nextElementSibling, Y = e => e.getBoundingClientRect(); g.out = g.in = [];
    if (a?.matches('.sec')) { const end = Y(a).bottom; g.out = kids(a).filter(e => Y(e).height && Y(e).bottom > end - vh * .8) }
    if (b?.matches('.sec')) { const t = Y(b).top; g.in = kids(b).filter(e => Y(e).height && Y(e).top < t + vh * .62) } g.o = g.i = 1 });
}
const dim = (l, o) => l.forEach(e => { e.style.opacity = o === 1 ? '' : o; e.style.translate = '' });
function fit() {
  if (!meta) return;
  const [w, h] = cv.dataset.hero ? meta.size : meta.fsize, s = Math.max(vw / w, vh / h);
  cover = s; wide = kind === 'd' ? Math.min(s, vh / h * 1.111, vw / w) : s; map = { s, dy: map.dy, out: map.out }; pose(map.dy || 0, map.out || 0, true);
  if (kind === 'm') for (const [id, sel, at] of [['fn', '.hero .cta', meta.peep[1] - meta.gaze.w * .29], ['end', '.last .hero-copy', Math.min(meta.end.peep[1] - meta.gaze.w * .29, ...meta.end.screen.map(q => q[1] - 60))]]) {   // small phones: Peep sits below the words
    const k = Math.max(vw / meta.size[0], vh / meta.size[1]), el = $(sel), box = el.parentElement.closest('.hero-in').getBoundingClientRect(), r = el.getBoundingClientRect();
    sink[id] = clamp(r.bottom - box.top + 4 - (at * k + (vh - meta.size[1] * k) / 2), 0, vh * .34);
  } else sink.fn = sink.end = 0;
  heroDirty = true; if (cv.dataset.hero) hits();
}
let cover = 1, wide = 1;
function pose(dy, out = 0, force) {                                       // out: 1 = the whole pad is in view. It then fits the window, so the words have room (wide: to the right; squarish: a little low); up close it covers the window
  if (!force && dy === map.dy && out === map.out) return; const [w, h] = cv.dataset.hero ? meta.size : meta.fsize, s = lerp(cover, wide, out);
  map = { s, dy, out, x: kind !== 'd' ? (vw - w * s) / 2 : w * s < vw ? vw - w * s : lerp((vw - w * s) / 2, vw - w * s, out), y: (vh - h * s) * (vw / vh > 1.6 ? lerp(.5, .95, out) : kind === 'd' ? lerp(.5, .64, out) : .5) + dy }; cv.style.transform = `translate(${map.x}px,${map.y}px) scale(${s})`;
  const e = s < cover * .995 && vw / vh < 1.6 ? clamp((1 - s / cover) * 30, 0, 7).toFixed(1) : 0; cv.style.maskImage = e ? `linear-gradient(#0000,#000 ${e}%,#000 ${100 - e}%,#0000)` : '';      // smaller than the window: no edge where the picture ends
}
function paint(c) { if (flat === c) return; flat = c; cam.style.background = c || '#ffd84d'; cv.style.visibility = c ? 'hidden' : 'visible'; if (c) lcd.style.visibility = tint.style.visibility = 'hidden'; root.style.setProperty('--bg', c || '#ffd84d'); $('meta[name=theme-color]').content = c || '#ffd84d'; top.classList.toggle('solid', !!c); top.classList.toggle('on-ink', c === HEX.glass) }
async function boot() {
  const k = kind, P = `${B}assets/pad/${k}/`;
  const [m, h] = await Promise.all([fetch(P + 'meta.json' + V).then(r => r.json()), load(P + 'hero.webp' + V)]);
  if (k !== kind) return;
  m.fsize = m.flights.fn.size; meta = m; hero = { img: h }; frames = {}; cv.dataset.hero = 1; cv.width = m.size[0]; cv.height = m.size[1];
  fit(); tick();
  load(P + 'end.webp' + V).then(i => { hero.end = i; lastFrame = ''; kick() }, () => {});
  if (calm) return; if (scrollY > 20) need('fn');
  const [g, t, d, ...ks] = await Promise.all(['gaze', 'talk', 'done', ...Object.keys(m.keys).map(x => 'key-' + x)].map(n => load(P + n + '.webp' + V)));
  if (k !== kind) return;
  Object.assign(hero, { gaze: g, talk: t, done: d, keys: Object.fromEntries(Object.keys(m.keys).map((x, i) => [x, ks[i]])) }); heroDirty = true; kick(); need('fn');
  if (scrollY < vh * .3) demo();
  const names = Object.keys(m.keys), depths = (pre, ds) => Promise.all(names.flatMap(x => ds.map(d => load(P + `${pre}-${x}-${d}.webp` + V)))).then(r => Object.fromEntries(names.map((x, i) => [x, ds.map((d, j) => [d / 100, r[i * ds.length + j]])])));
  depths('key', [35, 70]).then(r => { if (k === kind) hero.mids = r }, () => {});
  hero.rest = () => { hero.rest = null; const flat = (n, i) => { if (k === kind) hero[n] = i; self.createImageBitmap?.(i).then(b => { if (k === kind) hero[n] = b }, () => {}) }; if (hero.end) flat('end', hero.end); load(P + 'hop.webp' + V).then(i => { flat('hop', i); kick() }, () => {});          // unpacked before the flight lands: the browser drops the pixels of a picture it hasn't drawn for a while, and unpacking took three frames
    depths('end', [50, 100]).then(r => { if (k === kind) { hero.down = r; kick() } }, () => {}) };      // the ending's moving parts: fetched on the way there
}
const unpack = self.createImageBitmap ? b => createImageBitmap(b) : b => load(URL.createObjectURL(b));
function need(id) {                                                       // fetch one flight's frames, coarse first; they stay compressed
  if (!meta || frames[id] || !meta.flights[id]) return;
  const n = meta.flights[id].n, f = frames[id] = { n, blob: Array(n), im: Array(n), busy: new Set, at: Math.round((prog[id] || 0) * (n - 1)) }, P = `${B}assets/pad/${kind}/${id}/`, order = [n - 1];
  for (const step of [8, 4, 2, 1]) for (let i = 0; i < n; i += step) if (!order.includes(i)) order.push(i);
  let q = 0; const next = (i = order[q++], tries = 3) => i !== undefined && fetch(P + String(i).padStart(2, '0') + '.webp' + V).then(r => r.ok ? r.blob() : Promise.reject()).then(b => { f.blob[i] = b; ready(id); next() }, () => tries > 1 ? setTimeout(next, 500, i, tries - 1) : next());
  for (let i = 0; i < 6; i++) next();
}
const ORDER = ['fn', 'a', 'r', 'peep', 'glass', 'end'];
function ready(id, at) {                                                  // unpack off the main thread, and only around the frame on screen: a whole page of open frames is over a gigabyte
  const f = frames[id]; if (!f) return; if (at !== undefined) f.at = at;
  const live = id === active, far = active && Math.abs(ORDER.indexOf(id) - ORDER.indexOf(active)) > 1, keep = new Set(), add = i => i >= 0 && i < f.n && keep.add(i);
  for (let d = 0; d < 3; d++) { add(f.at + d); add(f.at - d) } if (!far) for (let i = 0; i < f.n; i += 8) add(i); if (live) for (let d = 3; d < 10; d++) { add(f.at + d); add(f.at - d) }
  f.im.forEach((b, i) => { if (b && !keep.has(i)) { b.close?.(); delete f.im[i] } });
  for (const i of keep) { if (f.busy.size > 4) break; if (f.im[i] || !f.blob[i] || f.busy.has(i)) continue; f.busy.add(i); unpack(f.blob[i]).then(b => { f.im[i] = b; if (id === active) { lastFrame = ''; kick() } }, () => { f.blob[i] = null }).finally(() => { f.busy.delete(i); if (frames[id] === f) ready(id) }) }
}

function quad(w, h, q) {                                                  // rectangle -> any four corners, as a CSS matrix3d
  const [x0, y0, x1, y1, x2, y2, x3, y3] = q, dx1 = x1 - x2, dx2 = x3 - x2, dx3 = x0 - x1 + x2 - x3, dy1 = y1 - y2, dy2 = y3 - y2, dy3 = y0 - y1 + y2 - y3;
  const den = dx1 * dy2 - dx2 * dy1, g = (dx3 * dy2 - dx2 * dy3) / den, k = (dx1 * dy3 - dx3 * dy1) / den;
  const a = x1 - x0 + g * x1, b = x3 - x0 + k * x3, d = y1 - y0 + g * y1, e = y3 - y0 + k * y3;
  return `matrix3d(${a / w},${d / w},0,${g / w},${b / h},${e / h},0,${k / h},0,0,1,0,${x0},${y0},0,1)`;
}
function place(q) {
  const c = q.map((v, i) => v * map.s + (i % 2 ? map.y : map.x)), wide = Math.hypot(c[2] - c[0], c[3] - c[1]);
  lcd.style.visibility = tint.style.visibility = wide > 60 && wide < vw * 3 ? 'visible' : 'hidden'; lcd.style.transform = tint.style.transform = quad(562, 142, c);
}
const hull = pts => { const p = [...pts].sort((a, b) => a[0] - b[0] || a[1] - b[1]), c = (o, a, b) => (a[0] - o[0]) * (b[1] - o[1]) - (a[1] - o[1]) * (b[0] - o[0]), h = q => { const r = []; for (const x of q) { while (r.length > 1 && c(r.at(-2), r.at(-1), x) <= 0) r.pop(); r.push(x) } r.pop(); return r }; return [...h(p), ...h(p.reverse())] };
function hits() {                                                         // real buttons over the rendered keys, on the opening's pad and the ending's
  $$('.pad-keys').forEach(box => { const { keys, peep } = box.closest('.last') ? meta.end : meta, dy = (box.closest('.last') ? sink.end : sink.fn) - (map.dy || 0); if (keys) $$('button', box).forEach(b => {
    const k = b.dataset.key, r = 1.02 * meta.peep_r || meta.gaze?.w * .27;
    const pts = k === 'peep' ? Array.from({ length: 16 }, (_, i) => [peep[0] + r * Math.cos(i * Math.PI / 8), peep[1] + r * Math.sin(i * Math.PI / 8)]) : hull([...keys[k].top, ...keys[k].base]);
    const q = pts.map(([x, y]) => [x * map.s + map.x, y * map.s + map.y + dy]), x0 = Math.min(...q.map(p => p[0])), y0 = Math.min(...q.map(p => p[1])), x1 = Math.max(...q.map(p => p[0])), y1 = Math.max(...q.map(p => p[1]));
    b.style.cssText = `width:${x1 - x0}px;height:${y1 - y0}px;transform:translate(${x0}px,${y0}px);clip-path:polygon(${q.map(p => `${(p[0] - x0).toFixed(1)}px ${(p[1] - y0).toFixed(1)}px`).join()})`;
  }) });
}

function big2() { if (!cv.dataset.hero) { cv.dataset.hero = 1; cv.width = meta.size[0]; cv.height = meta.size[1]; fit() } }
function drawHero() {
  big2(); pose(sink.fn, 1);
  cx.clearRect(0, 0, cv.width, cv.height); cx.drawImage(hero.img, 0, 0);
  if (!hero.gaze) return;
  const sh = peep.mode === 'gaze' ? 'gaze' : peep.mode, m = meta[sh];
  let i;
  if (sh === 'gaze') i = peep.blink ? m.n - 1 : Math.round(clamp((peep.x + 1) / 2) * 6) * 4 + Math.round(clamp((peep.y + 1) / 2) * 3);
  else i = Math.min(m.n - 1, peep.f);
  cx.clearRect(meta.at[0], meta.at[1], m.w, m.h);
  cx.drawImage(hero[sh], (i % m.cols) * m.w, Math.floor(i / m.cols) * m.h, m.w, m.h, meta.at[0], meta.at[1], m.w, m.h);
  presses(meta.keys, meta.peep, hero.img, k => [[0], ...(hero.mids?.[k] || []), [1, hero.keys[k]]]);
}
function presses(keys, bird, up, steps) {                                 // the keys that are down, and the ring around the one the keyboard is on
  const out = k => hull([...keys[k].top, ...keys[k].base]), path = q => { cx.beginPath(); q.forEach(([x, y], i) => i ? cx.lineTo(x, y) : cx.moveTo(x, y)); cx.closePath() };
  const soft = (q, r) => { const c = q.at(-1), a = q[0]; cx.beginPath(); cx.moveTo((a[0] + c[0]) / 2, (a[1] + c[1]) / 2); q.forEach((p, i) => cx.arcTo(...p, ...q[(i + 1) % q.length], r)); cx.closePath() };
  for (const k in press) if (press[k] > .01 && keys[k]) {
    const q = out(k), mx = q.reduce((s, p) => s + p[0], 0) / q.length, my = q.reduce((s, p) => s + p[1], 0) / q.length;
    cx.save(); path(q.map(([x, y]) => [mx + (x - mx) * 1.05, my + (y - my) * 1.06])); cx.clip(); pressed(keys[k].at, up, steps(k), press[k]); cx.restore();
  }
  if (focused) { cx.save(); cx.lineWidth = 9; cx.lineJoin = 'round'; cx.strokeStyle = '#10201c'; if (focused === 'peep') { cx.beginPath(); cx.arc(...bird, meta.gaze.w * .27, 0, 7) } else soft(keys[focused].top, 58); cx.stroke(); cx.restore() }
}
function sinkKeys(dt) {                                                   // down fast, up a little slower
  let more = false; for (const k in goal) { const d = goal[k] - (press[k] || 0); if (Math.abs(d) > .01) { press[k] = (press[k] || 0) + d * (1 - Math.exp(-dt / (d > 0 ? 24 : 46))); more = true } else if (press[k] !== goal[k]) { press[k] = goal[k]; more = true } } return more;
}
function pressed([x, y], up, steps, a) {                                  // a key at depth a: the two rendered depths around it, adding up to one, so the shadow under the key stays whole
  let i = 1; while (i < steps.length - 1 && steps[i][0] < a) i++; const [d0, m0] = steps[i - 1], [d1, m1] = steps[i], t = clamp((a - d0) / (d1 - d0) * 2.4 - .7), w = m1.width, h = m1.height;
  cx.clearRect(x, y, w, h); cx.globalCompositeOperation = 'lighter'; cx.globalAlpha = 1 - t; m0 ? cx.drawImage(m0, x, y) : cx.drawImage(up, x, y, w, h, x, y, w, h); cx.globalAlpha = t; cx.drawImage(m1, x, y);
}
function drawFlight(id, p) {
  if (id === 'end') p = p && lerp(.055, 1, p);                             // the glass is plain black for its first frames: skip them
  if (!meta.flights[id]) return; const f = frames[id], n = meta.flights[id].n, want = Math.round(p * (n - 1)); let i = want;
  if (!f) need(id); else if (f.at !== want) ready(id, want);
  if (!f?.im.some(Boolean)) { const c = HEX[p < .5 && FROM[id] || id] || '#ffd84d'; cx.fillStyle = c; cx.fillRect(0, 0, cv.width, cv.height); lastFrame = ''; lcd.style.visibility = tint.style.visibility = 'hidden'; return }
  const im = f.im; for (let d = 0; d < n && !im[i]; d++) i = im[want - d] ? want - d : im[want + d] ? want + d : want;
  const key = id + i + '|' + (p > .8 || p < .2 || FROM[id] === undefined || id === 'end' ? p.toFixed(3) : ''); if (key === lastFrame) return; lastFrame = key;
  if (id === 'end' && p === 1 && hero.end) { big2(); pose(sink.end, 1); cx.clearRect(0, 0, cv.width, cv.height); cx.drawImage(hero.end, 0, 0); if (bow && hero.hop) drawBow(); if (hero.down) presses(meta.end.keys, meta.end.peep, hero.end, k => [[0], ...hero.down[k]]); place(meta.end.screen.flat()); return }
  if (cv.dataset.hero) { delete cv.dataset.hero; cv.width = meta.fsize[0]; cv.height = meta.fsize[1]; fit() }
  const out = id === 'fn' ? 1 - clamp(p * 2) : id === 'end' ? clamp(p * 2 - 1) : 0; pose((sink[id] || 0) * out, out);
  cx.clearRect(0, 0, cv.width, cv.height); if (im[i]) cx.drawImage(im[i], 0, 0);
  const wash = (c, a) => { cx.globalAlpha = a; cx.fillStyle = c; cx.fillRect(0, 0, cv.width, cv.height); cx.globalAlpha = 1 };   // the key's own shade eases into the section's flat colour
  if (HEX[id] && p > .83) wash(HEX[id], clamp((p - .83) / .11));           // only while the key fills the window, so the yellow around it is never muddied
  if (FROM[id] && p < .07) wash(HEX[FROM[id]], clamp(1 - p / .07));
  place(meta.flights[id].screen[i]);
}
function drawBow() {
  const b = meta.bye, f = Math.min(b.n - 1, bow.f);
  cx.clearRect(b.at[0], b.at[1], b.w, b.h); cx.drawImage(hero.hop, (f % b.cols) * b.w, Math.floor(f / b.cols) * b.h, b.w, b.h, b.at[0], b.at[1], b.w, b.h);
}
let bow = null;
function curtsy(now) {                                                    // fn goes down, the button goes with it, Peep hops
  if (!bow) { bow = { t: now + 350, f: 0, down: 0 }; show('end', true) } const t = now - bow.t, d = t < 0 || t > 300 ? 0 : t < 60 ? t / 60 : t < 190 ? 1 : 1 - (t - 190) / 110, f = Math.max(0, Math.floor((t - 120) / 42));
  if (d !== bow.down || f !== bow.f) { if (bow.down || d) press.fn = Math.max(d, goal.fn || 0); bow.down = d; bow.f = f; lastFrame = '' } bye.classList.toggle('dip', d > .5); return f < meta.bye.n;
}
function range(g) {                                                       // where a flight starts and ends, in scroll px: it lands with the next heading already in the middle of the window
  if (g.id === 'fn') return [g.top + vh * .03, g.top + g.h - vh * .35];
  if (g.id === 'end') return [g.top - vh * .46, g.top + vh * .4];
  return [g.top - vh * .46, g.top + g.h - vh * .35];
}
const copy = $('.hero .hero-copy'), bye = $('.last .hero-copy');
let raf = 0, last = 0, idleT;
function tick(now = performance.now()) {
  raf = 0; if (!meta) return;
  const dt = Math.min(50, now - last || 16); last = now; let more = false;
  const y = scrollY, g = geo.find(g => y + vh > g.top && y < g.top + g.h), past = geo.at(-1), off = Math.max(0, y - (past.top + past.h - vh));
  cam.style.transform = off ? `translateY(${-off}px)` : ''; cam.classList.toggle('free', off > 0);      // the last picture leaves with the page
  if (g) {
    const [a, b] = range(g), t = clamp((y - a) / (b - a)), c = prog[g.id] ?? t, p = Math.abs(t - c) < .001 ? t : lerp(c, t, 1 - Math.exp(-dt / 70)); prog[g.id] = p; if (p !== t) more = true;
    if (!calm) paint(p <= 0 && FROM[g.id] ? HEX[FROM[g.id]] : p >= 1 && HEX[g.id] ? HEX[g.id] : '');
    if (g.id === 'fn' && !calm) { const o = 1 - clamp((p - .03) / .13); copy.style.opacity = o; copy.style.pointerEvents = o > .5 ? '' : 'none' }
    if (g.id === 'end' && !calm) { const o = clamp((p - .78) / .16); bye.style.opacity = o; bye.style.pointerEvents = o > .5 ? '' : 'none' }
    if (active !== g.id) { active = g.id; for (const k in frames) ready(k, k === g.id ? undefined : Math.round((prog[k] || 0) * (frames[k].n - 1))); clearTimeout(idleT); show(g.id === 'fn' ? 'idle' : HOLD[g.id]) }
    if (g.id === 'fn' && p < .004 || calm && g.id !== 'end') {
      if (sinkKeys(dt)) heroDirty = more = true;
      if (peep.mode !== 'gaze') { const f = Math.floor((now - peep.t0) / 66), n = meta[peep.mode].n; more = true; if (f !== peep.f) { peep.f = f; heroDirty = true } if (f >= n) { if (peep.loop) peep.t0 = now; else peep.mode = 'gaze'; peep.f = 0 } }
      else { const nx = lerp(peep.x, peep.tx, 1 - Math.exp(-dt / 110)), ny = lerp(peep.y, peep.ty, 1 - Math.exp(-dt / 110)); if (Math.abs(nx - peep.x) + Math.abs(ny - peep.y) > .002) { peep.x = nx; peep.y = ny; heroDirty = more = true } }
      if (heroDirty || !cv.dataset.hero) { drawHero(); heroDirty = false; lastFrame = ''; place(meta.screen.flat()) }
    } else { if (g.id === 'end' && (calm || p === 1)) { if (hero.hop && !calm && curtsy(now)) more = true; if (sinkKeys(dt)) { more = true; lastFrame = '' } if (endDirty) { endDirty = false; lastFrame = '' } } else if (g.id === 'end' && p < .6) { bow = null; for (const k in goal) press[k] = goal[k] = 0 } if (g.id === 'end') hero.rest?.(); drawFlight(g.id, calm ? 1 : p) }
  } else { active = null; let on = ''; for (const g of geo) { prog[g.id] = y > g.top ? 1 : 0; if (y > g.top && HEX[g.id]) on = HEX[g.id] } if (!calm) paint(on); if (off) paint(''); else lcd.style.visibility = tint.style.visibility = 'hidden' }
  if (!calm) for (const g of geo) {                                       // after the camera has moved, or a jump leaves a section unseen: what leaves is gone before the camera pulls back, what comes in fades up as the key fills the window
    const y = g.top - scrollY, o = y > 0 ? clamp((y / vh - .46) / .17) : 1, i = y < vh && y > -g.h ? clamp(((prog[g.id] || 0) - .945) / .055) : 1;
    if (g.out.length && g.o !== o) dim(g.out, g.o = o); if (g.in.length && g.i !== i) dim(g.in, g.i = i);
  }
  if (more) kick();
}
const kick = () => { raf ||= requestAnimationFrame(tick) };

/* what the pad's screen says */
let typing = 0;
async function show(k, type) {
  const id = ++typing, s = SAY[k] || SAY.idle, b = $('b', lcd), sp = $('span', lcd); b.textContent = s[0];
  lcd.classList.toggle('on', k === 'fn' && !!type);
  if (!type) { sp.textContent = s[1]; return }
  sp.textContent = ''; const u = zh ? [...s[1]] : s[1].split(/(?<= )/);
  for (const w of u) { if (id !== typing) return; sp.textContent += w; await wait(zh ? 70 : 105) }
  if (id === typing) lcd.classList.remove('on');
}
let demoOn = false;
[copy, bye].forEach(el => el.addEventListener('focusin', () => { if (el.style.opacity < .9) (el === bye ? $('#get') : $('#hero')).scrollIntoView() }));      // the keyboard can reach them while they are faded
const later = ms => { clearTimeout(idleT); idleT = setTimeout(() => active === 'fn' ? show('idle') : active === 'end' && show('end'), ms) };
async function demo() {                                                   // the hero plays one dictation by itself
  if (demoOn || calm) return; demoOn = true; await wait(700); if (scrollY > vh * .3) return;
  goal.fn = 1; kick(); await wait(170); goal.fn = 0; kick(); talk(true); await show('fn', true); talk(false);
  await wait(300); goal.fn = 1; kick(); await wait(150); goal.fn = 0; kick(); later(3200);
}
function talk(on) { if (on) { peep.mode = 'talk'; peep.loop = true; peep.t0 = performance.now(); peep.f = 0 } else { peep.loop = false } kick() }
function down(k, real = true) {
  clearTimeout(idleT); if (k === 'peep' && active === 'end') { bow = { t: performance.now() - 120, f: 0, down: 0 }; if (real) chirp(); show('peep'); kick(); later(1800); return }
  if (k === 'peep') { peep.mode = 'done'; peep.loop = false; peep.t0 = performance.now(); peep.f = 0; if (real) chirp(); show('peep'); kick(); later(1800); return }
  goal[k] = 1; if (real) thock(k === 'fn' ? .8 : 1); kick(); talk(true); show(k, true).then(() => { talk(false); later(3600) });
}
const up = k => { if (k !== 'peep') { goal[k] = 0; kick() } };
$$('.pad-keys button').forEach(b => {
  const k = b.dataset.key;
  b.addEventListener('pointerdown', () => { demoOn = true; focused = null; down(k); addEventListener('pointerup', () => up(k), { once: true }); addEventListener('pointercancel', () => up(k), { once: true }) });
  b.addEventListener('keydown', e => { if ((e.key === 'Enter' || e.key === ' ') && !e.repeat) { e.preventDefault(); demoOn = true; down(k); setTimeout(() => up(k), 140) } });
  b.addEventListener('focus', () => { if (b.matches(':focus-visible')) { demoOn = true; focused = k; heroDirty = endDirty = true; kick(); show(k) } });
  b.addEventListener('blur', () => { focused = null; heroDirty = endDirty = true; kick() });
});
addEventListener('keydown', e => {                                       // the letters on your own keyboard press the pad's keys
  if (e.metaKey || e.ctrlKey || e.altKey || e.repeat || active !== 'fn' && !(active === 'end' && prog.end === 1) || active === 'fn' && scrollY > vh * .5 || /input|textarea|select/i.test(e.target.tagName)) return;
  const k = { a: 'A', v: 'V', c: 'C', t: 'T', r: 'R', f: 'fn' }[e.key.toLowerCase()]; if (!k) return; demoOn = true; down(k); addEventListener('keyup', () => up(k), { once: true });
});
addEventListener('pointermove', e => { if (!meta || scrollY > vh) return; const x = meta.peep[0] * map.s + map.x, y = meta.peep[1] * map.s + map.y; peep.tx = clamp(-(e.clientX - x) / (vw * .42), -1, 1); peep.ty = clamp((e.clientY - y) / (vh * .5), -1, 1); if (peep.mode === 'gaze') kick() }, { passive: true });
if (!calm) setInterval(() => { if (active === 'fn' && peep.mode === 'gaze' && Math.abs(peep.x) + Math.abs(peep.y + .33) < .5) { peep.blink = heroDirty = true; kick(); setTimeout(() => { peep.blink = false; heroDirty = true; kick() }, 120) } }, 3700);

/* ---------------------------------------------------------------- header, dock */
const reel = $('#reel'), secs = $$('.dock a').map(a => ({ a, el: $(a.hash) })), top = $('.top'), ink = $('.sec.ink');
let py = 0, up0 = 0;
function chrome() {
  const y = scrollY, dy = y - py; py = y; up0 = dy < 0 ? up0 - dy : 0;      // comes back after a real scroll up, not a jitter
  if (dy > 0 && y > vh * .05) top.classList.add('away'); else if (up0 > 60 || y < vh * .05) top.classList.remove('away');
  const m = y + vh * .5; let on = secs[0]; for (const s of secs) { const t = s.el.getBoundingClientRect().top + y; if (m >= t) on = s }
  const fly = geo.some(g => { const [a, b] = range(g); return y > a - vh * .25 && y < b }), rr = reel.getBoundingClientRect();
  $('.dock').classList.toggle('off', y < vh * .6 || fly || y > geo.at(-1)?.top || rr.top < vh * .4 && rr.bottom > vh * .7);
  secs.forEach(s => { s.a.classList.toggle('on', s === on); s === on ? s.a.setAttribute('aria-current', 'true') : s.a.removeAttribute('aria-current') });
  if (calm) { const r = ink.getBoundingClientRect(); top.classList.toggle('on-ink', r.top < 40 && r.bottom > 40) }
}
addEventListener('scroll', () => { kick(); chrome() }, { passive: true });
let rz; addEventListener('resize', () => { clearTimeout(rz); rz = setTimeout(() => { measure(); wave(); kick() }, 120) });
flies.forEach(el => seen(el, on => on && !calm && need(el.dataset.fly), { rootMargin: '180% 0px' }));

/* ---------------------------------------------------------------- dictation: words with a volume */
const say = $('#say'), big = $('[data-raw]', say), alt = $('[data-alt]', say), cap = $('[data-cap]', say), W = $$('.w', big);
let run = 0;
const caption = k => cap.textContent = root.classList.contains('os-linux') && cap.dataset[k + 'Linux'] || /os-(win|linux)/.test(root.className) && cap.dataset[k + 'Pc'] || cap.dataset[k];
const has = (w, c) => c.split(',').some(x => w.classList.contains(x)), word = (w, i) => w.textContent = i ? w.dataset.c : w.dataset.o;
W.forEach(w => { if (w.dataset.c) w.dataset.o = w.textContent });
function reset() { W.forEach(w => { w.fall?.cancel(); w.getAnimations().forEach(a => a.cancel()); w.classList.remove('off', 'in', 'fall'); if (w.dataset.c) word(w, 0); w.style.left = w.style.top = '' }); big.classList.remove('clean', 'fixed') }
function hold() {      // the tallest state sets the height, so nothing below jumps
  big.classList.add('still'); big.style.minHeight = alt.style.minHeight = ''; const m = alt.cloneNode(), src = document.createElement('small'), h = [big.offsetHeight], tall = () => h.push(m.offsetHeight); m.style.cssText = 'display:block;position:absolute;visibility:hidden;inset:0 0 auto;min-height:0'; alt.after(m);
  src.textContent = say.dataset.src; m.append(src, say.dataset.tr); tall(); m.textContent = ''; const { eds } = rows(m); tall(); eds.forEach(put); tall(); m.remove(); big.style.minHeight = alt.style.minHeight = Math.max(...h) + 'px'; big.classList.remove('still');
}
async function speak() {
  const id = ++run; delete say.dataset.v; reset(); hold(); W.forEach(w => w.classList.add('off'));
  caption('say'); await wait(350);
  for (const [i, w] of W.entries()) {
    if (id !== run) return; w.classList.remove('off'); w.classList.add('in'); await wait(90 + w.textContent.length * (zh ? 85 : 32) + 60 * w.style.getPropertyValue('--l'));
    if (i === W.length - 3) { const k = $('[data-do=list]', say); k.classList.add('auto'); setTimeout(() => k.classList.remove('auto'), 420) }
  }
  await wait(500); if (id !== run) return; caption('listcap'); settle('x,y', 'clean'); await wait(1500); if (id !== run) return; other('list'); const l = run; await wait(1500); if (l !== run) return; const k = $('[data-do=edit]', say); k.classList.add('auto'); setTimeout(() => k.classList.remove('auto'), 420); other('edit');
}
/* the words of one kind fall off the page, the rest close up */
function settle(kind, cls, fast) {
  W.forEach(w => w.classList.remove('in', 'off'));
  const base = big.getBoundingClientRect(), was = new Map(W.map(w => [w, w.getBoundingClientRect()]));
  if (!fast) W.filter(w => has(w, kind)).forEach((w, i) => {
    const r = was.get(w); w.classList.add('fall'); w.style.left = r.left - base.left + 'px'; w.style.top = r.top - base.top + 'px';
    const floor = Math.max(vh * .4, Math.min(vh * 1.05, say.closest('.sec').getBoundingClientRect().bottom) - r.top + 200), tilt = (i % 2 ? 1 : -1) * (20 + 26 * Math.random()), dx = (i % 2 ? 1 : -1) * 40 * Math.random();
    const f = w.fall = w.animate([{ transform: 'none', easing: 'cubic-bezier(.3,0,.6,1)' }, { transform: `translate(${dx * .2}px,-18px) rotate(${tilt * .25}deg)`, offset: .14, opacity: 1, easing: 'cubic-bezier(.5,0,1,.6)' }, { transform: `translate(${dx}px,${floor}px) rotate(${tilt}deg)`, opacity: 0 }], { duration: 1050, delay: i * 85, fill: 'forwards' }); f.onfinish = () => { w.classList.remove('fall'); w.style.left = w.style.top = ''; f.cancel() };
  });
  W.forEach(w => w.dataset.c && word(w, 1));
  big.classList.add(cls); big.classList.toggle('fixed', kind !== 'x');
  if (!fast) W.filter(w => !has(w, kind)).forEach((w, i) => { const a = was.get(w), b = w.getBoundingClientRect(); if (!a.width || !b.width) return; const far = Math.abs(a.top - b.top) > 9;      // along its line a word slides; to another line it fades over, so words never cross
    w.animate(far ? [{ opacity: 0 }, { opacity: 1 }] : [{ transform: `translate(${a.left - b.left}px,0) scaleX(${a.width / b.width})`, transformOrigin: '0 90%' }, { transform: 'none', transformOrigin: '0 90%' }], { duration: far ? 380 : 560, delay: far ? 620 : 260 + i * 20, easing: far ? 'ease-out' : 'cubic-bezier(.3,1.2,.5,1)', fill: 'backwards' }) });
}
function clean(fast) { big.classList.remove('fixed'); settle('x', 'clean', fast); caption('clean') }
/* the list, and over it the line for what is said to change it: its words are there from the start, unseen, so nothing moves */
const EDIT = JSON.parse(say.dataset.edit), span = (text, cls = '') => Object.assign(document.createElement('span'), { textContent: text, className: cls }), put = ([s, b]) => { if (b[0] === ' ') s.before(' '); s.textContent = b.trim(); s.className = 'ed' };
function rows(el) {
  const said = document.createElement('small'), ol = document.createElement('ol'), eds = [], line = span(''); said.className = 'said'; said.innerHTML = '<i class="lv"><i></i><i></i><i></i><i></i><i></i></i>';
  const heard = (zh ? EDIT.say.match(/[\x21-\x7e]+ ?|./g) : EDIT.say.split(/(?<= )/)).map(x => span(x, 'q')); line.append(...heard); said.append(line);
  EDIT.list.forEach(row => { const li = document.createElement('li'), t = span(''); row.forEach(([a, b]) => { const s = span(a); if (b) eds.push([s, b]); t.append(s) }); li.append(t); ol.append(li) });
  el.append(said, ol); return { said, heard, eds };
}
/* voice editing: the change is said over the list, the old word is struck out, the new one takes its place */
async function fix(still) {
  const id = run, { said, heard, eds } = rows(alt); caption('editcap'); alt.classList.toggle('flat', still);
  if (calm) { heard.forEach(w => w.classList.add('on')); said.classList.add('done'); eds.forEach(put); return }
  await wait(still ? 350 : 900);
  for (const w of heard) { if (id !== run) return; w.classList.add('on'); await wait(zh ? 60 + 40 * w.textContent.trim().length : 140) }
  await wait(420); if (id !== run) return; said.classList.add('done');
  for (const e of eds) { if (e[0].textContent) { e[0].className = 'cut'; await wait(520); if (id !== run) return } put(e); thock(.6); await wait(420); if (id !== run) return }
}
function other(kind) {
  const still = kind === 'edit' && say.dataset.v === 'alt' && say.dataset.k === 'list';
  run++; say.dataset.v = 'alt'; say.dataset.k = kind; alt.textContent = ''; alt.classList.remove('flat'); alt.lang = document.documentElement.lang;
  if (kind === 'list') { rows(alt); caption('listcap') }
  else if (kind === 'edit') fix(still);
  else { alt.lang = zh ? 'en' : 'es'; const src = document.createElement('small'); src.lang = document.documentElement.lang; src.textContent = say.dataset.src; alt.append(src); say.dataset.tr.split(' ').forEach((x, i) => { const s = document.createElement('span'); s.className = 'w in'; s.style.cssText = `--l:.6;animation-delay:${i * 55}ms;animation-fill-mode:both`; s.textContent = x; alt.append(s, ' ') }); caption('trcap') }
}
$$('[data-do]', say).forEach(b => b.addEventListener('click', () => { const a = b.dataset.do; thock(); if (a === 'say') calm ? (delete say.dataset.v, clean(true)) : speak(); else other(a) }));
if (calm) other('list'); else { hold(); document.fonts?.ready.then(() => { if (!run) hold() }); W.forEach(w => w.classList.add('off'));      /* its full height from the start: a jump past it lands where it should */ let once = false; seen(say, on => { if (on && !once) { once = true; speak() } if (!on && once) { if (say.dataset.v !== 'alt') { run++; W.forEach(w => w.fall?.cancel()); reset(); clean(true) } } }, { threshold: .12 }) }

const race = $('.race'), clock = $('[data-clock]');
if (!calm) { let done = false; seen(race, on => { if (!on || done) return; done = true; race.classList.add('racing'); const t0 = performance.now(); (function f(n) { const s = Math.min(.39, (n - t0) / 1000); clock.textContent = s.toFixed(2); if (s < .39) requestAnimationFrame(f) })(t0) }, { threshold: .5 }) }

/* ---------------------------------------------------------------- the snap playground: use the real gesture on a sample window */
const play = $('#play');
{
  const scr = $('.scr', play), rect = $('[data-rect]', play), note = $('[data-note-el]', play), card = $('[data-card]', play), hand = $('[data-hand]', play), hint = $('[data-hint]'), log = $('[data-log]', play), inp = $('[data-in]', play), box = $('[data-box]', play), D = play.dataset;
  let job = 0, busy = false, sel = null, touched = false, snap = null; const past = [...log.children]; new MutationObserver(() => { let p; while (log.scrollHeight > log.clientHeight + 1 && (p = $('[data-past]', log))) p.remove(); log.scrollTop = 1e6 }).observe(log, { childList: true, subtree: true, characterData: true });
  const R = el => { const p = play.getBoundingClientRect(), r = el.getBoundingClientRect(); return { x: r.left - p.left, y: r.top - p.top, w: r.width, h: r.height } };
  const say = k => hint.textContent = D[k];
  const mode = () => D.m;
  const reset = () => { job++; busy = false; sel = null; inp.textContent = ''; box.classList.remove('hit'); $('[data-typing]', log)?.remove(); play.classList.remove('sel', 'noting', 'carded', 'live', 'held', 'over', 'auto'); card.classList.remove('swing'); say('hint' + mode()) };
  const tap = m => { play.dataset.k = m; setTimeout(() => delete play.dataset.k, 230) };
  function setMode(m, by) { reset(); if (by) tap(m); play.dataset.m = m; $$('[data-mode]').forEach(b => b.setAttribute('aria-selected', b.dataset.mode === m)); $('[data-title]', play).textContent = $('[data-title]', play).dataset[m.toLowerCase()]; log.replaceChildren(...past.map(x => x.cloneNode(true))); inp.textContent = ''; box.classList.remove('hit'); say('hint' + m); if (by) auto(500) }
  function draw(a, b) { const s = R(scr), x = clamp(Math.min(a.x, b.x), s.x, s.x + s.w), y = clamp(Math.min(a.y, b.y), s.y, s.y + s.h), X = clamp(Math.max(a.x, b.x), s.x, s.x + s.w), Y = clamp(Math.max(a.y, b.y), s.y, s.y + s.h); sel = { x, y, w: X - x, h: Y - y }; rect.style.cssText = `left:${x}px;top:${y}px;width:${sel.w}px;height:${sel.h}px`; play.classList.add('sel') }
  function clip(w) {                                                      // the part of the window you dragged over
    const s = R(scr), pane = $(`.scr [data-pane="${mode()}"]`, play).cloneNode(true), c = document.createElement('div'), i = document.createElement('div'), k = Math.min(w / sel.w, w / sel.h); c.className = 'clip';
    c.style.cssText = `width:${sel.w * k}px;height:${sel.h * k}px`; i.style.cssText = `width:${s.w}px;height:${s.h}px;font-size:${getComputedStyle(scr).fontSize};transform:scale(${k}) translate(${s.x - sel.x}px,${s.y - sel.y}px)`; i.append(pane); c.append(i); return c;
  }
  async function type(el, text, id, ms) { el.textContent = ''; const u = zh || !text.includes(' ') ? [...text] : text.split(/(?<= )/); for (const x of u) { if (id !== job) return false; el.textContent += x; await wait(ms) } return id === job }
  async function finish() {                                               // the box is drawn
    const id = job, m = mode(); busy = true;
    if (m === 'A') {
      const w = note.offsetWidth || play.clientWidth * .24; play.classList.add('noting', 'live'); const nw = note.offsetWidth, nh = note.offsetHeight, right = sel.x + sel.w + 14;
      note.style.left = clamp(right + nw < play.clientWidth - 8 ? right : sel.x + sel.w - nw, 8, play.clientWidth - nw - 8) + 'px'; note.style.top = clamp(right + nw < play.clientWidth - 8 ? sel.y : sel.y + sel.h + 12, 8, play.clientHeight - nh - 8) + 'px';
      if (!await type($('p', note), D.note, id, zh ? 60 : 95)) return; await wait(550); if (id !== job) return;
      snap = clip(play.clientWidth * (vw < 760 ? .4 : .175)); $(':scope>.clip', card)?.remove(); card.prepend(snap); $(':scope>p', card).textContent = D.note;
      play.classList.remove('sel', 'noting', 'live'); play.classList.add('carded'); const cw = card.offsetWidth, n = R($('.notch', play)), to = { x: n.x + n.w / 2 - cw / 2, y: n.y + n.h + parseFloat(getComputedStyle(card).fontSize) * 1.6 - 1 }; home = to; put(to);
      if (!calm) card.animate([{ translate: `${sel.x}px ${sel.y}px`, scale: sel.w / cw, opacity: .6 }, { translate: `${to.x}px ${to.y}px`, scale: 1, opacity: 1 }], { duration: 480, easing: 'cubic-bezier(.3,1,.4,1)' }); setTimeout(() => card.classList.add('swing'), 380);
      busy = false; say('hintCard');
    } else {
      await wait(200); if (id !== job) return; play.classList.remove('sel'); play.classList.add('live'); await wait(m === 'C' ? 200 : 650); if (id !== job) return; play.classList.remove('live');
      const el = document.createElement(m === 'C' ? 'pre' : 'p'); el.textContent = m === 'C' ? D.copy : D.trans; inp.replaceChildren(el); box.classList.add('hit'); await wait(1300); if (id !== job) return; box.classList.remove('hit'); send(id);
    }
  }
  let home = { x: 0, y: 0 }, pos = { x: 0, y: 0 };
  const put = p => { pos = p; card.style.translate = `${p.x}px ${p.y}px` }          // not transform: the card swings about its string's end wherever it hangs;
  async function drop(id) { play.classList.remove('carded', 'held', 'over'); const p = document.createElement('p'); p.textContent = D.note; inp.replaceChildren(snap.cloneNode(true), p); box.classList.add('hit'); await wait(1100); if (id !== job) return; box.classList.remove('hit'); send(id) }
  async function send(id) { const u = document.createElement('div'); u.className = 'u'; u.append(...inp.childNodes); log.append(u); await wait(700); if (id !== job) return; const a = document.createElement('div'); a.className = 'a'; a.dataset.typing = ''; log.append(a); if (!await type(a, D['ans' + mode()], id, zh ? 32 : 48)) return; delete a.dataset.typing; if (D['chip' + mode()]) { const f = document.createElement('div'); f.className = 'fc'; f.innerHTML = '<span></span><b>+1</b><b>−1</b>'; f.firstChild.textContent = D['chip' + mode()]; log.append(f) } say('hintDone'); play.classList.remove('auto'); busy = false }
  const at = e => { const p = play.getBoundingClientRect(); return { x: e.clientX - p.left, y: e.clientY - p.top } };
  scr.addEventListener('pointerdown', e => { if (e.button) return; e.preventDefault(); touched = true; reset(); const a = at(e), id = job; scr.setPointerCapture(e.pointerId); const mv = ev => { if (id === job) draw(a, at(ev)) }, end = () => { scr.removeEventListener('pointermove', mv); if (id !== job) return; if (!sel || sel.w < 24 || sel.h < 16) { reset(); return auto(0) } finish() }; scr.addEventListener('pointermove', mv); scr.addEventListener('pointerup', end, { once: true }); scr.addEventListener('pointercancel', () => { scr.removeEventListener('pointermove', mv); reset() }, { once: true }) });
  card.addEventListener('pointerdown', e => { if (e.button) return; e.preventDefault(); touched = true; play.classList.remove('auto'); const a = at(e), o = { ...pos }, id = ++job; card.setPointerCapture(e.pointerId); play.classList.add('held'); const over = p => { const r = R($('.right', play)); return p.x > r.x && p.x < r.x + r.w && p.y > r.y && p.y < r.y + r.h };
    const mv = ev => { const p = at(ev); put({ x: o.x + p.x - a.x, y: o.y + p.y - a.y }); play.classList.toggle('over', over(p)) }, end = ev => { card.removeEventListener('pointermove', mv); if (over(at(ev))) drop(id); else { play.classList.remove('held', 'over'); card.animate([{ translate: card.style.translate }, { translate: `${home.x}px ${home.y}px` }], { duration: 380, easing: 'cubic-bezier(.3,1.4,.5,1)' }); put(home) } };
    card.addEventListener('pointermove', mv); card.addEventListener('pointerup', end, { once: true }); card.addEventListener('pointercancel', () => { card.removeEventListener('pointermove', mv); play.classList.remove('held', 'over'); put(home) }, { once: true }) });
  let pw = 0; new ResizeObserver(() => { const w = play.clientWidth; if (pw && w !== pw) reset(); pw = w }).observe(play);
  async function glide(a, b, ms, id, f) { if (calm) { f?.(b); return id === job } const t0 = performance.now(); for (;;) { const t = clamp((performance.now() - t0) / ms), e = t < .5 ? 2 * t * t : 1 - (2 - 2 * t) ** 2 / 2, p = { x: lerp(a.x, b.x, e), y: lerp(a.y, b.y, e) }; if (id !== job) return false; hand.style.transform = `translate(${p.x}px,${p.y}px)`; f?.(p); if (t >= 1) return true; await new Promise(requestAnimationFrame) } }
  async function auto(delay) {                                            // shows the gesture once, with a pointer of its own
    const id = job; await wait(calm ? 0 : delay); if (id !== job || busy) return; busy = true; play.classList.add('auto'); if (delay) tap(mode());
    const t = R($(`.scr [data-pane="${mode()}"] [data-target]`, play)), a = { x: t.x - 8, y: t.y - 8 }, b = { x: t.x + t.w + 8, y: t.y + t.h + 8 };
    if (!await glide({ x: play.clientWidth * .5, y: play.clientHeight * .9 }, a, 700, id)) return; await wait(180); if (!await glide(a, b, 900, id, p => draw(a, p))) return; await finish(); if (id !== job || mode() !== 'A') return;
    await wait(1000); if (id !== job) return; const g = { x: pos.x + card.offsetWidth * .6, y: pos.y + card.offsetHeight * .6 }, r = R(box), o = { ...pos }; if (!await glide(b, g, 600, id)) return; play.classList.add('held');
    if (!await glide(g, { x: r.x + r.w * .45, y: r.y + r.h * .4 }, 1000, id, p => { put({ x: o.x + p.x - g.x, y: o.y + p.y - g.y }); play.classList.toggle('over', p.x > R($('.right', play)).x) })) return; await wait(200); if (id === job) drop(id);
  }
  $$('[data-mode]').forEach(b => b.addEventListener('click', () => { thock(); setMode(b.dataset.mode, true) }));
  $('.modes').addEventListener('keydown', e => { const l = $$('[data-mode]'), i = l.indexOf(document.activeElement); if (e.key === 'ArrowRight' || e.key === 'ArrowLeft') { const n = l[(i + (e.key === 'ArrowRight' ? 1 : 2)) % 3]; n.focus(); n.click() } });
  let first = true; seen(play, on => { if (on && first) { first = false; if (!touched && !calm) auto(500) } }, { threshold: .55 });
}

/* ---------------------------------------------------------------- the reel: five minutes, fifty-two items */
const wv = $('[data-wave]', reel), head = $('[data-head]', reel), time = $('[data-time]', reel), num = $('[data-n]', reel), tks = $$('.tk', reel);
const amp = Array.from({ length: 220 }, (_, i) => clamp(.12 + Math.abs(Math.sin(i * .37) * Math.sin(i * .083 + 1) * Math.sin(i * 1.7 + .4)) * 1.5, .06, 1)), when = tks.map((_, i) => .02 + .96 * ((i + .35 * Math.sin(i * 2.3)) / 51.5));
let rp = 1;
// the display above the keys reads out the newest item, or the one you point at
const readout = $('[data-lcd]', reel); let newest = 0, held = -1;
const read = i => { const t = tks[i], s = Math.round(when[i] * 300), k = `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`; tks.forEach((x, n) => x.classList.toggle('on', n === held)); readout.className = 'dsp ' + t.classList[1]; $('time', readout).textContent = k; $('b', readout).textContent = t.dataset.t; $('em', readout).textContent = t.dataset.k };
const tally = $$('.legend span', reel).map(s => [$('b', s), tks.filter(t => t.classList.contains(s.className))]);
tks.forEach((t, i) => { t.addEventListener('pointerenter', () => { if (t.classList.contains('up') || calm) { held = i; read(i) } }); t.addEventListener('pointerleave', e => { if (held < 0) return; held = -1; if (e.pointerType === 'mouse') read(newest) }) });          // a tapped one stays until the next item comes
function wave() {
  const w = wv.parentElement.clientWidth, h = wv.parentElement.clientHeight, r = Math.min(2, devicePixelRatio), c = wv.getContext('2d'), n = w < 700 ? 90 : 220; if (wv.width !== w * r) { wv.width = w * r; wv.height = h * r } c.setTransform(r, 0, 0, r, 0, 0); c.clearRect(0, 0, w, h);
  const s = w / n; for (let i = 0; i < n; i++) { const a = amp[Math.floor(i * 220 / n)] * h; c.fillStyle = i / n < rp ? '#1d0903' : '#1d090340'; c.beginPath(); c.roundRect(i * s + s * .2, (h - a) / 2, s * .6, a, s * .3); c.fill() }
}
function roll() {
  if (calm) return; const r = reel.getBoundingClientRect(); if (r.top > vh || r.bottom < 0) return;
  const p = clamp(-r.top / (r.height - vh)), q = clamp((p + .06) / .78); rp = q; head.style.left = time.style.left = q * 100 + '%'; const s = Math.round(q * 300); time.textContent = `${Math.floor(s / 60)}:${String(s % 60).padStart(2, '0')}`; time.style.translate = `${-q * 100}%`;
  let n = 0; tks.forEach((t, i) => { const u = q >= when[i]; if (u) n++; t.classList.toggle('up', u) }); num.textContent = n; tally.forEach(([el, l]) => { el.textContent = l.filter(t => t.classList.contains('up')).length }); if (n - 1 !== newest && n) { newest = n - 1; if (held < 0) read(newest) } reel.classList.toggle('open-t', p > .86); wave();
}
addEventListener('scroll', roll, { passive: true });
$$('.scroll').forEach(e => e.addEventListener('scroll', () => e.classList.toggle('on', e.scrollLeft > 3), { passive: true }));

/* ---------------------------------------------------------------- the items go to the agent and come back */
{
  const h = $('#hand'), ul = $('.todo', h), k = $('[data-hand-go]', h), li = $$('li', ul), st = JSON.parse(ul.dataset.st); let id = 0;
  const set = (l, n) => { const e = $('em', l); e.dataset.st = n; e.textContent = st[n] };
  async function go(auto) {
    const me = ++id; if (calm) return; li.forEach(l => { set(l, 0); l.classList.remove('did') }); await wait(auto ? 500 : 120); if (me !== id) return; if (auto) k.classList.add('auto'); await wait(180); k.classList.remove('auto');
    for (const l of li) { if (me !== id) return; if (+l.dataset.to) set(l, 1); await wait(70) }
    await wait(700); for (const l of li) { if (+l.dataset.to < 2) continue; if (me !== id) return; set(l, 2); await wait(620); if (+l.dataset.to > 2) { if (me !== id) return; set(l, 3); l.classList.add('did'); await wait(420) } }
  }
  k.addEventListener('click', () => { thock(); go() }); if (calm) li.forEach(l => l.classList.add('did')); else { li.forEach(l => set(l, 0)); let once = false; seen(ul, on => { if (on && !once) { once = true; go(true) } }, { threshold: .5 }) }
}

/* ---------------------------------------------------------------- remote: the phone on this page really controls the computer beside it.
   It shows the computer's screen, as the app does; its screen key puts the picture away, and then the glass is the trackpad */
{
  const c = $('#couch'), one = k => $(`[data-${k}]`, c), all = k => $$(`[data-${k}]`, c), tp = one('tp'), dot = one('dot'), see = one('see'), [pc, mini] = all('pc'), h = one('rhint'), ptt = one('ptt'), again = one('again'), eye2 = one('eye2'), label = eye2.textContent;
  const desk = { yes: $('[data-yes]', pc), no: $('[data-no]', pc) }, glass = { yes: $('[data-yes]', mini), no: $('[data-no]', mini) }, mouse = matchMedia('(hover:hover)');
  let p = { x: .3, y: .74 }, pad = false, fresh = true, l = null, moved = 0, t0 = 0, talking = 0;
  const tell = k => { $('span', h).textContent = h.dataset[k]; again.hidden = k !== 'c' }, ask = () => tell((pad ? 'p' : '') + (mouse.matches ? 'm' : 'a'));
  const hit = b => { const r = b.getBoundingClientRect(), o = pc.getBoundingClientRect(), x = o.left + p.x * o.width, y = o.top + p.y * o.height; return r.width && x > r.left - 6 && x < r.right + 6 && y > r.top - 6 && y < r.bottom + 6 };
  const put = () => { for (const s of [pc, mini]) $('[data-ptr]', s).style.transform = `translate(${p.x * s.clientWidth}px,${p.y * s.clientHeight}px)`; const y = hit(desk.yes); for (const k of ['yes', 'no']) { const on = k === 'yes' ? y : !y && hit(desk.no); desk[k].classList.toggle('hov', on); glass[k].classList.toggle('hov', on) } };
  const home = () => { const swipe = pad && !mouse.matches, r = desk.yes.getBoundingClientRect(), n = desk.no.getBoundingClientRect(), o = pc.getBoundingClientRect(); p = swipe && r.width ? { x: .8, y: (r.top + r.height * .45 - o.top) / o.height } : { x: .36, y: n.width ? (n.bottom + n.height * .6 - o.top) / o.height : .72 }; put() };
  const choose = k => { if (k === 'yes') { c.classList.add('ok'); tell('b'); thock() } else if (k === 'no') { tell('n'); thock(.8); for (const b of [desk.no, glass.no]) b.animate([{ translate: 0 }, { translate: '-.3em' }, { translate: '.3em' }, { translate: 0 }], 240) } all('ptr').forEach(x => x.animate([{ scale: 1 }, { scale: .8 }, { scale: 1 }], 160)) };
  const click = () => choose(hit(desk.yes) ? 'yes' : hit(desk.no) ? 'no' : '');

  // the picture: what's under the finger is what's clicked. A mouse is the computer's pointer there
  const at = (e, s) => { const o = s.getBoundingClientRect(); p = { x: clamp((e.clientX - o.left) / o.width, 0, .97), y: clamp((e.clientY - o.top) / o.height, 0, .95) }; fresh = false; put() };
  see.addEventListener('pointermove', e => { if (e.pointerType === 'mouse') at(e, mini) });
  see.addEventListener('click', e => { at(e, mini); const near = k => { const r = glass[k].getBoundingClientRect(); return r.width && e.clientX > r.left - 14 && e.clientX < r.right + 14 ? Math.abs(e.clientY - (r.top + r.bottom) / 2) - r.height / 2 : 99 }, y = near('yes'), n = near('no'); choose(Math.min(y, n) > 12 ? '' : y <= n ? 'yes' : 'no') });
  pc.addEventListener('click', e => { at(e, pc); click() });
  if (!calm) { see.classList.add('far'); let once = false; seen(see, on => { if (on && !once) { once = true; setTimeout(() => see.classList.remove('far'), 500) } }, { threshold: .7 }) }

  // the trackpad
  const mv = e => { const r = tp.getBoundingClientRect(); dot.style.transform = `translate(${e.clientX - r.left}px,${e.clientY - r.top}px)`; if (l) { const dx = e.clientX - l.x, dy = e.clientY - l.y; moved += Math.abs(dx) + Math.abs(dy); if (e.pointerType === 'mouse') { const tx = clamp((e.clientX - r.left) / r.width * 1.1 - .05, 0, .97), ty = clamp((e.clientY - r.top) / r.height * 1.1 - .05, 0, .95), k = Math.min(1, .25 + moved / 160); p.x = lerp(p.x, tx, k); p.y = lerp(p.y, ty, k) } else { p.x = clamp(p.x + dx / r.width * 1.25, 0, .97); p.y = clamp(p.y + dy / r.height * 1.25, 0, .95) } put() } l = { x: e.clientX, y: e.clientY }; tp.classList.add('used', 'touch') };
  tp.addEventListener('pointerenter', e => { if (e.pointerType === 'mouse' && mouse.matches) { l = null; mv(e) } }); tp.addEventListener('pointerleave', () => { l = null; tp.classList.remove('touch') });
  tp.addEventListener('pointerdown', e => { if (e.pointerType !== 'mouse') { l = null; tp.setPointerCapture(e.pointerId) } moved = 0; t0 = e.timeStamp; fresh = false; mv(e) }); tp.addEventListener('pointermove', mv); tp.addEventListener('pointerup', e => { if (moved < 12 && e.timeStamp - t0 < 400) click(); if (e.pointerType !== 'mouse') { l = null; tp.classList.remove('touch') } });
  tp.addEventListener('pointercancel', () => { l = null; moved = 99; tp.classList.remove('touch') });
  const turn = () => { pad = !pad; thock(.9); c.classList.toggle('pad', pad); one('eye').setAttribute('aria-pressed', !pad); eye2.textContent = pad ? eye2.dataset.back : label; if (!c.classList.contains('ok')) { fresh = true; home(); ask() } else put() };
  one('eye').addEventListener('click', turn); eye2.addEventListener('click', turn);

  // Talk
  const write = s => all('type').forEach(o => o.textContent = s);
  const start = async () => { if (!c.classList.contains('ok')) return tell('w'); const id = ++talking, t = one('type').dataset.text; ptt.classList.add('dn'); thock(.8); let s = ''; write(s); for (const x of zh ? [...t] : t.split(/(?<= )/)) { if (id !== talking) return; write(s += x); await wait(zh ? 80 : 130) } c.classList.add('said'); tell('c') }, stop = () => ptt.classList.remove('dn');
  ptt.addEventListener('pointerdown', start); ptt.addEventListener('pointerup', stop); ptt.addEventListener('pointerleave', stop); ptt.addEventListener('keydown', e => { if (e.key === 'Enter' || e.key === ' ') { e.preventDefault(); if (e.repeat) return; c.classList.add('ok'); start().then(stop) } });
  again.addEventListener('click', e => { if (!e.detail) one('eye').focus({ preventScroll: true }); talking++; c.classList.remove('ok', 'said'); write(''); home(); fresh = true; ask() }); ask();
  new ResizeObserver(() => fresh ? home() : put()).observe(pc);
}

/* ---------------------------------------------------------------- small things */
/* page.js: from here */
{
  const u = navigator.userAgent, phone = /iPhone|iPad|Android/.test(u) || /Macintosh/.test(u) && navigator.maxTouchPoints > 1, os = phone ? 'phone' : /Windows/.test(u) ? 'win' : /Linux|X11/.test(u) ? 'linux' : '';
  if (os) root.classList.add('os-' + os);
  if (os === 'win') SAY.fn[0] += zh ? ' · 右 Alt' : ' · Right Alt';           // the pad says fn
  if (os === 'win' || os === 'linux') {                                    // the keys on this page are the Mac's; name this computer's own
    const fn = os === 'win' ? (zh ? '右\u00a0Alt' : 'Right\u00a0Alt') : (zh ? '听写键' : 'the dictation key'), swap = s => s.replace(/⌥⇧/g, '⌥').replace(/⌥(?=[A-Z])/g, 'Alt+Shift+').replace(/⌥/g, 'Alt+Shift').replace(/⌘↩/g, 'Ctrl+Enter').replace(/⌘/g, 'Ctrl').replace(/⇧/g, 'Shift').replace(/\bfn\b/g, fn);
    const t = document.createTreeWalker($('main'), NodeFilter.SHOW_TEXT); while (t.nextNode()) { const n = t.currentNode; if (n.parentElement.closest('.specs,.keep,[data-os]')) continue; const v = !zh && os === 'linux' && n.data === 'fn' ? 'Dictation key' : swap(n.data); if (v !== n.data) n.data = v } for (const k in cap.dataset) cap.dataset[k] = swap(cap.dataset[k]);
  }
  if (os) $$('[data-dl]').forEach(a => {
    const l = $('span', a), say = t => { $('.toast')?.remove(); const p = document.createElement('p'); p.className = 'toast'; p.setAttribute('role', 'status'); document.body.append(p); p.textContent = t; setTimeout(() => p.remove(), 9000) }; l.textContent = a.dataset[os]; a.href = { win: '/windows', linux: '/linux', phone: ($('#more') ? '' : $('.brand').getAttribute('href')) + '#more' }[os];
    if (phone) a.addEventListener('click', async e => { e.preventDefault(); const url = location.origin + location.pathname; try { if (navigator.share) await navigator.share({ title: document.title, url }); else { await navigator.clipboard.writeText(url); say(a.dataset.copied) } } catch (x) { if (x.name !== 'AbortError') say(a.dataset.manual) } });
  });
}
/* page.js: to here */
{                                                                         // Wi-Fi off: what still works
  const b = $('[data-wifi]'), w = $('[data-wifi-say]'), net = $('[data-net]'); b.hidden = w.hidden = false; w.textContent = w.dataset.on;
  b.addEventListener('click', () => { const on = b.getAttribute('aria-checked') !== 'true'; b.setAttribute('aria-checked', on); net.classList.toggle('off', !on); w.textContent = on ? w.dataset.on : w.dataset.off; thock(on ? 1 : .8) });
}
$$('[data-film]').forEach(b => {
  b.addEventListener('click', e => {
    e.preventDefault(); const v = document.createElement('video'); v.src = b.dataset.film; v.controls = v.autoplay = v.playsInline = true; v.className = 'film-b'; b.replaceWith(v); v.focus({ preventScroll: true });
    let met = false; seen(v, on => { if (!on) return met && v.pause(); if (!met) { met = true; if (e.far) v.currentTime = 0; v.play().catch(() => {}) } }, { threshold: .1 });      // it plays when you get to it, and stops when you leave it
  });
  $$('[data-play]').forEach(a => a.addEventListener('click', e => {      // from the top of the page: the film starts over once it is in the window
    e.preventDefault(); history.replaceState(null, '', a.hash); if (b.isConnected) { const c = new MouseEvent('click', { cancelable: true }); c.far = true; b.dispatchEvent(c) } else $('video.film-b')?.play(); $(a.hash).scrollIntoView();
  }));
});
$$('[data-copy][data-done]').forEach(b => b.addEventListener('click', async () => { const t = b.textContent; try { await navigator.clipboard.writeText(b.dataset.copy); b.textContent = b.dataset.done; setTimeout(() => b.textContent = t, 1600) } catch {} }));
fetch('https://api.github.com/repos/AGIHunt/blurt').then(r => r.ok ? r.json() : null).then(j => { if (j?.stargazers_count) $$('[data-stars]').forEach(e => e.textContent = j.stargazers_count) }).catch(() => {});
document.fonts?.ready.then(measure); new ResizeObserver(() => { clearTimeout(rz); rz = setTimeout(measure, 120) }).observe($('main'));
measure(); chrome(); wave(); roll();
})();
