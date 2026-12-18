// Fills {{brand.<key>}} placeholders in Markdown from brand.mjs, so the docs
// never hard-code the project's name, repo URL or checkout path. Works in
// prose, inline code, code blocks and link URLs.
import { brandPlaceholders } from "../../brand.mjs";

// `\{{brand.name}}` (in code) is shown literally, for docs about this feature.
const PATTERN = /(\\)?\{\{\s*brand\.([a-zA-Z]+)\s*\}\}/g;

function fill(value, file) {
  return value.replace(PATTERN, (match, escaped, key) => {
    if (escaped) return match.slice(1);
    if (key in brandPlaceholders) return brandPlaceholders[key];
    file?.message?.(`Unknown brand placeholder ${match}`);
    return match;
  });
}

function walk(node, file) {
  if (typeof node.value === "string" && node.value.includes("{{")) node.value = fill(node.value, file);
  if (typeof node.url === "string" && node.url.includes("{{")) node.url = fill(node.url, file);
  if (Array.isArray(node.children)) for (const child of node.children) walk(child, file);
}

export default function remarkBrand() {
  return (tree, file) => {
    // AGENTS.md (rendered on /start/agents/) documents the placeholders
    // themselves, so it's shown as written.
    if (String(file?.path ?? "").endsWith("AGENTS.md")) return;
    walk(tree, file);
  };
}
