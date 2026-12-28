// What a theme's code can use. It draws by adding numbers to a list; there is nothing else
// in here: no internet, no files, no clock of the phone's, nothing about the music.
(() => {
  'use strict';
  const MOST = 60000, WORDS = 60, LONGEST = 12, AT_ONCE = 160;
  // The size the user wants for what is running now, and how it is reached.
  const PLAIN = { by: 1, each: false, x: 0, y: 0 };
  let now = PLAIN;
  // These play where the finger was, the others round what was pressed.
  const AT_FINGER = new Set(['tap', 'song', 'drop']);
  let out = [], words = [], heard = {}, running = [], opened = 0;
  const names = __setup.sprites, at = new Map(names.map((n, i) => [n, i]));
  const num = (v, or) => (typeof v === 'number' && v - v === 0 ? v : or);
  const known = {};
  const colour = (v) => {
    if (typeof v === 'number') return v >>> 0;
    if (typeof v !== 'string') return 0xffffffff;
    if (v in known) return known[v];
    let h = v.charAt(0) === '#' ? v.slice(1) : v;
    if (h.length === 3 || h.length === 4) h = h.split('').map((c) => c + c).join('');
    const n = parseInt(h, 16);
    let c = 0xffffffff;
    if (n === n && h.length === 6) c = (0xff000000 + n) >>> 0;
    if (n === n && h.length === 8) c = (((n & 255) << 24) | (n >>> 8)) >>> 0; // #rrggbbaa
    return (known[v] = c);
  };
  const add = (...n) => {
    if (out.length + n.length > MOST) throw new Error('too much to draw in one frame');
    for (const v of n) out.push(num(v, 0));
  };
  const word = (s) => {
    if (words.length >= WORDS) throw new Error('too many words in one frame');
    return words.push(String(s).slice(0, 80)) - 1;
  };
  const BLEND = { normal: 0, screen: 1, add: 2, multiply: 3, overlay: 4, lighten: 5, 'soft-light': 6 };
  const pic = () => (now.each ? now.by : 1);
  const pen = Object.freeze({
    sprite(name, x, y, width, o = {}) {
      const i = at.get(name);
      if (i === undefined) return;
      add(1, i, x, y, num(width, 0) * pic(), num(o.turn, 0), num(o.opacity, 1), BLEND[o.blend] || 0, num(o.scaleX, 1), num(o.scaleY, 1), num(o.frame, -1));
    },
    circle(x, y, r, c, o = {}) { add(2, x, y, num(r, 0) * pic(), colour(c), num(o.line, 0), num(o.opacity, 1), BLEND[o.blend] || 0); },
    glow(x, y, r, c, o = {}) { add(3, x, y, num(r, 0) * pic(), colour(c), num(o.opacity, 1), BLEND[o.blend] || 0); },
    rect(x, y, w, h, c, o = {}) { add(4, x, y, w, h, colour(c), num(o.round, 0), num(o.turn, 0), num(o.line, 0), num(o.opacity, 1), BLEND[o.blend] || 0); },
    // points: [x1, y1, x2, y2, ...]
    path(points, c, o = {}) {
      const n = Math.floor(points.length / 2);
      if (n < 2) return;
      add(5, colour(c), num(o.line, 0), o.closed ? 1 : 0, o.smooth ? 1 : 0, num(o.opacity, 1), BLEND[o.blend] || 0, n);
      for (let i = 0; i < n * 2; i++) add(points[i]);
    },
    text(s, x, y, size, c, o = {}) { add(6, word(s), x, y, size, colour(c), num(o.opacity, 1), num(o.weight, 700), num(o.turn, 0)); },
    // Everything drawn inside [what] is moved, turned and scaled together.
    group(o, what) {
      if (opened >= 20) throw new Error('groups are too deep');
      add(7, num(o.x, 0), num(o.y, 0), num(o.turn, 0), num(o.scaleX, num(o.scale, 1)), num(o.scaleY, num(o.scale, 1)));
      opened++;
      try { what(); } finally { opened--; add(8); }
    },
  });
  let room = 1;
  const screen = { width: 0, height: 0 }, pointer = { x: 0, y: 0 };
  const api = {
    dark: __setup.dark,
    phone: __setup.phone,
    // 1 when the device keeps up; less (down to 0.45) when effects come out late: draw fewer things.
    get room() { return room; },
    sprites: Object.freeze(names.slice()),
    screen, pointer,
    on(name, what) {
      if (typeof what !== 'function') throw new Error('on() needs a function');
      heard[String(name)] = what;
    },
    // Calls draw(pen, t, seconds, step) every frame: t runs from 0 to 1.
    animate(seconds, draw) {
      if (typeof draw !== 'function') throw new Error('animate() needs a function');
      if (running.length >= AT_ONCE) running.shift();
      const one = { life: Math.min(LONGEST, Math.max(0.02, num(seconds, 0.6))), age: 0, draw, size: now };
      running.push(one);
      return { stop() { one.age = Infinity; } };
    },
    // Plays an effect written in theme.json.
    play(name, x, y) { add(9, word(name), x, y); },
    random: (a = 1, b) => (b === undefined ? Math.random() * a : a + Math.random() * (b - a)),
    pick: (list) => list[Math.floor(Math.random() * list.length)],
    mix: (a, b, t) => a + (b - a) * t,
    ease: Object.freeze({
      in: (t) => t * t * t,
      out: (t) => 1 - (1 - t) ** 3,
      both: (t) => (t < 0.5 ? 4 * t * t * t : 1 - (2 - 2 * t) ** 3 / 2),
      back: (t) => 1 + 2.7 * (t - 1) ** 3 + 1.7 * (t - 1) ** 2,
      bounce: (t) => {
        const n = 7.5625, d = 2.75;
        if (t < 1 / d) return n * t * t;
        if (t < 2 / d) return n * (t -= 1.5 / d) * t + 0.75;
        if (t < 2.5 / d) return n * (t -= 2.25 / d) * t + 0.9375;
        return n * (t -= 2.625 / d) * t + 0.984375;
      },
    }),
  };
  globalThis.serene = Object.freeze(api);
  const frame = (text) => {
    const f = JSON.parse(text);
    out = []; words = []; opened = 0;
    if (f.room > 0) room = f.room;
    screen.width = f.w; screen.height = f.h; pointer.x = f.x; pointer.y = f.y;
    for (const r of running) r.age += f.dt;
    for (const e of f.events) {
      if (!heard[e.name]) continue;
      const by = num(e.size, 1), at = AT_FINGER.has(e.name) ? e : e.box || e;
      now = by === 1 ? PLAIN : { by, each: e.each === true, x: at.x, y: at.y };
      heard[e.name](e);
    }
    running = running.filter((r) => r.age < r.life);
    for (const r of running.slice()) {
      if (r.age >= r.life) continue;
      now = r.size;
      const whole = now.by !== 1 && !now.each;
      if (whole) { add(7, now.x, now.y, 0, now.by, now.by); add(7, -now.x, -now.y, 0, 1, 1); }
      r.draw(pen, r.age / r.life, r.age, f.dt);
      if (whole) { add(8); add(8); }
    }
    now = PLAIN;
    return { ops: out, words, busy: running.length > 0 };
  };
  return { frame, heard: () => Object.keys(heard) };
})();
