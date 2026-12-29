// The sky on /apps/: every app is a star, every group a constellation, and
// the five machines stand on the planet's edge below. This file draws; what
// the stars mean and which ones are lit is apps.ts's business.
//
// Three layers share one camera: the gas (nebula.ts, WebGL), stars, lines
// and light beams (a 2D canvas), and the apps themselves, which are plain
// links moved into place every frame. So a star can be tabbed to, middle
// clicked and read out like any other link.
import { createNebula } from "./nebula";

export type Light = "ok" | "down" | "unknown";
export interface SkyApp {
  id: string;
  group: string;
  at: [number, number];
  on: string;
  side: "t" | "r" | "b" | "l";
}
export interface SkyGroup {
  id: string;
  joints: Record<string, [number, number]>;
  lines: [string, string][];
  tag: [number, number];
  wide: [number, number, number];
  tall: [number, number, number];
}
export interface Sky {
  setLight(app: string, light: Light): void;
  setMachine(name: string, up: boolean): void;
  setMoons(app: string, n: number): void;
  /** Which stars stay lit; null for all of them. */
  setChosen(ids: string[] | null): void;
  /** Fit these stars in view; null for the whole sky. */
  flyTo(ids: string[] | null): void;
  pointAt(app: string | null): void;
  /** Beams from a machine to everything it runs. */
  beamFrom(machine: string | null): void;
  /** A ring runs over every star: fresh results just arrived. */
  sweep(): void;
  setPaused(p: boolean): void;
}

const F = 1000; // focal length: pixels per unit at depth F
const TAU = Math.PI * 2;
const clamp = (v: number, a: number, b: number) => Math.max(a, Math.min(b, v));
const ease = (x: number) => x * x * (3 - 2 * x);

interface Pt {
  x: number;
  y: number;
}
interface Star extends Pt {
  id: string;
  group: string;
  on: string;
  side: SkyApp["side"];
  wx: number;
  wy: number;
  wz: number;
  k: number;
  light: Light;
  lit: number;
  hot: number;
  beam: number;
  born: number;
  moons: number;
  el: HTMLElement;
}

// Critically damped spring: smooth from any speed, so a new target can
// interrupt a flight half-way without a jolt.
class Spring {
  v = 0;
  constructor(
    public x: number,
    public to = x,
    public time = 0.42,
  ) {}
  step(dt: number) {
    const w = 2 / this.time;
    const q = w * dt;
    const e = 1 / (1 + q + 0.48 * q * q + 0.235 * q * q * q);
    const d = this.x - this.to;
    const tmp = (this.v + w * d) * dt;
    this.v = (this.v - w * tmp) * e;
    this.x = this.to + (d + tmp) * e;
  }
  jump() {
    this.x = this.to;
    this.v = 0;
  }
}

