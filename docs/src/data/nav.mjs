// Top navigation, shared by the landing header and the docs header.
import { brand } from "../../brand.mjs";

export const nav = [
  { label: "Docs", href: "/start/overview/", match: ["/start/", "/platform/", "/services/", "/reference/", "/field-notes/"] },
  { label: "Apps", href: brand.apps, match: ["/apps"] },
  { label: "Mayfly", href: "/mayfly/", match: ["/mayfly/"] },
  { label: "Fleet", href: "/#fleet" },
  { label: "Live status", href: brand.status, external: true },
];

// Footer columns.
export const footerNav = [
  {
    title: "Docs",
    links: [
      { label: "Overview", href: "/start/overview/" },
      { label: "Architecture", href: "/platform/architecture/" },
      { label: "The fleet", href: "/platform/fleet/" },
      { label: "Deployment", href: "/platform/deployment/" },
      { label: "Field notes", href: "/field-notes/" },
    ],
  },
  {
    title: "Mayfly",
    links: [
      { label: "At a glance", href: "/mayfly/" },
      { label: "Overview", href: "/mayfly/overview/" },
      { label: "Using it", href: "/mayfly/using/" },
      { label: "Portal", href: brand.mayfly, external: true },
    ],
  },
  {
    title: "Live",
    links: [
      { label: "Status (Gatus)", href: brand.status, external: true },
      { label: "Apps", href: brand.apps },
      { label: "Pulse JSON", href: brand.pulse, external: true },
      { label: "How pulse works", href: "/platform/pulse/" },
    ],
  },
  {
    title: "Source",
    links: [
      { label: "Repository", href: brand.repo, external: true },
      { label: "AGENTS.md", href: "/start/agents/" },
      { label: "just recipes", href: "/reference/recipes/" },
      { label: "This site", href: "/start/this-site/" },
    ],
  },
];
