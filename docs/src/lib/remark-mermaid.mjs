// Turns ```mermaid fences into <pre class="mermaid"> before Expressive Code
// sees them. The browser renders them (src/components/starlight/Footer.astro
// loads mermaid only on pages that have a diagram) and re-renders on a theme
// switch, so no headless browser is needed at build time.
const escape = (s) => s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");

function walk(node) {
  if (!Array.isArray(node.children)) return;
  node.children = node.children.map((child) => {
    if (child.type === "code" && child.lang === "mermaid") {
      return { type: "html", value: `<pre class="mermaid not-content">${escape(child.value)}</pre>` };
    }
    walk(child);
    return child;
  });
}

export default function remarkMermaid() {
  return (tree) => walk(tree);
}
