// Runs before every build (`pnpm build`, `pnpm dev`): reads the repo and
// writes src/data/generated/*.json for the reference pages and the landing
// page's numbers, plus a snapshot of the live pulse. Everything here is
// already in the repo (and so public), except the pulse, which publishes
// only aggregates (k8s/pulse).
import { execFileSync } from "node:child_process";
import { existsSync, mkdirSync, readdirSync, readFileSync, writeFileSync } from "node:fs";
import { dirname, join, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { parseAllDocuments } from "yaml";

import { brand } from "../brand.mjs";
import { apps, notApps } from "../src/data/apps.mjs";

const here = dirname(fileURLToPath(import.meta.url));
const site = resolve(here, "..");
const repo = resolve(site, "..");
const out = join(site, "src/data/generated");
mkdirSync(out, { recursive: true });

const read = (p) => readFileSync(join(repo, p), "utf8");
const write = (name, data) => writeFileSync(join(out, name), JSON.stringify(data, null, 1) + "\n");
const log = (...a) => console.log("[gen]", ...a);

// --- justfile ---------------------------------------------------------------
// Parsed here rather than with `just --dump`, so CI needs no `just`, and so a
// recipe keeps its whole comment block (just keeps only the last line).
function recipes() {
  const lines = read("justfile").split("\n");
  const items = [];
  let comment = [];
  let attrs = [];
  let section = null;
  let sectionNote = null;
  for (const line of lines) {
    const sec = line.match(/^# -{2,} (.+?) -*$/);
    if (sec) {
      const [, title] = sec;
      const m = title.match(/^(.*?):\s*(.*)$/);
      section = (m ? m[1] : title).trim();
      sectionNote = m ? m[2].trim() : null;
      comment = [];
      continue;
    }
    if (/^#/.test(line) && !/^#!/.test(line)) {
      comment.push(line.replace(/^# ?/, ""));
      continue;
    }
    if (/^\[.*\]\s*$/.test(line)) {
      attrs.push(line.trim());
      continue;
    }
    const head = line.match(/^(@?)([A-Za-z_][\w-]*)((?:\s+[^:=][^:]*)?)\s*:(?!=)(.*)$/);
    if (head && !/^\s/.test(line)) {
      const [, , name, paramText] = head;
      const params = [];
      const re = /([*+])?\$?([A-Za-z_][\w-]*)(?:=("[^"]*"|'[^']*'|\S+))?/g;
      let p;
      while ((p = re.exec(paramText.trim()))) {
        params.push({ name: p[2], default: p[3]?.replace(/^["']|["']$/g, "") ?? null, variadic: Boolean(p[1]) });
      }
      const priv = name.startsWith("_") || attrs.some((a) => a.includes("private"));
      const confirm = attrs.some((a) => a.includes("confirm"));
      if (!priv) {
        items.push({ name, params, doc: comment.join(" ").replace(/\s+/g, " ").trim(), section, sectionNote, confirm });
      }
      comment = [];
      attrs = [];
      continue;
    }
    if (line.trim() === "" || !/^\s/.test(line)) {
      comment = [];
      attrs = [];
    }
  }
  return items;
}

// --- Gatus ------------------------------------------------------------------
function probes() {
  for (const doc of parseAllDocuments(read("k8s/monitoring/gatus.yaml"))) {
    const o = doc.toJS();
    if (o?.kind === "ConfigMap" && o.data?.["config.yaml"]) {
      const cfg = parseAllDocuments(o.data["config.yaml"])[0].toJS();
      return (cfg.endpoints ?? []).map((e) => ({
        name: e.name,
        group: e.group ?? "",
        url: e.url,
        interval: e.interval ?? "60s",
        conditions: e.conditions ?? [],
        alerts: (e.alerts ?? []).map((a) => a.type),
      }));
    }
  }
  return [];
}

// --- VMRules ----------------------------------------------------------------
function alerts() {
  const dir = join(repo, "k8s/monitoring");
  const rules = [];
  for (const f of readdirSync(dir).filter((f) => f.endsWith(".yaml")).sort()) {
    for (const doc of parseAllDocuments(readFileSync(join(dir, f), "utf8"))) {
      const o = doc.toJS();
      if (o?.kind !== "VMRule") continue;
      for (const g of o.spec?.groups ?? []) {
        for (const r of g.rules ?? []) {
          if (!r.alert) continue;
          rules.push({
            alert: r.alert,
            group: g.name,
            file: `k8s/monitoring/${f}`,
            severity: r.labels?.severity ?? null,
            for: r.for ?? null,
            summary: (r.annotations?.summary ?? r.annotations?.description ?? "").replace(/\s+/g, " ").trim(),
          });
        }
      }
    }
  }
  return rules;
}

// --- NixOS modules ----------------------------------------------------------
function modules() {
  const hosts = readdirSync(join(repo, "hosts"));
  const imports = Object.fromEntries(hosts.map((h) => [h, existsSync(join(repo, "hosts", h, "default.nix")) ? read(`hosts/${h}/default.nix`) : ""]));
  return readdirSync(join(repo, "modules"))
    .filter((f) => f.endsWith(".nix"))
    .sort()
    .map((f) => {
      const lines = read(`modules/${f}`).split("\n");
      const head = [];
      for (const l of lines) {
        if (/^\s*#/.test(l)) head.push(l.replace(/^\s*# ?/, ""));
        else if (l.trim() === "" && head.length === 0) continue;
        else break;
      }
      return {
        name: f,
        about: head.join(" ").replace(/\s+/g, " ").trim(),
        hosts: hosts.filter((h) => imports[h].includes(`modules/${f}`)),
      };
    });
}

// --- AGENTS.md golden rules -------------------------------------------------
function goldenRules() {
  const text = read("AGENTS.md");
  const sec = text.split(/^## /m).find((s) => s.startsWith("Golden rules"));
  if (!sec) return [];
  return [...sec.matchAll(/^\d+\. \*\*(.+?)\*\*\s*([\s\S]*?)(?=^\d+\. |\n## |$(?![\s\S]))/gm)].map((m) => ({
    title: m[1].replace(/\.$/, ""),
    text: m[2].replace(/\s+/g, " ").trim(),
  }));
}

// --- git --------------------------------------------------------------------
function git(...args) {
  try {
    return execFileSync("git", ["-C", repo, ...args], { encoding: "utf8" }).trim();
  } catch {
    return null;
  }
}

// --- /apps/ is complete -------------------------------------------------------
// The app list is written by hand, so check it against the cluster's own
// manifests: every public Ingress host must be an app or a named exception,
// and every app's probe must exist. Fails the build otherwise.
function checkApps(probeList) {
  const files = readdirSync(join(repo, "k8s"), { recursive: true }).filter((f) => /\.ya?ml$/.test(f));
  const hosts = new Map();
  for (const f of files) {
    const text = read(`k8s/${f}`);
    if (!/^kind: Ingress\s*$/m.test(text)) continue;
    for (const doc of parseAllDocuments(text)) {
      if (doc.errors.length) continue;
      const o = doc.toJS();
      if (o?.kind !== "Ingress") continue;
      for (const rule of o.spec?.rules ?? []) {
        if (rule.host?.endsWith(`.${brand.domain}`)) hosts.set(rule.host, `k8s/${f}`);
      }
    }
  }
  const listed = new Set(apps.map((a) => new URL(a.url).host));
  const problems = [];
  for (const [host, file] of hosts) {
    if (!listed.has(host) && !(host.slice(0, -brand.domain.length - 1) in notApps)) {
      problems.push(`${host} (${file}) is public but not on /apps/`);
    }
  }
  const known = new Set(probeList.map((x) => `${x.group}/${x.name}`));
  for (const a of apps) if (a.probe && !known.has(a.probe)) problems.push(`${a.name}'s probe "${a.probe}" isn't in k8s/monitoring/gatus.yaml`);
  if (problems.length) {
    console.error("[gen] src/data/apps.mjs is out of date (add the app, or name it in notApps):\n  " + problems.join("\n  "));
    process.exit(1);
  }
  log(`${apps.length} apps cover ${hosts.size} public ingress hosts`);
}

// --- pulse snapshot ---------------------------------------------------------
async function pulse() {
  const fallback = JSON.parse(readFileSync(join(site, "src/data/pulse-fallback.json"), "utf8"));
  try {
    const res = await fetch(brand.pulse, {
      // Cloudflare refuses some default user agents.
      headers: { "User-Agent": `${brand.shortName}-site-build/1`, Accept: "application/json" },
      signal: AbortSignal.timeout(8000),
    });
    if (!res.ok) throw new Error(`HTTP ${res.status}`);
    const data = await res.json();
    if (data?.version !== 1) throw new Error("unexpected shape");
    log("pulse snapshot from", brand.pulse, "at", data.at);
    return { ...data, snapshot: "build" };
  } catch (e) {
    log(`pulse fetch failed (${e.message}); using the committed snapshot from ${fallback.at}`);
    return { ...fallback, snapshot: "fallback" };
  }
}

const r = recipes();
const p = probes();
const a = alerts();
const m = modules();
write("recipes.json", r);
write("probes.json", p);
write("alerts.json", a);
write("modules.json", m);
write("agents.json", goldenRules());
checkApps(p);
const k8sDirs = readdirSync(join(repo, "k8s"), { withFileTypes: true }).filter((d) => d.isDirectory()).map((d) => d.name);
write("stats.json", {
  recipes: r.length,
  probes: p.length,
  publicProbes: p.filter((x) => x.group === "public").length,
  alerts: a.length,
  modules: m.length,
  workloads: k8sDirs.length,
  hosts: readdirSync(join(repo, "hosts")).length,
  commits: Number(git("rev-list", "--count", "HEAD")) || null,
  firstCommit: git("log", "--reverse", "--format=%ad", "--date=short")?.split("\n")[0] ?? null,
  head: git("rev-parse", "--short", "HEAD"),
  headDate: git("log", "-1", "--format=%cs"),
  builtAt: new Date().toISOString(),
});
write("pulse.json", await pulse());
log(`${r.length} recipes, ${p.length} probes, ${a.length} alert rules, ${m.length} modules, ${k8sDirs.length} workload dirs`);
