// Wraps every Markdown table in <div class="table-wrap"> so the table itself
// can be full width while the wrapper scrolls sideways on phones, and marks
// header rows with no text (the docs' "| | |" key-value tables) so they can
// be hidden.
const text = (n) => (n.type === "text" ? n.value : (n.children ?? []).map(text).join(""));

function walk(node) {
  if (!Array.isArray(node.children)) return;
  node.children = node.children.map((child) => {
    if (child.type === "element" && child.tagName === "table") {
      const thead = child.children?.find((c) => c.type === "element" && c.tagName === "thead");
      if (thead && text(thead).trim() === "") {
        thead.properties = { ...(thead.properties ?? {}), className: ["empty-head"] };
      }
      return { type: "element", tagName: "div", properties: { className: ["table-wrap"] }, children: [child] };
    }
    walk(child);
    return child;
  });
}

export default function rehypeTables() {
  return (tree) => walk(tree);
}
