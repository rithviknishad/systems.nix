// /mayfly/setup.md: the setup prompt as plain text, for agents that can fetch
// a URL and for `curl … | pbcopy`. Same text as the copy button on /mayfly/.
import { fillPrompt } from "../../lib/mayfly-setup-prompt.mjs";
import source from "../../data/mayfly-setup-prompt.txt?raw";

export function GET() {
  return new Response(fillPrompt(source), {
    headers: { "Content-Type": "text/markdown; charset=utf-8" },
  });
}
