// The browser side of the pulse (k8s/pulse): starts from the snapshot baked
// in at build time, polls the endpoint every 15 s, and tells subscribers
// what it has and how fresh it is. It never makes numbers up: if a poll
// fails it keeps the last data it had, and the age shows it.

export interface NodeStat {
  up: boolean;
  cpu?: number | null;
  cores?: number;
  mem?: number | null;
  mem_bytes?: number;
  load1?: number;
  uptime_s?: number;
  rx_bps?: number;
  tx_bps?: number;
  temp_c?: number;
  pools?: Record<string, string>;
  smart_ok?: boolean;
  pods?: number;
}
export interface MayflyInstance {
  template: string | null;
  profile: string | null;
  state: string | null;
  created: string | null;
  expires: string | null;
  warm: boolean;
}
export interface Endpoint {
  group: string;
  name: string;
  ok: boolean | null;
  ms: number | null;
}
export interface Pulse {
  version: 1;
  at: string;
  nodes: Record<string, NodeStat>;
  cluster: { pods: number; namespaces: number | null; by_namespace: { name: string; pods: number }[]; mayfly_pods: number };
  history: { step_s: number; cpu: Record<string, (number | null)[]>; net_bps: Record<string, (number | null)[]> };
  internet: { down_bps?: number; up_bps?: number; ping_ms?: number };
  probes: { up: number; total: number; groups: Record<string, { up: number; total: number }>; endpoints: Endpoint[] } | null;
  mayfly: { live: number; instances: MayflyInstance[] } | null;
  snapshot?: "build" | "fallback";
}
export type Mode = "live" | "stale" | "snapshot";
export interface Status {
  mode: Mode;
  age: number;
  at: Date;
}

export const MACHINES = ["avocado", "g8way", "headless", "mars", "lumine"];
const STALE_AFTER_S = 90;

type Listener = (p: Pulse, s: Status) => void;
const listeners = new Set<Listener>();
let data: Pulse | null = null;
let fetched = false;
let url = "";

export function startPulse(initial: Pulse, endpoint: string) {
  data = initial;
  url = endpoint;
  emit(); // first paint from the snapshot, before any network
  void poll();
  setInterval(() => void poll(), 15000);
  // Re-emit between polls so "updated 20 s ago" keeps counting.
  setInterval(emit, 5000);
  document.addEventListener("visibilitychange", () => {
    if (!document.hidden) void poll();
  });
}

async function poll() {
  if (document.hidden) return;
  try {
    const res = await fetch(url, { headers: { Accept: "application/json" } });
    if (!res.ok) throw new Error(String(res.status));
    const j = await res.json();
    if (j?.version !== 1) throw new Error("unexpected shape");
    data = j;
    fetched = true;
  } catch {
    // Keep the last known data; its age tells the reader how old it is.
  }
  emit();
}

export function status(): Status {
  const at = new Date(data?.at ?? 0);
  const age = Math.max(0, (Date.now() - at.getTime()) / 1000);
  const mode: Mode = !fetched ? "snapshot" : age > STALE_AFTER_S ? "stale" : "live";
  return { mode, age, at };
}

function emit() {
  if (!data) return;
  const s = status();
  listeners.forEach((fn) => fn(data as Pulse, s));
}

export function onPulse(fn: Listener) {
  listeners.add(fn);
  if (data) fn(data, status());
}

export const pct = (v?: number | null) => (v == null ? "–" : `${Math.round(v * 100)}%`);

export function bits(bps?: number | null) {
  if (bps == null) return "–";
  const units = ["b/s", "kb/s", "Mb/s", "Gb/s"];
  let v = bps;
  let i = 0;
  while (v >= 1000 && i < units.length - 1) {
    v /= 1000;
    i++;
  }
  return `${v < 10 ? v.toFixed(1) : Math.round(v)} ${units[i]}`;
}

export function ago(s: number) {
  if (s < 60) return `${Math.max(1, Math.round(s))} s ago`;
  if (s < 3600) return `${Math.round(s / 60)} min ago`;
  if (s < 86400) return `${Math.round(s / 3600)} h ago`;
  return `${Math.round(s / 86400)} d ago`;
}

export function uptime(s?: number | null) {
  if (s == null) return "–";
  const d = Math.floor(s / 86400);
  const h = Math.floor((s % 86400) / 3600);
  return d ? `${d}d ${h}h` : `${h}h ${Math.floor((s % 3600) / 60)}m`;
}

export const upCount = (p: Pulse) => MACHINES.filter((n) => p.nodes[n]?.up).length;

export function statusText(s: Status) {
  if (s.mode === "live") return `live · updated ${ago(s.age)}`;
  if (s.mode === "stale") return `stale · last data ${ago(s.age)}`;
  const when = s.at.toLocaleString(undefined, { day: "numeric", month: "short", hour: "2-digit", minute: "2-digit" });
  return `snapshot · ${when}`;
}
