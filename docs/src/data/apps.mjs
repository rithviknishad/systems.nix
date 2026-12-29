// Every app with a public address: the one list behind /apps/ (the sky and
// the list under it) and the cards on the landing page. scripts/gen.mjs fails
// the build when a public Ingress in k8s/ is missing from here, or when a
// `probe` doesn't exist in Gatus, so a new service can't be forgotten.
import { brand } from "../../brand.mjs";

const d = brand.domain;
const at = (name) => `https://${name}.${d}`;

// How you get in, as each app's docs page describes it.
const own = { icon: "key", label: "Own account" };
const github = { icon: "key", label: "GitHub sign-in" };
const password = { icon: "lock", label: "Password" };
const open = { icon: "door", label: "Open to all" };

// The constellations. A shape is drawn in its own units, about -1..1 with y
// pointing down: `joints` are the corners with no app on them, `lines` join
// app ids and joints. `wide` and `tall` place the shape in the sky ([x, y,
// scale]) on big and phone screens, `tag` is where its name goes.
export const groups = [
  {
    id: "everyday",
    name: "Everyday",
    line: "The ones that get opened from a phone.",
    shape: "a house",
    joints: { eave: [-0.64, -0.18], eave2: [0.64, -0.18], step: [0, 0.88] },
    lines: [
      ["moments", "garage"], ["moments", "blip"], ["garage", "eave"], ["eave", "eave2"], ["eave2", "blip"],
      ["eave", "suchi"], ["eave2", "quits"], ["suchi", "step"], ["step", "quits"], ["immich", "step"],
    ],
    tag: [-0.74, 1.5],
    wide: [-2.35, -0.72, 1.06],
    tall: [-1.12, -1.3, 0.92],
  },
  {
    id: "healthcare",
    name: "Healthcare",
    line: "The open-source hospital system, twice over.",
    shape: "a heartbeat",
    joints: { in: [-1.2, 0.15], rise: [-0.36, -0.12], fall: [0.24, 0.72], rest: [0.42, 0.15], out: [1.25, 0.15] },
    lines: [["in", "care"], ["care", "rise"], ["rise", "care-api"], ["care-api", "fall"], ["fall", "rest"], ["rest", "care-box"], ["care-box", "out"]],
    tag: [-0.3, 0.98],
    wide: [0.72, -1.14, 1.05],
    tall: [1.2, -1.45, 0.86],
  },
  {
    id: "teleicu",
    name: "TeleICU",
    line: "Cameras and bedside devices for remote intensive care.",
    shape: "a camera",
    joints: { top: [0.25, -0.45], corner: [0.25, 0.42], back: [-0.92, 0.42], neck: [0.25, -0.02], foot: [0.94, 0.42] },
    lines: [
      ["teleicu-gateway", "top"], ["top", "neck"], ["neck", "corner"], ["corner", "back"], ["back", "teleicu-gateway"],
      ["neck", "mock-camera"], ["mock-camera", "foot"], ["foot", "neck"],
    ],
    tag: [-0.33, 0.78],
    wide: [-0.22, 1.52, 0.92],
    tall: [-1.05, 1.32, 0.92],
  },
  {
    id: "toolbox",
    name: "Toolbox",
    line: "For running, watching and testing everything else.",
    shape: "a wrench",
    joints: { neck: [-0.02, 0.02], jaw: [0.42, -0.42] },
    lines: [["grafana", "status"], ["status", "neck"], ["neck", "mailpit"], ["mailpit", "metabase"], ["metabase", "jaw"], ["jaw", "grafana"], ["neck", "kite"], ["kite", "mayfly"]],
    tag: [0.3, 1.04],
    wide: [2.66, 0.46, 1.12],
    tall: [1.22, 1.16, 0.94],
  },
];

