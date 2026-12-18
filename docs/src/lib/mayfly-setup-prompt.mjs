// The Mayfly setup prompt: one text, shown three ways. Its source is
// src/data/mayfly-setup-prompt.txt; the Mayfly page renders it with a copy
// button, the docs include it as a code block (remark-snippets.mjs), and
// /mayfly/setup.md serves it as plain text for agents and curl.
//
// Pages import the source with Vite's `?raw` (a path read from disk would
// point into dist/ once Astro bundles the page); the remark plugin runs in
// plain Node and reads the file itself. Both fill {{brand.*}} here, so the
// prompt never hard-codes an address, and an unknown placeholder fails the
// build instead of shipping a prompt that sends an agent to a broken URL.
import { brandPlaceholders } from "../../brand.mjs";

export function fillPrompt(source) {
  return source.replace(/\{\{\s*brand\.([a-zA-Z]+)\s*\}\}/g, (match, key) => {
    if (!(key in brandPlaceholders)) throw new Error(`mayfly-setup-prompt.txt: unknown placeholder ${match}`);
    return brandPlaceholders[key];
  });
}
