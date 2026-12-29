// The one place the site's name, addresses and colours live.
//
// Every page, the docs chrome, generated social cards, the favicon and the
// Markdown (through {{brand.*}} placeholders, see src/lib/remark-brand.mjs)
// read from here. `pnpm build` runs scripts/brand-check.mjs, which fails if
// the name is hard-coded anywhere else under src/. Renaming the project:
// edit this file, rename the GitHub repo, `just site-check`, push.

/** @type {const} */
export const brand = {
  // Display name, and the repo's directory name.
  name: "systems.nix",
  // Short form for tight spots (browser tab on phones, social cards).
  shortName: "systems",
  tagline: "One repo. Five machines. A small universe.",
  description:
    "A NixOS and k3s homelab declared in one repo: four x86 machines and a Raspberry Pi, with ZFS, sops-encrypted secrets, a Cloudflare Tunnel, a live Kubernetes cluster and throwaway CARE instances on demand.",

  owner: { name: "Rithvik Nishad", github: "rithviknishad" },
  repo: "https://github.com/rithviknishad/systems.nix",
  // Where the repo is cloned on the machines; used in commands in the docs.
  repoDir: "~/systems.nix",
  repoPath: "/home/rithviknishad/systems.nix",

  // The published site.
  site: "https://systems.rithviknishad.dev",
  // The zone every public service lives under.
  domain: "rithviknishad.dev",
  // The live summary the hero polls (k8s/pulse).
  pulse: "https://pulse.rithviknishad.dev/v1/pulse.json",
  status: "https://status.rithviknishad.dev",
  // The apps page, on this site (src/pages/apps.astro).
  apps: "/apps/",
  mayfly: "https://mayfly.rithviknishad.dev",
  // Mayfly's engine repo, and the agent skill the setup prompt installs.
  mayflyRepo: "https://github.com/rithviknishad/mayfly",
  mayflySkill: "https://raw.githubusercontent.com/rithviknishad/mayfly/main/plugin/skills/mayfly/SKILL.md",

  // Accent ramp. src/styles/tokens.css points --primary-* at this ramp's
  // values; to recolour, add a ramp there and change this name.
  ramp: "emerald",
  // The mark is a plain glyph (src/components/site/Mark.astro), never a
  // wordmark, so renaming needs no new artwork.
  mark: "orbit",
};

// Values the Markdown placeholders may use: {{brand.name}}, {{brand.repo}}…
export const brandPlaceholders = Object.fromEntries(
  Object.entries(brand).filter(([, v]) => typeof v === "string"),
);
