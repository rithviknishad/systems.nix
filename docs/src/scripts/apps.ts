// /apps/: turns the pulse into lit and unlit stars, and runs the search, the
// constellation buttons, the machines and the readout. The page is complete
// without it: the list under the sky is plain HTML.
import { ago, onPulse, pct, startPulse, statusText, upCount, uptime, type Pulse, type Status } from "./pulse";
import { createSky, type Light, type SkyApp, type SkyGroup } from "./sky";

interface App extends SkyApp {
  name: string;
  what: string;
  words: string;
  url: string;
  doc: string;
  gate: string;
  probe: string | null;
}
interface Machine {
  name: string;
  role: string;
  doc: string;
}
interface Data {
  apps: App[];
  groups: (SkyGroup & { name: string; line: string })[];
  machines: Machine[];
}

const read = <T>(id: string) => JSON.parse(document.getElementById(id)?.textContent ?? "null") as T | null;
const root = document.getElementById("sky");
const data = read<Data>("apps-data");
const snapshot = read<Pulse>("pulse-snapshot");
const endpoint = document.getElementById("pulse-snapshot")?.dataset.endpoint ?? "";

if (root && data && snapshot) {
  const { apps, groups, machines } = data;
  const sky = createSky(root, apps, groups, machines.map((m) => m.name));
  const $ = <T extends HTMLElement>(sel: string) => root.querySelector<T>(sel)!;
  const star = (id: string) => $<HTMLAnchorElement>(`[data-star="${id}"]`);
  const input = $<HTMLInputElement>("#sky-q");
  const say = $("#sky-say");
  const readout = $("#sky-readout");
  const tabs = Array.from(root.querySelectorAll<HTMLButtonElement>("[data-go]"));
  const byId = new Map(apps.map((a) => [a.id, a]));

  let pulse: Pulse = snapshot;
  let stat: Status = { mode: "snapshot", age: 0, at: new Date(snapshot.at) };
  let lastAt = "";

  // ---- what we know about each app ---------------------------------------
  interface Known {
    light: Light;
    ms: number | null;
    text: string;
  }
  function know(a: App): Known {
    const live = stat.mode === "live";
    const word = (ok: boolean) => (live ? (ok ? "Answering" : "Not answering") : ok ? "Answered at the last check" : "Wasn't answering at the last check");
    if (!pulse.probes) return { light: "unknown", ms: null, text: "No probe results" };
    // Gatus itself has no probe; the results are here because it answered.
    if (!a.probe) return { light: "ok", ms: null, text: word(true) };
    const e = pulse.probes.endpoints.find((x) => `${x.group}/${x.name}` === a.probe);
    if (!e || e.ok == null) return { light: "unknown", ms: null, text: "No result yet" };
    return { light: e.ok ? "ok" : "down", ms: e.ok ? e.ms : null, text: word(e.ok) };
  }
  const withMs = (k: Known) => (k.ms != null ? `${k.text} in ${k.ms} ms` : k.text);

  // ---- readout ------------------------------------------------------------
  type View = { app: string } | { machine: string } | { group: string } | null;
  let shown: View = null;
  const line = (cls: string, text: string, tag = "p") => {
    const e = document.createElement(tag);
    e.className = cls;
    e.textContent = text;
    return e;
  };
  const link = (href: string, text: string, out = false, cls = "") => {
    const a = document.createElement("a");
    a.href = href;
    a.textContent = text;
    a.className = cls;
    if (out) {
      a.target = "_blank";
      a.rel = "noopener";
    }
    return a;
  };
  function box(cls: string, ...kids: Node[]) {
    const e = document.createElement("div");
    e.className = cls;
    e.append(...kids);
    return e;
  }
  function state(light: Light | "warn", text: string) {
    const p = line("ro-state", text);
    p.dataset.light = light;
    return p;
  }

  function render() {
    const v = shown;
    if (v && "app" in v) {
      const a = byId.get(v.app)!;
      const k = know(a);
      const extra: string[] = [];
      if (a.id === "mayfly" && pulse.mayfly) extra.push(`${pulse.mayfly.live} live now`);
      readout.replaceChildren(
        box("ro-top", line("ro-name", a.name, "h2"), state(k.light, withMs(k))),
        line("ro-what", a.what),
        line("ro-meta", [`on ${a.on}`, a.gate, ...extra].join(" · ")),
        box("ro-links", link(a.url, `Open ${new URL(a.url).host}`, true, "go"), link(a.doc, "Docs")),
      );
    } else if (v && "machine" in v) {
      const m = machines.find((x) => x.name === v.machine)!;
      const n = pulse.nodes[m.name] ?? { up: false };
      const mine = apps.filter((a) => a.on === m.name).map((a) => a.name);
      const facts = n.up
        ? [`CPU ${pct(n.cpu)}`, `memory ${pct(n.mem)}`, n.temp_c != null ? `${Math.round(n.temp_c)} °C` : "", `up ${uptime(n.uptime_s)}`, n.pods != null ? `${n.pods} pods` : ""].filter(Boolean)
        : ["Its metrics stopped arriving."];
      readout.replaceChildren(
        box("ro-top", line("ro-name", m.name, "h2"), state(n.up ? "ok" : "down", n.up ? "Up" : "Down")),
        line("ro-what", mine.length ? `Runs ${list(mine)}.` : "Runs none of the apps up here. It takes other work off avocado."),
        line("ro-meta", [...facts, ...(n.smart_ok === false ? ["disk failing SMART"] : [])].join(" · ")),
        box("ro-links", link(m.doc, `About ${m.name}`)),
      );
    } else if (v && "group" in v) {
      const g = groups.find((x) => x.id === v.group)!;
      const mine = apps.filter((a) => a.group === g.id);
      const up = mine.filter((a) => know(a).light === "ok").length;
      readout.replaceChildren(
        box("ro-top", line("ro-name", g.name, "h2"), state(up === mine.length ? "ok" : "down", `${up} of ${mine.length} answering`)),
        line("ro-what", g.line),
        line("ro-meta", mine.map((a) => a.name).join(" · ")),
      );
    } else {
      const down = apps.filter((a) => know(a).light === "down");
      const up = apps.filter((a) => know(a).light === "ok").length;
      readout.replaceChildren(
        box("ro-top", line("ro-name", down.length ? `${up} of ${apps.length} answering` : `All ${apps.length} answering`, "h2")),
        line("ro-what", down.length ? `Dark right now: ${list(down.map((a) => a.name))}.` : "Every star is lit."),
        line("ro-meta", [`${upCount(pulse)} of ${machines.length} machines up`, `${pulse.cluster.pods} pods`, pulse.mayfly ? `${pulse.mayfly.live} Mayfly live` : ""].filter(Boolean).join(" · ")),
        line("ro-meta", "Pick a machine below to see what it runs."),
      );
    }
  }
  function list(names: string[]) {
    return names.length < 2 ? (names[0] ?? "") : `${names.slice(0, -1).join(", ")} and ${names[names.length - 1]}`;
  }

  // ---- what is selected, what is pointed at ------------------------------
  type Pick = { kind: "all" } | { kind: "group"; id: string } | { kind: "machine"; id: string } | { kind: "search"; ids: string[]; at: number };
  let pick: Pick = { kind: "all" };
  let hover: View = null;

  function apply() {
    const h = hover;
    const machine = h && "machine" in h ? h.machine : pick.kind === "machine" && !h ? pick.id : null;
    const app = h && "app" in h ? h.app : pick.kind === "search" ? (pick.ids[pick.at] ?? null) : null;
    sky.beamFrom(machine);
    sky.pointAt(app);
    sky.setChosen(
      pick.kind === "group"
        ? apps.filter((a) => a.group === (pick as { id: string }).id).map((a) => a.id)
        : pick.kind === "search"
          ? pick.ids
          : pick.kind === "machine"
            ? apps.filter((a) => a.on === (pick as { id: string }).id).map((a) => a.id)
            : null,
    );
    shown = h ?? (app ? { app } : pick.kind === "group" ? { group: pick.id } : pick.kind === "machine" ? { machine: pick.id } : null);
    const go = pick.kind === "group" ? pick.id : pick.kind === "all" ? "all" : "";
    tabs.forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.go === go)));
    root!.querySelectorAll<HTMLElement>("[data-machine]").forEach((b) => b.setAttribute("aria-pressed", String(pick.kind === "machine" && pick.id === b.dataset.machine)));
    render();
  }
  function choose(next: Pick, keepQuery = false) {
    pick = next;
    hover = null;
    if (!keepQuery && input.value) {
      input.value = "";
      say.textContent = "";
    }
    sky.flyTo(next.kind === "group" ? apps.filter((a) => a.group === next.id).map((a) => a.id) : next.kind === "search" && next.ids.length ? next.ids : null);
    apply();
  }

  tabs.forEach((b) =>
    b.addEventListener("click", () => {
      const id = b.dataset.go!;
      choose(id === "all" || (pick.kind === "group" && pick.id === id) ? { kind: "all" } : { kind: "group", id });
    }),
  );
  root.querySelectorAll<HTMLElement>("[data-machine]").forEach((b) => {
    const id = b.dataset.machine!;
    b.addEventListener("click", () => choose(pick.kind === "machine" && pick.id === id ? { kind: "all" } : { kind: "machine", id }));
    point(b, { machine: id });
  });
  for (const a of apps) {
    const el = star(a.id);
    point(el, { app: a.id });
    // On a phone the whole sky is too small to aim at one star: the first
    // tap flies to its constellation, where names show, the second opens it.
    el.addEventListener("click", (e) => {
      if (root.dataset.sky === "tall" && root.dataset.flight !== "in") {
        e.preventDefault();
        choose({ kind: "group", id: a.group });
      }
    });
  }
  function point(el: HTMLElement, v: View) {
    const on = () => {
      hover = v;
      apply();
    };
    const off = () => {
      if (hover === v) {
        hover = null;
        apply();
      }
    };
    el.addEventListener("pointerenter", (e) => e.pointerType !== "touch" && on());
    el.addEventListener("pointerleave", (e) => e.pointerType !== "touch" && off());
    el.addEventListener("focus", () => el.matches(":focus-visible") && on());
    el.addEventListener("blur", off);
  }
  // A click on empty sky steps back out.
  root.addEventListener("click", (e) => {
    if (pick.kind !== "all" && (e.target as HTMLElement).matches("[data-sky-region], [data-sky-stars], .sky-stage")) choose({ kind: "all" });
  });

  // ---- search -------------------------------------------------------------
  const norm = (s: string) => s.toLowerCase().normalize("NFKD").replace(/[^a-z0-9 .-]/g, "");
  const index = apps.map((a) => ({
    id: a.id,
    name: norm(a.name),
    words: ` ${norm(a.words)} ${new URL(a.url).host}`,
    rest: ` ${norm(`${a.what} ${groups.find((g) => g.id === a.group)?.name} ${a.on} ${a.gate}`)}`,
  }));
  function find(q: string) {
    const terms = norm(q).split(/\s+/).filter(Boolean);
    return index
      .map((x) => {
        let score = 0;
        for (const w of terms) {
          const s = x.name.startsWith(w) ? 8 : x.name.includes(w) ? 5 : x.words.includes(` ${w}`) ? 3 : x.rest.includes(` ${w}`) ? 1 : 0;
          if (!s) return { id: x.id, score: 0 };
          score += s;
        }
        return { id: x.id, score };
      })
      .filter((x) => x.score)
      .sort((a, b) => b.score - a.score)
      .map((x) => x.id);
  }
  const tell = (p: { ids: string[]; at: number }) => {
    const a = byId.get(p.ids[p.at]);
    say.textContent = a ? `${p.ids.length === 1 ? "" : `${p.at + 1} of ${p.ids.length}: `}${a.name}. Enter opens it.` : "";
  };
  input.addEventListener("input", () => {
    const q = input.value.trim();
    if (!q) {
      say.textContent = "";
      return choose({ kind: "all" }, true);
    }
    const ids = find(q);
    const next = { kind: "search" as const, ids, at: 0 };
    choose(next, true);
    if (ids.length) tell(next);
    else {
      say.textContent = `Nothing up there matches “${q}”.`;
      sky.setChosen([]);
    }
  });
  input.addEventListener("keydown", (e) => {
    if (e.key === "Escape") {
      e.stopPropagation();
      if (input.value) choose({ kind: "all" });
      else input.blur();
      return;
    }
    if (pick.kind !== "search" || !pick.ids.length) return;
    if (e.key === "ArrowDown" || e.key === "ArrowUp") {
      e.preventDefault();
      pick.at = (pick.at + (e.key === "ArrowDown" ? 1 : pick.ids.length - 1)) % pick.ids.length;
      apply();
      tell(pick);
    }
  });
  $("form").addEventListener("submit", (e) => {
    e.preventDefault();
    if (pick.kind !== "search") return;
    const a = byId.get(pick.ids[pick.at]);
    if (a) window.open(a.url, "_blank", "noopener");
  });
  document.addEventListener("keydown", (e) => {
    const typing = (e.target as HTMLElement).closest("input, textarea, select, [contenteditable]");
    if ((e.key === "/" && !typing && !e.metaKey && !e.ctrlKey) || (e.key === "k" && (e.metaKey || e.ctrlKey))) {
      e.preventDefault();
      input.focus();
      input.select();
    } else if (e.key === "Escape" && !typing && pick.kind !== "all") choose({ kind: "all" });
  });

  // ---- pause --------------------------------------------------------------
  const pause = $<HTMLButtonElement>("#sky-pause");
  if (matchMedia("(prefers-reduced-motion: reduce)").matches) pause.hidden = true;
  pause.addEventListener("click", () => {
    const on = pause.getAttribute("aria-pressed") !== "true";
    pause.setAttribute("aria-pressed", String(on));
    sky.setPaused(on);
  });

  // ---- live data ----------------------------------------------------------
  const set = (el: ParentNode, k: string, v: string) => el.querySelectorAll<HTMLElement>(`[data-f="${k}"]`).forEach((e) => e.textContent !== v && (e.textContent = v));
  onPulse((p, s) => {
    pulse = p;
    stat = s;
    let up = 0;
    for (const a of apps) {
      const k = know(a);
      if (k.light === "ok") up++;
      sky.setLight(a.id, k.light);
      document.querySelectorAll<HTMLElement>(`[data-app="${a.id}"]`).forEach((el) => {
        el.dataset.light = k.light;
        set(el, "say", withMs(k));
      });
    }
    sky.setMoons("mayfly", p.mayfly?.live ?? 0);
    for (const m of machines) {
      const n = p.nodes[m.name] ?? { up: false };
      sky.setMachine(m.name, Boolean(n.up));
      const el = $(`[data-machine="${m.name}"]`);
      el.dataset.up = String(Boolean(n.up));
      set(el, "state", n.up ? "up" : "down");
      set(el, "cpu", n.up ? pct(n.cpu) : "–");
      set(el, "mem", n.up ? pct(n.mem) : "–");
      set(el, "more", n.up ? [n.temp_c != null ? `${Math.round(n.temp_c)} °C` : "", `up ${uptime(n.uptime_s).split(" ")[0]}`].filter(Boolean).join(" · ") : "no metrics");
      set(el, "flag", n.up && n.smart_ok === false ? "disk failing" : "");
      el.querySelectorAll<HTMLElement>("[data-bar]").forEach((b) => (b.style.width = n.up ? pct(n[b.dataset.bar as "cpu" | "mem"]) : "0%"));
    }
    document.querySelectorAll<HTMLElement>("[data-live=apps]").forEach((e) => (e.textContent = `${up} of ${apps.length} answering`));
    document.querySelectorAll<HTMLElement>("[data-live=status]").forEach((e) => (e.textContent = statusText(s)));
    document.querySelectorAll<HTMLElement>("[data-live=age]").forEach((e) => (e.textContent = s.mode === "snapshot" ? `a snapshot from ${s.at.toLocaleString()}` : ago(s.age)));
    document.querySelectorAll<HTMLElement>("[data-live-mode]").forEach((e) => (e.dataset.liveMode = s.mode));
    if (s.mode === "live" && lastAt && lastAt !== p.at) sky.sweep();
    if (s.mode === "live") lastAt = p.at;
    render();
  });
  apply();
  startPulse(snapshot, endpoint);
}

// The light that follows the pointer across a card's edge in the list.
document.querySelectorAll<HTMLElement>(".cards").forEach((grid) =>
  grid.addEventListener("pointermove", (e) => {
    grid.querySelectorAll<HTMLElement>(".app").forEach((c) => {
      const r = c.getBoundingClientRect();
      c.style.setProperty("--mx", `${e.clientX - r.left}px`);
      c.style.setProperty("--my", `${e.clientY - r.top}px`);
    });
  }),
);
