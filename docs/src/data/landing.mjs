// Facts the landing page shows. Live figures come from the pulse; these are
// the parts that only change when the repo does. Keep them true: each line
// here should be backed by a docs page it links to.
import { brand } from "../../brand.mjs";

const d = brand.domain;

export const fleet = [
  {
    name: "avocado",
    role: "k3s server",
    orbit: "the sun",
    specs: [
      ["CPU", "Intel i7-8550U · 4C/8T"],
      ["Memory", "32 GB"],
      ["Disks", "120 + 250 GB SATA, ZFS stripe"],
      ["OS", "NixOS unstable"],
    ],
    line: "Runs nearly every workload and holds nearly every volume. Its own screen is a btop kiosk that never sleeps.",
    doc: "/platform/fleet/",
  },
  {
    name: "g8way",
    role: "k3s agent · jumpbox",
    orbit: "inner orbit",
    specs: [
      ["CPU", "Intel i3-5010U · 2C/4T (NUC5)"],
      ["Memory", "16 GB"],
      ["Disk", "240 GB SATA, ZFS"],
      ["OS", "NixOS unstable · Cinnamon"],
    ],
    line: "Where you watch the cluster from: a Cinnamon desktop on a 4K panel with kubectl, k9s and the admin kubeconfig ready.",
    doc: "/platform/fleet/#g8way-desktop-and-jumpbox",
  },
  {
    name: "headless",
    role: "k3s agent · disposable",
    orbit: "outer orbit",
    specs: [
      ["CPU", "Intel i3-8130U · 2C/4T (HP 348 G7)"],
      ["Memory", "16 GB"],
      ["Disk", "256 GB NVMe, ZFS, SMART FAILED"],
      ["OS", "NixOS unstable"],
    ],
    line: "Its NVMe is at 103% of rated endurance, so it holds nothing and reinstalls from bare metal whenever the disk gives up.",
    doc: "/platform/fleet/#headless-notes",
  },
  {
    name: "mars",
    role: "k3s agent · pinned workloads",
    orbit: "outer orbit, opposite headless",
    specs: [
      ["CPU", "Intel i3-1125G4 · 4C/8T (Latitude 5520)"],
      ["Memory", "16 GB"],
      ["Disk", "256 GB NVMe, ZFS"],
      ["OS", "NixOS unstable"],
    ],
    line: "The newest agent, and the first allowed to keep state: workloads pinned to it keep their volumes on its healthy NVMe. A laptop on AC, its battery capped at 60%.",
    doc: "/platform/fleet/#mars-notes",
  },
  {
    name: "lumine",
    role: "CARE in a box",
    orbit: "out on its own",
    specs: [
      ["Board", "Raspberry Pi 5 · 4 cores"],
      ["Memory", "2 GB"],
      ["Disk", "128 GB NVMe over USB"],
      ["OS", "Raspberry Pi OS"],
    ],
    line: `A whole CARE deployment on a Pi at care-box.${d}, operated from avocado with just box-*.`,
    doc: "/services/care-box/",
  },
];

// The stack, bottom to top (ohc's numbered "foundation layer" list).
export const layers = [
  { title: "Hardware", text: "Four repurposed x86 machines (they ran Ubuntu, Mint and an older NixOS before) and a Raspberry Pi 5, on one LAN and one tailnet.", href: "/platform/fleet/" },
  { title: "disko + ZFS", text: "Disk layouts are code. Every NixOS host boots from ZFS, installed remotely with nixos-anywhere.", href: "/platform/storage/" },
  { title: "NixOS flake", text: "One flake builds all four hosts from small single-purpose modules, plus Home Manager for the user.", href: "/platform/nix-modules/" },
  { title: "sops-nix", text: "Secrets live encrypted in the repo and are decrypted on the machine at activation, never in plain text.", href: "/platform/secrets/" },
  { title: "Tailscale + Cloudflare Tunnel", text: "Private access over the tailnet; public traffic arrives through an outbound tunnel, with no ports open.", href: "/platform/networking/" },
  { title: "k3s", text: "avocado is the server; the agents join over the tailnet, tainted so only workloads that opt in run there.", href: "/platform/kubernetes/" },
  { title: "Workloads and watchers", text: "CARE, Mayfly, personal apps, and VictoriaMetrics, Grafana, Gatus and ntfy watching all of it.", href: "/platform/monitoring/" },
];