// `at` is the star's place in its constellation, `side` where its name goes
// (t, r, b, l). `on` is the machine it runs on. `probe` is the Gatus endpoint
// (group/name) that says whether it answers.
export const apps = [
  { id: "moments", group: "everyday", at: [0, -0.95], side: "t", name: "Moments", icon: "images", on: "avocado", gate: own,
    what: "Photos and 4K video on Immich v4, backed up nightly to g8way.", words: "photos videos gallery immich library",
    url: at("moments"), doc: "/services/moments/", probe: `public/moments.${d}` },
  { id: "immich", group: "everyday", at: [0, 0.3], side: "r", name: "Immich", icon: "image", on: "avocado", gate: own,
    what: "The original photo library, until Moments takes over.", words: "photos videos gallery old library",
    url: at("photos"), doc: "/platform/kubernetes/", probe: `public/photos.${d}` },
  { id: "garage", group: "everyday", at: [-1.04, -0.18], side: "l", name: "Garage", icon: "fuel", on: "mars", gate: { icon: "key", label: "Passkey" },
    what: "Vehicle mileage and fuel spending, read from photos of the pump.", words: "car bike petrol mileage fuel",
    url: at("garage"), doc: "/services/garage/", probe: `public/garage.${d}` },
  { id: "blip", group: "everyday", at: [1.04, -0.18], side: "r", name: "Blip", icon: "pin", on: "mars", gate: own,
    what: "The day's tasks as missions on a map, with an MCP server for agents.", words: "tasks todo map missions errands",
    url: at("blip"), doc: "/services/blip/", probe: `public/blip.${d}` },
  { id: "suchi", group: "everyday", at: [-0.64, 0.88], side: "b", name: "Suchi", icon: "files", on: "avocado", gate: own,
    what: "A document archive with its own accounts.", words: "documents scans paper archive files",
    url: at("suchi"), doc: "/services/suchi/", probe: `public/suchi.${d}` },
  { id: "quits", group: "everyday", at: [0.64, 0.88], side: "b", name: "Quits", icon: "receipt", on: "mars", gate: { icon: "door", label: "A group link" },
    what: "Bills split with friends, read from a photo by Claude.", words: "split bill expenses money settle friends receipt",
    url: at("quits"), doc: "/services/quits/", probe: `public/quits.${d}` },

  { id: "care", group: "healthcare", at: [-0.62, 0.15], side: "b", name: "CARE", icon: "hospital", on: "avocado", gate: own,
    what: "The open-source EMR, tracking develop, with ABDM wired in.", words: "hospital hmis emr ohc health abdm",
    url: at("care"), doc: "/services/care/", probe: "ohcnetwork/care-avocado/care-fe" },
  { id: "care-api", group: "healthcare", at: [-0.06, -0.86], side: "t", name: "CARE API", icon: "braces", on: "avocado", gate: own,
    what: "The Django API and admin behind CARE.", words: "django backend admin rest swagger",
    url: at("care-api"), doc: "/services/care/", probe: "ohcnetwork/care-avocado/care-api" },
  { id: "care-box", group: "healthcare", at: [0.82, 0.15], side: "b", name: "CARE box", icon: "cpu", on: "lumine", gate: own,
    what: "CARE on a Raspberry Pi 5, backed up nightly to avocado.", words: "raspberry pi hospital box",
    url: at("care-box"), doc: "/services/care-box/", probe: "ohcnetwork/care-box/care-box-fe" },

  { id: "teleicu-gateway", group: "teleicu", at: [-0.92, -0.45], side: "l", name: "Gateway", icon: "router", on: "avocado", gate: open,
    what: "TeleICU's camera streams and the middleware that talks to bedside devices.", words: "teleicu camera stream middleware",
    url: at("care-teleicu-gateway"), doc: "/services/care/", probe: "ohcnetwork/care-avocado/teleicu-gateway-edge" },
  { id: "mock-camera", group: "teleicu", at: [0.94, -0.45], side: "t", name: "Mock camera", icon: "cctv", on: "avocado", gate: { icon: "lock", label: "admin / admin" },
    what: "A simulated camera that pans, tilts and zooms, for testing without hardware.", words: "ptz onvif teleicu simulator cctv",
    url: at("mock-ptz-camera"), doc: "/services/care/#mock-ptz-cameras", probe: `ohcnetwork/teleicu/cameras/mock-ptz-camera.${d}` },

  { id: "grafana", group: "toolbox", at: [0.32, -0.96], side: "t", name: "Grafana", icon: "chart-line", on: "avocado", gate: own,
    what: "Metrics and logs for every machine and workload.", words: "metrics logs dashboards monitoring graphs",
    url: at("grafana"), doc: "/platform/monitoring/", probe: "internal/grafana" },
  // Gatus can't probe itself. It answered the pulse, or there'd be no results at all.
  { id: "status", group: "toolbox", at: [-0.14, -0.42], side: "l", name: "Status", icon: "heart-pulse", on: "avocado", gate: open,
    what: "Gatus, which checks everything else and pages a phone when something stops.", words: "gatus uptime health probes monitoring",
    url: brand.status, doc: "/platform/monitoring/", probe: null },
  { id: "metabase", group: "toolbox", at: [0.96, -0.3], side: "r", name: "Metabase", icon: "chart-column", on: "avocado", gate: own,
    what: "Questions and dashboards over the CARE database, behind a login.", words: "bi analytics sql charts reports",
    url: at("metabase"), doc: "/services/metabase/", probe: `public/metabase.${d}` },
  { id: "mailpit", group: "toolbox", at: [0.42, 0.14], side: "r", name: "Mailpit", icon: "mail", on: "avocado", gate: password,
    what: "A test-mail inbox for the CARE stacks.", words: "email smtp inbox test",
    url: at("mailpit"), doc: "/services/mailpit/", probe: `public/mailpit.${d}` },
  { id: "kite", group: "toolbox", at: [-0.46, 0.46], side: "l", name: "Kite", icon: "dashboard", on: "avocado", gate: github,
    what: "A Kubernetes dashboard behind GitHub sign-in.", words: "kubernetes k8s cluster pods",
    url: at("kite"), doc: "/services/kite/", probe: `public/kite.${d}` },
  { id: "mayfly", group: "toolbox", at: [-0.94, 0.96], side: "b", name: "Mayfly", icon: "timer", on: "avocado", gate: github,
    what: "Throwaway CARE instances for agents and people, gone when their time runs out.", words: "instances temporary preview mcp",
    url: brand.mayfly, doc: "/mayfly/", probe: `public/mayfly.${d}` },
];

// Running, but with nothing to open from the internet.
export const unlisted = [
  { name: "MCP servers", icon: "plug", what: "Zerodha Kite and Settle Up as MCP servers, over the tailnet only.", doc: "/services/zerodha-kite/" },
  { name: "Attic", icon: "database", what: "A Nix binary cache for the fleet, tailnet and LAN only.", doc: "/services/attic/" },
  { name: "Care apps", icon: "blocks", what: "Frontend-only CARE plugs, served for any CARE deployment to load.", doc: "/services/careapps/" },
];

// Public Ingress hosts that aren't on the page, and why. gen.mjs reads this.
export const notApps = {
  apps: "the old gallery's address",
  careapps: "files for CARE to load, nothing to browse",
  "care-teleicu-devices": "files for CARE to load, nothing to browse",
  "onvif-console": "an operator's tool, not for visitors",
  pulse: "one JSON file, the data behind this page",
};

export const app = (id) => {
  const a = apps.find((x) => x.id === id);
  if (!a) throw new Error(`apps.mjs: no app "${id}"`);
  return a;
};
