// The site at https://systems.rithviknishad.dev: a landing page and the
// Mayfly page (src/pages), and the docs (src/content/docs) rendered by
// Starlight. Every name and address comes from brand.mjs.
import starlight from "@astrojs/starlight";
import { defineConfig } from "astro/config";
import starlightLinksValidator from "starlight-links-validator";

import { brand } from "./brand.mjs";
import remarkBrand from "./src/lib/remark-brand.mjs";
import remarkMermaid from "./src/lib/remark-mermaid.mjs";
import remarkSnippets from "./src/lib/remark-snippets.mjs";
import rehypeTables from "./src/lib/rehype-tables.mjs";

export default defineConfig({
  site: brand.site,
  trailingSlash: "ignore",
  markdown: {
    remarkPlugins: [remarkBrand, remarkSnippets, remarkMermaid],
    rehypePlugins: [rehypeTables],
  },
  vite: {
    // The "Working with agents" page renders the repo's own AGENTS.md.
    server: { fs: { allow: [".."] } },
  },
  integrations: [
    starlight({
      title: brand.name,
      description: brand.description,
      favicon: "/favicon.svg",
      social: [{ icon: "github", label: "GitHub", href: brand.repo }],
      editLink: { baseUrl: `${brand.repo}/edit/main/docs/` },
      lastUpdated: true,
      credits: false,
      // The site has its own 404 (src/pages/404.astro) in the landing style.
      disable404Route: true,
      customCss: [
        "@fontsource-variable/space-grotesk",
        "@fontsource/ibm-plex-sans/400.css",
        "@fontsource/ibm-plex-sans/400-italic.css",
        "@fontsource/ibm-plex-sans/500.css",
        "@fontsource/ibm-plex-sans/600.css",
        "@fontsource-variable/jetbrains-mono",
        "./src/styles/tokens.css",
        "./src/styles/starlight.css",
      ],
      components: {
        Header: "./src/components/starlight/Header.astro",
        PageTitle: "./src/components/starlight/PageTitle.astro",
        Footer: "./src/components/starlight/Footer.astro",
      },
      head: [
        { tag: "meta", attrs: { property: "og:image", content: `${brand.site}/og.png` } },
        { tag: "meta", attrs: { name: "twitter:card", content: "summary_large_image" } },
        { tag: "meta", attrs: { name: "theme-color", content: "#0a0a0a" } },
      ],
      expressiveCode: {
        themes: ["github-dark-default", "github-light-default"],
        styleOverrides: {
          borderRadius: "0.75rem",
          codeFontFamily: "var(--font-mono)",
          uiFontFamily: "var(--font-body)",
          borderColor: "var(--border)",
        },
      },
      sidebar: [
        {
          label: "Start here",
          items: ["start/overview", "start/quick-start", "start/repo-map", "start/agents", "start/this-site"],
        },
        { label: "Platform", autogenerate: { directory: "platform" } },
        {
          label: "Mayfly",
          items: [
            { label: "Mayfly at a glance", link: "/mayfly/" },
            "mayfly/overview",
            "mayfly/templates",
            "mayfly/using",
            "mayfly/hosts-and-dns",
            "mayfly/fence",
            "mayfly/operating",
          ],
        },
        { label: "Services", autogenerate: { directory: "services" } },
        {
          label: "Reference",
          items: [
            { label: "just recipes", link: "/reference/recipes/" },
            { label: "Uptime probes", link: "/reference/probes/" },
            { label: "Alert rules", link: "/reference/alerts/" },
            { label: "NixOS modules", link: "/reference/modules/" },
          ],
        },
        { label: "Field notes", items: ["field-notes"] },
      ],
      plugins: [
        starlightLinksValidator({
          // Pages outside the docs collection (src/pages) and the live endpoint.
          exclude: ["/", "/apps/", "/mayfly/", "/mayfly/#setup", "/mayfly/setup.md", "/design/", "/reference/**", "/pulse/**"],
        }),
      ],
    }),
  ],
});