// What runs here. `url` only for public hosts; everything links to its docs.
export const services = [
  { name: "CARE", icon: "hospital", what: "The open-source EMR, tracking develop, with ABDM wired in.", url: `https://care.${d}`, doc: "/services/care/" },
  { name: "Mayfly", icon: "timer", what: "Throwaway CARE instances for agents and people, gone when their time runs out.", url: brand.mayfly, doc: "/mayfly/" },
  { name: "TeleICU", icon: "camera", what: "Camera gateway, device frontends and four mock PTZ cameras for CARE's TeleICU.", url: `https://care-teleicu-gateway.${d}`, doc: "/services/care/" },
  { name: "CARE box", icon: "box", what: "CARE on a Raspberry Pi 5, backed up nightly to avocado.", url: `https://care-box.${d}`, doc: "/services/care-box/" },
  { name: "Care apps", icon: "blocks", what: "Frontend-only CARE plugs served for any CARE deployment to load.", url: `https://careapps.${d}`, doc: "/services/careapps/" },
  { name: "Metabase", icon: "activity", what: "Questions and dashboards over the CARE database, behind a login.", url: `https://metabase.${d}`, doc: "/services/metabase/" },
  { name: "Moments", icon: "image", what: "Photos and 4K video on Immich v4, backed up nightly to g8way.", url: `https://moments.${d}`, doc: "/services/moments/" },
  { name: "Immich", icon: "image", what: "The original photo library, until Moments takes over.", url: `https://photos.${d}`, doc: "/platform/kubernetes/" },
  { name: "Garage", icon: "gauge", what: "Vehicle mileage and fuel spending, read from photos of the pump.", url: `https://garage.${d}`, doc: "/services/garage/" },
  { name: "Blip", icon: "pin", what: "The day's tasks as missions on a map, with an MCP server for agents.", url: `https://blip.${d}`, doc: "/services/blip/" },
  { name: "Quits", icon: "receipt", what: "Bills split with friends, read from a photo by Claude.", url: `https://quits.${d}`, doc: "/services/quits/" },
  { name: "Suchi", icon: "files", what: "A document archive with its own accounts.", url: `https://suchi.${d}`, doc: "/services/suchi/" },
  { name: "Kite", icon: "dashboard", what: "A Kubernetes dashboard behind GitHub sign-in.", url: `https://kite.${d}`, doc: "/services/kite/" },
  { name: "Mailpit", icon: "mail", what: "A test-mail inbox for the CARE stacks.", url: `https://mailpit.${d}`, doc: "/services/mailpit/" },
  { name: "MCP servers", icon: "plug", what: "Zerodha Kite and Settle Up as MCP servers, over the tailnet only.", doc: "/services/zerodha-kite/" },
  { name: "Attic", icon: "database", what: "A Nix binary cache for the fleet, tailnet and LAN only.", doc: "/services/attic/" },
  { name: "App gallery", icon: "grid", what: "Every public app on one page, with live cluster stats.", url: brand.apps, doc: "/services/apps/" },
];

// Milestones, from the git history.
export const timeline = [
  { date: "2026-06-20", title: "First flake", text: "avocado reinstalled as NixOS on a ZFS stripe with nixos-anywhere; sops and Tailscale from day one." },
  { date: "2026-06-29", title: "k3s and Immich", text: "The cluster comes up with its first real workload." },
  { date: "2026-07-01", title: "Watching it", text: "VictoriaMetrics, Grafana and ntfy, then Gatus uptime probes two days later." },
  { date: "2026-07-03", title: "Run by agents", text: "AGENTS.md lands, and the repo starts being changed mostly by AI agents." },
  { date: "2026-07-27", title: "CARE and TeleICU", text: "The open-source EMR and its TeleICU stack move in." },
  { date: "2026-08-31", title: "The backup PVC incident", text: "Deleting a namespace took its backups with it, and the storage rules changed for good.", href: "/field-notes/" },
  { date: "2026-10-07", title: "lumine", text: "A whole CARE deployment on a Raspberry Pi 5, operated from avocado." },
  { date: "2026-11-04", title: "Three nodes", text: "g8way and headless join k3s over the tailnet as tainted agents." },
  { date: "2026-12-17", title: "Mayfly goes live", text: "Throwaway CARE instances in 17 seconds, for agents and people." },
  { date: "2026-12-18", title: "Pulse and this site", text: "The live summary you see above, and these docs rebuilt." },
  { date: "2026-12-23", title: "Four nodes", text: "mars, a Dell laptop, joins as a third tainted agent, the first allowed to keep pinned workloads' volumes.", href: "/platform/fleet/#mars-rollout-2026-12-23" },
];
