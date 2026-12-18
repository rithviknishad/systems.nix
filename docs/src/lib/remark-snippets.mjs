// Replaces a code block whose whole content is `@snippet <name>` with that
// snippet's text, so a page can show text that also lives elsewhere without a
// second copy to keep in sync. Starlight's code blocks add the copy button.
import { readFileSync } from "node:fs";

import { fillPrompt } from "./mayfly-setup-prompt.mjs";

// Runs in plain Node (from astro.config.mjs), so reading by path is fine here.
const SNIPPETS = {
  "mayfly-setup-prompt": () =>
    fillPrompt(readFileSync(new URL("../data/mayfly-setup-prompt.txt", import.meta.url), "utf8")).trimEnd(),
};

function walk(node, file) {
  if (node.type === "code" && typeof node.value === "string") {
    const m = node.value.trim().match(/^@snippet\s+([\w-]+)$/);
    if (m) {
      if (!(m[1] in SNIPPETS)) throw new Error(`${file?.path ?? "markdown"}: unknown snippet ${m[1]}`);
      node.value = SNIPPETS[m[1]]();
    }
  }
  if (Array.isArray(node.children)) for (const child of node.children) walk(child, file);
}

export default function remarkSnippets() {
  return (tree, file) => walk(tree, file);
}
