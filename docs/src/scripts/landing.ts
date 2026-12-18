// Starts the pulse and everything on the landing page that shows it: the
// hero map, the chip, the stat band, the fleet cards and the probe matrix.
// Before the first poll answers, the build-time snapshot is shown and
// labelled as such.
import { mountMissionControl } from "./mission-control";
import { MACHINES, ago, onPulse, pct, startPulse, statusText, upCount, uptime, type Pulse, type Status } from "./pulse";

const snapshot = JSON.parse(document.getElementById("pulse-snapshot")?.textContent ?? "null") as Pulse | null;
const fleet = JSON.parse(document.getElementById("fleet-data")?.textContent ?? "[]");
const endpoint = document.getElementById("pulse-snapshot")?.dataset.endpoint ?? "";

const set = (sel: string, value: string) => document.querySelectorAll<HTMLElement>(sel).forEach((e) => (e.textContent = value));

function bind(p: Pulse, s: Status) {
  const up = upCount(p);
  set("[data-live=machines]", `${up}/${MACHINES.length}`);
  set("[data-live=pods]", String(p.cluster.pods));
  set("[data-live=probes]", p.probes ? `${p.probes.up}/${p.probes.total}` : "–");
  set("[data-live=mayfly]", String(p.mayfly?.live ?? "–"));
  set("[data-live=status]", statusText(s));
  set("[data-live=age]", s.mode === "snapshot" ? `the snapshot from ${s.at.toLocaleString()}` : `data ${ago(s.age)}`);
  set("[data-live=chip]", `${up} of ${MACHINES.length} machines up · ${p.cluster.pods} pods`);
  document.querySelectorAll<HTMLElement>("[data-live-mode]").forEach((e) => (e.dataset.liveMode = s.mode));

  // Fleet cards.
  for (const name of MACHINES) {
    const card = document.querySelector<HTMLElement>(`[data-node="${name}"]`);
    if (!card) continue;
    const n = p.nodes[name] ?? { up: false };
    card.dataset.up = String(Boolean(n.up));
    const f = (k: string, v: string) => card.querySelectorAll<HTMLElement>(`[data-f="${k}"]`).forEach((e) => (e.textContent = v));
    f("state", n.up ? "up" : "down");
    f("cpu", n.up ? pct(n.cpu) : "–");
    f("mem", n.up ? pct(n.mem) : "–");
    f("uptime", n.up ? uptime(n.uptime_s) : "–");
    f("pods", n.up && n.pods != null ? String(n.pods) : "–");
    card.querySelectorAll<HTMLElement>('[data-bar="cpu"]').forEach((e) => (e.style.width = n.up ? pct(n.cpu) : "0%"));
    card.querySelectorAll<HTMLElement>('[data-bar="mem"]').forEach((e) => (e.style.width = n.up ? pct(n.mem) : "0%"));
  }

  // Probe matrix in the "Watched" band.
  const matrix = document.querySelector<HTMLElement>("[data-live=matrix]");
  if (matrix && p.probes) {
    matrix.replaceChildren(
      ...p.probes.endpoints.map((e) => {
        const i = document.createElement("i");
        if (e.ok === false) i.className = "bad";
        else if (e.ok == null) i.className = "unk";
        i.title = `${e.group} · ${e.name}${e.ok === false ? " · failing" : ""}`;
        return i;
      }),
    );
  }
}

if (snapshot) {
  onPulse(bind);
  const mc = document.getElementById("mc");
  if (mc) mountMissionControl(mc, fleet);
  startPulse(snapshot, endpoint);
}
