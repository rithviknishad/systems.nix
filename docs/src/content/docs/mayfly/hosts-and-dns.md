---
title: "Hosts and DNS"
description: "Names are flat (mf-…rithviknishad.dev) because Cloudflare's free certificate covers .rithviknishad.dev only. Host naming is a setting (hosts.strategy in the mayfly-config ConfigMap): nested…"
sidebar:
  order: 4
---

Names are **flat** (`mf-…rithviknishad.dev`) because Cloudflare's free
certificate covers `*.rithviknishad.dev` only. Host naming is a setting
(`hosts.strategy` in the `mayfly-config` ConfigMap): `nested`
(`<name>.care.mf.rithviknishad.dev`) is implemented and needs Advanced
Certificate Manager or a dedicated zone. Existing instances keep their names
when the strategy changes.

For every host Mayfly creates one **proxied CNAME** to the avocado tunnel
through the Cloudflare API, with the comment `mayfly:<namespace>`, and the
reaper deletes it. The tunnel's **catch-all rule** (`*.rithviknishad.dev`,
[Networking](/platform/networking/#cloudflare-tunnel-public-access)) forwards every
such name to Traefik, so an instance never needs a `just deploy`.

:::caution[The Cloudflare token can edit the whole zone]
Cloudflare can't scope a
token to some records, so Mayfly enforces it in code: it only creates or
deletes names matching the host strategy (`mf-*.rithviknishad.dev`) whose
record carries Mayfly's own comment, and re-reads a record before deleting
it. A record named `mf-*` that someone made by hand is left alone.
:::
