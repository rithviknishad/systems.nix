// Fails the build if the project's name is written out anywhere under src/
// instead of coming from brand.mjs (or a {{brand.name}} placeholder in
// Markdown). That's what keeps a rename to a one-file edit.
import { readdirSync, readFileSync, statSync } from "node:fs";
import { dirname, join, relative, resolve } from "node:path";
import { fileURLToPath } from "node:url";

import { brand } from "../brand.mjs";

const site = resolve(dirname(fileURLToPath(import.meta.url)), "..");
const skip = new Set(["generated", "pulse-fallback.json"]);
const hits = [];

function scan(dir) {
  for (const name of readdirSync(dir)) {
    if (skip.has(name)) continue;
    const path = join(dir, name);
    if (statSync(path).isDirectory()) scan(path);
    else if (/\.(astro|md|mdx|mjs|ts|css|json)$/.test(name)) {
      readFileSync(path, "utf8")
        .split("\n")
        .forEach((line, i) => {
          if (line.includes(brand.name)) hits.push(`${relative(site, path)}:${i + 1}: ${line.trim()}`);
        });
    }
  }
}

scan(join(site, "src"));
if (hits.length) {
  console.error(`brand-check: "${brand.name}" is hard-coded; use brand.mjs or {{brand.name}} instead:\n` + hits.join("\n"));
  process.exit(1);
}
console.log(`[brand-check] no hard-coded "${brand.name}" under src/`);
