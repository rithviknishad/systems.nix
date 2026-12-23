// "Mission control": the landing page hero's live map. avocado is the sun
// with the cluster's pods in a ring, g8way, headless and mars orbit it with
// their tailnet links (mars shares headless's ring, half a turn ahead, so
// the two never meet), lumine sits further out, requests stream in from
// Cloudflare's edge, and Mayfly instances circle on their own lane with a
// TTL ring that drains in real time. Every figure comes from the pulse; a
// machine that's down is drawn down. A chapter rail (ohc's hero reel) moves
// the emphasis and changes the readout beside the map.
import { brand } from "../../brand.mjs";
import { MACHINES, bits, onPulse, pct, statusText, upCount, uptime, type Pulse, type Status } from "./pulse";

interface FleetInfo {
  name: string;
  role: string;
  specs: [string, string][];
}

const NS = "http://www.w3.org/2000/svg";
const W = 760;
const H = 520;
const C = { x: 440, y: 262 };
const TAU = Math.PI * 2;
const DUR = 9;
const R = { pods: 70, mayfly: 124, g8way: 184, headless: 236 };
const CHAPTERS = ["orbit", "fleet", "edge", "mayfly", "watch"] as const;
type Chapter = (typeof CHAPTERS)[number];

const clamp = (v: number, a: number, b: number) => Math.max(a, Math.min(b, v));
let seed = 20261218;
const rnd = () => {
  seed = (seed * 16807) % 2147483647;
  return seed / 2147483647;
};
const esc = (s: string) => s.replace(/[&<>"]/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;" })[c] as string);

function el<K extends keyof SVGElementTagNameMap>(tag: K, attrs: Record<string, string | number> = {}, parent?: Element) {
  const e = document.createElementNS(NS, tag);
  for (const k in attrs) e.setAttribute(k, String(attrs[k]));
  parent?.appendChild(e);
  return e;
}
function txt(parent: Element, x: number, y: number, cls: string, s: string, anchor?: string) {
  const t = el("text", { x, y, class: cls }, parent);
  if (anchor) t.setAttribute("text-anchor", anchor);
  t.textContent = s;
  return t;
}
const quad = (a: Pt, b: Pt, c: Pt, s: number): Pt => {
  const u = 1 - s;
  return { x: u * u * a.x + 2 * u * s * b.x + s * s * c.x, y: u * u * a.y + 2 * u * s * b.y + s * s * c.y };
};
interface Pt {
  x: number;
  y: number;
}
const rateFor = (bps: number | undefined, offset: number) => clamp(Math.log10((bps ?? 0) + 1) - offset, 0.15, 3.2);

function spark(values: (number | null)[] | undefined, w = 96, h = 26) {
  const v = (values ?? []).map((x) => x ?? 0);
  if (v.length < 2) return "";
  const max = Math.max(...v, 0.0001) * 1.15;
  const pts = v.map((x, i) => [(i / (v.length - 1)) * w, h - 2 - (x / max) * (h - 4)]);
  const line = pts.map((p) => `${p[0].toFixed(1)},${p[1].toFixed(1)}`).join(" ");
  const last = pts[pts.length - 1];
  return `<svg class="spark" viewBox="0 0 ${w} ${h}" aria-hidden="true"><polygon class="a" points="0,${h} ${line} ${w},${h}"/><polyline class="l" points="${line}"/><circle class="d" cx="${last[0].toFixed(1)}" cy="${last[1].toFixed(1)}" r="2"/></svg>`;
}