export function createSky(root: HTMLElement, apps: SkyApp[], groups: SkyGroup[], machines: string[]): Sky {
  const region = root.querySelector<HTMLElement>("[data-sky-region]")!;
  const ground = root.querySelector<HTMLElement>("[data-sky-ground]")!;
  const canvas = root.querySelector<HTMLCanvasElement>("[data-sky-stars]")!;
  const gas = root.querySelector<HTMLCanvasElement>("[data-sky-gas]")!;
  const ctx = canvas.getContext("2d")!;
  const css = getComputedStyle(root);
  const token = (n: string) => css.getPropertyValue(n);
  const hex = (n: string) => {
    const h = token(n).trim().replace("#", "");
    const v = parseInt(h, 16);
    return `${(v >> 16) & 255},${(v >> 8) & 255},${v & 255}`;
  };
  const C = { mint: hex("--e200"), glow: hex("--e400"), white: hex("--n50"), down: hex("--ink-down"), grey: hex("--n400"), warm: hex("--ink-warn") };
  const still = matchMedia("(prefers-reduced-motion: reduce)").matches;
  const nebula = createNebula(gas, token);
  if (nebula) root.dataset.gas = "on";

  let seed = 20261229;
  const rnd = () => (seed = (seed * 16807) % 2147483647) / 2147483647;

  // ---- the world ----------------------------------------------------------
  let W = 1;
  let H = 1;
  let tall = false;
  const box = { x: 0, y: 0, w: 1, h: 1 };
  const limb = { x: 0, y: 0, r: 1 };
  const cam = { x: new Spring(0), y: new Spring(0), d: new Spring(Math.log(8)), cx: new Spring(0), cy: new Spring(0) };
  const lean = { x: 0, y: 0, tx: 0, ty: 0 };
  let t = 0;
  let started = false;

  const stars: Star[] = apps.map((a, i) => ({
    id: a.id,
    group: a.group,
    on: a.on,
    side: a.side,
    wx: 0,
    wy: 0,
    wz: (rnd() - 0.5) * 0.7,
    k: 1,
    x: 0,
    y: 0,
    light: "unknown",
    lit: 1,
    hot: 0,
    beam: 0,
    born: 0.55 + i * 0.045,
    moons: 0,
    el: root.querySelector<HTMLElement>(`[data-star="${a.id}"]`)!,
  }));
  const byId = new Map(stars.map((s) => [s.id, s]));
  const shapes = groups.map((g, i) => ({
    ...g,
    lit: 1,
    born: 0.75 + i * 0.18,
    pts: new Map<string, { wx: number; wy: number; wz: number } & Pt>(),
    tagPt: { wx: 0, wy: 0 },
    el: root.querySelector<HTMLElement>(`[data-tag="${g.id}"]`)!,
  }));
  const beacons = machines.map((name) => ({ name, x: 0, y: 0, up: true, hot: 0, el: root.querySelector<HTMLElement>(`[data-machine="${name}"]`)! }));

  let chosen: Set<string> | null = null;
  let flight: string[] | null = null;
  let pointed: string | null = null;
  let beaming: string | null = null;
  let sweepT = -1;

  function placeWorld() {
    for (const g of shapes) {
      const [gx, gy, gs] = tall ? g.tall : g.wide;
      const put = (p: [number, number]) => ({ wx: gx + p[0] * gs, wy: gy + p[1] * gs });
      for (const a of apps) {
        if (a.group !== g.id) continue;
        Object.assign(byId.get(a.id)!, put(a.at));
      }
      g.pts.clear();
      for (const [id, p] of Object.entries(g.joints)) g.pts.set(id, { ...put(p), wz: 0, x: 0, y: 0 });
      g.tagPt = put(g.tag);
    }
  }

  // Field stars live in screen space at a chosen depth, so they cover the sky
  // evenly from the home view and slide past at different speeds in flight.
  interface Dot {
    u: number;
    v: number;
    z: number;
    r: number;
    a: number;
    w: number;
    ph: number;
    c: string;
    px: number;
    py: number;
  }
  let field: Dot[] = [];
  let rush: Dot[] = [];
  function seedField() {
    seed = 7919;
    const n = Math.round(clamp((W * H) / 1000, 320, 1600));
    field = Array.from({ length: n }, () => {
      const big = rnd() ** 7;
      return {
        u: (rnd() - 0.5) * 1.5,
        v: (rnd() - 0.5) * 1.5,
        z: 3 * Math.exp(rnd() * 3.4),
        r: 0.4 + rnd() * 0.55 + big * 1.4,
        a: 0.2 + rnd() * 0.5 + big * 0.5,
        w: 0.4 + rnd() * 1.8,
        ph: rnd() * TAU,
        c: rnd() < 0.62 ? C.white : rnd() < 0.8 ? C.mint : C.warm,
        px: NaN,
        py: NaN,
      };
    });
    // Near stars only the opening flight passes.
    rush = Array.from({ length: still ? 0 : 420 }, () => ({
      u: (rnd() - 0.5) * 34,
      v: (rnd() - 0.5) * 24,
      z: -6 - rnd() * 66,
      r: 0.5 + rnd() * 0.8,
      a: 0.35 + rnd() * 0.6,
      w: 0,
      ph: 0,
      c: rnd() < 0.5 ? C.white : C.mint,
      px: NaN,
      py: NaN,
    }));
  }

  // ---- measuring ----------------------------------------------------------
  let homeD = 8;
  // How far a star and its name reach from its centre, in unscaled pixels.
  function reach(s: Star): [number, number, number, number] {
    const name = s.el.querySelector<HTMLElement>(".name")!;
    const w = name.offsetWidth;
    const h = name.offsetHeight;
    const r = 26;
    if (!w) return [r, r, r, r];
    const half = Math.max(r, w / 2);
    if (s.side === "l") return [31 + w, r, r, r];
    if (s.side === "r") return [r, 31 + w, r, r];
    return s.side === "t" ? [half, half, 29 + h, r] : [half, half, r, 29 + h];
  }
  const linkScale = (per: number) => (tall && !flight ? 0.74 : 1) * clamp(per / 125, 0.85, 1.22);
  function fit(ids: string[] | null, jump = false) {
    const pick = ids ? stars.filter((s) => ids.includes(s.id)) : stars;
    if (!pick.length) return;
    // Everything that has to fit: a point in the world and what it needs
    // around it on screen (left, right, up, down).
    const need: { x: number; y: number; r: [number, number, number, number]; fixed?: boolean }[] = pick.map((s) => ({ x: s.wx, y: s.wy, r: reach(s) }));
    for (const g of shapes) {
      if (!stars.every((s) => s.group !== g.id || pick.includes(s))) continue;
      g.pts.forEach((p) => need.push({ x: p.wx, y: p.wy, r: [6, 6, 6, 6], fixed: true }));
      const w = g.el.offsetWidth / 2;
      need.push({ x: g.tagPt.wx, y: g.tagPt.wy, r: [w, w, 8, 12], fixed: true });
    }
    const extent = (per: number) => {
      const k = linkScale(per);
      let [l, r, t0, b] = [Infinity, -Infinity, Infinity, -Infinity];
      for (const n of need) {
        const q = n.fixed ? 1 : k;
        l = Math.min(l, n.x * per - n.r[0] * q);
        r = Math.max(r, n.x * per + n.r[1] * q);
        t0 = Math.min(t0, n.y * per - n.r[2] * q);
        b = Math.max(b, n.y * per + n.r[3] * q);
      }
      return { l, r, t: t0, b };
    };
    const [mx, my] = tall ? [20, 16] : [24, 24];
    let lo = 20;
    let hi = ids ? (tall ? 150 : 205) : 150;
    for (let i = 0; i < 18; i++) {
      const mid = (lo + hi) / 2;
      const e = extent(mid);
      if (e.r - e.l > box.w - mx || e.b - e.t > box.h - my) hi = mid;
      else lo = mid;
    }
    const e = extent(lo);
    const d = F / lo;
    if (!ids) homeD = d;
    cam.x.to = (e.l + e.r) / 2 / lo;
    cam.y.to = (e.t + e.b) / 2 / lo;
    cam.d.to = Math.log(d);
    cam.cx.to = box.x + box.w / 2;
    cam.cy.to = box.y + box.h / 2;
    if (jump) Object.values(cam).forEach((s) => s.jump());
  }

  const limbY = (x: number) => limb.y - Math.sqrt(Math.max(0, limb.r * limb.r - (x - limb.x) ** 2));

  function measure() {
    const r = root.getBoundingClientRect();
    W = r.width;
    H = r.height;
    const dpr = Math.min(2, devicePixelRatio || 1);
    canvas.width = Math.round(W * dpr);
    canvas.height = Math.round(H * dpr);
    ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    const a = region.getBoundingClientRect();
    box.x = a.left - r.left;
    box.y = a.top - r.top;
    box.w = a.width;
    box.h = a.height;
    tall = box.w < 620;
    root.dataset.sky = tall ? "tall" : "wide";
    const gy = ground.getBoundingClientRect().top - r.top;
    limb.r = Math.max(W * 2.1, 1500);
    limb.x = W / 2;
    limb.y = gy + limb.r;
    // The machines stand along the curve.
    for (const b of beacons) {
      b.el.style.translate = "none";
      const m = b.el.getBoundingClientRect();
      b.x = m.left - r.left + m.width / 2;
      const y = limbY(b.x);
      b.el.style.translate = `0 ${(y - gy).toFixed(1)}px`;
      b.y = y;
    }
    placeWorld();
    seedField();
    fit(flight, !started || still);
    if (!started) {
      started = true;
      if (!still) {
        // Open from far out and fall towards the sky.
        cam.d.x = Math.log(homeD + 74);
        cam.d.time = 0.62;
      }
    }
  }

  // ---- projecting ---------------------------------------------------------
  const view = { d: 8, k0: 125, x: 0, y: 0, cx: 0, cy: 0 };
  function project(wx: number, wy: number, wz: number, out: Pt): number {
    const depth = wz + view.d;
    if (depth < 0.15) return 0;
    const k = F / depth;
    // Lean tilts the view about the apps' own plane: the background slides,
    // the links stay where the pointer expects them.
    const slide = k / view.k0 - 1;
    out.x = view.cx + (wx - view.x) * k + lean.x * slide;
    out.y = view.cy + (wy - view.y) * k + lean.y * slide;
    return k;
  }

  // How visible something is at a point: it fades before it can slide under
  // the text beside the sky, or over the planet below it.
  const step01 = (a: number, b: number, v: number) => ease(clamp((v - a) / (b - a), 0, 1));
  function clear(x: number, y: number) {
    const side = box.x > 200 ? step01(box.x - 46, box.x + 14, x) : 1;
    const top = tall ? step01(box.y - 26, box.y + 8, y) * step01(box.y + box.h + 16, box.y + box.h - 20, y) : 1;
    return side * top * step01(-34, -84, y - limbY(x));
  }

  // ---- drawing ------------------------------------------------------------
  function sprite(inner: string, outer: string) {
    const c = document.createElement("canvas");
    c.width = c.height = 128;
    const g = c.getContext("2d")!;
    const r = g.createRadialGradient(64, 64, 0, 64, 64, 64);
    r.addColorStop(0, `rgba(${inner},.95)`);
    r.addColorStop(0.18, `rgba(${outer},.55)`);
    r.addColorStop(0.45, `rgba(${outer},.16)`);
    r.addColorStop(1, `rgba(${outer},0)`);
    g.fillStyle = r;
    g.fillRect(0, 0, 128, 128);
    return c;
  }
  const glow: Record<Light, HTMLCanvasElement> = {
    ok: sprite(C.white, C.glow),
    down: sprite(C.down, C.down),
    unknown: sprite(C.grey, C.grey),
  };

  function spikes(x: number, y: number, r: number, a: number, c: string) {
    for (const [dx, dy] of [[1, 0], [0, 1]]) {
      const g = ctx.createLinearGradient(x - dx * r, y - dy * r, x + dx * r, y + dy * r);
      g.addColorStop(0, `rgba(${c},0)`);
      g.addColorStop(0.5, `rgba(${c},${a})`);
      g.addColorStop(1, `rgba(${c},0)`);
      ctx.strokeStyle = g;
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.moveTo(x - dx * r, y - dy * r);
      ctx.lineTo(x + dx * r, y + dy * r);
      ctx.stroke();
    }
  }

  const p: Pt = { x: 0, y: 0 };
  function dot(s: Dot, k: number, alpha: number) {
    if (p.x < -40 || p.x > W + 40 || p.y < -40 || p.y > limbY(p.x) - 1) {
      s.px = p.x;
      s.py = p.y;
      return;
    }
    const dx = p.x - s.px;
    const dy = p.y - s.py;
    const run = Math.hypot(dx, dy);
    if (run > 1.4 && run < 500) {
      // Moving fast: a streak from where it was a moment ago.
      ctx.strokeStyle = `rgba(${s.c},${(alpha * 0.85).toFixed(3)})`;
      ctx.lineWidth = Math.min(2, s.r * k);
      ctx.beginPath();
      ctx.moveTo(p.x - dx * 2.2, p.y - dy * 2.2);
      ctx.lineTo(p.x, p.y);
      ctx.stroke();
    } else {
      ctx.fillStyle = `rgba(${s.c},${alpha.toFixed(3)})`;
      ctx.beginPath();
      ctx.arc(p.x, p.y, s.r * k, 0, TAU);
      ctx.fill();
    }
    s.px = p.x;
    s.py = p.y;
  }

  const mood = new Map<string, { a: number; b: number }>();
  function draw(dt: number) {
    view.d = Math.exp(cam.d.x);
    view.k0 = F / view.d;
    view.x = cam.x.x;
    view.y = cam.y.x;
    view.cx = cam.cx.x;
    view.cy = cam.cy.x;
    ctx.clearRect(0, 0, W, H);
    const quiet = still ? 1 : 0;

    // Field.
    const span = Math.max(W, H);
    for (const s of field) {
      const z = s.z + homeD;
      const k = project((s.u * span * z) / F, (s.v * span * z) / F, s.z, p);
      if (k) dot(s, 1, s.a * (quiet ? 0.9 : 0.72 + 0.28 * Math.sin(t * s.w + s.ph)));
    }
    if (rush.length) {
      let alive = 0;
      for (const s of rush) {
        const k = project(s.u, s.v, s.z, p);
        if (!k) continue;
        alive++;
        dot(s, clamp(k / 60, 0.6, 1.8), s.a * clamp((s.z + view.d) / 10, 0, 1));
      }
      if (!alive || t > 6) rush = [];
    }

    // Where the apps are now.
    for (const s of stars) {
      s.k = project(s.wx, s.wy, s.wz, s);
      const want = beaming ? s.on === beaming : !chosen || chosen.has(s.id);
      const rate = still ? 1 : 1 - Math.exp(-dt * 9);
      s.lit += ((want ? 1 : 0) - s.lit) * rate;
      s.hot += ((pointed === s.id ? 1 : 0) - s.hot) * rate;
      s.beam += ((beaming === s.on || pointed === s.id ? 1 : 0) - s.beam) * (still ? 1 : 1 - Math.exp(-dt * 6));
    }

    // Light beams from the ground, under everything else.
    ctx.globalCompositeOperation = "lighter";
    for (const s of stars) {
      if (s.beam < 0.01) continue;
      const b = beacons.find((m) => m.name === s.on)!;
      const mx = b.x + (s.x - b.x) * 0.12;
      const my = s.y + (b.y - s.y) * 0.38;
      const c = s.light === "down" ? C.down : C.glow;
      const g = ctx.createLinearGradient(b.x, b.y, s.x, s.y);
      g.addColorStop(0, `rgba(${c},${(0.75 * s.beam).toFixed(3)})`);
      g.addColorStop(1, `rgba(${c},${(0.16 * s.beam).toFixed(3)})`);
      const reach = ease(clamp(s.beam * 1.15, 0, 1));
      ctx.strokeStyle = g;
      for (const [w, a] of [[5, 0.16], [1.3, 1]]) {
        ctx.globalAlpha = a;
        ctx.lineWidth = w;
        ctx.beginPath();
        ctx.moveTo(b.x, b.y);
        const n = 26;
        for (let i = 1; i <= n; i++) {
          const u = (i / n) * reach;
          const v = 1 - u;
          ctx.lineTo(v * v * b.x + 2 * v * u * mx + u * u * s.x, v * v * b.y + 2 * v * u * my + u * u * s.y);
        }
        ctx.stroke();
      }
      ctx.globalAlpha = 1;
      if (!still && s.light !== "down") {
        for (let i = 0; i < 2; i++) {
          const u = (t * 0.55 + i * 0.5 + s.born) % 1;
          if (u > reach) continue;
          const v = 1 - u;
          const x = v * v * b.x + 2 * v * u * mx + u * u * s.x;
          const y = v * v * b.y + 2 * v * u * my + u * u * s.y;
          ctx.fillStyle = `rgba(${C.mint},${(0.9 * s.beam * Math.sin(u * Math.PI)).toFixed(3)})`;
          ctx.beginPath();
          ctx.arc(x, y, 1.7, 0, TAU);
          ctx.fill();
        }
      }
    }

    // Constellation lines, drawn on as the sky settles.
    for (const g of shapes) {
      const mine = stars.filter((s) => s.group === g.id);
      const any = Math.max(...mine.map((s) => s.lit));
      const hot = Math.max(...mine.map((s) => s.hot));
      const m = mood.get(g.id) ?? { a: 0, b: 0 };
      m.a = any;
      m.b = hot;
      mood.set(g.id, m);
      g.pts.forEach((q) => project(q.wx, q.wy, q.wz, q));
      const grown = still ? 1 : clamp((t - g.born) / 1.1, 0, 1);
      const at = (id: string) => g.pts.get(id) ?? byId.get(id)!;
      const gap = (id: string) => (g.pts.has(id) ? 5 : (tall && !flight ? 17 : 25) * clamp(view.k0 / 125, 0.85, 1.15) + 5);
      const zoomed = flight ? 0.12 : 0;
      const alpha = 0.07 + (0.33 + zoomed + 0.34 * hot) * any;
      g.lines.forEach(([ia, ib], i) => {
        const u = ease(clamp(grown * (g.lines.length + 2) - i, 0, 1));
        if (!u) return;
        const a = at(ia);
        const b = at(ib);
        const len = Math.hypot(b.x - a.x, b.y - a.y);
        const ga = gap(ia);
        const gb = gap(ib);
        if (len < ga + gb) return;
        const ux = (b.x - a.x) / len;
        const uy = (b.y - a.y) / len;
        const l = (len - ga - gb) * u;
        ctx.strokeStyle = `rgba(${C.mint},${(alpha * Math.min(clear(a.x, a.y), clear(b.x, b.y))).toFixed(3)})`;
        ctx.lineWidth = 1;
        ctx.beginPath();
        ctx.moveTo(a.x + ux * ga, a.y + uy * ga);
        ctx.lineTo(a.x + ux * (ga + l), a.y + uy * (ga + l));
        ctx.stroke();
      });
      g.pts.forEach((q) => {
        ctx.fillStyle = `rgba(${C.mint},${(ease(grown) * (0.2 + 0.55 * any) * clear(q.x, q.y)).toFixed(3)})`;
        ctx.beginPath();
        ctx.arc(q.x, q.y, 1.7, 0, TAU);
        ctx.fill();
      });
    }

    // App stars: glow, spikes, and Mayfly's live instances as moons.
    if (sweepT >= 0) sweepT += dt;
    for (const [i, s] of stars.entries()) {
      const born = (still ? 1 : ease(clamp((t - s.born) / 0.7, 0, 1))) * clear(s.x, s.y);
      if (born < 0.01) continue;
      const breathe = still ? 1 : 0.92 + 0.08 * Math.sin(t * 1.3 + i * 1.7);
      const size = (tall && !flight ? 56 : 84) * clamp(view.k0 / 125, 0.8, 1.3);
      const r = size * (0.85 + 0.55 * s.hot) * breathe;
      ctx.globalAlpha = born * (0.1 + 0.78 * s.lit) * (s.light === "unknown" ? 0.5 : 1);
      ctx.drawImage(glow[s.light], s.x - r, s.y - r, r * 2, r * 2);
      ctx.globalAlpha = 1;
      const c = s.light === "down" ? C.down : C.mint;
      spikes(s.x, s.y, size * (1.05 + 0.9 * s.hot), born * s.lit * (0.3 + 0.5 * s.hot), c);
      for (let m = 0; m < Math.min(8, s.moons); m++) {
        const a = t * 0.7 + (m / Math.min(8, s.moons)) * TAU;
        const o = size * 0.42;
        ctx.fillStyle = `rgba(${C.mint},${(0.95 * born * (0.2 + 0.8 * s.lit)).toFixed(3)})`;
        ctx.beginPath();
        ctx.arc(s.x + Math.cos(a) * o, s.y + Math.sin(a) * o * 0.92, 1.9, 0, TAU);
        ctx.fill();
      }
      if (sweepT >= 0) {
        const u = (sweepT - i * 0.05) / 0.9;
        if (u > 0 && u < 1) {
          ctx.strokeStyle = `rgba(${c},${(0.55 * born * (1 - u) * (0.3 + 0.7 * s.lit)).toFixed(3)})`;
          ctx.lineWidth = 1.2;
          ctx.beginPath();
          ctx.arc(s.x, s.y, size * (0.27 + 0.45 * ease(u)), 0, TAU);
          ctx.stroke();
        }
      }
    }
    if (sweepT > 0.05 * stars.length + 1) sweepT = -1;

    // The planet's edge, crisp over the soft shader glow, and the beacons.
    const rim = ctx.createLinearGradient(0, 0, W, 0);
    rim.addColorStop(0, `rgba(${C.glow},.12)`);
    rim.addColorStop(0.66, `rgba(${C.white},.95)`);
    rim.addColorStop(1, `rgba(${C.glow},.25)`);
    ctx.strokeStyle = rim;
    ctx.lineWidth = 1.4;
    ctx.beginPath();
    for (let x = -4; x <= W + 4; x += 24) ctx.lineTo(x, limbY(x));
    ctx.stroke();
    for (const b of beacons) {
      const on = beaming === b.name || (pointed && byId.get(pointed)?.on === b.name);
      b.hot += ((on ? 1 : 0) - b.hot) * (still ? 1 : 1 - Math.exp(-dt * 9));
      const c = b.up ? C.glow : C.down;
      const g = ctx.createLinearGradient(b.x, b.y, b.x, b.y - 46 - 40 * b.hot);
      g.addColorStop(0, `rgba(${c},${b.up ? 0.85 : 0.5})`);
      g.addColorStop(1, `rgba(${c},0)`);
      ctx.strokeStyle = g;
      ctx.lineWidth = 1.6 + b.hot;
      ctx.beginPath();
      ctx.moveTo(b.x, b.y);
      ctx.lineTo(b.x, b.y - 46 - 40 * b.hot);
      ctx.stroke();
      const r = 26 + 22 * b.hot;
      ctx.globalAlpha = b.up ? 0.9 : 0.7;
      ctx.drawImage(glow[b.up ? "ok" : "down"], b.x - r, b.y - r, r * 2, r * 2);
      ctx.globalAlpha = 1;
    }
    ctx.globalCompositeOperation = "source-over";

    // The links themselves.
    const scale = linkScale(view.k0);
    for (const s of stars) {
      const born = still ? 1 : ease(clamp((t - s.born) / 0.5, 0, 1));
      s.el.style.transform = `translate3d(${s.x.toFixed(1)}px,${s.y.toFixed(1)}px,0) scale(${(scale * (0.4 + 0.6 * born) * (1 + 0.1 * s.hot)).toFixed(3)})`;
      const seenAt = clear(s.x, s.y);
      s.el.style.opacity = (born * seenAt * (0.24 + 0.76 * s.lit)).toFixed(2);
      s.el.style.visibility = seenAt < 0.05 ? "hidden" : "";
    }
    for (const g of shapes) {
      project(g.tagPt.wx, g.tagPt.wy, 0, p);
      g.el.style.transform = `translate3d(${p.x.toFixed(1)}px,${p.y.toFixed(1)}px,0)`;
      g.el.style.opacity = (clear(p.x, p.y) * (still ? 1 : ease(clamp((t - g.born - 0.5) / 0.6, 0, 1))) * (0.2 + 0.8 * (mood.get(g.id)?.a ?? 1))).toFixed(2);
    }
  }

  // ---- running ------------------------------------------------------------
  let raf = 0;
  let last = 0;
  let seen = true;
  let paused = false;
  let frames = 0;
  let slow = 0;
  let gasOff = false;
  const step = (dt: number) => {
    t += dt;
    for (const s of Object.values(cam)) s.step(dt);
    if (cam.d.time > 0.5 && t > 2.4) cam.d.time = 0.42;
    const f = 1 - Math.exp(-dt * 4);
    lean.x += (lean.tx + 7 * Math.sin(t * 0.13) - lean.x) * f;
    lean.y += (lean.ty + 5 * Math.sin(t * 0.17 + 1) - lean.y) * f;
  };
  function gasFrame() {
    nebula?.draw({
      w: W,
      h: H,
      t: 40 + t,
      shift: [-lean.x * 0.9 + (view.x * F) / 42, -lean.y * 0.9 + (view.y * F) / 42],
      limb: [limb.x, limb.y, limb.r],
      core: [box.x + box.w * 0.5, box.y + box.h * 0.46],
    });
  }
  function frame(now: number) {
    raf = 0;
    const real = last ? (now - last) / 1000 : 1 / 60;
    last = now;
    const dt = Math.min(0.05, real);
    step(dt);
    draw(dt);
    frames++;
    // The gas drifts slowly: every other frame is plenty. If frames still take
    // too long (no GPU), keep the picture and stop repainting it.
    if (!gasOff && frames % 2 === 0) gasFrame();
    if (!gasOff && frames > 20 && frames < 90 && real > 0.045 && ++slow > 24) gasOff = true;
    schedule();
  }
  const running = () => seen && !paused && !still && !document.hidden;
  function schedule() {
    if (!raf && running()) raf = requestAnimationFrame(frame);
  }
  // Paused or reduced motion: no loop, but every change still shows at once.
  function nudge() {
    if (!started) return;
    if (running()) return schedule();
    if (still || paused) {
      Object.values(cam).forEach((s) => s.jump());
      for (let i = 0; i < (still ? 1 : 12); i++) draw(0.05);
      gasFrame();
    }
  }

  root.addEventListener("pointermove", (e) => {
    if (e.pointerType === "touch") return;
    const r = root.getBoundingClientRect();
    lean.tx = ((e.clientX - r.left) / W - 0.5) * -58;
    lean.ty = ((e.clientY - r.top) / H - 0.5) * -40;
  });
  root.addEventListener("pointerleave", () => (lean.tx = lean.ty = 0));
  new ResizeObserver(() => {
    measure();
    if (still || paused) t = Math.max(t, 6);
    nudge();
  }).observe(root);
  new IntersectionObserver(([e]) => {
    seen = e.isIntersecting;
    last = 0;
    schedule();
  }).observe(root);
  document.addEventListener("visibilitychange", () => {
    last = 0;
    schedule();
  });
  measure();
  if (still) t = 6;
  // Fonts change the labels' and the ground's size a moment after load.
  void document.fonts?.ready.then(() => {
    measure();
    nudge();
  });
  draw(0);
  gasFrame();
  root.dataset.ready = "1";
  schedule();

  // New results change a star's colour and the size of its label ("not
  // answering" adds a line), so frame the sky again, once per batch.
  let stale = false;
  function changed() {
    if (stale) return;
    stale = true;
    queueMicrotask(() => {
      stale = false;
      fit(flight);
      nudge();
    });
  }

  return {
    setLight(id, light) {
      const s = byId.get(id);
      if (!s || s.light === light) return;
      s.light = light;
      changed();
    },
    setMachine(name, up) {
      const b = beacons.find((m) => m.name === name);
      if (!b || b.up === up) return;
      b.up = up;
      changed();
    },
    setMoons(id, n) {
      const s = byId.get(id);
      if (!s || s.moons === n) return;
      s.moons = n;
      changed();
    },
    setChosen(ids) {
      chosen = ids ? new Set(ids) : null;
      nudge();
    },
    flyTo(ids) {
      flight = ids;
      root.dataset.flight = ids ? "in" : "home";
      fit(ids);
      nudge();
    },
    pointAt(id) {
      pointed = id;
      nudge();
    },
    beamFrom(name) {
      beaming = name;
      nudge();
    },
    sweep() {
      if (!still) sweepT = 0;
      nudge();
    },
    setPaused(v) {
      paused = v;
      last = 0;
      if (v && raf) {
        cancelAnimationFrame(raf);
        raf = 0;
      }
      schedule();
    },
  };
}