export function mountMissionControl(root: HTMLElement, fleet: FleetInfo[]) {
  const svg = root.querySelector<SVGSVGElement>("#mc-svg")!;
  const readout = root.querySelector<HTMLElement>("#mc-readout")!;
  const pathName = root.querySelector<HTMLElement>("#mc-path")!;
  const statusEl = root.querySelector<HTMLElement>("#mc-status")!;
  const tabs = Array.from(root.querySelectorAll<HTMLButtonElement>(".mc-tab"));
  const fills = tabs.map((b) => b.querySelector<HTMLElement>(".fill")!);
  const pauseBtn = root.querySelector<HTMLButtonElement>("#mc-pause")!;
  const reduce = window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const info = Object.fromEntries(fleet.map((f) => [f.name, f]));

  let pulse: Pulse | null = null;
  let stat: Status | null = null;

  const defs = el("defs", {}, svg);
  defs.innerHTML =
    '<radialGradient id="mc-sun" cx="45%" cy="40%" r="62%"><stop offset="0" class="st-e100"/><stop offset=".5" class="st-e400"/><stop offset="1" class="st-e700"/></radialGradient>' +
    '<radialGradient id="mc-glow"><stop offset="0" class="st-e400" stop-opacity=".36"/><stop offset="1" class="st-e400" stop-opacity="0"/></radialGradient>' +
    '<radialGradient id="mc-planet" cx="38%" cy="32%" r="75%"><stop offset="0" class="st-n200"/><stop offset="1" class="st-n700"/></radialGradient>';
  const L: Record<string, SVGGElement> = {};
  for (const n of ["stars", "rings", "edge", "links", "packets", "comets", "glow", "pods", "sun", "mayflies", "pings", "planets", "tags"]) {
    L[n] = el("g", { class: `g-${n}` }, svg);
  }

  // Stars and orbits.
  for (let i = 0; i < 110; i++) {
    el("circle", { cx: (rnd() * W).toFixed(1), cy: (rnd() * H).toFixed(1), r: (0.3 + rnd() * 0.9).toFixed(2), class: "star", "fill-opacity": (0.12 + rnd() * 0.5).toFixed(2) }, L.stars);
  }
  el("circle", { cx: C.x, cy: C.y, r: R.mayfly, class: "ring ring-mf" }, L.rings);
  el("circle", { cx: C.x, cy: C.y, r: R.g8way, class: "ring" }, L.rings);
  el("circle", { cx: C.x, cy: C.y, r: R.headless, class: "ring" }, L.rings);

  // Cloudflare's edge, on the left.
  const EP: Pt[] = [
    { x: 74, y: 64 },
    { x: 8, y: 262 },
    { x: 74, y: 460 },
  ];
  el("path", { d: `M${EP[0].x} ${EP[0].y} Q${EP[1].x} ${EP[1].y} ${EP[2].x} ${EP[2].y}`, class: "edge-arc" }, L.edge);
  txt(L.edge, 20, 40, "t-lane", "CLOUDFLARE EDGE");
  txt(L.edge, 20, 494, "t-sub", "TLS ends here");
  const note = el("g", { class: "edge-note" }, L.edge);
  txt(note, 102, 250, "t-note", "cloudflared");
  txt(note, 102, 264, "t-sub", "outbound tunnel");
  txt(note, 102, 278, "t-sub", "no open ports");

  // avocado.
  const glow = el("circle", { cx: C.x, cy: C.y, r: 118, fill: "url(#mc-glow)" }, L.glow);
  const sunDisc = el("circle", { cx: C.x, cy: C.y, r: 40, fill: "url(#mc-sun)", class: "sun" }, L.sun);
  txt(L.sun, C.x, C.y + 3, "t-sun", "avocado", "middle");
  txt(L.sun, C.x, C.y + 15, "t-sun-sub", "SERVER", "middle");
  const sunTag = txt(L.tags, C.x, C.y + 100, "t-tag", "", "middle");

  // Agents and the Pi.
  interface Body {
    id: string;
    r: number;
    orbit?: number;
    a0?: number;
    w?: number;
    fixed?: Pt;
    role: string;
    g: SVGGElement;
    dot: SVGCircleElement;
    ring: SVGCircleElement;
    sub: SVGTextElement;
    name: SVGTextElement;
    tag: SVGTextElement;
    link: SVGLineElement;
    moons: SVGCircleElement[];
    packets: { u: number; dir: number; sp: number; e: SVGCircleElement }[];
    acc: number;
    x: number;
    y: number;
    up: boolean;
    rate: number;
  }
  const defsBodies = [
    // Start angles spread the agents out at load (g8way top, mars upper-left,
    // headless lower-right); mars at -2.52 would otherwise sit on g8way's old
    // -2.35 and their labels would collide on every first view.
    { id: "g8way", r: 15, orbit: R.g8way, a0: -1.2, w: TAU / 210, role: "agent · jumpbox" },
    { id: "headless", r: 13, orbit: R.headless, a0: 0.62, w: TAU / 290, role: "agent · disposable" },
    { id: "mars", r: 12, orbit: R.headless, a0: 0.62 + Math.PI, w: TAU / 290, role: "agent · pinned work" },
    { id: "lumine", r: 9, fixed: { x: 688, y: 60 }, role: "Pi 5 · CARE box" },
  ];
  const bodies: Body[] = defsBodies.map((d) => {
    const link = el("line", { x1: C.x, y1: C.y, x2: C.x, y2: C.y, class: "link" }, L.links);
    const g = el("g", { class: "body" }, L.planets);
    const ring = el("circle", { r: d.r + 5, class: "halo" }, g);
    const dot = el("circle", { r: d.r, class: "planet" }, g);
    const name = txt(g, 0, 0, "t-name", d.id, "middle");
    const sub = txt(g, 0, 0, "t-sub", d.role, "middle");
    const tag = txt(L.tags, 0, 0, "t-tag", "", "middle");
    return { ...d, g, dot, ring, name, sub, tag, link, moons: [], packets: [], acc: 0, x: 0, y: 0, up: true, rate: 1 } as Body;
  });

  function place(b: Body, x: number, y: number, t: number) {
    b.x = x;
    b.y = y;
    b.g.setAttribute("transform", `translate(${x.toFixed(1)} ${y.toFixed(1)})`);
    const below = y < H - 74;
    b.name.setAttribute("y", String(below ? b.r + 15 : -b.r - 22));
    b.sub.setAttribute("y", String(below ? b.r + 27 : -b.r - 10));
    b.tag.setAttribute("x", x.toFixed(1));
    b.tag.setAttribute("y", (below ? y + b.r + 40 : y - b.r - 34).toFixed(1));
    b.link.setAttribute("x2", x.toFixed(1));
    b.link.setAttribute("y2", y.toFixed(1));
    b.moons.forEach((m, i) => {
      const a = t * 0.6 + (i / b.moons.length) * TAU;
      m.setAttribute("cx", ((b.r + 7) * Math.cos(a)).toFixed(1));
      m.setAttribute("cy", ((b.r + 7) * Math.sin(a)).toFixed(1));
    });
  }

  // Pods, by namespace, in two rows around avocado.
  let podSig = "";
  let pods: { e: SVGCircleElement; ph: number; w: number }[] = [];
  function kindOf(ns: string) {
    if (["kube-system", "monitoring", "default", "pulse", "storage", "other"].includes(ns)) return "sys";
    if (ns.startsWith("care")) return "care";
    return "app";
  }
  function buildPods(p: Pulse) {
    const groups: [string, number, string][] = p.cluster.by_namespace.map((n) => [n.name, n.pods, kindOf(n.name)]);
    if (p.cluster.mayfly_pods) groups.push(["mayfly instances", p.cluster.mayfly_pods, "mf"]);
    const sig = groups.map((g) => g.join(":")).join("|");
    if (sig === podSig) return;
    podSig = sig;
    L.pods.replaceChildren();
    pods = [];
    const total = groups.reduce((s, g) => s + g[1], 0);
    // Above ~130 pods, one dot stands for two so the ring stays legible.
    const per = total > 130 ? 2 : 1;
    const shown = groups.map((g) => [g[0], Math.max(1, Math.round(g[1] / per)), g[2]] as [string, number, string]);
    const slots = shown.reduce((s, g) => s + Math.ceil(g[1] / 2) + 1, 0);
    let slot = 0;
    for (const [, n, kind] of shown) {
      for (let i = 0; i < n; i++) {
        const a = ((slot + Math.floor(i / 2)) / slots) * TAU - Math.PI / 2;
        const r = i % 2 ? R.pods + 8 : R.pods - 1;
        pods.push({
          e: el("circle", { cx: (C.x + r * Math.cos(a)).toFixed(1), cy: (C.y + r * Math.sin(a)).toFixed(1), r: 2.3, class: `pod pod-${kind}` }, L.pods),
          ph: rnd() * TAU,
          w: 0.6 + rnd() * 1.4,
        });
      }
      slot += Math.ceil(n / 2) + 1;
    }
  }

  // Mayfly instances, real TTLs.
  interface Fly {
    key: string;
    a: number;
    g: SVGGElement;
    ring: SVGCircleElement;
    gone?: number;
    created: number;
    expires: number;
    state: string;
  }
  const flies = new Map<string, Fly>();
  function syncFlies(p: Pulse, t: number) {
    const list = p.mayfly?.instances ?? [];
    const seen = new Set<string>();
    for (const inst of list) {
      const key = `${inst.created}|${inst.template}|${inst.profile}`;
      seen.add(key);
      const created = Date.parse(inst.created ?? "") || Date.now();
      const expires = Date.parse(inst.expires ?? "") || created + 2 * 3600e3;
      let f = flies.get(key);
      if (!f) {
        const g = el("g", { class: "mf" }, L.mayflies);
        const ring = el("circle", { r: 9, class: "mf-ring", transform: "rotate(-90)" }, g);
        el("path", { d: "M0 -5 L3.4 0 L0 5 L-3.4 0 Z", class: "mf-body" }, g);
        txt(g, 13, 4, "mf-label", [inst.template, inst.profile].filter(Boolean).join(" · ") || "instance");
        let h = 0;
        for (const c of key) h = (h * 31 + c.charCodeAt(0)) >>> 0;
        f = { key, a: (h % 360) * (Math.PI / 180), g, ring, created, expires, state: inst.state ?? "" };
        flies.set(key, f);
      }
      f.created = created;
      f.expires = expires;
      f.state = inst.state ?? "";
      f.gone = undefined;
    }
    for (const f of flies.values()) if (!seen.has(f.key) && f.gone === undefined) f.gone = t;
  }

  // Moving things.
  const comets: { p0: Pt; p1: Pt; p2: Pt; u: number; dur: number; els: SVGCircleElement[] }[] = [];
  const pings: { e: SVGCircleElement; age: number }[] = [];
  let cometAcc = 0;
  let pingAcc = 0;
  let roAcc = 0;
  let t = 0;
  let ch = 0;
  let chT = 0;

  function spawnComet() {
    const s = 0.12 + rnd() * 0.76;
    const p0 = quad(EP[0], EP[1], EP[2], s);
    const p2 = { x: C.x - 38, y: C.y + (p0.y - C.y) * 0.1 };
    const p1 = { x: (p0.x + C.x) / 2 - 30, y: p0.y + (C.y - p0.y) * 0.2 + (rnd() - 0.5) * 50 };
    const els: SVGCircleElement[] = [];
    for (let i = 0; i < 6; i++) els.push(el("circle", { r: (2.4 - i * 0.32).toFixed(2), class: "comet", "fill-opacity": (1 - i * 0.16).toFixed(2) }, L.comets));
    comets.push({ p0, p1, p2, u: 0, dur: 1.5 + rnd() * 0.6, els });
  }
  function spawnPing() {
    if (!pods.length) return;
    const probes = pulse?.probes;
    const failing = probes && probes.total ? (probes.total - probes.up) / probes.total : 0;
    const bad = rnd() < failing;
    let x: number;
    let y: number;
    if (rnd() < 0.7) {
      const pe = pods[Math.floor(rnd() * pods.length)].e;
      x = Number(pe.getAttribute("cx"));
      y = Number(pe.getAttribute("cy"));
    } else {
      const b = bodies[Math.floor(rnd() * bodies.length)];
      x = b.x;
      y = b.y;
    }
    pings.push({ e: el("circle", { cx: x.toFixed(1), cy: y.toFixed(1), r: 2, class: `ping${bad ? " bad" : ""}` }, L.pings), age: 0 });
  }

  function applyPulse(p: Pulse) {
    buildPods(p);
    const avo = p.nodes.avocado;
    sunDisc.setAttribute("class", avo?.up ? "sun" : "sun down");
    for (const b of bodies) {
      const n = p.nodes[b.id];
      b.up = Boolean(n?.up);
      b.rate = b.up ? rateFor((n?.rx_bps ?? 0) + (n?.tx_bps ?? 0), 3.6) : 0;
      b.g.setAttribute("class", b.up ? "body" : "body down");
      b.link.setAttribute("class", b.up ? "link" : "link down");
      b.sub.textContent = b.up ? b.role : "not responding";
      const want = b.up ? Math.min(10, n?.pods ?? 0) : 0;
      while (b.moons.length > want) b.moons.pop()!.remove();
      while (b.moons.length < want) b.moons.push(el("circle", { r: 1.6, class: "moon" }, b.g));
    }
    syncFlies(p, t);
    tags(p);
  }

  function tags(p: Pulse) {
    const fmt = (n?: { up: boolean; cpu?: number | null; mem?: number | null }) => (n?.up ? `cpu ${pct(n.cpu)} · mem ${pct(n.mem)}` : "down");
    sunTag.textContent = fmt(p.nodes.avocado);
    for (const b of bodies) b.tag.textContent = fmt(p.nodes[b.id]);
  }

  function step(dt: number) {
    const focus: Chapter = CHAPTERS[ch];
    for (const b of bodies) {
      if (b.fixed) place(b, b.fixed.x, b.fixed.y, t);
      else {
        const a = (b.a0 ?? 0) + t * (b.w ?? 0);
        place(b, C.x + (b.orbit ?? 0) * Math.cos(a), C.y + (b.orbit ?? 0) * Math.sin(a), t);
      }
      b.acc += dt * b.rate * (focus === "fleet" ? 2 : 1);
      while (b.acc >= 1) {
        b.acc -= 1;
        b.packets.push({ u: 0, dir: rnd() < 0.5 ? 1 : -1, sp: 0.35 + rnd() * 0.25, e: el("circle", { r: 1.8, class: "pkt" }, L.packets) });
      }
      b.packets = b.packets.filter((pk) => {
        pk.u += pk.sp * dt;
        if (pk.u >= 1) {
          pk.e.remove();
          return false;
        }
        const f = pk.dir > 0 ? pk.u : 1 - pk.u;
        pk.e.setAttribute("cx", (C.x + (b.x - C.x) * f).toFixed(1));
        pk.e.setAttribute("cy", (C.y + (b.y - C.y) * f).toFixed(1));
        return true;
      });
    }
    glow.setAttribute("r", (114 + 6 * Math.sin(t * 0.8)).toFixed(1));
    for (const pd of pods) pd.e.setAttribute("fill-opacity", (0.55 + 0.45 * Math.sin(t * pd.w + pd.ph)).toFixed(2));

    const avo = pulse?.nodes.avocado;
    const base = avo?.up ? rateFor(avo.rx_bps, 4.3) : 0;
    cometAcc += dt * base * (focus === "edge" ? 3 : focus === "orbit" ? 1 : 0.5);
    while (cometAcc >= 1) {
      cometAcc -= 1;
      spawnComet();
    }
    for (let i = comets.length - 1; i >= 0; i--) {
      const c = comets[i];
      c.u += dt / c.dur;
      if (c.u >= 1.12) {
        c.els.forEach((e) => e.remove());
        comets.splice(i, 1);
        continue;
      }
      c.els.forEach((e, k) => {
        const raw = c.u - k * 0.03;
        const s = clamp(raw, 0, 1);
        const p = quad(c.p0, c.p1, c.p2, s * s * (3 - 2 * s));
        e.setAttribute("cx", p.x.toFixed(1));
        e.setAttribute("cy", p.y.toFixed(1));
        e.setAttribute("visibility", raw > 1 || raw < 0 ? "hidden" : "visible");
      });
    }

    const now = Date.now();
    for (const f of flies.values()) {
      f.a += 0.045 * dt;
      const x = C.x + R.mayfly * Math.cos(f.a);
      const y = C.y + R.mayfly * Math.sin(f.a);
      let sc = 1;
      let op = 1;
      if (f.gone !== undefined) {
        const k = (t - f.gone) / 1.5;
        if (k >= 1) {
          f.g.remove();
          flies.delete(f.key);
          continue;
        }
        op = 1 - k;
        sc = 1 - 0.5 * k;
      } else if (f.state !== "ready") {
        f.ring.setAttribute("class", "mf-ring prov");
        f.ring.setAttribute("stroke-dasharray", "3 3");
        f.ring.setAttribute("transform", `rotate(${((t * 180) % 360).toFixed(1)})`);
      } else {
        const frac = clamp((f.expires - now) / Math.max(1, f.expires - f.created), 0, 1);
        f.ring.setAttribute("class", frac < 0.2 ? "mf-ring low" : "mf-ring");
        f.ring.setAttribute("stroke-dasharray", `${(56.5 * frac).toFixed(1)} 56.5`);
        f.ring.setAttribute("transform", "rotate(-90)");
      }
      f.g.setAttribute("transform", `translate(${x.toFixed(1)} ${y.toFixed(1)}) scale(${sc.toFixed(2)})`);
      f.g.setAttribute("opacity", op.toFixed(2));
    }

    if (focus === "watch") {
      pingAcc += dt * 6;
      while (pingAcc >= 1) {
        pingAcc -= 1;
        spawnPing();
      }
    }
    for (let i = pings.length - 1; i >= 0; i--) {
      const pg = pings[i];
      pg.age += dt;
      if (pg.age > 1.1) {
        pg.e.remove();
        pings.splice(i, 1);
        continue;
      }
      pg.e.setAttribute("r", (2 + pg.age * 13).toFixed(1));
      pg.e.setAttribute("stroke-opacity", (0.75 * (1 - pg.age / 1.1)).toFixed(2));
    }

    roAcc += dt;
    if (roAcc >= 1) {
      roAcc = 0;
      render();
    }
  }

  function nodeRows(p: Pulse) {
    return MACHINES.map((name) => {
      const n = p.nodes[name] ?? { up: false };
      const meta = info[name];
      const hw = meta?.specs.map((s) => s[1]).slice(0, 2).join(" · ") ?? "";
      const status = n.up ? '<span class="st ready">up</span>' : '<span class="st reaping">down</span>';
      if (!n.up) {
        return `<li><div class="ro-n"><b>${name}</b><span>${esc(hw)}</span></div>${status}<p class="ro-down">Not responding. Its metrics stopped arriving.</p></li>`;
      }
      const extra = [
        n.uptime_s != null ? `up ${uptime(n.uptime_s)}` : null,
        n.temp_c != null ? `${Math.round(n.temp_c)}°C` : null,
        n.pools ? Object.entries(n.pools).map(([k, v]) => `${k} ${v}`).join(", ") : null,
        n.smart_ok === false ? '<em class="bad">SMART failed</em>' : null,
      ].filter(Boolean);
      return `<li><div class="ro-n"><b>${name}</b><span>${esc(hw)}</span></div>${status}
        <div class="ro-m"><span>cpu</span><span class="meter"><i style="width:${pct(n.cpu)}"></i></span><span>${pct(n.cpu)}</span></div>
        <div class="ro-m"><span>mem</span><span class="meter${(n.mem ?? 0) > 0.85 ? " warn" : ""}"><i style="width:${pct(n.mem)}"></i></span><span>${pct(n.mem)}</span></div>
        <div class="ro-x">${spark(p.history.cpu[name])}<span>${extra.join(" · ")}</span></div></li>`;
    }).join("");
  }

  function render() {
    if (!pulse || !stat) return;
    const p = pulse;
    const focus: Chapter = CHAPTERS[ch];
    statusEl.textContent = statusText(stat);
    root.dataset.mode = stat.mode;
    let h = "";
    if (focus === "orbit") {
      const probes = p.probes;
      h = `<p class="ro-k">Right now</p><p class="ro-h">avocado, three agents and a Pi</p>
        <dl class="ro-grid"><div><dt>Machines up</dt><dd>${upCount(p)}<small>/${MACHINES.length}</small></dd></div><div><dt>Pods running</dt><dd>${p.cluster.pods}</dd></div>
        <div><dt>Mayfly live</dt><dd>${p.mayfly?.live ?? "–"}</dd></div><div><dt>Probes green</dt><dd>${probes ? `${probes.up}<small>/${probes.total}</small>` : "–"}</dd></div></dl>
        <p class="ro-cap">avocado is the only server and holds every volume. g8way, headless and mars are tainted agents joined over the tailnet. lumine runs CARE in a box and is driven from here.</p>`;
    } else if (focus === "fleet") {
      h = `<p class="ro-k">The fleet</p><ul class="ro-nodes">${nodeRows(p)}</ul>`;
    } else if (focus === "edge") {
      const hop = Math.floor(t * 1.6) % 5;
      const hops = ["Browser", "Cloudflare edge · TLS", "cloudflared · outbound", "Traefik :80 · by Host", "Pod"];
      const avo = p.nodes.avocado ?? { up: false };
      const net = p.internet ?? {};
      h = `<p class="ro-k">The edge</p><div class="ro-big"><b>${bits(avo.rx_bps)}</b>${spark(p.history.net_bps.avocado)}</div>
        <p class="ro-sub">into avocado, ${bits(avo.tx_bps)} out</p>
        <ol class="ro-path">${hops.map((x, i) => `<li class="${i === hop ? "on" : ""}">${x}</li>`).join("")}</ol>
        <p class="ro-cap">Nothing listens on the internet. cloudflared dials out, and every public name rides that tunnel to Traefik.${net.down_bps ? ` The home line last tested at ${bits(net.down_bps)} down, ${bits(net.up_bps)} up.` : ""}</p>`;
    } else if (focus === "mayfly") {
      const list = p.mayfly?.instances ?? [];
      const now = Date.now();
      const rows = list
        .map((m) => {
          const created = Date.parse(m.created ?? "");
          const expires = Date.parse(m.expires ?? "");
          const frac = expires && created ? clamp((expires - now) / Math.max(1, expires - created), 0, 1) : 0;
          const left = expires ? Math.max(0, Math.round((expires - now) / 60000)) : null;
          const label = [m.template, m.profile].filter(Boolean).join(" · ");
          const state = m.state ?? "unknown";
          return `<li><b>${esc(label || "instance")}</b><span class="st ${state === "ready" ? "ready" : state === "failed" ? "reaping" : ""}">${esc(state)}</span>
          <div class="ttl"><span class="meter${frac < 0.2 ? " warn" : ""}"><i style="width:${pct(frac)}"></i></span><span>${left == null ? "–" : `${Math.floor(left / 60)}h ${String(left % 60).padStart(2, "0")}m`}</span></div></li>`;
        })
        .join("");
      h = `<p class="ro-k">Mayfly</p>${rows ? `<ul class="ro-mf">${rows}</ul>` : `<p class="ro-empty">No instances right now. Agents create them over MCP, people from the portal, and each one is gone when its time runs out.</p>`}
        <dl class="ro-grid three"><div><dt>Warm</dt><dd>17<small>s</small></dd></div><div><dt>Cold</dt><dd>431<small>s</small></dd></div><div><dt>Reset</dt><dd>7<small>s</small></dd></div></dl>
        <p class="ro-cap">Measured live on 17 Dec: a warm create clones a golden database; a cold one builds it first.</p>`;
    } else {
      const probes = p.probes;
      const cells = (probes?.endpoints ?? [])
        .map((e) => `<i class="${e.ok === false ? "bad" : e.ok == null ? "unk" : ""}" title="${esc(`${e.group} · ${e.name}${e.ok === false ? " · failing" : ""}`)}"></i>`)
        .join("");
      const failing = (probes?.endpoints ?? []).filter((e) => e.ok === false).length;
      h = `<p class="ro-k">Watching</p><div class="ro-matrix" role="img" aria-label="${probes ? `${probes.up} of ${probes.total} probes green` : "No probe data"}">${cells}</div>
        <dl class="ro-grid"><div><dt>Probes green</dt><dd>${probes ? `${probes.up}<small>/${probes.total}</small>` : "–"}</dd></div><div><dt>Failing</dt><dd>${probes ? failing : "–"}</dd></div></dl>
        <p class="ro-cap">Gatus probes every service and pages ntfy after three failures in a row. Hover a cell for its name; the full list is on <a href="${brand.status}" target="_blank" rel="noopener">the status page</a>.</p>`;
    }
    readout.innerHTML = h;
  }

  function setChapter(i: number) {
    ch = i;
    chT = 0;
    svg.dataset.focus = CHAPTERS[i];
    pathName.textContent = `/ ${CHAPTERS[i]}`;
    tabs.forEach((b, j) => {
      b.setAttribute("aria-selected", String(j === i));
      b.tabIndex = j === i ? 0 : -1;
      fills[j].style.width = j < i ? "100%" : j === i && paused ? "100%" : "0%";
    });
    render();
  }

  let raf = 0;
  let last = 0;
  let inView = true;
  let paused = reduce;
  const running = () => inView && !paused && !document.hidden;
  function frame(now: number) {
    raf = 0;
    const dt = last ? Math.min(0.05, (now - last) / 1000) : 1 / 60;
    last = now;
    t += dt;
    chT += dt;
    if (chT >= DUR) setChapter((ch + 1) % CHAPTERS.length);
    step(dt);
    fills[ch].style.width = `${Math.min(100, (chT / DUR) * 100).toFixed(1)}%`;
    schedule();
  }
  function schedule() {
    if (!raf && running()) raf = requestAnimationFrame(frame);
  }
  function resume() {
    last = 0;
    schedule();
  }
  function setPaused(pz: boolean) {
    paused = pz;
    pauseBtn.setAttribute("aria-pressed", String(pz));
    pauseBtn.setAttribute("aria-label", pz ? "Play the animation" : "Pause the animation");
    pauseBtn.innerHTML = pz
      ? '<svg viewBox="0 0 12 12" aria-hidden="true"><path d="M3 1.5v9l7.5-4.5z" fill="currentColor"/></svg>'
      : '<svg viewBox="0 0 12 12" aria-hidden="true"><rect x="2" y="1.5" width="3" height="9" rx="1" fill="currentColor"/><rect x="7" y="1.5" width="3" height="9" rx="1" fill="currentColor"/></svg>';
    if (pz) {
      if (raf) cancelAnimationFrame(raf);
      raf = 0;
      fills[ch].style.width = "100%";
    } else resume();
  }
  pauseBtn.addEventListener("click", () => setPaused(!paused));
  tabs.forEach((b, i) => {
    b.addEventListener("click", () => setChapter(i));
    b.addEventListener("keydown", (e) => {
      if (e.key !== "ArrowRight" && e.key !== "ArrowLeft") return;
      e.preventDefault();
      const j = (i + (e.key === "ArrowRight" ? 1 : CHAPTERS.length - 1)) % CHAPTERS.length;
      setChapter(j);
      tabs[j].focus();
    });
  });
  if ("IntersectionObserver" in window) {
    new IntersectionObserver(([entry]) => {
      inView = entry.isIntersecting;
      if (inView) resume();
    }).observe(root);
  }
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) resume();
  });

  onPulse((p, s) => {
    pulse = p;
    stat = s;
    applyPulse(p);
    render();
  });

  // A complete still first frame, animated or not.
  t = 6;
  for (let i = 0; i < 3; i++) spawnComet();
  comets.forEach((c, i) => (c.u = 0.25 + i * 0.25));
  step(0);
  setPaused(paused);
  setChapter(0);
  schedule();
}
